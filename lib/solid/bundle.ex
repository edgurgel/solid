defmodule Solid.Bundle do
  @moduledoc """
  An immutable, pre-parsed bundle of Solid templates implementing `Solid.FileSystem`.

  Every entry in a bundle is parsed once (optionally transformed and recompiled),
  wrapped in `%Solid.FileSystem.Prepared{}`, and indexed both by string name
  (exact and normalized with `:default_extension`) and by compact integer index
  in a tuple. No dynamic atoms are ever created from template names or contents.

  ## Persistent storage

  Bundles for published themes or static template sets can be stored in the
  bounded `:persistent_term` store via `put_persistent/3`, `get_persistent/1`,
  and `get_or_build_persistent/3`. Reads use `:persistent_term` directly.
  The first write starts a node-local process to serialize updates.

  Keep drafts and frequently changing templates outside the persistent store.
  Overwriting or erasing `:persistent_term` keys triggers a global VM garbage
  collection pass across processes referencing the term, and frequent churn
  defeats the benefits of immutable storage. Use `retire_persistent/1` or
  `evict_oldest/1` when published bundles are retired.
  """

  @behaviour Solid.FileSystem

  alias Solid.Bundle.Store
  alias Solid.FileSystem.Prepared

  @default_extension ".liquid"
  @default_max_bundles 64

  @type template_source :: binary()
  @type name :: binary()
  @type index :: non_neg_integer()
  @type transform_fun :: (name(), Solid.Template.t() -> Solid.Template.t())

  @type t :: %__MODULE__{
          entries: %{name() => Solid.FileSystem.prepared()},
          by_index: tuple(),
          name_to_index: %{name() => index()},
          grammar: term(),
          digest: binary(),
          default_extension: binary()
        }

  @enforce_keys [:entries, :by_index, :name_to_index, :grammar, :digest, :default_extension]
  defstruct [:entries, :by_index, :name_to_index, :grammar, :digest, :default_extension]

  @bundle_opts [:transform, :strict, :digest, :default_extension, :max_bundles, :evict_batch]

  @doc """
  Build an immutable `%Solid.Bundle{}` from a map or enumerable of `{name, source}` pairs.
  When a name is repeated, its last source wins.

  Entries are parsed once with `Solid.parse/2`. By default (`strict: false`),
  unparseable entries are recorded as `{:error, template_error}` inside their
  `%Solid.FileSystem.Prepared{}` struct (matching `Solid.FileSystem.prepare/2`)
  and `build/2` returns `{:ok, bundle}`. Pass `strict: true` to return
  `{:error, [{name, error}, ...]}` instead.

  ## Options

    * `:default_extension` - Extension used to alias template names in
      `name_to_index` (defaults to `".liquid"`). Pass `nil` or `""` to disable
      extension aliasing. Exact names always take precedence over aliases.
    * `:transform` - Optional 2-arity callback `(name, %Solid.Template{}) -> %Solid.Template{}`
      run on each successfully parsed template before recompiling its render plan.
    * `:strict` - When `true`, fail `build/2` with `{:error, errors}` if any
      template fails to parse. Defaults to `false`.
    * `:digest` - Explicit binary digest for the bundle. When omitted, a
      deterministic SHA-256 hex digest is computed from sorted `{name, source}` pairs.
    * Any remaining options (such as `:tags` and
      `:filters_in_conditional_tags`) are forwarded to `Solid.parse/2`.
  """
  @spec build(%{name() => template_source()} | [{name(), template_source()}], keyword()) ::
          {:ok, t()} | {:error, [{name(), Exception.t()}]}
  def build(templates, opts \\ []) do
    default_ext = normalize_extension(Keyword.get(opts, :default_extension, @default_extension))
    transform = Keyword.get(opts, :transform)
    strict? = Keyword.get(opts, :strict, false)
    explicit_digest = Keyword.get(opts, :digest)
    parse_opts = Keyword.drop(opts, @bundle_opts)

    if not is_nil(transform) and not is_function(transform, 2) do
      raise ArgumentError, "expected :transform to be a 2-arity function or nil"
    end

    if not is_nil(explicit_digest) and not is_binary(explicit_digest) do
      raise ArgumentError, "expected :digest to be a binary or nil"
    end

    sorted_pairs =
      templates
      |> Map.new(fn
        {name, source} when is_binary(name) and is_binary(source) ->
          {name, source}

        other ->
          raise ArgumentError,
                "expected template entries to be {binary_name, binary_source} tuples, got: #{inspect(other)}"
      end)
      |> Enum.sort_by(&elem(&1, 0))

    grammar = Solid.FileSystem.grammar(parse_opts)

    {prepared_list, errors} =
      prepare_all(sorted_pairs, parse_opts, grammar, transform)

    case {strict?, errors} do
      {true, [_ | _]} ->
        {:error, errors}

      _ ->
        digest = explicit_digest || digest(sorted_pairs)
        bundle = assemble(prepared_list, grammar, digest, default_ext)
        {:ok, bundle}
    end
  end

  @doc """
  Same as `build/2`, but returns the bundle directly or raises `ArgumentError`
  when `strict: true` encounters parse errors.
  """
  @spec build!(%{name() => template_source()} | [{name(), template_source()}], keyword()) :: t()
  def build!(templates, opts \\ []) do
    case build(templates, opts) do
      {:ok, bundle} ->
        bundle

      {:error, errors} ->
        summary =
          Enum.map_join(errors, ", ", fn {name, err} -> "#{name}: #{Exception.message(err)}" end)

        raise ArgumentError, "failed to build Solid.Bundle: #{summary}"
    end
  end

  @doc """
  Compute a deterministic SHA-256 hex digest over `{name, source}` pairs.

  Pairs are sorted by name and length-prefixed before hashing so distinct
  name/source boundaries never collide.
  """
  @spec compute_digest(Enumerable.t()) :: binary()
  def compute_digest(pairs) do
    pairs |> Enum.sort_by(&elem(&1, 0)) |> digest()
  end

  defp digest(sorted_pairs) do
    sorted_pairs
    |> Enum.reduce(:crypto.hash_init(:sha256), fn {name, source}, hash ->
      hash
      |> :crypto.hash_update(<<byte_size(name)::unsigned-64>>)
      |> :crypto.hash_update(name)
      |> :crypto.hash_update(<<byte_size(source)::unsigned-64>>)
      |> :crypto.hash_update(source)
    end)
    |> :crypto.hash_final()
    |> Base.encode16(case: :lower)
  end

  @impl Solid.FileSystem
  def read_template_file(name, %__MODULE__{} = bundle) when is_binary(name) do
    case fetch(bundle, name) do
      {:ok, prepared} ->
        {:ok, prepared}

      :error ->
        {:error, %Solid.FileSystem.Error{reason: "No such template '#{name}'"}}
    end
  end

  def read_template_file(name, %__MODULE__{}) do
    {:error, %Solid.FileSystem.Error{reason: "No such template '#{inspect(name)}'"}}
  end

  @doc """
  Look up a `%Solid.FileSystem.Prepared{}` entry by exact name or normalized alias.
  """
  @spec fetch(t(), name()) :: {:ok, Solid.FileSystem.prepared()} | :error
  def fetch(%__MODULE__{name_to_index: name_to_index, by_index: by_index}, name)
      when is_binary(name) do
    case name_to_index do
      %{^name => idx} -> {:ok, elem(by_index, idx)}
      _ -> :error
    end
  end

  def fetch(%__MODULE__{}, _name), do: :error

  @doc """
  Look up the integer index of a template by exact name or normalized alias.
  """
  @spec fetch_index(t(), name()) :: {:ok, index()} | :error
  def fetch_index(%__MODULE__{name_to_index: name_to_index}, name) when is_binary(name) do
    case name_to_index do
      %{^name => idx} -> {:ok, idx}
      _ -> :error
    end
  end

  def fetch_index(%__MODULE__{}, _name), do: :error

  @doc """
  Fetch a `%Solid.FileSystem.Prepared{}` entry directly by integer index.

  Returns `nil` when `index` is out of bounds.
  """
  @spec get_by_index(t(), integer()) :: Solid.FileSystem.prepared() | nil
  def get_by_index(%__MODULE__{by_index: by_index}, index)
      when is_integer(index) and index >= 0 and index < tuple_size(by_index),
      do: elem(by_index, index)

  def get_by_index(%__MODULE__{}, _index), do: nil

  @doc """
  Fetch the parsed `%Solid.Template{}` for `name`.

  Returns `{:ok, template}`, `{:error, template_error}` when the entry failed
  to parse, or `{:error, :not_found}` when `name` is absent from the bundle.
  """
  @spec template(t(), name()) :: {:ok, Solid.Template.t()} | {:error, Exception.t() | :not_found}
  def template(%__MODULE__{} = bundle, name) do
    case fetch(bundle, name) do
      {:ok, file} -> Solid.FileSystem.parsed(file)
      :error -> {:error, :not_found}
    end
  end

  @doc """
  Return the number of unique template entries in the bundle.
  """
  @spec size(t()) :: non_neg_integer()
  def size(%__MODULE__{by_index: by_index}), do: tuple_size(by_index)

  @doc """
  Retrieve a bundle previously stored in `:persistent_term`, or `nil`.

  This is a direct lock-free `:persistent_term.get/2` read with no ETS lookup
  and no copying.
  """
  @spec get_persistent(term()) :: t() | nil
  def get_persistent(key), do: Store.get(key)

  @doc """
  Store a compiled `%Solid.Bundle{}` in the bounded `:persistent_term` store.

  Reserve the persistent store for published or long-lived bundles.

  ## Options

    * `:max_bundles` - Maximum number of entries retained in the store
      (defaults to `Application.get_env(:solid, :max_persistent_bundles, 64)`).
    * `:evict_batch` - Number of oldest entries to evict together when the cap
      is exceeded (defaults to `1`, meaning strictly cap at `:max_bundles`).
  """
  @spec put_persistent(term(), t(), keyword()) :: :ok
  def put_persistent(key, %__MODULE__{} = bundle, opts \\ []) do
    Store.put(key, bundle, resolve_max_bundles(opts), resolve_evict_batch(opts))
  end

  @doc """
  Return the cached bundle for `key`, or build and store it on a miss.

  `builder_or_templates` may be either a 0-arity builder function returning
  `%Solid.Bundle{} | {:ok, %Solid.Bundle{}} | {:error, reason}` or a template
  map/enumerable passed to `build/2`.

  Callers build independently. Concurrent builders for the same key reuse
  the first published result, avoiding a second `:persistent_term` write.

  Do not use this for drafts, previews, or unbounded user-generated keys.
  """
  @spec get_or_build_persistent(
          term(),
          (-> t() | {:ok, t()} | {:error, term()})
          | %{name() => template_source()}
          | [{name(), template_source()}],
          keyword()
        ) :: {:ok, t()} | {:error, term()}
  def get_or_build_persistent(key, builder_or_templates, opts \\ []) do
    case get_persistent(key) do
      %__MODULE__{} = bundle ->
        {:ok, bundle}

      nil ->
        with {:ok, bundle} <- run_builder(builder_or_templates, opts) do
          Store.put_new(key, bundle, resolve_max_bundles(opts), resolve_evict_batch(opts))
        end
    end
  end

  @doc """
  Remove `key` from the persistent bundle store and registry.
  """
  @spec retire_persistent(term()) :: :ok
  def retire_persistent(key), do: Store.retire(key)

  @doc """
  Evict up to `count` oldest bundles from the persistent store.

  Returns the list of evicted keys ordered from oldest to newest.
  """
  @spec evict_oldest(non_neg_integer()) :: [term()]
  def evict_oldest(count \\ 1)

  def evict_oldest(count) when is_integer(count) and count <= 0, do: []

  def evict_oldest(count) when is_integer(count) and count > 0, do: Store.evict(count)

  @doc "Return the number of published bundles on this node."
  @spec persistent_count() :: non_neg_integer()
  def persistent_count, do: Store.count()

  defp normalize_extension(nil), do: ""
  defp normalize_extension(""), do: ""
  defp normalize_extension(ext) when is_binary(ext), do: ext

  defp normalize_extension(other) do
    raise ArgumentError,
          "expected :default_extension to be a binary or nil, got: #{inspect(other)}"
  end

  defp prepare_all(pairs, opts, grammar, transform) do
    {entries, errors} =
      Enum.map_reduce(pairs, [], fn {name, source}, errors ->
        parsed =
          with {:ok, template} <- Solid.parse(source, opts) do
            {:ok, apply_transform(transform, name, template)}
          end

        errors =
          case parsed do
            {:error, error} -> [{name, error} | errors]
            _ -> errors
          end

        file = Solid.FileSystem.prepared(source, parsed, grammar)
        {{name, cache_transformation(file, transform)}, errors}
      end)

    {entries, :lists.reverse(errors)}
  end

  defp apply_transform(nil, _name, template), do: template

  defp apply_transform(transform, name, template) do
    case transform.(name, template) do
      %Solid.Template{} = transformed ->
        Solid.Template.recompile(transformed)

      other ->
        raise ArgumentError,
              "expected :transform to return %Solid.Template{}, got: #{inspect(other)}"
    end
  end

  # A transform can produce distinct trees for the same source. Compute
  # their cache keys once, keeping ordinary source keys unchanged.
  defp cache_transformation(%Prepared{parsed: {:ok, template}} = file, transform)
       when is_function(transform, 2) do
    identity = {file.source, file.grammar, template.tags, template.parsed_template}
    key = :crypto.hash(:sha256, :erlang.term_to_iovec(identity)) |> Base.encode16(case: :lower)
    %{file | cache_key: key}
  end

  defp cache_transformation(file, _transform), do: file

  defp assemble(prepared_list, grammar, digest, default_ext) do
    entries = Map.new(prepared_list)
    by_index = prepared_list |> Enum.map(&elem(&1, 1)) |> List.to_tuple()

    indexed = Enum.with_index(prepared_list, fn {name, _}, index -> {name, index} end)

    exact_map = Map.new(indexed)
    name_to_index = add_extension_aliases(indexed, exact_map, default_ext)

    %__MODULE__{
      entries: entries,
      by_index: by_index,
      name_to_index: name_to_index,
      grammar: grammar,
      digest: digest,
      default_extension: default_ext
    }
  end

  defp add_extension_aliases(_indexed, exact_map, ""), do: exact_map

  defp add_extension_aliases(indexed, exact_map, ext) do
    ext_size = byte_size(ext)

    Enum.reduce(indexed, exact_map, fn {name, idx}, acc ->
      cond do
        String.ends_with?(name, ext) and byte_size(name) > ext_size ->
          bare = binary_part(name, 0, byte_size(name) - ext_size)
          Map.put_new(acc, bare, idx)

        Path.extname(name) == "" ->
          Map.put_new(acc, name <> ext, idx)

        true ->
          acc
      end
    end)
  end

  defp resolve_max_bundles(opts) do
    max =
      Keyword.get_lazy(opts, :max_bundles, fn ->
        Application.get_env(:solid, :max_persistent_bundles, @default_max_bundles)
      end)

    if is_integer(max) and max >= 1 do
      max
    else
      raise ArgumentError, "expected :max_bundles to be a positive integer, got: #{inspect(max)}"
    end
  end

  defp resolve_evict_batch(opts) do
    batch = Keyword.get(opts, :evict_batch, 1)

    if is_integer(batch) and batch >= 1 do
      batch
    else
      raise ArgumentError,
            "expected :evict_batch to be a positive integer, got: #{inspect(batch)}"
    end
  end

  defp run_builder(builder, _opts) when is_function(builder, 0) do
    case builder.() do
      %__MODULE__{} = bundle -> {:ok, bundle}
      {:ok, %__MODULE__{} = bundle} -> {:ok, bundle}
      {:error, _} = error -> error
      other -> {:error, {:invalid_bundle, other}}
    end
  end

  defp run_builder(templates, opts), do: build(templates, opts)
end
