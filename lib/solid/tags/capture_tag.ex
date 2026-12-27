defmodule Solid.Tags.CaptureTag do
  alias Solid.{Argument, Parser}

  @type t :: %__MODULE__{
          loc: Parser.Loc.t(),
          argument: Argument.t(),
          body: [Parser.entry()]
        }

  @enforce_keys [:loc, :argument, :body]
  defstruct [:loc, :argument, :body]

  @behaviour Solid.Tag

  @impl true
  def parse("capture", loc, context) do
    with {:ok, tokens, context} <- Solid.Lexer.tokenize_tag_end(context),
         {:ok, argument, [{:end, _}]} <- Argument.parse(tokens),
         {:ok, body, _tag, _tokens, context} <-
           Parser.parse_until(context, "endcapture", "Expected endcapture") do
      {:ok, %__MODULE__{loc: loc, argument: argument, body: body}, context}
    else
      {:ok, _, tokens} -> {:error, "Unexpected token", Parser.meta_head(tokens)}
      error -> error
    end
  end

  defimpl Solid.Renderable do
    def render(tag, context, options) do
      {captured, context} =
        case tag.body do
          [] ->
            {"", context}

          [%Solid.Text{text: text}] ->
            {text, context}

          body ->
            {rendered, context} = Solid.render(body, context, options)
            {IO.iodata_to_binary(rendered), context}
        end

      key =
        case tag.argument do
          %Solid.Variable{original_name: name} -> name
          other -> to_string(other)
        end

      context = %{context | vars: Map.put(context.vars, key, captured)}

      {[], context}
    end
  end

  defimpl Solid.Block do
    def blank?(_), do: true
  end
end
