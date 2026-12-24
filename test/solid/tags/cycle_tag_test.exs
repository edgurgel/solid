defmodule Solid.Tags.CycleTagTest do
  use ExUnit.Case, async: true

  alias Solid.Tags.CycleTag
  alias Solid.{Lexer, ParserContext}
  alias Solid.Parser.Loc

  defp parse(template) do
    context = %ParserContext{rest: template, line: 1, column: 1, mode: :normal}

    with {:ok, "cycle", context} <- Lexer.tokenize_tag_start(context) do
      CycleTag.parse("cycle", %Loc{line: 1, column: 1}, context)
    end
  end

  describe "parse/2" do
    test "basic" do
      template = ~s<{% cycle var1, "b", 1 %}>

      assert parse(template) == {
               :ok,
               %CycleTag{
                 name: nil,
                 loc: %Loc{line: 1, column: 1},
                 values: [
                   %Solid.Variable{
                     original_name: "var1",
                     loc: %Loc{column: 10, line: 1},
                     identifier: "var1",
                     accesses: []
                   },
                   %Solid.Literal{loc: %Loc{column: 16, line: 1}, value: "b"},
                   %Solid.Literal{loc: %Loc{column: 21, line: 1}, value: 1}
                 ]
               },
               %ParserContext{rest: "", line: 1, column: 25, mode: :normal}
             }
    end

    test "named" do
      template = ~s<{% cycle "c1": var1, "b", 1 %}>

      assert parse(template) == {
               :ok,
               %CycleTag{
                 loc: %Loc{column: 1, line: 1},
                 name: %Solid.Literal{loc: %Loc{column: 10, line: 1}, value: "c1"},
                 values: [
                   %Solid.Variable{
                     original_name: "var1",
                     loc: %Loc{column: 16, line: 1},
                     identifier: "var1",
                     accesses: []
                   },
                   %Solid.Literal{loc: %Loc{column: 22, line: 1}, value: "b"},
                   %Solid.Literal{loc: %Loc{column: 27, line: 1}, value: 1}
                 ]
               },
               %ParserContext{
                 column: 31,
                 line: 1,
                 mode: :normal,
                 rest: ""
               }
             }
    end

    test "trailing comma" do
      assert {:ok, %CycleTag{name: nil, values: [%Solid.Literal{value: "a"}]}, _} =
               parse(~s<{% cycle "a", %}>)

      assert {:ok,
              %CycleTag{
                name: %Solid.Literal{value: "c1"},
                values: [%Solid.Literal{value: "a"}, %Solid.Literal{value: "b"}]
              }, %ParserContext{rest: "", column: 28}} = parse(~s<{% cycle "c1": "a", "b", %}>)
    end

    test "a comma needs a value before it" do
      for {template, column} <- [
            {~s<{% cycle , %}>, 10},
            {~s<{% cycle "a",, %}>, 14},
            {~s<{% cycle "c1": , %}>, 16}
          ] do
        assert parse(template) == {:error, "Argument expected", %{line: 1, column: column}}
      end
    end

    test "error" do
      template = ~s<{% cycle - %}>

      assert parse(template) == {:error, "Unexpected character '-'", %{line: 1, column: 10}}
    end
  end

  describe "Renderable impl" do
    test "cycle prints" do
      template = ~s<{% cycle "one", "two", "three" %}>
      context = %Solid.Context{}

      {:ok, tag, _rest} = parse(template)

      assert Solid.Renderable.render(tag, context, []) ==
               {
                 ["one"],
                 %Solid.Context{
                   cycle_state: %{
                     ~s(l:"one",l:"two",l:"three") =>
                       {0,
                        %{
                          0 => %Solid.Literal{loc: %Loc{column: 10, line: 1}, value: "one"},
                          1 => %Solid.Literal{loc: %Loc{column: 17, line: 1}, value: "two"},
                          2 => %Solid.Literal{loc: %Loc{column: 24, line: 1}, value: "three"}
                        }}
                   }
                 }
               }
    end

    test "nil is kept as a value" do
      assert render("{% for i in (1..4) %}{% cycle 'x', nil, 'a' %}|{% endfor %}") == "x||a|x|"
      assert render("{% for i in (1..4) %}{% cycle nil, 'a' %}|{% endfor %}") == "|a||a|"
    end

    test "literals that print the same don't share state" do
      assert render("{% cycle nil, 'a' %}|{% cycle '', 'a' %}|{% cycle nil, 'a' %}") == "||a"
      assert render("{% cycle 1, 'a' %}|{% cycle '1', 'a' %}|{% cycle 1, 'a' %}") == "1|1|a"

      assert render("{% cycle true, 'a' %}|{% cycle 'true', 'a' %}|{% cycle true, 'a' %}") ==
               "true|true|a"
    end

    test "a string with a comma doesn't share state with separate values" do
      assert render("{% cycle 'a,l:b', 'c' %}|{% cycle 'a', 'b', 'c' %}") == "a,l:b|a"
    end

    test "long strings that start the same don't share state" do
      long = String.duplicate("x", 5000)

      assert render("{% cycle '#{long}1', 'a' %}|{% cycle '#{long}2', 'a' %}") ==
               "#{long}1|#{long}2"
    end

    test "ranges with the same bounds share state, quoted or not" do
      assert render("{% cycle (1..2), 1 %}|{% cycle ('1'..2), 1 %}") == "1..2|1"
    end
  end

  defp render(template) do
    template |> Solid.parse!() |> Solid.render!(%{}) |> IO.iodata_to_binary()
  end
end
