defmodule Solid.Tags.CounterTag do
  alias Solid.Argument

  @type t :: %__MODULE__{
          loc: Solid.Parser.Loc.t(),
          argument: Argument.t(),
          operation: :increment | :decrement
        }

  @enforce_keys [:loc, :argument, :operation]
  defstruct [:loc, :argument, :operation]

  @behaviour Solid.Tag

  @impl true
  def parse(counter, loc, context) when counter in ~w(increment decrement) do
    with {:ok, tokens, context} <- Solid.Lexer.tokenize_tag_end(context),
         {:ok, argument, [{:end, _}]} <- Argument.parse(tokens) do
      {:ok, %__MODULE__{loc: loc, argument: argument, operation: String.to_atom(counter)},
       context}
    else
      {:ok, _var, rest} ->
        {:error, "Unexpected token after argument", Solid.Parser.meta_head(rest)}

      {:error, reason, _, loc} ->
        {:error, reason, loc}

      {:error, reason, loc} ->
        {:error, reason, loc}
    end
  end

  @doc false
  def count(operation, key, value, _loc, context) when is_number(value) do
    {output, value} =
      case operation do
        :increment -> {value, value + 1}
        :decrement -> {value - 1, value - 1}
      end

    context = %{context | counter_vars: Map.put(context.counter_vars, key, value)}
    text = if is_integer(output), do: Integer.to_string(output), else: to_string(output)
    {[text], context}
  end

  def count(_operation, _key, _value, loc, context) do
    exception = %Solid.ArgumentError{loc: loc, message: "internal"}
    {[Exception.message(exception)], Solid.Context.put_errors(context, exception)}
  end

  defimpl Solid.Renderable do
    def render(tag, context, _options) do
      key = Argument.binding_name(tag.argument)
      value = Solid.Context.get_counter(context, [key]) || 0
      Solid.Tags.CounterTag.count(tag.operation, key, value, tag.loc, context)
    end
  end
end
