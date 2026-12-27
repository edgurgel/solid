defmodule Solid.Argument do
  alias Solid.{
    Context,
    Filter,
    Lexer,
    Literal,
    MatcherNotImplementedError,
    StandardFilter,
    UndefinedVariableError,
    Variable
  }

  alias Solid.Parser.Loc
  import Solid.NumberHelper, only: [to_integer: 1]

  @type t :: Variable.t() | Literal.t() | Solid.Range.t()

  @doc false
  @spec binding_name(t()) :: binary()
  def binding_name(%Variable{original_name: name}), do: name
  def binding_name(argument), do: to_string(argument)

  @spec parse(Lexer.tokens()) ::
          {:ok, t, Lexer.tokens()} | {:error, binary, Lexer.loc()}
  def parse([{:open_round, meta} | rest]) do
    with {:ok, start, [{:dot, _}, {:dot, _} | rest]} <- parse(rest),
         {:ok, finish, [{:close_round, _} | rest]} <- parse(rest) do
      {:ok, %Solid.Range{loc: Loc.new(meta), start: start, finish: finish}, rest}
    else
      _ -> {:error, "Argument expected", meta}
    end
  end

  def parse([{type, _, _} | _] = tokens) when type in [:integer, :float],
    do: Literal.parse(tokens)

  def parse([{:string, _, _, _} | _] = tokens), do: Literal.parse(tokens)

  def parse(tokens) do
    case Variable.parse(tokens) do
      {:error, "Variable expected", meta} -> {:error, "Argument expected", meta}
      result -> result
    end
  end

  @spec parse_with_filters(Lexer.tokens()) ::
          {:ok, t, [Filter.t()], Lexer.tokens()} | {:error, binary, Lexer.loc()}
  def parse_with_filters(tokens) do
    with {:ok, argument, rest} <- parse(tokens),
         {:ok, filters, rest} <- filters(rest) do
      {:ok, argument, filters, rest}
    end
  end

  defp filters(tokens, filters \\ []) do
    case tokens do
      [{:pipe, _}, {:identifier, meta, filter} | rest] ->
        case rest do
          [{:colon, colon_meta} | rest] ->
            case arguments(rest) do
              {:ok, [], positional_arguments, _} when map_size(positional_arguments) == 0 ->
                {:error, "Arguments expected", colon_meta}

              {:ok, positional_arguments, named_arguments, rest} ->
                filter =
                  %Filter{
                    loc: Loc.new(meta),
                    function: filter,
                    positional_arguments: positional_arguments,
                    named_arguments: named_arguments
                  }

                filters(rest, [filter | filters])

              error ->
                error
            end

          _ ->
            filter =
              %Filter{
                loc: Loc.new(meta),
                function: filter,
                positional_arguments: [],
                named_arguments: %{}
              }

            filters(rest, [filter | filters])
        end

      [{:pipe, meta} | _rest] ->
        {:error, "Filter expected", meta}

      _ ->
        {:ok, Enum.reverse(filters), tokens}
    end
  end

  defp arguments(tokens, positional_arguments \\ [], named_arguments \\ %{})

  defp arguments([{:end, _}] = tokens, positional_arguments, named_arguments),
    do: {:ok, Enum.reverse(positional_arguments), named_arguments, tokens}

  # Another filter coming up
  defp arguments([{:pipe, _} | _rest] = tokens, positional_arguments, named_arguments) do
    {:ok, Enum.reverse(positional_arguments), named_arguments, tokens}
  end

  defp arguments(tokens, positional_arguments, named_arguments) do
    case tokens do
      [{:identifier, _meta, variable_name}, {:colon, _} | rest] ->
        case parse(rest) do
          {:ok, argument, rest} ->
            named_arguments = Map.put(named_arguments, variable_name, argument)

            case rest do
              [{:comma, _} | rest] ->
                arguments(rest, positional_arguments, named_arguments)

              _ ->
                {:ok, Enum.reverse(positional_arguments), named_arguments, rest}
            end

          error ->
            error
        end

      _rest ->
        case parse(tokens) do
          {:ok, argument, rest} ->
            positional_arguments = [argument | positional_arguments]

            case rest do
              [{:comma, _} | rest] ->
                arguments(rest, positional_arguments, named_arguments)

              _ ->
                {:ok, Enum.reverse(positional_arguments), named_arguments, rest}
            end

          error ->
            error
        end
    end
  end

  @doc "Similar to get/4 but outputs a printable representation"
  @spec render(t, Context.t(), [Filter.t()], Keyword.t()) :: {:ok, binary, Context.t()}
  def render(arg, context, filters, opts \\ []) do
    {:ok, value, context} = get(arg, context, filters, opts)

    {:ok, stringify!(value), context}
  end

  @doc false
  def stringify!(value) when is_binary(value), do: value
  def stringify!(value) when is_integer(value), do: Integer.to_string(value)

  def stringify!(value) when is_list(value) do
    value
    |> List.flatten()
    |> Enum.map_join(&stringify!/1)
  end

  def stringify!(value) when is_float(value), do: Solid.NumberHelper.float_to_string(value)

  def stringify!(%Decimal{} = value), do: Solid.NumberHelper.decimal_to_string(value)

  def stringify!(value) when is_map(value) and not is_struct(value) do
    Solid.Inspect.inspect(value)
  end

  def stringify!(%Literal.Empty{}), do: ""
  def stringify!(%Literal.Blank{}), do: ""

  def stringify!(range) when is_struct(range, Range) do
    "#{range.first}..#{range.last}"
  end

  def stringify!(two_tuple) when is_tuple(two_tuple) and tuple_size(two_tuple) == 2 do
    "#{elem(two_tuple, 0)}#{elem(two_tuple, 1)}"
  end

  def stringify!(value), do: to_string(value)

  @default_scopes [:iteration_vars, :vars, :counter_vars]
  @blank_literals [Literal.Blank, Literal.Empty]

  @doc """
  Like `get/4`, for an operand of a comparison (`==`, `!=`, `contains`, ...)
  or a `when` value. A bare `blank` or `empty` is kept as `%Literal.Blank{}` or
  `%Literal.Empty{}`, so the comparison checks the other side's emptiness.
  """
  @spec get_operand(t, Context.t(), [Filter.t()], Keyword.t()) :: {:ok, term, Context.t()}
  def get_operand(arg, context, filters, opts \\ [])

  def get_operand(%Literal{value: %struct{} = literal}, context, [], _opts)
      when struct in @blank_literals,
      do: {:ok, literal, context}

  def get_operand(arg, context, filters, opts), do: get(arg, context, filters, opts)

  @spec get(t, Context.t(), [Filter.t()], Keyword.t()) :: {:ok, term, Context.t()}
  def get(arg, context, filters, opts \\ []) do
    case fetch(arg, context, filters, opts) do
      {:ok, value, context} -> {:ok, value, context}
      {:error, exception, context} -> {:ok, Exception.message(exception), context}
    end
  end

  @doc """
  Like `get/4`, but tells a filter that fails apart from a value.

  When a filter fails, the error is put in the context and `{:error, exception, context}` is
  returned. `get/4` uses the error message as the value instead, which is what an output
  renders.
  """
  @spec fetch(t, Context.t(), [Filter.t()], Keyword.t()) ::
          {:ok, term, Context.t()} | {:error, Exception.t(), Context.t()}
  def fetch(arg, context, filters, opts \\ []) do
    {value, context} = resolve(arg, context, opts)
    apply_filters(value, filters, context, opts)
  end

  defp resolve(arg, context, opts) do
    case do_get(arg, context, opts) do
      {:ok, value, context} ->
        {value, context}

      {:error, {:not_found, key}, context} ->
        context =
          if Keyword.get(opts, :strict_variables, false) do
            Context.put_errors(context, %UndefinedVariableError{
              variable: key,
              original_name: arg.original_name,
              loc: arg.loc
            })
          else
            context
          end

        {nil, context}

      {:error, {{:protocol_not_implemented, mod}, key}, context} ->
        context =
          if Keyword.get(opts, :strict_variables, false) do
            Context.put_errors(context, %MatcherNotImplementedError{
              struct: mod,
              variable: key,
              original_name: arg.original_name,
              loc: arg.loc
            })
          else
            context
          end

        {nil, context}
    end
  end

  # `blank` and `empty` evaluate to `""`. Only a condition operand or a `when`
  # value keeps them as emptiness checks: see `get_operand/4`.
  defp do_get(%Literal{value: %struct{}}, context, _options) when struct in @blank_literals,
    do: {:ok, "", context}

  defp do_get(%Literal{value: value}, context, _options), do: {:ok, value, context}

  defp do_get(%Variable{} = variable, context, options) do
    scopes = Keyword.get(options, :scopes, @default_scopes)
    Context.get_in(context, variable, scopes, options)
  end

  defp do_get(%Solid.Range{} = range, context, options) do
    {:ok, start, context} = get(range.start, context, [], options)
    {:ok, finish, context} = get(range.finish, context, [], options)

    {:ok, range(start, finish), context}
  end

  @doc false
  def range(start, finish), do: range_bound(start)..range_bound(finish)//1

  defp range_bound(value) do
    case to_integer(value) do
      {:ok, integer} -> integer
      _ -> 0
    end
  end

  defp apply_filters(input, nil, context, _opts), do: {:ok, input, context}
  defp apply_filters(input, [], context, _opts), do: {:ok, input, context}

  defp apply_filters(input, [filter | filters], context, opts) do
    {args, context} = filter_args(input, filter, context, opts)

    result =
      case context do
        %{render_options: ^opts, filter_config: config} when not is_nil(config) ->
          Solid.FilterDispatch.apply_filter(filter.function, args, filter.loc, config)

        _ ->
          StandardFilter.apply(filter.function, args, filter.loc, opts)
      end

    case result do
      {:ok, value} ->
        apply_filters(value, filters, context, opts)

      {:error, exception, value} ->
        {:ok, value, Context.put_errors(context, exception)}

      {:error, exception} ->
        {:error, exception, Context.put_errors(context, exception)}
    end
  end

  defp filter_args(input, %{positional_arguments: args, named_arguments: named}, context, opts)
       when map_size(named) == 0 do
    case args do
      [] ->
        {[input], context}

      [%Literal{value: value}] when not is_struct(value) ->
        {[input, value], context}

      [arg] ->
        {:ok, value, context} = get(arg, context, [], opts)
        {[input, value], context}

      args ->
        {values, context} = positional_args(args, context, opts)
        {[input | values], context}
    end
  end

  defp filter_args(input, filter, context, opts) do
    {values, context} = positional_args(filter.positional_arguments, context, opts)

    {named, context} =
      Enum.reduce(filter.named_arguments, {%{}, context}, fn {key, arg}, {named, context} ->
        {:ok, value, context} = get(arg, context, [], opts)
        {Map.put(named, key, value), context}
      end)

    args = if named == %{}, do: values, else: values ++ [named]
    {[input | args], context}
  end

  defp positional_args(args, context, opts) do
    Enum.map_reduce(args, context, fn arg, context ->
      {:ok, value, context} = get(arg, context, [], opts)
      {value, context}
    end)
  end
end
