defmodule Solid.Laws.LexerTest do
  use ExUnit.Case, async: true
  use Lynx.Case

  import Solid.Laws.Cutoffs
  alias Solid.{Lexer, ParserContext}

  # Probe: do the Lexer laws translate, and what blocks them? See LYNX.md "Lexer probe".
  # Excluded by default: it translates and terminates, but the proof is still `sorry`.
  # The float-literal overflow that made the law false is fixed on main (#260). Run it with:
  #   MIX_ENV=laws mix test laws/lexer_test.exs --include probe --timeout 600000
  @moduletag :probe

  def object_result?({:ok, tokens, %ParserContext{}}) when is_list(tokens), do: true

  def object_result?({:error, reason, rest, %{line: _, column: _}}),
    do: is_binary(reason) and is_binary(rest)

  def object_result?(_), do: false

  laws "lexer object totality", options: [maxHeartbeats: 4_000_000] do
    only_list_enumerables()
    # No no_error_formatting(): number_token/3 rescues the ArgumentError that
    # String.to_float/1 raises on an overflowing literal, so that path is reachable.
    # String.starts_with?/2 warns only on an empty prefix; the lexer passes "-".
    cutoff &IO.warn/1
    # tokenize/4 recurses on slices of the input it already matched. The prelude
    # teaches Lean's decreasing_trivial that binary_part/3 never grows a binary, so
    # the default sizeOf termination goes through.
    prelude "lexer_prelude"

    law tokenize_object_total(text),
      requires: is_binary(text),
      ensures:
        object_result?(
          Lexer.tokenize_object(%ParserContext{
            rest: "{{" <> text,
            line: 1,
            column: 1,
            mode: :normal
          })
        ),
      proof: ~LEAN"sorry"
  end
end
