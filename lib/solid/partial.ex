defmodule Solid.Partial do
  @moduledoc false

  alias Solid.{Context, FileSystem, PartialCompiler, Renderer, RenderPlan, Template}
  alias Solid.FileSystem.Prepared
  alias Solid.Caching.NoCache

  # Bound the distinct sources retained by a single render. The file system
  # still runs every time, including in loops and nested partials.
  @max_sources 32
  defstruct [
    :module,
    :instance,
    :tags,
    :options,
    :grammar,
    :planned?,
    :cache,
    :memo,
    :last_key
  ]

  @type t :: %__MODULE__{}

  # With just a file system and the resolved filters, only the tags on
  # the template can change the grammar. No keyword scans are needed.
  defp init(tags, [custom_filters: _, file_system: {_, _} = fs] = opts) do
    new(fs, tags, [{:tags, tags} | opts], true, FileSystem.grammar(tags, false), nil)
  end

  defp init(tags, opts) do
    fs = opts[:file_system] || {Solid.BlankFileSystem, nil}
    init(fs, tags, opts, RenderPlan.planned?(opts))
  end

  defp init(fs, tags, opts, planned?) do
    options = Keyword.put(opts, :tags, tags)
    new(fs, tags, options, planned?, FileSystem.grammar(options), opts[:cache_module])
  end

  defp new({module, instance}, tags, options, planned?, grammar, cache) do
    %__MODULE__{
      module: module,
      instance: instance,
      tags: tags,
      options: options,
      grammar: grammar,
      planned?: planned?,
      cache: cache,
      # Custom tag parsers can have observable effects. Only memoize
      # default syntax, and respect an explicit NoCache selection.
      memo: if(is_nil(cache) and is_nil(grammar), do: %{})
    }
  end

  # Resolve the file system and its parsing policy at the first render
  # tag. Many callers pass a file system even to pages without partials.
  def load(name, loc, %{render_options: opts, tags: tags} = context, opts) do
    state =
      case context.partials do
        %__MODULE__{tags: ^tags} = state -> state
        _ -> init(tags, opts)
      end

    case state.module.read_template_file(name, state.instance) do
      # A lone top-level render cannot reuse its own source. Nested
      # partials still get the normal shared state and bounded memo.
      {:ok, source}
      when context.partials == :single and is_binary(source) and is_map(state.memo) ->
        case PartialCompiler.compile(source) do
          {:ok, text} when is_binary(text) -> {:ok, text, context, state.options}
          result -> loaded(result, %{context | partials: state}, state.options)
        end

      {:ok, file} ->
        {result, state} = fetch(file, state)
        loaded(result, %{context | partials: state}, state.options)

      {:error, error} ->
        missing(error, loc, context)
    end
  end

  # A direct Renderable call has no shared state. A custom tag can also
  # supply different options, which must not reuse an outer file system.
  def load(name, loc, context, opts) do
    {module, instance} = fs = opts[:file_system] || {Solid.BlankFileSystem, nil}

    case module.read_template_file(name, instance) do
      {:ok, file} ->
        state = init(fs, context.tags, opts, false)
        {result, _} = fetch(file, state)
        loaded(result, context, state.options)

      {:error, error} ->
        missing(error, loc, context)
    end
  end

  defp loaded({:ok, template}, context, opts), do: {:ok, template, context, opts}
  defp loaded({:error, error}, context, _), do: {:error, [], Context.put_errors(context, error)}

  defp missing(error, loc, context) do
    error = if Map.has_key?(error, :loc), do: %{error | loc: loc}, else: error
    {:error, "This liquid context does not allow includes.", Context.put_errors(context, error)}
  end

  # The adapter sees every request, even with a prepared file. Cache full
  # templates so a later strict render can still use the original tree.
  defp fetch(file, %{cache: cache} = state) when cache not in [nil, NoCache] do
    {key, state} = cache_key(file, state)

    result =
      case cache.get(key) do
        {:ok, template} ->
          {:ok, template}

        {:error, :not_found} ->
          with {:ok, template} <- parse(file, state) do
            cache.put(key, template)
            {:ok, template}
          end
      end

    {select(result, state), state}
  end

  defp fetch(%Prepared{grammar: grammar} = file, %{grammar: grammar} = state) do
    result =
      if state.planned? and Map.get(file, :version) == RenderPlan.version(),
        do: file.result,
        else: select(file.parsed, state)

    {result, state}
  end

  defp fetch(%Prepared{source: source}, state), do: fetch(source, state)

  defp fetch(source, %{memo: memo} = state) when is_map_key(memo, source),
    do: {{:ok, :erlang.map_get(source, memo)}, state}

  defp fetch(source, state) do
    result =
      if state.planned? and is_nil(state.grammar),
        do: PartialCompiler.compile(source),
        else: select(Solid.parse(source, state.options), state)

    case result do
      {:ok, template} when is_map(state.memo) ->
        memo = if map_size(state.memo) < @max_sources, do: state.memo, else: %{}
        {result, %{state | memo: Map.put(memo, source, template)}}

      _ ->
        {result, state}
    end
  end

  defp parse(%Prepared{grammar: grammar, parsed: parsed}, %{grammar: grammar}), do: parsed
  defp parse(%Prepared{source: source}, state), do: parse(source, state)
  defp parse(source, state), do: Solid.parse(source, state.options)

  defp select({:ok, %Template{} = template} = result, %{planned?: true} = state) do
    # A cache adapter may supply a template with its own tag policy.
    if template.tags == state.tags,
      do: {:ok, RenderPlan.partial(template)},
      else: result
  end

  defp select(result, _), do: result

  # Preserve the existing key for ordinary templates. Different parsing
  # policies must never be able to reuse each other's cache entries.
  defp cache_key(%Prepared{grammar: grammar, cache_key: key}, %{grammar: grammar} = state)
       when is_binary(key),
       do: {key, state}

  defp cache_key(%Prepared{source: source}, state), do: cache_key(source, state)
  defp cache_key(source, %{last_key: {source, key}} = state), do: {key, state}

  defp cache_key(source, state) do
    input =
      case state.grammar do
        nil -> source
        {tags, conditional} -> :erlang.term_to_binary({source, tags, conditional})
      end

    key = :crypto.hash(:md5, input) |> Base.encode16(case: :lower)
    {key, %{state | last_key: {source, key}}}
  end

  def render(text, _vars, context, _) when is_binary(text), do: {[text], context}

  def render({kind, body}, vars, context, opts) when kind in [:inline, :plan] do
    {text, inner} = Renderer.render(body, isolated(vars, context), opts)
    finish(text, inner, context)
  catch
    {exit, text, inner} when exit in [:break_exp, :continue_exp] ->
      finish(text, inner, context)
  end

  def render(%Template{} = template, vars, context, opts) do
    case Solid.render(template, %Context{vars: vars}, opts) do
      {:ok, text, []} -> {text, context}
      {:ok, text, errors} -> {text, Context.put_errors(context, :lists.reverse(errors))}
      {:error, errors, text} -> {text, Context.put_errors(context, :lists.reverse(errors))}
    end
  end

  # Only an isolated, read-only body with ordinary lookups can use the
  # current item directly. Other bodies receive fresh vars and forloop.
  def render_for(text, items, _key, context, _opts) when is_binary(text),
    do: {List.duplicate([text], length(items)), context}

  def render_for({:inline, body}, items, key, %{lookup: :builtin} = context, opts) do
    {rows, inner} = Renderer.render_partial_items(items, key, body, isolated(%{}, context), opts)
    finish(rows, inner, context)
  end

  def render_for(template, items, key, context, opts) do
    size = length(items)
    render_rows(items, 0, size, key, template, context, opts, [])
  end

  defp render_rows([], _, _, _, _, context, _, acc), do: {:lists.reverse(acc), context}

  defp render_rows([item | rest], index, size, key, template, context, opts, acc) do
    loop = %{
      "index" => index + 1,
      "index0" => index,
      "rindex" => size - index,
      "rindex0" => size - index - 1,
      "first" => index == 0,
      "last" => index + 1 == size,
      "length" => size
    }

    # forloop is a plain partial argument. It cannot become a parentloop,
    # and a destination named forloop takes precedence over the metadata.
    vars = Map.put(%{"forloop" => loop}, key, item)
    {row, context} = render(template, vars, context, opts)
    render_rows(rest, index + 1, size, key, template, context, opts, [row | acc])
  end

  defp isolated(vars, context) do
    %Context{
      vars: vars,
      matcher_module: context.matcher_module,
      filter_config: context.filter_config,
      render_options: context.partials.options,
      lookup: context.lookup,
      tags: context.tags,
      partials: context.partials
    }
  end

  defp finish(text, %{partials: state, errors: []}, %{partials: state} = context),
    do: {text, context}

  defp finish(text, inner, context),
    do: {text, Context.put_errors(%{context | partials: inner.partials}, inner.errors)}
end
