defmodule Solid.HTMLTest do
  use ExUnit.Case, async: true

  alias Solid.HTML

  test "escaping retains the exact iodata structure for every byte at each block position" do
    escapes = %{?< => "&lt;", ?> => "&gt;", ?& => "&amp;", ?" => "&quot;", ?' => "&#39;"}

    for offset <- 1..14, byte <- 0..255 do
      prefix = String.duplicate("x", offset)
      suffix = "text without escapes"
      input = prefix <> <<byte>> <> suffix

      expected =
        case escapes do
          %{^byte => entity} -> [[[], prefix | entity] | suffix]
          _ -> input
        end

      assert HTML.html_escape_to_iodata(input) === expected
      assert HTML.html_escape(input) == IO.iodata_to_binary(expected)
    end
  end

  test "mixed Unicode, control bytes and adjacent escapes" do
    for offset <- 0..13 do
      prefix = String.duplicate("a", offset) <> "é🍵#" <> <<255, 0>>
      assert HTML.html_escape(prefix <> "<&>\"'end") == prefix <> "&lt;&amp;&gt;&quot;&#39;end"
    end
  end
end
