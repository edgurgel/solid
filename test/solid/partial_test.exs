defmodule Solid.PartialTest do
  use ExUnit.Case, async: true
  alias Solid.{Context, FileSystem, Template, TemplateError}

  defmodule Files do
    @behaviour Solid.FileSystem

    @impl true
    def read_template_file(name, files) do
      send(self(), {:read, name})

      case Map.fetch(files, name) do
        {:ok, file} -> {:ok, file}
        :error -> {:error, %Solid.FileSystem.Error{reason: "missing " <> name}}
      end
    end
  end

  defmodule Cache do
    @behaviour Solid.Caching

    @impl true
    def get(key) do
      send(self(), {:get, key})
      Process.get({__MODULE__, key}, {:error, :not_found})
    end

    @impl true
    def put(key, template) do
      send(self(), {:put, key})
      Process.put({__MODULE__, key}, {:ok, template})
      :ok
    end
  end

  defmodule ChangingCache do
    @behaviour Solid.Caching

    @impl true
    def get(key) do
      [template | rest] = Process.get(__MODULE__)
      Process.put(__MODULE__, rest)
      send(self(), {:get, key})
      {:ok, template}
    end

    @impl true
    def put(_, _), do: raise("unexpected cache write")
  end

  defmodule Matcher do
    def match(data, keys) do
      send(self(), {:match, keys})
      Solid.RootLookupMatcher.match(data, keys)
    end
  end

  defmodule Filters do
    def upcase(x), do: "[#{x}]"
    def append(a, b, c), do: a <> b <> c
  end

  defmodule RestrictedBlock do
    defstruct [:body, :files]

    defimpl Solid.Renderable do
      def render(block, context, opts) do
        opts = Keyword.put(opts, :file_system, {Solid.PartialTest.Files, block.files})
        {output, context} = Solid.render(block.body, context, opts)
        {output, %{context | tags: Map.delete(context.tags, "if")}}
      end
    end
  end

  defp render(page, data, files, opts \\ []) do
    Solid.render(page, data, [file_system: {Files, files}] ++ opts)
  end

  defp compare(source, opts) do
    page = Solid.parse!("{% render 'row', x: x, y: y, obj: obj %}")
    data = %{"x" => "hi", "y" => 0, "obj" => %{"a" => "A", "b" => false}}

    expected =
      case Solid.parse(source) do
        {:ok, template} ->
          case Solid.render(%{template | plan: nil}, %Context{vars: data}, opts) do
            {:ok, row, errors} -> {:ok, [[row]], errors}
            {:error, errors, row} -> {:error, errors, [[row]]}
          end

        {:error, error} ->
          {:ok, [[]], [error]}
      end

    files = %{"row" => source}
    assert render(page, data, files, opts) === expected
    assert render(page, data, FileSystem.prepare(files), opts) === expected
    expected
  end

  test "raw and prepared text, fields, literal names, filters and trim markers match the tree" do
    for source <- [
          "",
          "just text",
          "one { brace",
          "{{ x }}",
          "{{ obj.a }}{{obj.b}} {{obj.size}}",
          "{{ first }}{{ size }}{{ nil }}{{ false }}{{ blank }}{{ empty }}",
          "{{ obj.a }} {{ obj. }}",
          "{{ contains }}",
          "{{ obj.contains }}",
          "A {{x}} B {{- x -}} C",
          "{{ x }}   {%- if obj.b %}no{% else %}yes{% endif %}",
          "{{ x }} {{ x | append: '!' }} {{ 'ok'|upcase }}",
          "{{x|append:obj.a}}{{obj.a | upcase | append: x}}",
          "{{ x }}\n☕{{ 'hi' | modulo: y }}",
          "💡\n{{x}}\n {{x|append:'!'}}",
          "{{ x }} \n {{ bad | }} {% unknown %}",
          "{{x}} {{ 'bad }}",
          "{{x}} {{ x |",
          String.duplicate("x", 4097) <> "{{x | upcase}}"
        ],
        opts <- [[], [custom_filters: Filters], [strict_filters: true]] do
      compare(source, opts)
    end
  end

  test "a syntax error after a valid prefix prevents any argument or filter evaluation" do
    page = Solid.parse!("{% render 'row', x: outside %}")
    files = %{"row" => "{{ x | upcase }}\n{% bad %}"}

    callback = fn name, args ->
      send(self(), {:call, name, args})
      :error
    end

    for source <- [files, FileSystem.prepare(files)] do
      assert {:ok, [[]], [%TemplateError{errors: [%{meta: %{line: 2}}]}]} =
               render(page, %{}, source, matcher_module: Matcher, custom_filters: callback)

      assert_received {:read, "row"}
      refute_received {:match, _}
      refute_received {:call, _, _}
    end
  end

  test "reusing prepared files keeps strict mode, matcher and filter choices local" do
    page = Solid.parse!("{% render 'row', name: title %}")
    files = FileSystem.prepare(%{"row" => "{{ name | upcase }}{{ unknown }}"})
    data = %{"title" => "Pat"}
    assert {:ok, [[["PAT", ""]]], []} = render(page, data, files)
    assert {:ok, [[["[Pat]", ""]]], []} = render(page, data, files, custom_filters: Filters)
    assert {:ok, _, []} = render(page, data, files, matcher_module: Matcher)
    assert_received {:match, ["title"]}
    assert_received {:match, ["name"]}
    assert_received {:match, ["unknown"]}

    assert {:error, [%Solid.UndefinedVariableError{original_name: "unknown"}], [[["PAT", ""]]]} =
             render(page, data, files, strict_variables: true)

    old = %{files["row"] | version: 1, result: {:ok, :obsolete}}
    assert {:ok, [[["PAT", ""]]], []} = render(page, data, %{"row" => old})
  end

  test "prepared files and adapters respect the current tag policy and conditional syntax" do
    ordinary = Solid.parse!("{% render 'row' %}")

    restricted =
      Solid.parse!("{% render 'row' %}", tags: Map.delete(Solid.Tag.default_tags(), "if"))

    files = FileSystem.prepare(%{"row" => "{% if true %}yes{% endif %}"})
    opts = [cache_module: Cache]
    assert {:ok, _, []} = render(ordinary, %{}, files, opts)
    assert_received {:get, key}
    assert {:ok, [[]], [%TemplateError{}]} = render(restricted, %{}, files, opts)
    assert_received {:get, other}
    refute key == other
    assert {:ok, [[]], [%TemplateError{}]} = render(restricted, %{}, files)

    source = %{"row" => "{% if 'a' | upcase == 'A' %}yes{% endif %}"}
    prepared = FileSystem.prepare(source, filters_in_conditional_tags: true)
    assert {:ok, [[]], [%TemplateError{}]} = render(ordinary, %{}, prepared)

    assert {:ok, [[[["yes"]]]], []} =
             render(ordinary, %{}, prepared, filters_in_conditional_tags: true)

    assert {:ok, _, []} =
             render(ordinary, %{}, FileSystem.prepare(source), filters_in_conditional_tags: true)
  end

  test "a custom tag can change the file system and restrict subsequent partials" do
    [tag] = Solid.parse!("{% render 'row' %}").parsed_template
    block = %RestrictedBlock{body: [tag], files: %{"row" => "inner"}}

    page =
      %Template{parsed_template: [tag, block, tag]}
      |> Template.recompile()

    assert {:ok, output, [%TemplateError{}]} =
             render(page, %{}, %{"row" => "{% if true %}outer{% endif %}"})

    assert IO.iodata_to_binary(output) == "outerinner"
  end

  test "the file system and cache run before each binding, including on hits and in loops" do
    page = Solid.parse!("{% for i in xs %}{% render 'row', x: i %}{% endfor %}")
    source = "{{ x }}"
    files = FileSystem.prepare(%{"row" => source})
    opts = [matcher_module: Matcher, cache_module: Cache]
    key = :crypto.hash(:md5, source) |> Base.encode16(case: :lower)
    assert {:ok, output, []} = render(page, %{"xs" => [1, 2]}, files, opts)
    assert IO.iodata_to_binary(output) == "12"

    expected = [
      {:match, ["xs"]},
      {:read, "row"},
      {:get, key},
      {:put, key},
      {:match, ["i"]},
      {:match, ["x"]},
      {:read, "row"},
      {:get, key},
      {:match, ["i"]},
      {:match, ["x"]}
    ]

    assert Enum.map(expected, fn _ ->
             receive do
               event -> event
             after
               50 -> :absent
             end
           end) == expected

    assert {:ok, %Template{}} = Process.get({Cache, key})
    Cache.put(key, Solid.parse!("changed"))
    assert {:ok, output, []} = render(page, %{"xs" => [1]}, files, opts)
    assert IO.iodata_to_binary(output) == "changed"
  end

  test "an adapter can change its answer for the same source between loop iterations" do
    page = Solid.parse!("{% for i in xs %}{% render 'row', x: i %}{% endfor %}")
    Process.put(ChangingCache, [Solid.parse!("a{{x}}"), Solid.parse!("b{{x}}")])

    assert {:ok, output, []} =
             render(page, %{"xs" => [1, 2]}, %{"row" => "original"}, cache_module: ChangingCache)

    assert IO.iodata_to_binary(output) == "a1b2"
    assert_received {:get, key}
    assert_received {:get, ^key}
  end

  test "cached bundle entries with the same source keep their own transformations" do
    files = %{"a" => "original", "b" => "original"}
    page = Solid.parse!("{% render 'a' %}{% render 'b' %}")

    for version <- ["1", "2"] do
      bundle =
        Solid.Bundle.build!(files,
          transform: fn name, template ->
            [text] = template.parsed_template
            %{template | parsed_template: [%{text | text: name <> version}]}
          end
        )

      opts = [file_system: {Solid.Bundle, bundle}, cache_module: Cache]

      for strict <- [false, true] do
        assert {:ok, result, []} = Solid.render(page, %{}, [strict_variables: strict] ++ opts)
        assert IO.iodata_to_binary(result) == "a#{version}b#{version}"
      end
    end

    assert {:ok, result, []} = render(page, %{}, files, cache_module: Cache)
    assert IO.iodata_to_binary(result) == "originaloriginal"
  end

  test "render with and for isolate variables, counters, exits and nested partials" do
    page =
      Solid.parse!(
        "{% assign local = 'outer' %}{% render 'row' for xs as item %}" <>
          "{% render 'row' with 'c' as item %}{{local}}{% increment n %}"
      )

    files = %{
      "row" =>
        "{{local}}{% assign local = 'inner' %}{{forloop.index}}:{{item}}{% increment n %}" <>
          "{% render 'inner', name: local %}{% break %}omitted",
      "inner" => "({{name}}){{item}}"
    }

    for source <- [files, FileSystem.prepare(files)], opts <- [[], [cache_module: Cache]] do
      assert {:ok, result, []} = render(page, %{"xs" => ~w(a b)}, source, opts)
      assert IO.iodata_to_binary(result) == "1:a0(inner)2:b0(inner):c0(inner)outer0"
    end
  end

  test "render for keeps a read-only body isolated and reports errors for every row" do
    page = Solid.parse!("{{ 'a' | before }}{% render 'row' for xs as item %}{{ 'z' | after }}")
    data = %{"xs" => [%{"value" => "a"}, %{}, nil], "item" => %{"value" => "outer"}}
    files = %{"row" => "{{item.value | missing}}:{{item.value | another}};"}

    for source <- [files, FileSystem.prepare(files)] do
      assert {:error, errors, result} = render(page, data, source, strict_filters: true)
      assert IO.iodata_to_binary(result) == "aa:a;:;:;z"

      assert Enum.map(errors, & &1.filter) ==
               ~w(before missing another missing another missing another after)
    end
  end

  test "field-only rows preserve nested output and resolve missing fields in isolation" do
    page = Solid.parse!("{% render 'row' for xs as item %}")
    files = %{"row" => "[{{item.name}}/{{item.nested.x}}/{{item.size}}]"}
    xs = [%{"name" => "hi", "nested" => %{"x" => false}}, %{}, nil, ["a", "b"], "text"]
    data = %{"xs" => xs, "item" => %{"name" => "outer"}}

    expected = [
      ["[", "hi", "/", "false", "/", "2", "]"],
      ["[", "", "/", "", "/", "0", "]"],
      ["[", "", "/", "", "/", "", "]"],
      ["[", "", "/", "", "/", "2", "]"],
      ["[", "", "/", "", "/", "4", "]"]
    ]

    for source <- [files, FileSystem.prepare(files)] do
      assert {:ok, [^expected], []} = render(page, data, source)
      assert {:ok, [^expected], []} = render(page, data, source, matcher_module: Matcher)
      assert {:ok, [^expected], []} = render(page, data, source, scopes: [:vars, :counter_vars])
    end
  end

  test "a text-only partial still reads every source and leaves nested renders isolated" do
    page = Solid.parse!("{% render 'text' %}{% render 'nested' %}{% render 'text' %}")
    files = %{"text" => "constant", "nested" => "{% render 'text' %}{{ outside }}"}

    for source <- [files, FileSystem.prepare(files)] do
      assert {:ok, output, []} = render(page, %{"outside" => "parent"}, source)
      assert IO.iodata_to_binary(output) == "constantconstantconstant"
      assert_received {:read, "text"}
      assert_received {:read, "nested"}
      assert_received {:read, "text"}
      assert_received {:read, "text"}
      refute_received {:read, _}
    end
  end

  test "render for repeats a static row with the original iolist shape" do
    page = Solid.parse!("{% render 'text' for xs as item %}")
    files = %{"text" => "hi"}

    for source <- [files, FileSystem.prepare(files)] do
      assert {:ok, [[["hi"], ["hi"]]], []} = render(page, %{"xs" => [nil, 2]}, source)
      assert {:ok, [[]], []} = render(page, %{"xs" => []}, source)
    end
  end

  test "a single outer render still shares a bounded source cache across nested calls" do
    page = Solid.parse!("{% render 'parent' %}")
    names = Enum.map(1..33, &Integer.to_string/1)
    parent = Enum.map_join(names, &"{% render '#{&1}' %}")
    files = Map.put(Map.new(names, &{&1, &1}), "parent", parent)

    for extra <- [[], [cache_module: Solid.Caching.NoCache]] do
      opts = [custom_filters: Solid.StandardFilter, file_system: {Files, files}] ++ extra
      {plan, context} = Solid.RenderPlan.select(page, %Context{}, opts)
      {output, context} = Solid.Renderer.render(plan, context, opts)
      assert IO.iodata_to_binary(output) == Enum.join(names)

      if extra == [] do
        assert %{"33" => "33"} = context.partials.memo
        assert map_size(context.partials.memo) <= 32
      else
        assert is_nil(context.partials.memo)
      end
    end
  end
end
