defmodule Solid.Tags.ForTagTest do
  use ExUnit.Case, async: true
  alias Solid.Tags.ForTag
  alias Solid.{Lexer, ParserContext, Renderable}
  alias Solid.Parser.Loc

  defp parse(template) do
    context = %ParserContext{rest: template, line: 1, column: 1, mode: :normal}

    with {:ok, tag_name, context} <- Lexer.tokenize_tag_start(context) do
      ForTag.parse(tag_name, %Loc{line: 1, column: 1}, context)
    end
  end

  describe "parse/2" do
    test "for" do
      template = """
      {% for product in collection.products %}
        {{ product.title }}
      {% endfor %}
      """

      assert parse(template) ==
               {:ok,
                %ForTag{
                  loc: %Loc{line: 1, column: 1},
                  enumerable: %Solid.Variable{
                    original_name: "collection.products",
                    loc: %Loc{column: 19, line: 1},
                    identifier: "collection",
                    accesses: [
                      %Solid.AccessLiteral{
                        loc: %Loc{column: 30, line: 1},
                        access_type: :dot,
                        value: "products"
                      }
                    ]
                  },
                  variable: %Solid.Variable{
                    original_name: "product",
                    loc: %Loc{column: 8, line: 1},
                    identifier: "product",
                    accesses: []
                  },
                  reversed: false,
                  parameters: %{},
                  body: [
                    %Solid.Text{loc: %Loc{column: 41, line: 1}, text: "\n  "},
                    %Solid.Object{
                      loc: %Loc{column: 6, line: 2},
                      argument: %Solid.Variable{
                        original_name: "product.title",
                        loc: %Loc{column: 6, line: 2},
                        identifier: "product",
                        accesses: [
                          %Solid.AccessLiteral{
                            loc: %Loc{column: 14, line: 2},
                            access_type: :dot,
                            value: "title"
                          }
                        ]
                      },
                      filters: []
                    },
                    %Solid.Text{loc: %Loc{column: 22, line: 2}, text: "\n"}
                  ],
                  else_body: []
                }, %ParserContext{rest: "\n", line: 3, column: 13, mode: :normal}}
    end

    test "for range" do
      template = """
      {% for i in (1..5) %}
        {{ i }}
      {% endfor %}
      """

      assert parse(template) ==
               {
                 :ok,
                 %ForTag{
                   body: [
                     %Solid.Text{
                       loc: %Loc{column: 22, line: 1},
                       text: "\n  "
                     },
                     %Solid.Object{
                       argument: %Solid.Variable{
                         original_name: "i",
                         accesses: [],
                         identifier: "i",
                         loc: %Loc{column: 6, line: 2}
                       },
                       filters: [],
                       loc: %Loc{column: 6, line: 2}
                     },
                     %Solid.Text{
                       loc: %Loc{column: 10, line: 2},
                       text: "\n"
                     }
                   ],
                   else_body: [],
                   enumerable: %Solid.Range{
                     finish: %Solid.Literal{
                       loc: %Loc{column: 17, line: 1},
                       value: 5
                     },
                     loc: %Loc{column: 13, line: 1},
                     start: %Solid.Literal{
                       loc: %Loc{column: 14, line: 1},
                       value: 1
                     }
                   },
                   loc: %Loc{column: 1, line: 1},
                   parameters: %{},
                   reversed: false,
                   variable: %Solid.Variable{
                     original_name: "i",
                     accesses: [],
                     identifier: "i",
                     loc: %Loc{column: 8, line: 1}
                   }
                 },
                 %ParserContext{
                   column: 13,
                   line: 3,
                   mode: :normal,
                   rest: "\n"
                 }
               }
    end

    test "for + else" do
      template = """
      {% for product in collection.products %}
        {{ product.title }}
      {% else %}
        The collection is empty.
      {% endfor %}
      """

      assert parse(template) ==
               {:ok,
                %ForTag{
                  loc: %Loc{line: 1, column: 1},
                  enumerable: %Solid.Variable{
                    original_name: "collection.products",
                    loc: %Loc{column: 19, line: 1},
                    identifier: "collection",
                    accesses: [
                      %Solid.AccessLiteral{
                        loc: %Loc{column: 30, line: 1},
                        access_type: :dot,
                        value: "products"
                      }
                    ]
                  },
                  variable: %Solid.Variable{
                    original_name: "product",
                    loc: %Loc{column: 8, line: 1},
                    identifier: "product",
                    accesses: []
                  },
                  reversed: false,
                  parameters: %{},
                  body: [
                    %Solid.Text{loc: %Loc{column: 41, line: 1}, text: "\n  "},
                    %Solid.Object{
                      loc: %Loc{column: 6, line: 2},
                      argument: %Solid.Variable{
                        original_name: "product.title",
                        loc: %Loc{column: 6, line: 2},
                        identifier: "product",
                        accesses: [
                          %Solid.AccessLiteral{
                            loc: %Loc{column: 14, line: 2},
                            access_type: :dot,
                            value: "title"
                          }
                        ]
                      },
                      filters: []
                    },
                    %Solid.Text{loc: %Loc{column: 22, line: 2}, text: "\n"}
                  ],
                  else_body: [
                    %Solid.Text{
                      loc: %Loc{column: 11, line: 3},
                      text: "\n  The collection is empty.\n"
                    }
                  ]
                }, %ParserContext{rest: "\n", line: 5, column: 13, mode: :normal}}
    end

    test "for with empty body remove empty text" do
      template = """
      {% for product in collection.products %}

      {% endfor %}
      """

      assert parse(template) ==
               {:ok,
                %ForTag{
                  loc: %Loc{column: 1, line: 1},
                  enumerable: %Solid.Variable{
                    original_name: "collection.products",
                    loc: %Loc{column: 19, line: 1},
                    identifier: "collection",
                    accesses: [
                      %Solid.AccessLiteral{
                        loc: %Loc{column: 30, line: 1},
                        access_type: :dot,
                        value: "products"
                      }
                    ]
                  },
                  variable: %Solid.Variable{
                    original_name: "product",
                    loc: %Loc{column: 8, line: 1},
                    identifier: "product",
                    accesses: []
                  },
                  reversed: false,
                  parameters: %{},
                  body: [],
                  else_body: [],
                  blank: true
                }, %ParserContext{rest: "\n", line: 3, column: 13, mode: :normal, tags: nil}}
    end

    test "for limit, offset and reversed" do
      template = """
      {% for i in array reversed limit: 3 offset: 1 %}
        {{ i }}
      {% endfor %}
      """

      assert {
               :ok,
               %ForTag{
                 body: [
                   %Solid.Text{},
                   %Solid.Object{
                     argument: %Solid.Variable{identifier: "i"}
                   },
                   %Solid.Text{}
                 ],
                 else_body: [],
                 enumerable: %Solid.Variable{identifier: "array"},
                 parameters: %{
                   limit: %Solid.Literal{value: 3},
                   offset: %Solid.Literal{value: 1}
                 },
                 reversed: true,
                 variable: %Solid.Variable{identifier: "i"}
               },
               %Solid.ParserContext{
                 column: 13,
                 line: 3,
                 mode: :normal,
                 rest: "\n",
                 tags: nil
               }
             } = parse(template)
    end

    test "loop variable must be a name" do
      assert parse("{% for a.b in s %}{% endfor %}") ==
               {:error, "Expected 'in'", %{line: 1, column: 9}}

      assert parse("{% for [a] in s %}{% endfor %}") ==
               {:error, "Variable name expected", %{line: 1, column: 8}}
    end
  end

  describe "Renderable impl" do
    test "iterate through collection" do
      template = """
      {%- for product in collection -%}
        {{ product.title }}
      {%- endfor -%}
      """

      vars = %{"collection" => [%{"title" => "shoes"}, %{"title" => "shirts"}]}

      context = %Solid.Context{vars: vars}

      {:ok, tag, _rest} = parse(template)

      assert Renderable.render(tag, context, []) == {
               [["shoes"], ["shirts"]],
               %Solid.Context{
                 registers: %{"product-collection" => 2},
                 vars: %{
                   "collection" => [
                     %{"title" => "shoes"},
                     %{"title" => "shirts"}
                   ]
                 }
               }
             }
    end

    test "forloop data" do
      template = """
      {%- for inner in outer -%}
        {%- for i in inner -%}
          {{- forloop.parentloop.index }}-{{ forloop.index -}}
        {%- endfor -%}
      {%- endfor -%}
      """

      vars = %{"outer" => [1..3, 1..3]}

      context = %Solid.Context{vars: vars}

      {:ok, tag, _rest} = parse(template)

      assert Renderable.render(tag, context, []) == {
               [
                 [[["1", "-", "1"], ["1", "-", "2"], ["1", "-", "3"]]],
                 [[["2", "-", "1"], ["2", "-", "2"], ["2", "-", "3"]]]
               ],
               %Solid.Context{
                 registers: %{"i-inner" => 3, "inner-outer" => 2},
                 vars: %{"outer" => [1..3, 1..3]}
               }
             }
    end

    test "large range with limit does not materialize the whole range" do
      # A huge range literal must not be expanded into a list before the
      # limit/offset are applied, otherwise a short template could exhaust
      # memory (DoS). This should return quickly with a bounded result.
      template = "{% for i in (1..1000000000) limit: 3 %}{{ i }} {% endfor %}"

      assert Solid.Helpers.render(template) == "1 2 3 "
    end

    test "large range with offset and limit does not materialize the whole range" do
      template = "{% for i in (1..1000000000) offset: 5 limit: 2 %}{{ i }} {% endfor %}"

      assert Solid.Helpers.render(template) == "6 7 "
    end

    test "large range with negative offset and limit does not materialize the whole range" do
      template = "{% for i in (1..1000000000) offset: -5 limit: 7 %}{{ i }} {% endfor %}"

      assert Solid.Helpers.render(template) == "1 2 "
    end

    test "huge range without a limit is walked without building a list" do
      template =
        "{% for i in (1..1000000000000) %}{{ i }}-{{ forloop.length }}-{{ forloop.rindex }}{% break %}{% endfor %}"

      assert Solid.Helpers.render(template) == "1-1000000000000-1000000000000"
    end

    test "huge range reversed starts at its end" do
      template =
        "{% for i in (1..1000000000000) reversed %}{{ i }}-{{ forloop.index }} {% if forloop.index == 2 %}{% break %}{% endif %}{% endfor %}"

      assert Solid.Helpers.render(template) == "1000000000000-1 999999999999-2 "
    end

    test "huge range with offset: continue resumes after the last item" do
      template =
        "{% for i in (1..1000000000000) limit: 2 %}{{ i }} {% endfor %}" <>
          "{% for i in (1..1000000000000) offset: continue %}{{ i }}-{{ forloop.length }}{% break %}{% endfor %}"

      assert Solid.Helpers.render(template) == "1 2 3-999999999998"
    end

    test "range reversed with offset and limit" do
      template = "{% for i in (1..10) reversed offset: 2 limit: 3 %}{{ i }} {% endfor %}"

      assert Solid.Helpers.render(template) == "5 4 3 "
    end

    test "range sliced to nothing renders the else body" do
      template =
        "{% for i in (1..1000000000000) offset: 1000000000000 %}{{ i }}{% else %}none{% endfor %}"

      assert Solid.Helpers.render(template) == "none"
    end

    test "negative offset starts at the first item" do
      assert Solid.Helpers.render("{% for i in (0..3) offset: -2 %}{{ i }} {% endfor %}") ==
               "0 1 2 3 "
    end

    test "negative offset with limit ends at offset + limit" do
      assert Solid.Helpers.render("{% for i in (0..3) offset: -2 limit: 3 %}{{ i }} {% endfor %}") ==
               "0 "
    end

    test "negative limit loops zero times" do
      template = "{% for i in (0..5) offset: 1 limit: -1 %}{{ i }}{% else %}else{% endfor %}"

      assert Solid.Helpers.render(template) == "else"
    end

    test "offset: continue resumes after a negative offset" do
      template =
        "{% for i in (0..3) offset: -2 %}{{ i }} {% endfor %}|" <>
          "{% for i in (0..3) offset: continue %}{{ i }} {% endfor %}"

      assert Solid.Helpers.render(template) == "0 1 2 3 |2 3 "
    end

    test "a list as limit or offset renders an error" do
      template = "{% for i in a limit: n %}{{ i }}{% endfor %}"

      for n <- [[-1], [50], %{"x" => 1}] do
        assert {:ok, result, [%Solid.ArgumentError{message: "invalid integer"}]} =
                 template |> Solid.parse!() |> Solid.render(%{"a" => [1, 2, 3], "n" => n})

        assert IO.iodata_to_binary(result) == "Liquid error (line 1): invalid integer"
      end

      assert {:ok, _, [%Solid.ArgumentError{message: "invalid integer"}]} =
               "{% for i in a offset: n %}{{ i }}{% endfor %}"
               |> Solid.parse!()
               |> Solid.render(%{"a" => [1, 2, 3], "n" => [-1]})
    end

    test "a literal is a valid loop variable name" do
      template = "{% for true in s %}{{ true }}-{{ forloop.index }} {% endfor %}"

      assert Solid.Helpers.render(template, %{"s" => [1, 2]}) == "true-1 true-2 "

      template = "{% for nil in s %}{{ nil }}-{% endfor %}"

      assert Solid.Helpers.render(template, %{"s" => [1, 2]}) == "--"
    end

    test "a list as a range bound counts as 0" do
      assert Solid.Helpers.render("{% for i in (n..2) %}{{ i }}{% endfor %}", %{"n" => [-1]}) ==
               "012"
    end
  end

  describe "nesting limit" do
    defp nested_for(depth, body \\ "body") do
      String.duplicate("{% for i in items %}", depth) <>
        body <> String.duplicate("{% endfor %}", depth)
    end

    defp render_nested(template, vars) do
      {:ok, result, errors} = template |> Solid.parse!() |> Solid.render(vars)
      {IO.iodata_to_binary(result), errors}
    end

    test "99 nested loops render" do
      assert render_nested(nested_for(99), %{"items" => [1]}) == {"body", []}
    end

    test "the 100th nested loop is an error, once per time it is reached" do
      message = "Liquid error (line 1): Nesting too deep"

      assert {^message, [%Solid.StackLevelError{} = error]} =
               render_nested(nested_for(100), %{"items" => [1]})

      assert Exception.message(error) == message

      template = "{% for i in pair %}" <> nested_for(99) <> "{% endfor %}"

      assert {result, [_, _]} = render_nested(template, %{"items" => [1], "pair" => [1, 2]})
      assert result == message <> message
    end

    test "a loop without items doesn't count" do
      assert render_nested(nested_for(100), %{"items" => []}) == {"", []}

      template = nested_for(99, "{% for i in none %}{% else %}else{% endfor %}")
      assert render_nested(template, %{"items" => [1]}) == {"else", []}
    end

    test "loops one after the other are not nested" do
      template = String.duplicate("{% for i in items %}{{ i }}{% endfor %}", 300)
      assert render_nested(template, %{"items" => [1]}) == {String.duplicate("1", 300), []}
    end

    test "a loop left with break or continue is not nested in the next one" do
      loop =
        "{% for i in items %}{% for j in items %}{% break %}{% endfor %}{% continue %}{% endfor %}"

      template = String.duplicate(loop, 60) <> nested_for(99)

      assert render_nested(template, %{"items" => [1]}) == {"body", []}
    end

    test "tablerow counts as a loop, even without items" do
      rows = "{% tablerow i in rows %}cell{% endtablerow %}"
      message = "Liquid error (line 1): Nesting too deep"

      assert {~s(<tr class="row1">\n<td class="col1">cell</td></tr>\n), []} =
               render_nested(nested_for(98, rows), %{"items" => [1], "rows" => [1]})

      for rows_value <- [[1], []] do
        {result, errors} =
          render_nested(nested_for(99, rows), %{"items" => [1], "rows" => rows_value})

        assert result == ~s(<tr class="row1">\n) <> message
        assert [%Solid.StackLevelError{}] = errors
      end

      assert render_nested(nested_for(99, rows), %{"items" => [1], "rows" => nil}) == {"", []}
    end
  end

  describe "blank bodies" do
    test "whitespace is removed from both bodies when both are blank" do
      template = ~s<{% for i in xs %} {% assign a = i %} {% else %} {% endfor %}>

      assert {:ok, %ForTag{body: [%Solid.Tags.AssignTag{}], else_body: [], blank: true}, _} =
               parse(template)
    end

    test "blank body keeps its whitespace when the else body has output" do
      template = ~s<{% for i in xs %} {% else %}{{ x }}{% endfor %}>

      assert {:ok,
              %ForTag{body: [%Solid.Text{text: " "}], else_body: [%Solid.Object{}], blank: false},
              _} = parse(template)
    end

    test "blank else body keeps its whitespace when the body has output" do
      template = ~s<{% for i in xs %}{{ i }}{% else %} {% endfor %}>

      assert {:ok, %ForTag{else_body: [%Solid.Text{text: " "}], blank: false}, _} =
               parse(template)
    end

    test "nested blank for is stripped together with its parent" do
      template = ~s<{% for i in xs %} {% for j in xs %} {% endfor %} {% endfor %}>

      assert {:ok, %ForTag{body: [%ForTag{body: [], blank: true}], blank: true}, _} =
               parse(template)
    end

    test "break and continue are not blank" do
      assert {:ok, %ForTag{blank: false}, _} =
               parse(~s<{% for i in xs %} {% break %} {% endfor %}>)

      assert {:ok, %ForTag{blank: false}, _} =
               parse(~s<{% for i in xs %} {% continue %} {% endfor %}>)
    end

    test "blank for inside an if is stripped together with the if" do
      template =
        "!{% if true %}\n  {% for i in (1..2) %}\n    {% assign a = i %}\n  {% endfor %}\n{% endif %}!"

      assert template |> Solid.parse!() |> Solid.render!(%{}) |> to_string() == "!!"
    end
  end
end
