defmodule Solid.Tags.RenderTag do
  alias Solid.{Argument, Parser, Partial}
  alias Solid.Parser.Loc

  @type t :: %__MODULE__{
          loc: Loc.t(),
          template: binary,
          arguments:
            {:with, {source :: Argument.t(), destination :: binary}}
            | {:for, {source :: Argument.t(), destination :: binary}}
            | %{binary => Argument.t()}
        }

  @enforce_keys [:loc, :template, :arguments]
  defstruct [:loc, :template, :arguments]

  @behaviour Solid.Tag

  @impl true
  def parse("render", loc, context) do
    with {:ok, tokens, context} <- Solid.Lexer.tokenize_tag_end(context),
         {:ok, template, tokens} <- template(tokens),
         {:ok, arguments} <- parse_arguments(tokens, template) do
      {:ok, %__MODULE__{loc: loc, template: template, arguments: arguments}, context}
    end
  end

  defp parse_arguments(tokens, template) do
    case tokens do
      [{:identifier, _, "with"} | rest] -> parse_with_or_for_arguments(rest, :with, template)
      [{:identifier, _, "for"} | rest] -> parse_with_or_for_arguments(rest, :for, template)
      # Parse optional comma
      [{:comma, _} | rest] -> parse_list_of_arguments(rest)
      # No initial comma
      [{:identifier, _, _} | _] -> parse_list_of_arguments(tokens)
      [{:end, _}] -> {:ok, %{}}
      _ -> {:error, "Expected arguments, 'with' or 'for'", Parser.meta_head(tokens)}
    end
  end

  defp parse_with_or_for_arguments(tokens, type, template) do
    with {:ok, first, tokens} <- Argument.parse(tokens) do
      case tokens do
        [{:identifier, _, "as"}, {:identifier, _, key}, {:end, _}] ->
          {:ok, {type, {first, key}}}

        [{:end, _}] ->
          {:ok, {type, {first, template}}}

        _ ->
          {:error, "Unexpected token", Parser.meta_head(tokens)}
      end
    end
  end

  defp parse_list_of_arguments(tokens, acc \\ %{}) do
    case tokens do
      [{:identifier, _, key}, {:colon, _} | rest] ->
        with {:ok, value, rest} <- Argument.parse(rest) do
          acc = Map.put(acc, key, value)

          case rest do
            [{:comma, _} | rest] ->
              parse_list_of_arguments(rest, acc)

            [{:end, _}] ->
              {:ok, acc}

            _ ->
              {:error, "Expected arguments, 'with' or 'for'", Solid.Parser.meta_head(rest)}
          end
        end

      _ ->
        {:error, "Expected arguments, 'with' or 'for'", Solid.Parser.meta_head(tokens)}
    end
  end

  defp template(tokens) do
    case tokens do
      [{:string, _meta, value, _quotes} | rest] -> {:ok, value, rest}
      _ -> {:error, "Expected template name as a quoted string", Parser.meta_head(tokens)}
    end
  end

  defimpl Solid.Renderable do
    def render(tag, context, opts) do
      case Partial.load(tag.template, tag.loc, context, opts) do
        {:ok, template, context, opts} ->
          render_arguments(tag.arguments, template, context, opts)

        {:error, output, context} ->
          {output, context}
      end
    end

    defp render_arguments({kind, {source, destination}}, template, context, opts) do
      {:ok, value, context} = Argument.get(source, context, [], opts)

      if kind == :for and is_list(value) do
        Partial.render_for(template, value, destination, context, opts)
      else
        render_one(template, %{destination => value}, context, opts)
      end
    end

    defp render_arguments(args, template, context, opts) do
      {vars, context} =
        Enum.reduce(args, {%{}, context}, fn {key, arg}, {vars, context} ->
          {:ok, value, context} = Argument.get(arg, context, [], opts)
          {Map.put(vars, key, value), context}
        end)

      render_one(template, vars, context, opts)
    end

    defp render_one(template, vars, context, opts) do
      {row, context} = Partial.render(template, vars, context, opts)
      {[row], context}
    end
  end
end
