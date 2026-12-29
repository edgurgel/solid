defmodule Solid.Tags.RenderTagTest do
  use ExUnit.Case, async: true
  alias Solid.Tags.RenderTag
  alias Solid.{Lexer, ParserContext}
  alias Solid.Parser.Loc

  defmodule TestFileSystem do
    @behaviour Solid.FileSystem

    @impl true
    def read_template_file("second", _opts) do
      {:ok, "hello there"}
    end

    def read_template_file("broken", _opts) do
      {:ok, "{% {{"}
    end

    def read_template_file("vars", _opts) do
      {:ok, "{{ var1[1] }} {{ var2 }}"}
    end

    def read_template_file("with_var", _opts) do
      {:ok, "{{ with_var['key'] }}"}
    end

    def read_template_file("item_file", _opts) do
      {:ok, "{{ item['key'] }}"}
    end

    def read_template_file("forloop", _opts) do
      {:ok,
       "{{forloop.key}}{{ forloop.index }}{{ forloop.rindex }}{{ forloop.first }}{{ forloop.last }}{{ forloop.length }}"}
    end

    def read_template_file("product", _opts) do
      {:ok,
       "{{ product.key }}-{{ forloop.index0 }} {% for x in (1..2) %}{{ forloop.index0 }}{{ forloop.parentloop.index0 }} {% endfor %}{{ forloop.index0 }}|"}
    end

    def read_template_file("current_line", _opts) do
      {:ok, "{% current_line %}"}
    end

    def read_template_file("itself", _opts) do
      {:ok, "\n<{% render 'itself' %}>"}
    end

    def read_template_file("ping", _opts) do
      {:ok, "ping {% render 'pong' %}"}
    end

    def read_template_file("pong", _opts) do
      {:ok, "pong {% render 'ping' %}"}
    end

    def read_template_file("countdown", _opts) do
      {:ok,
       "{{ n }} {% assign n = n | minus: 1 %}{% if n > 0 %}{% render 'countdown', n: n %}{% endif %}"}
    end
  end

  defp parse(template, opts \\ []) do
    context = %ParserContext{rest: template, line: 1, column: 1, mode: :normal, tags: opts[:tags]}

    with {:ok, "render", context} <- Lexer.tokenize_tag_start(context) do
      RenderTag.parse("render", %Loc{line: 1, column: 1}, context)
    end
  end

  describe "parse/2" do
    test "simple" do
      template = ~s<{% render "file1" %}>

      assert parse(template) ==
               {:ok, %RenderTag{loc: %Loc{line: 1, column: 1}, template: "file1", arguments: %{}},
                %ParserContext{rest: "", line: 1, column: 21, mode: :normal}}
    end

    test "arguments" do
      template = ~s<{% render "file1", var1: arg1, var2: 2 %}>

      assert parse(template) ==
               {:ok,
                %RenderTag{
                  loc: %Loc{line: 1, column: 1},
                  template: "file1",
                  arguments: %{
                    "var1" => %Solid.Variable{
                      original_name: "arg1",
                      loc: %Loc{column: 26, line: 1},
                      identifier: "arg1",
                      accesses: []
                    },
                    "var2" => %Solid.Literal{
                      loc: %Loc{column: 38, line: 1},
                      value: 2
                    }
                  }
                }, %ParserContext{rest: "", line: 1, column: 42, mode: :normal}}
    end

    test "arguments no initial comma" do
      template = "{% render 'inner_object' key: value, title: 'text' %}"

      assert {:ok,
              %Solid.Tags.RenderTag{
                template: "inner_object",
                arguments: %{
                  "key" => %Solid.Variable{identifier: "value"},
                  "title" => %Solid.Literal{value: "text"}
                }
              }, %Solid.ParserContext{rest: "", line: 1, column: 54, mode: :normal, tags: nil}} =
               parse(template)
    end

    test "with arguments" do
      template = ~s<{% render "file1" with products[0] %}>

      assert parse(template) ==
               {:ok,
                %RenderTag{
                  loc: %Loc{line: 1, column: 1},
                  template: "file1",
                  arguments:
                    {:with,
                     {%Solid.Variable{
                        original_name: "products[0]",
                        loc: %Loc{column: 24, line: 1},
                        identifier: "products",
                        accesses: [
                          %Solid.AccessLiteral{
                            loc: %Loc{column: 33, line: 1},
                            access_type: :brackets,
                            value: 0
                          }
                        ]
                      }, "file1"}}
                }, %ParserContext{rest: "", line: 1, column: 38, mode: :normal}}
    end

    test "with-as arguments" do
      template = ~s<{% render "file1" with products[0] as product %}>

      assert parse(template) ==
               {:ok,
                %RenderTag{
                  loc: %Loc{line: 1, column: 1},
                  template: "file1",
                  arguments:
                    {:with,
                     {%Solid.Variable{
                        original_name: "products[0]",
                        loc: %Loc{column: 24, line: 1},
                        identifier: "products",
                        accesses: [
                          %Solid.AccessLiteral{
                            loc: %Loc{column: 33, line: 1},
                            access_type: :brackets,
                            value: 0
                          }
                        ]
                      }, "product"}}
                }, %ParserContext{rest: "", line: 1, column: 49, mode: :normal}}
    end

    test "for arguments" do
      template = ~s<{% render "file1" for products[0] %}>

      assert parse(template) ==
               {
                 :ok,
                 %RenderTag{
                   loc: %Loc{column: 1, line: 1},
                   arguments: {
                     :for,
                     {
                       %Solid.Variable{
                         original_name: "products[0]",
                         accesses: [
                           %Solid.AccessLiteral{
                             loc: %Loc{column: 32, line: 1},
                             access_type: :brackets,
                             value: 0
                           }
                         ],
                         identifier: "products",
                         loc: %Loc{column: 23, line: 1}
                       },
                       "file1"
                     }
                   },
                   template: "file1"
                 },
                 %ParserContext{
                   column: 37,
                   line: 1,
                   mode: :normal,
                   rest: ""
                 }
               }
    end

    test "for-as arguments" do
      template = ~s<{% render "file1" for products[0] as product %}>

      assert parse(template) ==
               {
                 :ok,
                 %RenderTag{
                   arguments: {
                     :for,
                     {
                       %Solid.Variable{
                         original_name: "products[0]",
                         accesses: [
                           %Solid.AccessLiteral{
                             loc: %Loc{column: 32, line: 1},
                             access_type: :brackets,
                             value: 0
                           }
                         ],
                         identifier: "products",
                         loc: %Loc{column: 23, line: 1}
                       },
                       "product"
                     }
                   },
                   loc: %Loc{column: 1, line: 1},
                   template: "file1"
                 },
                 %ParserContext{column: 48, line: 1, mode: :normal, rest: ""}
               }
    end

    test "wrong args" do
      template = ~s<{% render "file1" in files %}>

      assert parse(template) ==
               {:error, "Expected arguments, 'with' or 'for'", %{column: 19, line: 1}}
    end

    test "unquoted template name" do
      template = ~s<{% render x %}>

      assert parse(template) ==
               {:error, "Expected template name as a quoted string", %{column: 11, line: 1}}
    end

    test "missing template name" do
      template = ~s<{% render %}>

      assert parse(template) ==
               {:error, "Expected template name as a quoted string", %{column: 11, line: 1}}
    end

    test "unquoted template name through Solid.parse/1" do
      assert {:error,
              %Solid.TemplateError{errors: [%Solid.ParserError{meta: %{line: 1, column: 11}}]}} =
               Solid.parse("{% render x %}")
    end
  end

  describe "Renderable impl" do
    test "renders basic file" do
      template = ~s<{% render "second" %}>
      context = %Solid.Context{}

      {:ok, tag, _rest} = parse(template)
      options = [file_system: {TestFileSystem, nil}]

      assert Solid.Renderable.render(tag, context, options) == {[["hello there"]], context}
    end

    test "renders variables" do
      template = ~s<{% render "vars", var1: array, var2: "value2" %}>
      context = %Solid.Context{vars: %{"array" => [1, 2]}}

      {:ok, tag, _rest} = parse(template)
      options = [file_system: {TestFileSystem, nil}]

      assert Solid.Renderable.render(tag, context, options) == {[["2", " ", "value2"]], context}
    end

    test "renders with" do
      template = ~s<{% render "with_var" with array[1]  %}>
      context = %Solid.Context{vars: %{"array" => [%{"key" => "value1"}, %{"key" => "value2"}]}}

      {:ok, tag, _rest} = parse(template)
      options = [file_system: {TestFileSystem, nil}]

      assert Solid.Renderable.render(tag, context, options) == {[["value2"]], context}
    end

    test "renders with as" do
      template = ~s<{% render "item_file" with array[1] as item  %}>
      context = %Solid.Context{vars: %{"array" => [%{"key" => "value1"}, %{"key" => "value2"}]}}

      {:ok, tag, _rest} = parse(template)
      options = [file_system: {TestFileSystem, nil}]

      assert Solid.Renderable.render(tag, context, options) == {[["value2"]], context}
    end

    test "renders for using a list" do
      template = ~s<{% render "with_var" for array  %}>
      context = %Solid.Context{vars: %{"array" => [%{"key" => "value1"}, %{"key" => "value2"}]}}

      {:ok, tag, _rest} = parse(template)
      options = [file_system: {TestFileSystem, nil}]

      assert Solid.Renderable.render(tag, context, options) ==
               {[["value1"], ["value2"]], context}
    end

    test "renders for using a list as" do
      template = ~s<{% render "item_file" for array as item  %}>
      context = %Solid.Context{vars: %{"array" => [%{"key" => "value1"}, %{"key" => "value2"}]}}

      {:ok, tag, _rest} = parse(template)
      options = [file_system: {TestFileSystem, nil}]

      assert Solid.Renderable.render(tag, context, options) ==
               {[["value1"], ["value2"]], context}
    end

    test "renders for using a single item" do
      template = ~s<{% render "with_var" for array[1] %}>
      context = %Solid.Context{vars: %{"array" => [%{"key" => "value1"}, %{"key" => "value2"}]}}

      {:ok, tag, _rest} = parse(template)
      options = [file_system: {TestFileSystem, nil}]

      assert Solid.Renderable.render(tag, context, options) == {[["value2"]], context}
    end

    test "renders for + forloop" do
      template = ~s<{% render "forloop" for array as item %}>
      context = %Solid.Context{vars: %{"array" => [%{"key" => "value1"}, %{"key" => "value2"}]}}

      {:ok, tag, _rest} = parse(template)
      options = [file_system: {TestFileSystem, nil}]

      assert Solid.Renderable.render(tag, context, options) ==
               {[
                  ["", "1", "2", "true", "false", "2"],
                  ["", "2", "1", "false", "true", "2"]
                ], context}
    end

    test "renders for with a variable named forloop: the variable wins" do
      template = ~s<{% render "forloop" for array  %}>
      context = %Solid.Context{vars: %{"array" => [%{"key" => "value1"}, %{"key" => "value2"}]}}

      {:ok, tag, _rest} = parse(template)
      options = [file_system: {TestFileSystem, nil}]

      assert Solid.Renderable.render(tag, context, options) ==
               {[
                  ["value1", "", "", "keyvalue1", "", ""],
                  ["value2", "", "", "keyvalue2", "", ""]
                ], context}
    end

    test "renders for: a for loop in the partial has no parentloop" do
      template = ~s<{% render "product" for array %}>
      context = %Solid.Context{vars: %{"array" => [%{"key" => "a"}, %{"key" => "b"}]}}

      {:ok, tag, _rest} = parse(template)
      options = [file_system: {TestFileSystem, nil}]

      {result, _context} = Solid.Renderable.render(tag, context, options)

      assert IO.iodata_to_binary(result) == "a-0 0 1 0|b-1 0 1 1|"
    end

    test "renders current_line" do
      tags = Solid.Tag.default_tags() |> Map.put("current_line", CustomTags.CurrentLine)
      template = ~s<{% render "current_line" %}>
      context = %Solid.Context{tags: tags}

      {:ok, tag, _rest} = parse(template, tags: tags)
      options = [file_system: {TestFileSystem, nil}]

      assert Solid.Renderable.render(tag, context, options) ==
               {[
                  [["1"]]
                ], context}
    end
  end

  describe "nesting limit" do
    defp render(template, vars \\ %{}) do
      {:ok, result, errors} =
        template
        |> Solid.parse!()
        |> Solid.render(vars, file_system: {TestFileSystem, nil})

      {IO.iodata_to_binary(result), errors}
    end

    test "a partial that renders itself stops after 100 levels" do
      {result, errors} = render("[{% render 'itself' %}]")

      message = "Liquid error (line 2): Nesting too deep"

      assert result ==
               "[" <> String.duplicate("\n<", 100) <> message <> String.duplicate(">", 100) <> "]"

      assert [%Solid.StackLevelError{loc: %Loc{line: 2}} = error] =
               errors

      assert Exception.message(error) == message
    end

    test "partials that render each other" do
      {result, [error]} = render("{% render 'ping' %}")

      assert result ==
               String.duplicate("ping pong ", 50) <>
                 "Liquid error (line 1): Nesting too deep"

      assert %Solid.StackLevelError{} = error
    end

    test "100 levels of partials render" do
      {result, errors} = render("{% render 'countdown', n: 100 %}")

      assert result == Enum.map_join(100..1//-1, &"#{&1} ")
      assert errors == []
    end

    test "partials rendered one after the other are not nested" do
      {result, errors} = render(String.duplicate("{% render 'second' %}", 300))

      assert result == String.duplicate("hello there", 300)
      assert errors == []
    end

    test "the for loops around a render tag don't count in the partial" do
      template =
        "{% for i in (1..2) %}{% for j in (1..2) %}{% render 'countdown', n: 100 %}{% endfor %}{% endfor %}"

      {_result, errors} = render(template)

      assert errors == []
    end

    test "a render tag inside for loops nested too deep" do
      open = String.duplicate("{% for i in (1..1) %}", 99)
      close = String.duplicate("{% endfor %}", 99)

      assert {"hello there", []} = render(open <> "{% render 'second' %}" <> close)

      assert {"Liquid error (line 1): Nesting too deep", [%Solid.StackLevelError{}]} =
               render(
                 "{% for i in (1..1) %}" <>
                   open <> "{% render 'second' %}" <> close <> "{% endfor %}"
               )
    end

    test "render! doesn't raise" do
      template = Solid.parse!("{% render 'itself' %}")

      assert template
             |> Solid.render!(%{}, file_system: {TestFileSystem, nil})
             |> IO.iodata_to_binary() =~ "Nesting too deep"
    end
  end
end
