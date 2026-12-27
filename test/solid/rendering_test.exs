defmodule Solid.RenderingTest do
  use ExUnit.Case, async: true
  import Solid.Sigil

  alias Solid.Parser.Loc

  defmodule Override do
    def upcase(input), do: "override(#{input})"
    def match(_, ["name"]), do: {:ok, "replaced"}
    def match(data, keys), do: Solid.Matcher.match(data, keys)
  end

  defmodule AdditionalFilters do
    def decorate(input), do: "[#{input}]"
  end

  defmodule PartialFiles do
    @behaviour Solid.FileSystem

    @impl true
    def read_template_file("card", agent) do
      Agent.get_and_update(agent, fn [source | rest] -> {{:ok, source}, rest} end)
    end
  end

  defmodule Profile do
    defstruct [:name]

    defimpl Solid.Matcher do
      def match(profile, []) do
        send(self(), :whole_profile)
        {:ok, profile.name}
      end

      def match(profile, ["name"]) do
        send(self(), :profile_name)
        {:ok, profile.name}
      end
    end
  end

  test "a parsed template respects the data and options of each render" do
    template = ~LIQUID"Hello {{ name | upcase | append: '!' }}"
    data = %{"name" => "José"}

    assert ["Hello ", "JOSÉ!"] = Solid.render!(template, data)
    assert ["Hello ", "REPLACED!"] = Solid.render!(template, data, matcher_module: Override)
    assert ["Hello ", "override(José)!"] = Solid.render!(template, data, custom_filters: Override)

    callback = fn
      "append", [input, suffix] -> {:ok, suffix <> input}
      _, _ -> :error
    end

    assert ["Hello ", "!JOSÉ"] = Solid.render!(template, data, custom_filters: callback)
    assert ["Hello ", "NEW!"] = Solid.render!(template, %{"name" => "new"})
    assert ["Hello ", "!"] = Solid.render!(template, %{})

    assert {:error, [%Solid.UndefinedVariableError{variable: ["name"]}], ["Hello ", "!"]} =
             Solid.render(template, %{}, strict_variables: true)
  end

  test "whole values and dotted paths dispatch to a struct matcher once each" do
    template = Solid.parse!("{% for u in users %}{{ u }} {{ u.name | upcase }}{% endfor %}")

    assert [[["Ann", " ", "ANN"]]] =
             Solid.render!(template, %{"users" => [%Profile{name: "Ann"}]})

    assert_received :whole_profile
    assert_received :profile_name
    refute_received :whole_profile
    refute_received :profile_name
  end

  test "isolated partial rows call struct matchers in field order" do
    files = start_supervised!({Agent, fn -> ["{{ u }}:{{ u.name }}"] end})
    template = Solid.parse!("{% render 'card' for users as u %}")
    data = %{"users" => [%Profile{name: "Ann"}, %Profile{name: "Sam"}]}

    assert [[["Ann", ":", "Ann"], ["Sam", ":", "Sam"]]] =
             Solid.render!(template, data, file_system: {PartialFiles, files})

    for expected <- [:whole_profile, :profile_name, :whole_profile, :profile_name] do
      assert_receive event
      assert event == expected
    end

    refute_received :whole_profile
    refute_received :profile_name
  end

  test "a loop can mix built-in filters and filters supplied at render time" do
    template = ~LIQUID"""
    {%- for n in items -%}
      {%- assign next = n | plus: 1 -%}
      {%- if next > 2 -%}{{ next | decorate }}{%- else -%}skip{%- endif -%}
    {%- endfor -%}
    """

    data = %{"items" => [1, 2, 3]}
    opts = [custom_filters: AdditionalFilters]
    assert IO.iodata_to_binary(Solid.render!(template, data, opts)) == "skip[3][4]"
    assert IO.iodata_to_binary(Solid.render!(template, data)) == "skip34"
  end

  test "each render tag reads the latest partial and binds its own arguments" do
    files = start_supervised!({Agent, fn -> ["a{{ x }}", "b{{ x }}", "b{{ x }}"] end})
    template = Solid.parse!("{% for i in xs %}{% render 'card', x: i %}{% endfor %}")
    opts = [file_system: {PartialFiles, files}]

    assert template |> Solid.render!(%{"xs" => [1, 2, 3]}, opts) |> IO.iodata_to_binary() ==
             "a1b2b3"

    assert Agent.get(files, & &1) == []
  end

  test "missing fields and nil fall through to lower scopes while false shadows them" do
    template = Solid.parse!("{% for x in items %}{{ x.a }}:{{ x.b }};{% endfor %}")

    data = %{
      "x" => %{"a" => "A", "b" => "B"},
      "items" => [%{"a" => nil, "b" => false}, %{"b" => 0}]
    }

    assert [[["A", ":", "false", ";"], ["A", ":", "0", ";"]]] = Solid.render!(template, data)

    assert [[["A", ":", "B", ";"], ["A", ":", "B", ";"]]] =
             Solid.render!(template, data, scopes: [:counter_vars, :iteration_vars])
  end

  test "a missing struct matcher does not leak a lower scope's value" do
    data = %{"i" => %{"x" => "outer"}, "list" => [~D[2026-01-02]]}

    for expr <- ["{{ i.x }}", "{{ forloop.index }}{{ i.x }}"] do
      template = Solid.parse!("{% for i in list %}#{expr}{% endfor %}")
      result = Solid.render!(template, data)
      assert result == Solid.render!(%{template | plan: nil}, data)
      refute IO.iodata_to_binary(result) =~ "outer"
    end
  end

  test "iteration scope exposes loop metadata through indirect access, not virtual root keys" do
    template =
      Solid.parse!("{% for i in items %}{{ size }}:{{ [key].index }}:{{ i }};{% endfor %}")

    assert IO.iodata_to_binary(Solid.render!(template, %{"items" => ~w(a b), "key" => "forloop"})) ==
             ":1:a;:2:b;"
  end

  test "duplicate when matches render each body in order" do
    template =
      Solid.parse!("""
      {%- case x -%}
        {%- when 'a', 'a' -%}a{{ x }}
        {%- when 'a' -%}x
        {%- else -%}else
      {%- endcase -%}
      """)

    assert [["a", "a", "a", "a", "x"]] = Solid.render!(template, %{"x" => "a"})
    assert [["else"]] = Solid.render!(template, %{"x" => "b"})
  end

  test "logical operators skip errors on the right when the left decides the result" do
    template = Solid.parse!("{% if true or missing %}yes{% endif %}")

    assert {:ok, [["yes"]], []} =
             Solid.render(template, %{}, strict_variables: true)

    template = Solid.parse!("{% if false and 'a' < 1 %}yes{% else %}no{% endif %}")

    assert {:ok, [["no"]], []} =
             Solid.render(template, %{})
  end

  test "filter failures on malformed text and iodata agree with the unprepared tree" do
    malformed = "👩🏼‍💻" <> <<255, 16, 63, 81, 11, 28, 110>>

    for {filters, value} <- [
          {["capitalize", "size", "slice: 0, 100", "slice: 100, 1"], malformed},
          {["base64_encode", "base64_url_safe_encode", "strip_newlines", "newline_to_br"], [nil]}
        ],
        filter <- filters,
        opts <- [[], [strict_filters: true]] do
      template = Solid.parse!("{{ v | #{filter} }}")
      raw = %Solid.Template{parsed_template: template.parsed_template}
      data = %{"v" => value}
      assert Solid.render(template, data, opts) == Solid.render(raw, data, opts)
    end
  end

  test "filter errors stop the pipeline and preserve positions, output shape and order" do
    template = Solid.parse!("a{% assign n = 1 | modulo: 0 | plus: 3 %}{{n}}{% echo n %}b")

    assert {:ok, ["a", [], "", [""], "b"],
            [%Solid.ArgumentError{message: "divided by 0", loc: %Loc{line: 1, column: 20}}]} =
             Solid.render(template, %{})

    template = Solid.parse!("A {{ x | url_encode | append: '!' }} B")
    assert ["A ", "!", " B"] = Solid.render!(template, %{})

    assert {:ok, ["A ", "!", " B"], []} = Solid.render(template, %{}, strict_filters: true)

    assert {:ok, _, [%Solid.WrongFilterArityError{filter: :apply, arity: 1, expected_arity: 4}]} =
             Solid.render(Solid.parse!("{{ name | apply }}"), %{"name" => "abc"})
  end

  test "an undefined Access function inside a built-in filter stays a Liquid error" do
    template = Solid.parse!("{{ items | sum: 'price' | plus: 1 }}")
    data = %{"items" => [~D[2020-06-11]]}

    assert {:ok, [message], [%Solid.WrongFilterArityError{filter: :sum} = error]} =
             Solid.render(template, data)

    assert message == Exception.message(error)
    assert Solid.render(template, data) == Solid.render(%{template | plan: nil}, data)
  end

  test "a cached template and a template built directly from the parse tree agree" do
    template =
      Solid.parse!("""
      {% assign counter = 0 %}
      {% for p in items %}
        {% assign counter = counter | plus: 1 %}
        {% if p.skip %}before{% continue %}after{% endif %}
        {{ p.name | capitalize }} {{ counter }}
        {% if forloop.index >= 3 %}{% break %}{% endif %}
      {% else %}empty{% endfor %}
      {{ counter }}
      """)

    cached = template |> :erlang.term_to_binary() |> :erlang.binary_to_term()
    original = %Solid.Template{parsed_template: template.parsed_template}
    items = [%{"skip" => true}, %{"name" => "bob"}, %{"name" => "张三"}, %{"name" => "hidden"}]

    for data <- [%{}, %{"items" => items}, %{"items" => []}],
        opts <- [[], [strict_variables: true]] do
      assert Solid.render(cached, data, opts) == Solid.render(original, data, opts)
    end
  end

  defmodule TrackingMatcher do
    def match(data, keys) do
      send(self(), {:read, data, keys})
      Solid.RootLookupMatcher.match(data, keys)
    end
  end

  test "a single output keeps the requested matcher, scope order and strict errors" do
    template = Solid.parse!("{{ profile.name }}")
    data = %{"profile" => %{"name" => "Ana"}}
    opts = [strict_variables: true, matcher_module: TrackingMatcher]

    assert {:ok, ["Ana"], []} = Solid.render(template, data, opts)
    assert_received {:read, ^data, ["profile", "name"]}

    assert {:error, [%Solid.UndefinedVariableError{variable: ["profile", "name"]}], [""]} =
             Solid.render(template, data, [scopes: [:vars]] ++ opts)

    refute_received {:read, _, _}
  end

  test "only an opt-in bypasses a host matcher for plain local bindings" do
    template =
      Solid.parse!("{% assign label = title %}{% for x in xs %}{{label}}:{{x.name}}{% endfor %}")

    data = %{"title" => "Name", "xs" => [%{"name" => "Bob"}]}
    opts = [matcher_module: TrackingMatcher]

    assert {:ok, result, []} = Solid.render(template, data, opts)
    assert IO.iodata_to_binary(result) == "Name:Bob"
    assert_received {:read, ^data, ["title"]}
    assert_received {:read, ^data, ["xs"]}
    assert_received {:read, %{"label" => "Name"}, ["label"]}
    assert_received {:read, %{"x" => _, "forloop" => %{"index" => 1}}, ["x", "name"]}
    refute_received {:read, _, _}

    assert {:ok, ^result, []} = Solid.render(template, data, [fast_scopes: true] ++ opts)
    assert_received {:read, ^data, ["title"]}
    assert_received {:read, ^data, ["xs"]}
    refute_received {:read, _, _}
  end
end
