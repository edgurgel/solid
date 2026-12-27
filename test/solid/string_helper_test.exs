defmodule Solid.StringHelperTest do
  use ExUnit.Case, async: true

  alias Solid.StringHelper

  test "ASCII paths preserve String semantics at Unicode, invalid byte and CRLF boundaries" do
    for n <- 0..32, suffix <- ["", "abc", "\r\nend", "e\u0301x", "🇪🇸", "👩‍🚀", "áßİ", <<255, 0>>] do
      text = String.duplicate("x", n) <> suffix
      assert StringHelper.grapheme_length(text) == String.length(text)
      assert StringHelper.capitalize(text) == String.capitalize(text)
      assert StringHelper.upcase(text) == String.upcase(text)
      assert StringHelper.downcase(text) == String.downcase(text)

      for offset <- [-100, -2, -1, 0, n - 1, n, n + 1, 100], count <- [0, 1, 3, 100] do
        assert StringHelper.slice(text, offset, count) == String.slice(text, offset, count)
      end
    end
  end

  test "concat returns the same text below and above its size limit" do
    for a <- 0..70, b <- [0, 1, 32, 64, 65] do
      {a, b} = {String.duplicate("a", a), String.duplicate("\xFF", b)}
      assert StringHelper.concat(a, b) == a <> b
    end
  end

  test "case conversion respects word boundaries, spaces and every possible byte" do
    for offset <- 0..28, byte <- 0..255 do
      prefix = binary_part(String.duplicate("a-z 123", 4), 0, offset)
      text = prefix <> <<byte>>
      assert StringHelper.capitalize(text) == String.capitalize(text)
      assert StringHelper.upcase(text) == String.upcase(text)
      assert StringHelper.downcase(text) == String.downcase(text)
    end
  end

  test "concat short-circuits empty sides and slice short-circuits zero length" do
    assert StringHelper.concat("", "hello") === "hello"
    assert StringHelper.concat("hello", "") === "hello"
    assert StringHelper.concat("", "") === ""
    assert StringHelper.slice("e\u0301x", 1, 0) === ""
    assert StringHelper.slice(<<255, 0>>, -5, 0) === ""
  end

  test "HTML escaping handles 7-13 byte chunks and escapes at every position" do
    escapes = [{?<, "&lt;"}, {?>, "&gt;"}, {?&, "&amp;"}, {?", "&quot;"}, {?', "&#39;"}]

    for len <- 0..20 do
      plain = String.duplicate("a", len)
      assert Solid.HTML.html_escape(plain) == plain
      assert IO.iodata_to_binary(Solid.HTML.html_escape_to_iodata(plain)) == plain

      for pos <- 0..max(len - 1, 0), len > 0, {byte, entity} <- escapes do
        prefix = binary_part(plain, 0, pos)
        suffix = binary_part(plain, pos + 1, len - pos - 1)
        input = prefix <> <<byte>> <> suffix
        expected = prefix <> entity <> suffix
        assert Solid.HTML.html_escape(input) == expected
        assert IO.iodata_to_binary(Solid.HTML.html_escape_to_iodata(input)) == expected
      end
    end
  end
end
