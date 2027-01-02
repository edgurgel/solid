defmodule Solid.StandardFilterTest do
  use ExUnit.Case, async: true
  alias Solid.StandardFilter
  doctest Solid.StandardFilter

  @loc %Solid.Parser.Loc{line: 1, column: 1}

  describe "date format widths" do
    test "pads to a width of up to 1000" do
      assert StandardFilter.date(0, "%010d|%_5d|%-10A") == "0000000001|    1|Thursday"
      assert StandardFilter.date(0, "%1000Y") == String.duplicate("0", 996) <> "1970"
      assert StandardFilter.date(0, "%%1001d|%%%5d") == "%1001d|%00001"
    end

    test "is an error above a width of 1000" do
      for format <- ["%1001Y", "%99999999Y", "%-99999999d", "a%_00009999999999db"] do
        assert {:error, %Solid.ArgumentError{message: "internal"}} =
                 StandardFilter.apply("date", [0, format], @loc, [])
      end
    end

    test "renders the error" do
      assert Solid.Helpers.render(~s({{ 0 | date: "%99999999Y" }})) ==
               "Liquid error (line 1): internal"
    end
  end

  describe "date with a string of digits" do
    test "is a Unix timestamp whatever its length" do
      for timestamp <- [0, 12, 45_000, 20_201_231, 946_684_800, 1_700_000_000, 100_000_000_000] do
        assert StandardFilter.date(to_string(timestamp), "%Y-%m-%d %H:%M:%S") ==
                 StandardFilter.date(timestamp, "%Y-%m-%d %H:%M:%S")
      end
    end

    test "may have leading zeros" do
      assert StandardFilter.date("0000000000000946684800", "%Y-%m-%d") == "2000-01-01"
      assert StandardFilter.date("00", "%Y-%m-%d %H:%M:%S") == "1970-01-01 00:00:00"
    end

    test "is read up to the last second of the year 9999" do
      assert StandardFilter.date("253402300799", "%Y-%m-%d %H:%M:%S") == "9999-12-31 23:59:59"
    end

    test "is kept when it is past the year 9999" do
      # `"20201231120000"` is not read as 31 December 2020 at noon
      for input <- ["253402300800", "999999999999", "20201231120000", "2020123112000"] do
        assert StandardFilter.date(input, "%Y") == input
      end
    end

    test "is kept when it is not a valid timestamp" do
      for input <- ["99999999999999", "-5", "+5", "-0", "3.7", "1_000", " 946684800", "١٢"] do
        assert StandardFilter.date(input, "%Y") == input
      end
    end

    test "is read whatever its length without being slow" do
      digits = String.duplicate("9", 100_000)
      {microseconds, result} = :timer.tc(fn -> StandardFilter.date(digits, "%Y") end)
      assert result == digits
      assert microseconds < 1_000_000
    end
  end

  describe "date with %k and %l" do
    test "pads the hour with a space" do
      assert StandardFilter.date(~N[2024-01-01 09:00:00], "%k|%l") == " 9| 9"
      assert StandardFilter.date(~N[2024-01-01 21:00:00], "%k|%l") == "21| 9"
      assert StandardFilter.date(~N[2024-01-01 00:00:00], "%k|%l") == " 0|12"
    end

    test "keeps a padding flag and a width" do
      date = ~N[2024-01-01 09:00:00]
      assert StandardFilter.date(date, "%-k|%0k|%_k") == "9|09| 9"
      assert StandardFilter.date(date, "%5l|%05l|%_5l") == "    9|00009|    9"
    end

    test "an escaped percent sign is text" do
      assert StandardFilter.date(~N[2024-01-01 09:00:00], "%%k|%%%k|k l") == "%k|% 9|k l"
    end

    test "is an error above a width of 1000" do
      assert {:error, %Solid.ArgumentError{message: "internal"}} =
               StandardFilter.apply("date", [0, "%1001k"], @loc, [])
    end
  end

  describe "date with %N and %L" do
    @date ~U[2021-01-03 09:05:00.012345Z]

    test "renders the fraction of the second" do
      assert StandardFilter.date(@date, "%N|%L") == "012345000|012"
      assert StandardFilter.date(~U[2021-01-03 09:05:00Z], "%N|%L") == "000000000|000"
    end

    test "a width is the number of digits, with or without a padding flag" do
      assert StandardFilter.date(@date, "%1N|%3N|%6L|%12N") == "0|012|012345|012345000000"
      assert StandardFilter.date(@date, "%-N|%_3N|%03N|%-L") == "012345000|012|012|012"
      assert byte_size(StandardFilter.date(@date, "%1000N")) == 1000
    end

    test "an escaped percent sign is text" do
      assert StandardFilter.date(@date, "%%N|%%%L") == "%N|%012"
    end
  end

  describe "date with %V, %G and %g" do
    test "uses the year the week belongs to" do
      assert StandardFilter.date(~D[2024-12-30], "%V %G %g") == "01 2025 25"
      assert StandardFilter.date(~D[2021-01-01], "%V %G %g") == "53 2020 20"
      assert StandardFilter.date(~D[2005-01-03], "%V %G %g") == "01 2005 05"
    end

    test "supports padding flags and widths" do
      assert StandardFilter.date(~D[2005-01-03], "%-V|%_V|%4V|%_4V|%-4V") == "1| 1|0001|   1|1"

      assert StandardFilter.date(~D[2005-01-03], "%6G|%_6G|%-g|%_g|%4g") ==
               "002005|  2005|5| 5|0005"
    end

    test "renders nothing without a date" do
      assert StandardFilter.date(~T[09:00:00], "%V") == ""
    end
  end

  describe "date with the strftime directives Calendar.strftime/2 does not have" do
    @date ~N[2024-03-05 14:07:09]

    test "renders the combined directives" do
      assert StandardFilter.date(@date, "%D|%F|%R|%T") == "03/05/24|2024-03-05|14:07|14:07:09"
      assert StandardFilter.date(@date, "%r|%v") == "02:07:09 PM| 5-MAR-2024"
      assert StandardFilter.date(@date, "%12F|%012F") == "  2024-03-05|002024-03-05"
    end

    test "renders %e, %h, %C, %n and %t" do
      assert StandardFilter.date(@date, "%e|%-e|%0e|%4e") == " 5|5|05|   5"
      assert StandardFilter.date(@date, "%h %C%n%t.") == "Mar 20\n\t."
    end

    test "%U weeks start on Sunday and %W weeks on Monday" do
      assert StandardFilter.date(~D[2023-01-01], "%w %U %W") == "0 01 00"
      assert StandardFilter.date(~D[2023-01-02], "%w %U %W") == "1 01 01"
      assert StandardFilter.date(~D[2024-12-31], "%w %U %W") == "2 52 53"
      assert StandardFilter.date(~D[2024-03-05], "%-U|%_U|%4U") == "9| 9|0009"
    end

    test "the ^ flag renders upper case" do
      assert StandardFilter.date(@date, "%^a %^B %^b %^h %^P") == "TUE MARCH MAR MAR PM"
      assert StandardFilter.date(@date, "%^10b|%010b") == "       MAR|0000000Mar"
    end
  end

  describe "string filters on structs" do
    test "decimals use their text form" do
      assert StandardFilter.append(Decimal.new("1995"), "cm3") == "1995.0cm3"
      assert StandardFilter.prepend("x", Decimal.new("1995")) == "1995.0x"
      assert StandardFilter.upcase(Decimal.new("1.50")) == "1.5"
    end

    test "use the struct's String.Chars implementation" do
      assert StandardFilter.append(~D[2024-01-02], "!") == "2024-01-02!"
    end

    test "fall back to inspect when the struct has no String.Chars implementation" do
      assert StandardFilter.append(%Solid.Parser.Loc{line: 1, column: 2}, "") ==
               inspect(%Solid.Parser.Loc{line: 1, column: 2})
    end
  end

  describe "string filters on other values" do
    test "are not reported as undefined filters with strict_filters" do
      for filter <- ~w(escape_once newline_to_br strip_html strip_newlines url_decode url_encode),
          {input, expected} <- [{5, "5"}, {1.5, "1.5"}, {nil, ""}] do
        assert {:ok, [^expected], []} =
                 "{{ v | #{filter} }}"
                 |> Solid.parse!()
                 |> Solid.render(%{"v" => input}, strict_filters: true)
      end
    end

    test "url_encode and url_decode keep nil as nil" do
      for {filter, expected} <- [
            {"url_encode", "falsy"},
            {"url_decode", "falsy"},
            {"strip_html", "truthy"},
            {"strip_newlines", "truthy"},
            {"newline_to_br", "truthy"},
            {"escape_once", "truthy"}
          ] do
        template = "{% assign x = v | #{filter} %}{% if x %}truthy{% else %}falsy{% endif %}"
        assert render_strict(template, nil) == expected
      end
    end

    test "lists are rendered as arrays" do
      for {filter, expected} <- [
            {"url_encode", "%5B1%2C+%22%3Cb%3Ea%3C%2Fb%3E%22%5D"},
            {"url_decode", ~s([1, "<b>a</b>"])},
            {"strip_html", ~s([1, "a"])},
            {"strip_newlines", ~s([1, "<b>a</b>"])},
            {"newline_to_br", ~s([1, "<b>a</b>"])},
            {"escape_once", "[1, &quot;&lt;b&gt;a&lt;/b&gt;&quot;]"}
          ] do
        assert render_strict("{{ v | #{filter} }}", [1, "<b>a</b>"]) == expected
      end
    end

    test "values without a string conversion are inspected" do
      for filter <- ~w(escape_once newline_to_br strip_html strip_newlines url_decode escape) do
        assert render_strict("{{ v | #{filter} }}", {1, 2}) == "{1, 2}"
      end

      assert render_strict("{{ v | url_encode }}", {1, 2}) == "%7B1%2C+2%7D"
      assert render_strict("{{ v | upcase }}", {:a, 2}) == "{:A, 2}"
      assert render_strict("{{ v | escape }}", self()) =~ "#PID"
    end

    test "remove_last and replace_last with an argument longer than the input" do
      for input <- ["a", 5, nil] do
        assert {:ok, out, []} =
                 "{{ v | remove_last: 'rain' }}{{ v | replace_last: 'rain', 'x' }}"
                 |> Solid.parse!()
                 |> Solid.render(%{"v" => input}, strict_filters: true)

        assert IO.iodata_to_binary(out) == String.duplicate(to_string(input), 2)
      end
    end
  end

  describe "strip_html/1" do
    test "keeps an opening without its closing" do
      for {input, expected} <- [
            {"a < b", "a < b"},
            {"a <b>c</b> < d", "a c < d"},
            {"<script>a", "a"},
            {"<script a", "<script a"},
            {"<!-- a", "<!-- a"},
            {"<!-->a", "a"},
            {"<style>a</script>b", "ab"},
            {"<!-- <script>a</script> b", "<!--  b"},
            {"<script <!-- > --> a", "<script  a"}
          ] do
        assert StandardFilter.strip_html(input) == expected
      end
    end

    test "removing a block can leave a new tag, which is removed too" do
      assert StandardFilter.strip_html("a<<!-- -->b>c") == "ac"
      assert StandardFilter.strip_html("<scr<script></script>ipt>a") == "a"
    end

    test "keeps bytes that are not valid UTF-8" do
      assert StandardFilter.strip_html(<<0xFF, "<b>", 0xFE, "</b>">>) == <<0xFF, 0xFE>>
    end

    # Takes minutes when every opening searches the rest of the text for its closing
    @tag timeout: 10_000
    test "is linear on openings that are never closed" do
      for opening <- ["<", "<!--", "<script", "<style", "<script<style<!--"] do
        input = String.duplicate(opening, 100_000)
        assert StandardFilter.strip_html(input) == input
      end
    end
  end

  describe "sum/2 on a range" do
    test "adds the integers without building a list" do
      assert StandardFilter.sum(1..1_000_000_000_000) == 500_000_000_000_500_000_000_000
    end

    test "follows the step" do
      assert StandardFilter.sum(10..1//-3) == 22
    end

    test "is 0 for an empty range" do
      assert StandardFilter.sum(3..1//1) == 0
    end
  end

  describe "url_decode/1" do
    test "is an error when the result is not valid UTF-8" do
      for input <- ["%FF", "a%FFb", "a%C3", "%C0%80", "%ED%A0%80", "%F4%90%80%80", <<0xFF>>] do
        assert StandardFilter.apply("url_decode", [input], @loc, []) ==
                 {:error,
                  %Solid.ArgumentError{message: "invalid byte sequence in UTF-8", loc: @loc}}
      end
    end

    test "keeps a malformed escape as it is" do
      for input <- ["%", "%2", "%zz"] do
        assert StandardFilter.url_decode(input) == input
      end
    end

    test "renders the error" do
      assert Solid.Helpers.render(~s({{ "%FF" | url_decode }})) ==
               "Liquid error (line 1): invalid byte sequence in UTF-8"
    end
  end

  describe "integer arguments as text" do
    test "ignore whitespace around the number" do
      for n <- [" 2 ", "\n2\n", "\t2", "\v2\v", "\f2\f", "\r2", " +2 "] do
        assert StandardFilter.truncate("abcdef", n, "") == "ab"
        assert StandardFilter.truncatewords("a b c", n, "") == "a b"
        assert StandardFilter.slice("abcdef", n) == "c"
        assert StandardFilter.slice("abcdef", 0, n) == "ab"
        assert StandardFilter.round(1.2345, n) == 1.23
      end
    end

    test "are an error when the rest is not an integer" do
      for n <- ["", " ", "1 2", "- 2", " 2abc ", " 2.5 ", "2\0", <<0xFF>>] do
        for {filter, args} <- [{"truncate", [n]}, {"truncatewords", [n]}, {"slice", [0, n]}] do
          assert {:error, %Solid.ArgumentError{message: "invalid integer"}} =
                   StandardFilter.apply(filter, ["abcdef" | args], @loc, [])
        end
      end
    end

    test "round reads up to the first character that is not a digit" do
      assert StandardFilter.round(1.2345, " 2abc") == 1.23
      assert StandardFilter.round(1.2345, " 2.5 ") == 1.23
      assert StandardFilter.round(1.2345, "1 2") == 1.2
      assert StandardFilter.round(1.2345, "- 2") == 1
    end
  end

  describe "apply/4" do
    test "basic filter" do
      assert StandardFilter.apply("upcase", ["ac"], @loc, []) == {:ok, "AC"}
    end

    test "argument error" do
      assert StandardFilter.apply("base64_url_safe_decode", [1], @loc, []) == {
               :error,
               %Solid.ArgumentError{
                 message: "invalid base64 provided to base64_url_safe_decode",
                 loc: @loc
               }
             }
    end

    test "wrong arity" do
      assert StandardFilter.apply("upcase", ["ac", "extra", "arg"], @loc, []) == {
               :error,
               %Solid.WrongFilterArityError{
                 filter: :upcase,
                 expected_arity: 1,
                 arity: 3,
                 loc: @loc
               }
             }
    end

    test "filter not found" do
      assert StandardFilter.apply("no_filter_here", [1, 2, 3], @loc, []) == {:ok, 1}
    end

    test "filter not found with strict_filters" do
      assert StandardFilter.apply("no_filter_here", [1, 2, 3], @loc, strict_filters: true) ==
               {
                 :error,
                 %Solid.UndefinedFilterError{filter: "no_filter_here", loc: @loc},
                 1
               }
    end
  end

  test "it applies a function as custom filter" do
    user_locale = "en"

    custom_filters = fn
      "format_number", [num] ->
        {:ok, "#{user_locale}: #{num}"}

      "format_number", [num, locale] ->
        {:ok, "#{locale}: #{num}"}

      _, _ ->
        :error
    end

    assert "en: 41" ==
             "{{ number | format_number }}"
             |> Solid.parse!()
             |> Solid.render!(%{"number" => 41}, custom_filters: custom_filters)
             |> to_string()

    assert "fr: 41" ==
             "{{ number | format_number: 'fr' }}"
             |> Solid.parse!()
             |> Solid.render!(%{"number" => 41}, custom_filters: custom_filters)
             |> to_string()
  end

  test "custom filter throw undefined error" do
    assert ["41"] ==
             "{{ number | format_number }}"
             |> Solid.parse!()
             |> Solid.render!(%{"number" => 41},
               custom_filters: fn _func, _args ->
                 apply(Map, :does_not_exist, [])
               end
             )
  end

  describe "a custom filter module" do
    @opts [custom_filters: Solid.CustomFilters]

    test "applies its own filter" do
      assert StandardFilter.apply("date_year", ["2026-12-29"], @loc, @opts) == {:ok, 2026}
    end

    test "applies a filter with default arguments at each arity" do
      assert StandardFilter.apply("substitute", ["hi"], @loc, @opts) == {:ok, "hi"}

      assert StandardFilter.apply("substitute", ["hi %{name}", %{"name" => "Ana"}], @loc, @opts) ==
               {:ok, "hi Ana"}
    end

    test "falls back to the standard filter it doesn't define" do
      assert StandardFilter.apply("upcase", ["a"], @loc, @opts) == {:ok, "A"}
    end

    test "is a wrong arity error for its own filter with the wrong number of arguments" do
      assert StandardFilter.apply("date_year", ["2026-12-29", 1, 2], @loc, @opts) == {
               :error,
               %Solid.WrongFilterArityError{
                 filter: :date_year,
                 expected_arity: 1,
                 arity: 3,
                 loc: @loc
               }
             }
    end

    test "is a wrong arity error for a standard filter with the wrong number of arguments" do
      assert StandardFilter.apply("upcase", ["ac", "extra"], @loc, @opts) == {
               :error,
               %Solid.WrongFilterArityError{
                 filter: :upcase,
                 expected_arity: 1,
                 arity: 2,
                 loc: @loc
               }
             }
    end
  end

  describe "a filter that raises ArgumentError" do
    defmodule RaisingFilters do
      def my_escape(input), do: IO.iodata_to_binary(input)
      def boom(_input), do: raise(ArgumentError, "boom")
      # Same name as a standard filter
      def upcase(_input), do: raise(ArgumentError, "custom upcase")
    end

    test "is an error and not an unknown filter" do
      for strict_filters <- [false, true] do
        assert {:ok, result, [%Solid.ArgumentError{message: "boom"}]} =
                 "{{ v | boom }}"
                 |> Solid.parse!()
                 |> Solid.render(%{"v" => "a"},
                   custom_filters: RaisingFilters,
                   strict_filters: strict_filters
                 )

        assert IO.iodata_to_binary(result) == "Liquid error (line 1): boom"
      end
    end

    test "does not output its input" do
      hash = %{"bio" => "<script>alert(1)</script>"}

      assert {:ok, result, [%Solid.ArgumentError{}]} =
               "{{ v | my_escape }}"
               |> Solid.parse!()
               |> Solid.render(%{"v" => hash}, custom_filters: RaisingFilters)

      refute IO.iodata_to_binary(result) =~ "<script>"
    end

    test "does not fall back to the standard filter with the same name" do
      assert {:error, %Solid.ArgumentError{message: "custom upcase", loc: @loc}} ==
               StandardFilter.apply("upcase", ["a"], @loc, custom_filters: RaisingFilters)
    end

    test "is an error when a function is given as custom_filters" do
      callback = fn _filter, _args -> raise ArgumentError, "boom" end

      assert {:error, %Solid.ArgumentError{message: "boom", loc: @loc}} ==
               StandardFilter.apply("upcase", ["a"], @loc, custom_filters: callback)
    end

    test "a filter that does not exist is still unknown" do
      for name <- ["no_such_filter_#{System.unique_integer([:positive])}", "self"] do
        opts = [custom_filters: RaisingFilters]
        assert {:ok, "a"} == StandardFilter.apply(name, ["a"], @loc, opts)

        assert {:error, %Solid.UndefinedFilterError{filter: ^name}, "a"} =
                 StandardFilter.apply(name, ["a"], @loc, [strict_filters: true] ++ opts)
      end
    end
  end

  defp render_strict(template, value) do
    {:ok, result, []} =
      template |> Solid.parse!() |> Solid.render(%{"v" => value}, strict_filters: true)

    IO.iodata_to_binary(result)
  end
end
