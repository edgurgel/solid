defmodule Solid.Tags.TablerowTagTest do
  use ExUnit.Case, async: true

  alias Solid.Tags.TablerowTag
  alias Solid.{Lexer, ParserContext}
  alias Solid.Parser.Loc

  defp parse(template) do
    context = %ParserContext{rest: template, line: 1, column: 1, mode: :normal}

    with {:ok, tag_name, context} <- Lexer.tokenize_tag_start(context) do
      TablerowTag.parse(tag_name, %Loc{line: 1, column: 1}, context)
    end
  end

  describe "parse/2" do
    test "tablerow" do
      template = """
      {% tablerow product in products %}
        {{ product.title }}
      {% endtablerow %}
      """

      assert parse(template) == {
               :ok,
               %TablerowTag{
                 loc: %Loc{line: 1, column: 1},
                 variable: %Solid.Variable{
                   loc: %Loc{line: 1, column: 13},
                   identifier: "product",
                   original_name: "product",
                   accesses: []
                 },
                 body: [
                   %Solid.Text{loc: %Loc{line: 1, column: 35}, text: "\n  "},
                   %Solid.Object{
                     loc: %Loc{line: 2, column: 6},
                     argument: %Solid.Variable{
                       loc: %Loc{line: 2, column: 6},
                       identifier: "product",
                       accesses: [
                         %Solid.AccessLiteral{
                           loc: %Loc{line: 2, column: 14},
                           access_type: :dot,
                           value: "title"
                         }
                       ],
                       original_name: "product.title"
                     },
                     filters: []
                   },
                   %Solid.Text{loc: %Loc{line: 2, column: 22}, text: "\n"}
                 ],
                 parameters: %{},
                 enumerable: %Solid.Variable{
                   loc: %Loc{line: 1, column: 24},
                   identifier: "products",
                   original_name: "products",
                   accesses: []
                 }
               },
               %Solid.ParserContext{line: 3, mode: :normal, column: 18, rest: "\n", tags: nil}
             }
    end

    test "range" do
      template = """
      {% tablerow i in (1..5) %}
        {{ i }}
      {% endtablerow %}
      """

      assert parse(template) ==
               {:ok,
                %TablerowTag{
                  loc: %Loc{line: 1, column: 1},
                  variable: %Solid.Variable{
                    loc: %Loc{line: 1, column: 13},
                    identifier: "i",
                    accesses: [],
                    original_name: "i"
                  },
                  enumerable: %Solid.Range{
                    loc: %Loc{line: 1, column: 18},
                    start: %Solid.Literal{loc: %Loc{line: 1, column: 19}, value: 1},
                    finish: %Solid.Literal{loc: %Loc{line: 1, column: 22}, value: 5}
                  },
                  parameters: %{},
                  body: [
                    %Solid.Text{loc: %Loc{line: 1, column: 27}, text: "\n  "},
                    %Solid.Object{
                      loc: %Loc{line: 2, column: 6},
                      argument: %Solid.Variable{
                        loc: %Loc{line: 2, column: 6},
                        identifier: "i",
                        accesses: [],
                        original_name: "i"
                      },
                      filters: []
                    },
                    %Solid.Text{loc: %Loc{line: 2, column: 10}, text: "\n"}
                  ]
                },
                %Solid.ParserContext{rest: "\n", line: 3, column: 18, mode: :normal, tags: nil}}
    end

    test "params" do
      template = """
      {% tablerow i in (1..5) offset: 1, limit: 2, cols: 3 %}
        {{ i }}
      {% endtablerow %}
      """

      assert parse(template) ==
               {
                 :ok,
                 %TablerowTag{
                   body: [
                     %Solid.Text{
                       loc: %Loc{column: 56, line: 1},
                       text: "\n  "
                     },
                     %Solid.Object{
                       argument: %Solid.Variable{
                         accesses: [],
                         identifier: "i",
                         loc: %Loc{column: 6, line: 2},
                         original_name: "i"
                       },
                       filters: [],
                       loc: %Loc{column: 6, line: 2}
                     },
                     %Solid.Text{
                       loc: %Loc{column: 10, line: 2},
                       text: "\n"
                     }
                   ],
                   enumerable: %Solid.Range{
                     finish: %Solid.Literal{
                       loc: %Loc{column: 22, line: 1},
                       value: 5
                     },
                     loc: %Loc{column: 18, line: 1},
                     start: %Solid.Literal{
                       loc: %Loc{column: 19, line: 1},
                       value: 1
                     }
                   },
                   loc: %Loc{column: 1, line: 1},
                   parameters: %{
                     cols: %Solid.Literal{
                       value: 3,
                       loc: %Loc{line: 1, column: 52}
                     },
                     limit: %Solid.Literal{
                       value: 2,
                       loc: %Loc{line: 1, column: 43}
                     },
                     offset: %Solid.Literal{
                       value: 1,
                       loc: %Loc{line: 1, column: 33}
                     }
                   },
                   variable: %Solid.Variable{
                     accesses: [],
                     identifier: "i",
                     loc: %Loc{column: 13, line: 1},
                     original_name: "i"
                   }
                 },
                 %Solid.ParserContext{
                   column: 18,
                   line: 3,
                   mode: :normal,
                   rest: "\n",
                   tags: nil
                 }
               }
    end
  end

  describe "Renderable impl" do
    test "large range with limit does not materialize the whole range" do
      # A huge range literal must not be expanded into a list before the
      # limit/offset are applied, otherwise a short template could exhaust
      # memory (DoS). This should return quickly with a bounded result.
      template = "{% tablerow i in (1..1000000000) cols: 2 limit: 3 %}{{ i }}{% endtablerow %}"

      assert Solid.Helpers.render(template) ==
               ~s(<tr class="row1">\n<td class="col1">1</td><td class="col2">2</td></tr>\n) <>
                 ~s(<tr class="row2"><td class="col1">3</td></tr>\n)
    end

    test "huge range without cols is walked without building a list" do
      template =
        "{% tablerow i in (1..1000000000000) %}{{ i }}-{{ tablerowloop.length }}{% break %}{% endtablerow %}"

      assert Solid.Helpers.render(template) ==
               ~s(<tr class="row1">\n<td class="col1">1-1000000000000</td></tr>\n)
    end

    test "huge range with cols breaks in a later row" do
      template =
        "{% tablerow i in (1..1000000000000) cols: 2 %}{{ i }}{% if i == 3 %}{% break %}{% endif %}{% endtablerow %}"

      assert Solid.Helpers.render(template) ==
               ~s(<tr class="row1">\n<td class="col1">1</td><td class="col2">2</td></tr>\n) <>
                 ~s(<tr class="row2"><td class="col1">3</td></tr>\n)
    end

    test "break on the last cell of a row closes the row once" do
      template =
        "{% tablerow i in (1..4) cols: 2 %}{{ i }}{% if i == 2 %}{% break %}{% endif %}{% endtablerow %}"

      assert Solid.Helpers.render(template) ==
               ~s(<tr class="row1">\n<td class="col1">1</td><td class="col2">2</td></tr>\n)
    end

    test "a cell keeps bytes that are not valid UTF-8" do
      template = "{% tablerow i in list %}{{ i }}{% endtablerow %}"

      assert Solid.Helpers.render(template, %{"list" => [<<0xFF>>]}) ==
               ~s(<tr class="row1">\n<td class="col1">) <> <<0xFF>> <> "</td></tr>\n"
    end

    test "cols of 0 or less puts every cell in one row" do
      template =
        "{% tablerow i in (1..3) cols: c %}{{ i }}-{{ tablerowloop.index }}-{{ tablerowloop.col_last }}{% endtablerow %}"

      expected =
        ~s(<tr class="row1">\n<td class="col1">1-1-false</td><td class="col2">2-2-false</td>) <>
          ~s(<td class="col3">3-3-false</td></tr>\n)

      for c <- [0, -1, -5] do
        assert Solid.Helpers.render(template, %{"c" => c}) == expected
      end
    end

    test "cols of 0 with an empty collection" do
      template = "{% tablerow i in items cols: 0 %}{{ i }}{% endtablerow %}"

      assert Solid.Helpers.render(template, %{"items" => []}) == ~s(<tr class="row1">\n</tr>\n)
    end

    test "limit counts from the offset" do
      template =
        "{% tablerow i in (1..5) offset: 2 limit: 2 %}{{ i }}-{{ tablerowloop.length }}{% endtablerow %}"

      assert Solid.Helpers.render(template) ==
               ~s(<tr class="row1">\n<td class="col1">3-2</td><td class="col2">4-2</td></tr>\n)
    end

    test "negative offset starts at the first item" do
      template = "{% tablerow i in (1..3) offset: -2 %}{{ i }}{% endtablerow %}"

      assert Solid.Helpers.render(template) ==
               ~s(<tr class="row1">\n<td class="col1">1</td><td class="col2">2</td><td class="col3">3</td></tr>\n)
    end

    test "negative offset with limit ends at offset + limit" do
      template = "{% tablerow i in (1..5) offset: -2 limit: 3 %}{{ i }}{% endtablerow %}"

      assert Solid.Helpers.render(template) ==
               ~s(<tr class="row1">\n<td class="col1">1</td></tr>\n)
    end

    test "a float from a variable as a range bound renders an error" do
      assert {:ok, result, [%Solid.ArgumentError{message: "invalid integer"}]} =
               "{% tablerow i in (1..n) %}{{ i }}{% endtablerow %}"
               |> Solid.parse!()
               |> Solid.render(%{"n" => 2.5})

      assert IO.iodata_to_binary(result) == "Liquid error (line 1): invalid integer"
    end

    test "a literal is a valid loop variable name" do
      template = "{% tablerow true in s %}{{ true }}{% endtablerow %}"

      assert Solid.Helpers.render(template, %{"s" => [1, 2]}) ==
               ~s(<tr class="row1">\n<td class="col1">true</td><td class="col2">true</td></tr>\n)
    end

    test "loop variable must be a name" do
      assert parse("{% tablerow a.b in s %}{% endtablerow %}") ==
               {:error, "Expected 'in'", %{line: 1, column: 14}}

      assert parse("{% tablerow [a] in s %}{% endtablerow %}") ==
               {:error, "Variable name expected", %{line: 1, column: 13}}
    end

    test "negative limit renders an empty row" do
      template = "{% tablerow i in (1..5) offset: 1 limit: -1 %}{{ i }}{% endtablerow %}"

      assert Solid.Helpers.render(template) == ~s(<tr class="row1">\n</tr>\n)
    end
  end

  describe "blank bodies" do
    test "a blank body keeps its whitespace" do
      template = ~s<{% tablerow i in xs %} {% assign a = 1 %} {% endtablerow %}>

      assert {:ok,
              %TablerowTag{
                body: [%Solid.Text{text: " "}, %Solid.Tags.AssignTag{}, %Solid.Text{text: " "}],
                blank: true
              }, _} = parse(template)
    end

    test "is not blank when the body has output" do
      assert {:ok, %TablerowTag{blank: false} = tag, _} =
               parse(~s<{% tablerow i in xs %}{{ i }}{% endtablerow %}>)

      refute Solid.Block.blank?(tag)
    end

    test "an enclosing if treats a tablerow with a blank body as blank" do
      template = "[{% if true %} {% tablerow i in (1..2) %} {% endtablerow %} {% endif %}]"

      assert template |> Solid.parse!() |> Solid.render!(%{}) |> to_string() ==
               ~s([<tr class="row1">\n<td class="col1"> </td><td class="col2"> </td></tr>\n])
    end
  end
end
