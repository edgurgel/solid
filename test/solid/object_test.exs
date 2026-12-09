defmodule Solid.ObjectTest do
  use ExUnit.Case, async: true
  alias Solid.{Lexer, Object, ParserContext}
  alias Solid.Parser.Loc
  alias Solid.Renderable

  defp parse(template) do
    context = %ParserContext{rest: "{{#{template}}}", line: 1, column: 1, mode: :normal}
    {:ok, tokens, _context} = Lexer.tokenize_object(context)
    Object.parse(tokens)
  end

  describe "parse/2" do
    test "empty tokens" do
      assert {:ok, object, [end: %{line: 1, column: 3}]} = parse("")

      assert object == %Object{
               loc: %Loc{column: 3, line: 1},
               argument: %Solid.Literal{loc: %Loc{column: 3, line: 1}, value: nil},
               filters: []
             }
    end

    test "object literal string" do
      assert parse("'a string'") == {
               :ok,
               %Object{
                 loc: %Loc{column: 3, line: 1},
                 argument: %Solid.Literal{
                   loc: %Loc{column: 3, line: 1},
                   value: "a string"
                 },
                 filters: []
               },
               [end: %{line: 1, column: 13}]
             }
    end

    test "bracket variable" do
      template = "['a var'].foo }}"

      assert {
               :ok,
               %Solid.Object{
                 argument: %Solid.Variable{
                   accesses: [
                     %Solid.AccessLiteral{value: "a var"},
                     %Solid.AccessLiteral{value: "foo"}
                   ],
                   identifier: nil,
                   original_name: "['a var'].foo"
                 },
                 filters: []
               },
               [end: %{column: 17, line: 1}]
             } = parse(template)
    end

    test "broken bracket access" do
      template = "var[] }}"

      assert {:error, "Argument access expected", _meta} = parse(template)
    end

    test "broken dot access" do
      template = "var.  }}"

      assert {:error, "Unexpected token", _meta} = parse(template)
    end

    test "incomplete filter arguments" do
      template = "'a string' | default: }}"

      assert {:error, "Arguments expected", _meta} = parse(template)
    end

    test "missing filter" do
      template = "'a string' | }}"

      assert {:error, "Filter expected", _meta} = parse(template)
    end
  end

  describe "Renderable impl" do
    test "basic var rendering" do
      template = "var1 }}"
      assert {:ok, object, _tokens} = parse(template)

      context = %Solid.Context{vars: %{"var1" => "the value"}}

      assert {"the value", ^context} = Renderable.render(object, context, [])
    end

    test "basic literal rendering" do
      template = "'a string' }}"
      assert {:ok, object, _tokens} = parse(template)

      context = %Solid.Context{}

      assert {"a string", ^context} = Renderable.render(object, context, [])
    end

    test "literal in brackets reads the literal as the key" do
      vars = %{
        "a" => %{"" => "E", "true" => "T", "nil" => "N"},
        "true" => "T",
        "nil" => "N"
      }

      template =
        "{{ [nil] }}|{{ [true] }}|{{ a[true] }}|{{ a[nil] }}|{{ a[false].x }}|{{ a[empty] }}|{{ a[blank] }}"

      assert Solid.Helpers.render(template, vars) == "|||||E|E"
      assert Solid.Helpers.render("{% if [nil] %}x{% else %}y{% endif %}", vars) == "y"
    end

    test "list of maps rendering does not crash" do
      template = "products }}"
      assert {:ok, object, _tokens} = parse(template)

      context = %Solid.Context{vars: %{"products" => [%{"a" => 1}, [%{"b" => 2}, nil, 2.5]]}}

      assert {~s({"a"=>1}{"b"=>2}2.5), ^context} = Renderable.render(object, context, [])
    end
  end
end
