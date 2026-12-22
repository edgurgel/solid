defmodule Solid.Tag do
  alias Solid.{Lexer, ParserContext, Renderable, Tags}
  alias Solid.Parser.Loc

  @doc """
  Parses a tag. `context` is right after the tag name

  Block tags parse their body with `Solid.Parser.parse_block/3`.

  An error says where parsing continues:

    * `{:error, reason, loc}` - right after the tag name
    * `{:error, reason, rest, loc}` - at `rest`, which starts at `loc`
    * `{:error, reason, context, loc}` - at `context`. Use this for an error found
      after the body of a block, so that the body is not parsed again
  """
  @callback parse(
              tag_name :: binary,
              Loc.t(),
              ParserContext.t()
            ) ::
              {:ok, Renderable.t(), ParserContext.t()}
              | {:error, reason :: binary, Lexer.loc()}
              | {:error, reason :: binary, rest :: binary | ParserContext.t(), Lexer.loc()}

  def default_tags do
    %{
      "#" => Tags.InlineCommentTag,
      "assign" => Tags.AssignTag,
      "break" => Tags.BreakTag,
      "capture" => Tags.CaptureTag,
      "case" => Tags.CaseTag,
      "comment" => Tags.CommentTag,
      "continue" => Tags.ContinueTag,
      "cycle" => Tags.CycleTag,
      "decrement" => Tags.CounterTag,
      "doc" => Tags.DocTag,
      "echo" => Tags.EchoTag,
      "for" => Tags.ForTag,
      "if" => Tags.IfTag,
      "ifchanged" => Tags.IfchangedTag,
      "increment" => Tags.CounterTag,
      "raw" => Tags.RawTag,
      "render" => Tags.RenderTag,
      "unless" => Tags.IfTag,
      "tablerow" => Tags.TablerowTag
    }
  end

  @spec parse(tag_name :: binary, Loc.t(), ParserContext.t()) ::
          {:ok, Renderable.t(), ParserContext.t()}
          | {:error, reason :: binary, Lexer.loc()}
          | {:error, reason :: binary, rest :: binary | ParserContext.t(), Lexer.loc()}
  def parse(tag_name, loc, context) do
    module = (context.tags || default_tags())[tag_name]

    if module do
      module.parse(tag_name, loc, context)
    else
      {:error, "Unexpected tag '#{tag_name}'", %{line: loc.line, column: loc.column}}
    end
  end
end
