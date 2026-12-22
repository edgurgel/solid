defmodule Solid.ParserContext do
  alias Solid.Lexer

  # Set by `Solid.Parser`:
  #
  #   * `tag_loc` - the location of the innermost open tag
  #   * `errors` - the errors found so far, newest first. It is `nil` where errors
  #     are not collected, and the first error of a block body then fails the block
  #   * `end_tags` - the tags that the open blocks are waiting for, and the mode
  #     those blocks were opened in
  @type t :: %__MODULE__{
          rest: binary,
          line: Lexer.line(),
          column: Lexer.column(),
          mode: :normal | :liquid_tag,
          tags: %{String.t() => module} | nil,
          opts: keyword,
          patterns: {delimiters :: :binary.cp(), newline :: :binary.cp()} | nil,
          tag_loc: Lexer.loc() | nil,
          errors: [{binary, Lexer.loc()}] | nil,
          end_tags: {:normal | :liquid_tag, [binary]}
        }

  @enforce_keys [:rest, :line, :column, :mode]
  defstruct [
    :rest,
    :line,
    :column,
    :mode,
    tags: nil,
    opts: [],
    patterns: nil,
    tag_loc: nil,
    errors: nil,
    end_tags: {:normal, []}
  ]
end
