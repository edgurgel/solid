defmodule Solid.RenderPlanTest do
  use ExUnit.Case, async: true
  import Solid.Sigil

  defp compare(source, data \\ %{}) do
    template = Solid.parse!(source)
    reference = Solid.render(%{template | plan: nil}, data)
    assert Solid.render(template, data) === reference

    restored = template |> :erlang.term_to_binary() |> :erlang.binary_to_term()
    assert Solid.render(restored, data) === reference
    reference
  end

  test "comments, raw text and folded branches preserve nested output" do
    assert {:ok, [[], [], ["{{ text }}"], ["true"], ["no"]], []} =
             compare("""
             {%- comment -%}ignored{%- endcomment -%}
             {%- # ignored -%}
             {%- raw -%}{{ text }}{%- endraw -%}
             {%- if false -%}never{%- elsif true -%}{{ true }}{%- endif -%}
             {%- unless true -%}never{%- elsif false -%}never{%- else -%}no{%- endunless -%}
             """)

    compare("{% if false %}x{% elsif 'a' < 1 %}y{% else %}z{% endif %}")
    compare("{% if 0 %}{% assign a = 'x' %}{% echo a %}{% endif %}{{ a }}")
    compare("{% unless nil %}{% break %}{% endunless %}unreachable")
  end

  test "literal and dynamic cycles share the caller's cycle state" do
    compare(
      """
      {% cycle 'x', 'y' %}{% cycle 'x', 'y' %}{% cycle 'x', 'y' %}
      {% cycle nil, 'x' %}{% cycle nil, 'x' %}
      {% cycle 'a', v %}{% cycle 'a', v %}
      {% cycle 'l:x,l:y': 'a', 'b', 'c' %}{% cycle 'x', 'y' %}
      """,
      %{"v" => "value"}
    )

    assert {:ok, [["a"], ["b"], []], []} =
             compare("""
             {%- cycle 'g': 'a', 'b', 'c' -%}
             {%- cycle 'g': 'a', 'b', 'c' -%}
             {%- cycle 'g': 'x', 'y' -%}
             """)
  end

  test "counters keep initial numbers and use the matcher for virtual properties" do
    for value <- [nil, false, 0, 3, 5.25] do
      compare("{% increment n %}{% decrement n %}{{ n }}{% increment size %}", %{"n" => value})
    end
  end

  test "a loop can advance cycles and counters without losing its binding or outer state" do
    {:ok, output, []} =
      compare(
        "{% for x in items %}{{x}}{% cycle 'a', 'b' %}{% increment n %}{% endfor %}" <>
          "{% cycle 'a', 'b' %}{{ n }}",
        %{"items" => [1, 2, 3], "n" => 5}
      )

    assert IO.iodata_to_binary(output) == "1a52b63a7b8"
  end

  test "case selects unique string keys and still evaluates duplicate and numeric alternatives" do
    for key <- ["a", "b", "c", 1, 1.0, nil] do
      data = %{"key" => key, "other" => "a"}

      compare(
        "{% case key %}{% when 'a', 'b' %}ab{% when 'c' %}c{% else %}other{% endcase %}",
        data
      )

      compare(
        "{% case key %}{% when 'a', other %}one{% when 'a' %}two{% when 1 %}number{% endcase %}",
        data
      )
    end
  end

  test "an unconditional break returns just the first row of a large range" do
    page = Solid.parse!("{% for i in (1..100000) %}once{% break %}{% endfor %}")
    assert {:ok, [[["once", []]]], []} = Solid.render(page, %{})
  end

  test "loop paths use current assigns, enclosing rows and the original offset register" do
    data = %{
      "batches" => [%{"rows" => %{"a" => [1, 2, 3]}}, %{"rows" => %{"a" => [4, 5, 6]}}],
      "key" => "a",
      "rows" => %{"a" => [7, 8, 9]}
    }

    for path <- ["batch.rows.a", "rows[key]", "rows.a"] do
      {:ok, result, []} =
        compare(
          "{% for batch in batches %}{% assign rows = batch.rows %}" <>
            "{% for i in #{path} limit: 1 %}{{ forloop.name }}={{ i }}{% endfor %}" <>
            "{% for i in #{path} offset: continue %}{{ i }}{% endfor %}{% endfor %}",
          data
        )

      assert IO.iodata_to_binary(result) == "i-#{path}=123i-#{path}=456"
    end
  end

  test "table rows keep their metadata and clean up the iteration scope on break" do
    data = %{"xs" => [7, 8, 9], "tablerowloop" => %{"index" => "outer"}}

    {:ok, result, []} =
      compare(
        "{% tablerow tablerowloop in xs cols: 2 %}" <>
          "{% assign last = tablerowloop.index %}{{ last }}" <>
          "{% if last == 2 %}{% break %}{% endif %}" <>
          "{% endtablerow %}{{ last }}:{{ tablerowloop.index }}",
        data
      )

    assert IO.iodata_to_binary(result) ==
             ~s(<tr class="row1">\n<td class="col1">1</td><td class="col2">2</td></tr>\n2:outer)
  end

  test "loop lookups preserve empty, scalar, range and virtual map values" do
    for data <- [%{}, %{"rows" => nil}, %{"rows" => false}, %{"rows" => 1}, %{"rows" => 2..4}],
        path <- ["rows", "size", "first", "missing"] do
      compare("{% for i in #{path} %}{{ forloop.name }}{% else %}empty{% endfor %}", data)
    end
  end

  test "static rows and literal ranges preserve loop exits, offsets and surrounding scope" do
    for range <- ["(1..3)", "(3..1)", "(-2..0) reversed", "items", "items limit: 1"],
        row <- [
          "",
          "text",
          "a{% break %}b",
          "a{% continue %}b",
          "{% raw %}x{% endraw %}{% break %}",
          "{{ forloop.name }}:{{ i }}",
          "{% if i == 2 %}{% continue %}{% endif %}{{ forloop.index }}"
        ] do
      compare(
        "{% for i in #{range} %}#{row}{% else %}empty{% endfor %}" <>
          "{% for i in items offset: continue %}{{ i }}{% endfor %}",
        %{"items" => [1, 2, 3]}
      )
    end

    compare("""
    {% for i in (1..2) %}
      {% for j in (3..4) %}{{ forloop.parentloop.index }}{% endfor %}
      {% for i in (1..3) %}x{% break %}{% endfor %}{{ i }}:{{ forloop.index }}
    {% endfor %}
    """)
  end

  test "the sigil can embed precomputed control flow and output" do
    template = ~LIQUID"""
    {% comment %}c{% endcomment %}{% raw %}{{ r }}{% endraw %}
    {% cycle "a", "b" %}{% cycle "a", "b" %}
    {% increment n %}{% decrement n %}
    {% for i in (1..3) %}{{ forloop.index }}{% if i == 2 %}{% continue %}{% endif %}{% endfor %}
    {% case x %}{% when "ok" %}yes{% else %}no{% endcase %}
    {% if false %}x{% elsif true %}{{ y | default: "z" | escape }}{% endif %}
    """

    assert IO.iodata_to_binary(Solid.render!(template, %{"x" => "ok", "y" => "<b>hi</b>"})) ==
             "{{ r }}\nab\n00\n123\nyes\n&lt;b&gt;hi&lt;/b&gt;\n"
  end

  test "cached templates from older releases and tree edits never run stale instructions" do
    template = Solid.parse!("Hello {{ who | upcase }}")
    data = %{"who" => "you"}
    expected = {:ok, ["Hello ", "YOU"], []}
    old = Map.drop(template, [:plan, :plan_version])
    assert Solid.render(old, data) == expected
    assert Solid.render(%{template | plan_version: 3, plan: [:obsolete]}, data) == expected
    assert Solid.Template.recompile(old) == template
    assert template.tags == Solid.Tag.default_tags()

    [text, object] = template.parsed_template
    edited = %{template | parsed_template: [%{text | text: "Goodbye "}, object]}
    assert Solid.render!(Solid.Template.recompile(edited), data) == ["Goodbye ", "YOU"]
  end

  test "computed ranges and indirect paths preserve assigns and loop metadata" do
    for start <- [nil, -1, "2", 3.9], finish <- ["5", 0, "e"] do
      compare(
        "{% assign key = 'bounds' %}{% assign n = 'last' %}" <>
          "{% for x in ([key].first..bounds[n]) reversed limit: 3 %}{{ x }}{% else %}nil{% endfor %}" <>
          "{% for x in (0..bounds.last) %}{{ [which].index }}:{{ x }}{% endfor %}",
        %{"bounds" => %{"first" => start, "last" => finish}, "which" => "forloop"}
      )
    end
  end

  test "custom blocks keep assignments and nested control flow at their original positions" do
    tags = Map.put(Solid.Tag.default_tags(), "myblock", CustomTags.CustomBrackedWrappedTag)

    for exit <- ["break", "continue"] do
      template =
        Solid.parse!(
          "A{% for i in (1..3) %}B{% if i > 0 %}C{% myblock %}{% assign n = i %}" <>
            "D{% if i == 2 %}E{% #{exit} %}{% endif %}F{% endmyblock %}G{% endif %}H{% endfor %}I{{n}}",
          tags: tags
        )

      assert {:ok, output, []} = Solid.render(template, %{})
      assert Solid.render(%{template | plan: nil}, %{}) == {:ok, output, []}
      expected = if exit == "break", do: "ABCDFGHBCDEI2", else: "ABCDFGHBCDEBCDFGHI3"
      assert IO.iodata_to_binary(output) == expected
    end
  end

  test "filter callbacks run once in expression order, even in compound conditions and elsifs" do
    template =
      Solid.parse!(
        "{% if a | seen and skip | seen %}no{% elsif b | seen or skip | seen %}yes{% endif %}" <>
          "{{ c | seen: a, x: b | upcase }}",
        filters_in_conditional_tags: true
      )

    callback = fn name, args ->
      send(self(), {name, args})
      if name == "seen", do: {:ok, hd(args)}, else: :error
    end

    for page <- [template, %{template | plan: nil}] do
      assert {:ok, [["yes"], "C"], []} =
               Solid.render(page, %{"a" => false, "b" => true, "c" => "c"},
                 custom_filters: callback
               )

      assert_receive {"seen", [false]}
      assert_receive {"seen", [true]}
      assert_receive {"seen", ["c", false, %{"x" => true}]}
      assert_receive {"upcase", ["c"]}
      refute_received {_, _}
    end
  end

  test "strict filter failures stop just the current pipeline" do
    template =
      Solid.parse!(
        "{% assign v = 'val' | unknown | upcase %}{{ v }}:{{ 'x' | unknown | upcase }}" <>
          "{% if false | missing %}x{% elsif 'z' | missing == 'z' %}y{% endif %}",
        filters_in_conditional_tags: true
      )

    opts = [strict_filters: true]

    assert {:error, errors, [[], "val", ":", "x", ["y"]]} =
             result = Solid.render(template, %{}, opts)

    assert Enum.map(errors, & &1.filter) == ~w(unknown unknown missing missing)
    assert Solid.render(%{template | plan: nil}, %{}, opts) === result
  end
end
