defmodule Solid.Context do
  alias Solid.{AccessLiteral, AccessVariable, Argument, Literal, Variable}

  defstruct vars: %{},
            counter_vars: %{},
            iteration_vars: %{},
            cycle_state: %{},
            registers: %{},
            errors: [],
            matcher_module: Solid.Matcher,
            tags: Solid.Tag.default_tags(),
            partial_depth: 0,
            scope_depth: 0

  @type t :: %__MODULE__{
          vars: map,
          counter_vars: map,
          iteration_vars: %{optional(String.t()) => term},
          cycle_state: map,
          registers: map,
          errors: Solid.errors(),
          matcher_module: module,
          tags: %{String.t() => module},
          partial_depth: non_neg_integer,
          scope_depth: non_neg_integer
        }
  @type scope :: :counter_vars | :vars | :iteration_vars

  @max_depth Solid.Limits.max_depth()

  @doc """
  Enter a scope nested in the current one, as the body of a `for` loop is.

  Returns `:error` when the scopes are nested too deep. Partials count too:
  each `render` the template is nested in is one level, and so is each scope
  open in the current template.
  """
  @spec push_scope(t) :: {:ok, t} | :error
  def push_scope(context) do
    context = %{context | scope_depth: context.scope_depth + 1}
    if overflow?(context), do: :error, else: {:ok, context}
  end

  @doc """
  Build the context of a partial rendered from `context`. A partial starts with
  the given `vars` only, one level deeper than the template that renders it.

  Returns `:error` when the scopes are nested too deep. See `push_scope/1`.
  """
  @spec new_partial(t, vars :: map) :: {:ok, t} | :error
  def new_partial(context, vars) do
    if overflow?(context) do
      :error
    else
      {:ok,
       %__MODULE__{
         vars: vars,
         partial_depth: context.partial_depth + 1
       }}
    end
  end

  # The template's own scope counts as one
  defp overflow?(context), do: context.partial_depth + context.scope_depth + 1 > @max_depth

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
  def get_in(context, variable, scopes, opts \\ []) do
    {keys, context} =
      Enum.reduce(variable.accesses, {[], context}, fn access, {keys, context} ->
        case access do
          %AccessLiteral{value: value} ->
            {[value | keys], context}

          %AccessVariable{variable: access_variable} ->
            {:ok, v, context} = Argument.get(access_variable, context, [], opts)

            {[v | keys], context}
        end
      end)

    # This exists here for the case when there is no initial identifier like:
    # {{ [foo] }}
    # In this case we start directly on the context vars
    keys =
      if variable.identifier do
        [variable.identifier | Enum.reverse(keys)]
      else
        Enum.reverse(keys)
      end

    result = get_from_scope(context, scopes, keys)

    Tuple.insert_at(result, 2, context)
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
  def run_cycle(%__MODULE__{cycle_state: cycle_state} = context, name, values) do
    {name, context} =
      if name do
        # Liquid gem seems to evaluate when it's properly named
        {:ok, value, context} = Argument.get(name, context, [])
        {value, context}
      else
        {cycle_slug(values), context}
      end

    case cycle_state[name] do
      {current_index, cycle_map} ->
        limit = map_size(cycle_map)
        next_index = if current_index + 1 < limit, do: current_index + 1, else: 0

        cycle_map = cycle_to_map(values)
        cycle_state = %{context.cycle_state | name => {next_index, cycle_map}}

        {%{context | cycle_state: cycle_state}, cycle_map[next_index]}

      nil ->
        cycle_map = cycle_to_map(values)
        current_index = 0

        {%{context | cycle_state: Map.put_new(cycle_state, name, {current_index, cycle_map})},
         cycle_map[current_index]}
    end
  end

  defp cycle_to_map(cycle) do
    cycle
    |> Enum.with_index()
    |> Enum.into(%{}, fn {value, index} -> {index, value} end)
  end

  defp get_from_scope(context, scopes, variable) when is_list(scopes) do
    get_from_scopes(scopes, context, variable, :not_found)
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
  defp get_from_scopes([], _context, variable, :not_found),
    do: {:error, {:not_found, variable}}

  defp get_from_scopes([], _context, _variable, :nil_found), do: {:ok, nil}

  defp get_from_scopes([scope | scopes], context, variable, found) do
    case get_from_scope(context, scope, variable) do
      {:ok, nil} -> get_from_scopes(scopes, context, variable, :nil_found)
      {:ok, value} -> {:ok, value}
      {:error, {:protocol_not_implemented, _} = reason} -> {:error, {reason, variable}}
      _error -> get_from_scopes(scopes, context, variable, found)
    end
  end
end
