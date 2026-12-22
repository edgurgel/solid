defmodule Solid.Tags.CommentTag do
  @moduledoc """
  `{% comment %}` block. The body is skipped, not parsed:

  * A nested `{% comment %}` is parsed as a comment of its own, so the outer
    comment ends at the `{% endcomment %}` that balances it.
  * A nested `{% raw %}` is parsed as a raw tag, so an `endcomment` inside it
    does not count and a missing `endraw` is an error.
  * Any other tag or output markup is skipped as a whole. An unclosed `{{` or
    `{%` therefore swallows the `{% endcomment %}` that follows it.
  """

  alias Solid.{Lexer, Parser}
  alias Solid.Parser.Loc
  alias Solid.Tags.RawTag

  @enforce_keys [:loc]
  defstruct [:loc]

  @behaviour Solid.Tag

  @impl true
  def parse("comment", loc, context) do
    with {:ok, _, context} <- Parser.parse_markup(context, nil, fn _tokens -> {:ok, nil} end),
         {:ok, context} <- ignore_body(context) do
      {:ok, %__MODULE__{loc: loc}, context}
    end
  end

  # Inside a liquid tag every line is a tag
  defp ignore_body(%{mode: :liquid_tag} = context), do: body_tag(context)

  defp ignore_body(context) do
    case :binary.match(context.rest, ["{%", "{{"]) do
      :nomatch ->
        not_terminated(skip_all(context))

      {pos, 2} ->
        context = Parser.skip(context, pos)

        case context.rest do
          "{{" <> _ -> skip_object(context)
          "{%" <> _ -> body_tag(context)
        end
    end
  end

  defp body_tag(context) do
    loc = %Loc{line: context.line, column: context.column}

    case Lexer.tokenize_tag_start(context) do
      {:ok, "endcomment", after_name} ->
        case Lexer.tokenize_tag_end(after_name) do
          {:ok, _tokens, context} -> {:ok, context}
          {:error, _reason, _rest, _loc} -> skip_tag(after_name)
        end

      {:ok, "comment", after_name} ->
        nested_tag(__MODULE__, "comment", loc, after_name)

      {:ok, "raw", after_name} ->
        nested_tag(RawTag, "raw", loc, after_name)

      {:ok, _other_tag, after_name} ->
        skip_tag(after_name)

      # `{% liquid ... %}` inside a comment
      {:liquid_tag, after_name} ->
        skip_tag(after_name)

      {:end_liquid_tag, after_liquid_tag} ->
        not_terminated(after_liquid_tag)

      # Inside a liquid tag the only error is that the template ended
      {:error, _reason, _rest, _loc} when context.mode == :liquid_tag ->
        not_terminated(skip_all(context))

      {:error, _reason, _rest, _loc} ->
        skip_tag(Parser.skip(context, 2))
    end
  end

  defp nested_tag(module, tag_name, loc, %{tag_loc: enclosing_loc} = context) do
    tag_loc = %{line: context.line, column: context.column - byte_size(tag_name)}
    tag_loc = if context.mode == :liquid_tag, do: tag_loc, else: Map.from_struct(loc)

    case module.parse(tag_name, loc, %{context | tag_loc: tag_loc}) do
      {:ok, _tag, context} -> ignore_body(%{context | tag_loc: enclosing_loc})
      # The nested tag itself is malformed
      {:error, reason, loc} -> {:error, reason, context, loc}
      error -> error
    end
  end

  # Skip the rest of a tag: up to `%}`, or to the end of the line inside a liquid tag
  defp skip_tag(%{mode: :liquid_tag} = context) do
    case :binary.match(context.rest, ["\n", "%}"]) do
      {pos, 1} -> ignore_body(Parser.skip(context, pos + 1))
      # The liquid tag ends before the comment does
      {pos, 2} -> not_terminated(Parser.skip(context, pos + 2))
      :nomatch -> not_terminated(skip_all(context))
    end
  end

  defp skip_tag(context) do
    case :binary.match(context.rest, "%}") do
      {pos, 2} -> ignore_body(Parser.skip(context, pos + 2))
      :nomatch -> not_terminated(skip_all(context))
    end
  end

  # `{{` runs to the next `}`. When a `{%` comes first, it runs to the end of
  # that tag instead, swallowing it
  defp skip_object(context) do
    rest = context.rest

    case :binary.match(rest, ["}", "{%"], scope: {2, byte_size(rest) - 2}) do
      {pos, 1} -> ignore_body(Parser.skip(context, pos + 1))
      {pos, 2} -> skip_tag(Parser.skip(context, pos + 2))
      :nomatch -> not_terminated(skip_all(context))
    end
  end

  defp skip_all(context), do: Parser.skip(context, byte_size(context.rest))

  # An enclosing liquid tag has ended too
  defp not_terminated(context),
    do: Parser.unclosed(%{context | mode: :normal}, "Comment tag not terminated")

  defimpl Solid.Renderable do
    def render(_tag, context, _options) do
      {[], context}
    end
  end

  defimpl Solid.Block do
    def blank?(_), do: true
  end
end
