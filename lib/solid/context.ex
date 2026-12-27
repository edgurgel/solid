defmodule Solid.Context do
  alias Solid.{AccessLiteral, AccessVariable, Argument, Literal, Variable}

  defstruct vars: %{},
            counter_vars: %{},
            iteration_vars: %{},
            cycle_state: %{},
            registers: %{},
            lookup: :matcher,
            filter_config: nil,
            render_options: nil,
            partials: nil,
            errors: [],
            matcher_module: Solid.Matcher,
            tags: Solid.Tag.default_tags()

  @typep filter_config :: Solid.FilterDispatch.config()
  @typep partials :: Solid.Partial.t()
  @type t :: %__MODULE__{
          vars: map,
          counter_vars: map,
          iteration_vars: %{optional(String.t()) => term},
          cycle_state: map,
          registers: map,
          lookup: :builtin | :matcher | :fast_scopes,
          filter_config: filter_config() | nil,
          render_options: keyword() | nil,
          partials: partials() | :single | nil,
          errors: Solid.errors(),
          matcher_module: module,
          tags: %{String.t() => module}
        }
  @type scope :: :counter_vars | :vars | :iteration_vars

  def put_errors(context, []), do: context

  def put_errors(context, errors) when is_list(errors) do
    %{context | errors: errors ++ context.errors}
  end

  def put_errors(context, error) do
    %{context | errors: [error | context.errors]}
  end

  @doc """
  Get data from context respecting the provided scope order.

  Possible scope values: :counter_vars, :vars or :iteration_vars
  """
  @spec get_in(t, Variable.t(), [scope], keyword) ::
          {:ok, term, t}
          | {:error, {:not_found, [term()]}, t}
          | {:error, {{:protocol_not_implemented, module}, [term()]}, t}
  def get_in(context, variable, scopes, opts \\ [])

  def get_in(context, %Variable{identifier: id, accesses: []}, scopes, _opts)
      when is_binary(id) do
    get_from_scopes(scopes, context, [id], :not_found)
  end

  def get_in(
        context,
        %Variable{identifier: id, accesses: [%AccessLiteral{value: key}]},
        scopes,
        _opts
      )
      when is_binary(id) do
    get_from_scopes(scopes, context, [id, key], :not_found)
  end

  def get_in(context, variable, scopes, opts) do
    {keys, context} = resolve_accesses(variable.accesses, [], context, opts)
    # A leading bracket ({{ [foo] }}) starts directly on the scope map.
    keys = if variable.identifier, do: [variable.identifier | keys], else: keys
    get_from_scopes(scopes, context, keys, :not_found)
  end

  defp resolve_accesses([], keys, context, _opts), do: {:lists.reverse(keys), context}

  defp resolve_accesses([%AccessLiteral{value: value} | rest], keys, context, opts) do
    resolve_accesses(rest, [value | keys], context, opts)
  end

  defp resolve_accesses([%AccessVariable{variable: access_variable} | rest], keys, context, opts) do
    {:ok, v, context} = Argument.get(access_variable, context, [], opts)
    resolve_accesses(rest, [v | keys], context, opts)
  end

  @spec get_counter(t, [String.t()]) :: term | nil
  def get_counter(context, name) do
    case get_from_scope(context, :counter_vars, name) do
      {:ok, value} -> value
      {:error, :not_found} -> nil
    end
  end

  # `blank` and `empty` read as `""`, so `cycle empty, 'a'` shares the state of `cycle '', 'a'`
  defp cycle_slug(%Literal{value: %struct{}}) when struct in [Literal.Blank, Literal.Empty],
    do: cycle_slug(%Literal{loc: nil, value: ""})

  # `inspect/2` keeps apart values that print the same, such as `nil` and `''`, or `1` and `'1'`.
  # Without the limits, long strings that start the same would share their state
  defp cycle_slug(%Literal{value: value}),
    do: "l:" <> inspect(value, limit: :infinity, printable_limit: :infinity)

  defp cycle_slug(%Variable{} = variable) do
    # Using inspect here to include Parser.Loc and ensure variables are always different because that's how liquid treats it
    "v:#{inspect(variable)}-" <> cycle_slug(variable.accesses)
  end

  # Unlike a plain variable, a range is keyed on its text alone: two tags that both cycle
  # over `(a..b)` share their state
  defp cycle_slug(%Solid.Range{start: start, finish: finish}) do
    "r:" <> range_bound_slug(start) <> ".." <> range_bound_slug(finish)
  end

  defp cycle_slug(%AccessLiteral{value: value}), do: "al:#{value}"
  defp cycle_slug(%AccessVariable{variable: variable}), do: "av:#{variable}"

  defp cycle_slug(list) when is_list(list) do
    list
    |> Enum.map(&cycle_slug/1)
    |> Enum.join(",")
  end

  defp range_bound_slug(%Variable{original_name: name}), do: "v:" <> name

  defp range_bound_slug(%Literal{value: %struct{}}) when struct in [Literal.Blank, Literal.Empty],
    do: "l:"

  defp range_bound_slug(%Literal{value: value}), do: "l:#{value}"

  @doc """
  Find the current value that `cycle` must return
  """
  @spec run_cycle(t(), name :: Argument.t() | nil, values :: [Argument.t()]) ::
          {t(), Argument.t() | nil}
  def run_cycle(context, name, values) do
    {name, context} =
      if name do
        # Liquid gem seems to evaluate when it's properly named
        {:ok, value, context} = Argument.get(name, context, [])
        {value, context}
      else
        {cycle_slug(values), context}
      end

    advance_cycle(context, name, cycle_to_map(values))
  end

  @doc false
  def prepare_cycle(values), do: {cycle_slug(values), cycle_to_map(values)}

  @doc false
  def advance_cycle(%__MODULE__{cycle_state: cycle_state} = context, name, values) do
    case Map.get(cycle_state, name) do
      {current_index, cycle_map} ->
        limit = map_size(cycle_map)
        next_index = if current_index + 1 < limit, do: current_index + 1, else: 0

        cycle_state = %{context.cycle_state | name => {next_index, values}}

        {%{context | cycle_state: cycle_state}, Map.get(values, next_index)}

      nil ->
        cycle_state = Map.put_new(cycle_state, name, {0, values})
        {%{context | cycle_state: cycle_state}, Map.get(values, 0)}
    end
  end

  defp cycle_to_map(cycle), do: cycle_to_map(cycle, 0, %{})
  defp cycle_to_map([], _index, acc), do: acc

  defp cycle_to_map([value | rest], index, acc),
    do: cycle_to_map(rest, index + 1, Map.put(acc, index, value))

  # A planned variable already has its full path. The default matcher and
  # custom matchers must see exactly the same scopes as in get_in/4.
  @doc false
  def lookup(context, keys) do
    case get_from_scopes([:iteration_vars, :vars, :counter_vars], context, keys, :not_found) do
      {:ok, value, _} -> value
      {:error, _, _} -> nil
    end
  end

  # Only an explicit fast_scopes opt-in allows us to skip a host matcher
  # for local bindings. The root always belongs to the host.
  defp get_from_scope(%{lookup: :fast_scopes} = context, scope, [key | path])
       when scope in [:vars, :iteration_vars] do
    case Map.fetch!(context, scope) do
      %{^key => value} -> local_value(value, path, context.matcher_module)
      _ -> {:error, :not_found}
    end
  end

  defp get_from_scope(context, scope, variable)
       when scope in [:vars, :counter_vars, :iteration_vars] do
    data = Map.fetch!(context, scope)

    # A scope is not a value the template can read properties of: `size` and
    # `first` name a variable here, never the size or first entry of the scope.
    # So a matcher is not asked about a name a plain-map scope lacks
    if guarded_scope?(context, scope) and missing_root?(data, variable),
      do: {:error, :not_found},
      else: context.matcher_module.match(data, variable)
  end

  defp local_value(value, [], _matcher) when not is_struct(value), do: {:ok, value}

  defp local_value(data, [key | path], matcher)
       when not is_struct(data) and is_map_key(data, key),
       do: local_value(:erlang.map_get(key, data), path, matcher)

  defp local_value(value, path, matcher), do: matcher.match(value, path)

  # `iteration_vars` and `vars` are built by Solid, always with string keys.
  # `counter_vars` holds the render data, which a custom matcher may resolve
  # in its own way (e.g. atom keys), so it is handed every name there
  defp guarded_scope?(_context, scope) when scope in [:iteration_vars, :vars], do: true
  defp guarded_scope?(context, :counter_vars), do: context.matcher_module == Solid.Matcher

  defp missing_root?(data, [key | _]) when is_map(data) and not is_struct(data),
    do: not Map.has_key?(data, key)

  defp missing_root?(_data, _variable), do: false

  # Walk scopes in priority order, returning the first non-nil match. A nil
  # match only wins if no lower-priority scope holds a non-nil value.
  defp get_from_scopes(scope, context, variable, :not_found) when is_atom(scope),
    do: Tuple.insert_at(get_from_scope(context, scope, variable), 2, context)

  defp get_from_scopes([], context, variable, :not_found),
    do: {:error, {:not_found, variable}, context}

  defp get_from_scopes([], context, _variable, :nil_found), do: {:ok, nil, context}

  defp get_from_scopes([scope | scopes], context, variable, found) do
    case get_from_scope(context, scope, variable) do
      {:ok, nil} -> get_from_scopes(scopes, context, variable, :nil_found)
      {:ok, value} -> {:ok, value, context}
      {:error, {:protocol_not_implemented, _} = reason} -> {:error, {reason, variable}, context}
      _error -> get_from_scopes(scopes, context, variable, found)
    end
  end
end
