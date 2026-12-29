defmodule Solid.ParserContext do
  alias Solid.Lexer

  @type t :: %__MODULE__{
          rest: binary,
          line: Lexer.line(),
          column: Lexer.column(),
          mode: :normal | :liquid_tag,
          tags: %{String.t() => module} | nil,
          opts: keyword,
          depth: non_neg_integer,
          patterns: {delimiters :: :binary.cp(), newline :: :binary.cp()} | nil
        }

  @enforce_keys [:rest, :line, :column, :mode]
  defstruct [:rest, :line, :column, :mode, tags: nil, opts: [], depth: 0, patterns: nil]
end
