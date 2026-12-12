defmodule Solid.Laws.LexerTest do
  use ExUnit.Case, async: true
  use Lynx.Case

  import Solid.Laws.Cutoffs
  alias Solid.{Lexer, ParserContext}

  # Probe: do the Lexer laws translate, and what blocks them? See LYNX.md "Lexer probe".
  # Excluded by default (about 4 min, still failing):
  #   MIX_ENV=laws mix test laws/lexer_test.exs --include probe --timeout 600000
  @moduletag :probe

  def object_result?({:ok, tokens, %ParserContext{}}) when is_list(tokens), do: true

  def object_result?({:error, reason, rest, %{line: _, column: _}}),
    do: is_binary(reason) and is_binary(rest)

  def object_result?(_), do: false

  laws "lexer object totality", options: [maxHeartbeats: 4_000_000] do
    only_list_enumerables()
    no_error_formatting()
    # The quoted-string branch recurses on the rest tokenize_string/3 returns, which
    # Lean cannot see is shorter. The proof must show it returns (eq_def + induction
    # on byte_size), per `mix help Lynx` "termination_suffix".
    termination_suffix &Lexer.tokenize/4, ~LEAN"partial_fixpoint"

    law tokenize_object_total(text),
      requires: is_binary(text),
      expects:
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
