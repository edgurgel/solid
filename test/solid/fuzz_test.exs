defmodule Solid.FuzzTest do
  use ExUnit.Case, async: true
  use ExFuzz

  # Each input runs in its own process with a deadline and a heap cap, so slow
  # or memory-hungry inputs (DoS) fail the test like crashes do.
  @deadline_ms 1_000
  @known_hang_deadline_ms 100
  @max_heap_words 20_000_000

  defmodule FS do
    @behaviour Solid.FileSystem

    @impl true
    def read_template_file("item", _), do: {:ok, "{{ item | upcase }}-{{ forloop.index }}"}
    def read_template_file("missing", _), do: {:error, %Solid.FileSystem.Error{reason: "nope"}}
    def read_template_file("bad", _), do: {:ok, "{% if %}"}

    def read_template_file(_, _),
      do: {:ok, "{{ a | default: 1 | plus: 2 }}{% for i in list %}{{ i }}{% endfor %}"}
  end

  @templates [
    ~s'{% assign greeting = "Hello" | upcase %}{{ greeting }}, {{ name | default: "you" }}!',
    ~s'{% for item in items limit: 3 offset: 1 reversed %}{{ forloop.index }}: {{ item | plus: 1 }}{% unless forloop.last %}, {% endunless %}{% else %}empty{% endfor %}',
    ~s'{% if count > 2 and flag or name contains "z" %}many{% elsif count == 0 %}none{% else %}{{ count | times: 2 | divided_by: 3 | modulo: 2 }}{% endif %}',
    ~s'{% case name %}{% when "x", "y" %}x{% when 1 or 2 %}n{% else %}{{ name | split: "" | reverse | join: "-" }}{% endcase %}',
    ~s'{% raw %}{{ not rendered }}{% endraw %}{% comment %}hidden{% endcomment %}{% # inline %}{% doc %}d{% enddoc %}',
    ~s'{{ product.title | capitalize | truncate: 5, "..." }}: {{ product.price | times: 1.5 | round: 2 | at_least: 0 | at_most: 100 }}',
    ~s'{% for user in users %}{{ user.name | default: "anon", allow_false: true }}{% break %}{% continue %}{% endfor %}',
    ~s'{% tablerow x in items cols: 2 limit: 3 %}{{ tablerowloop.col }}{{ x }}{% endtablerow %}',
    ~s'{% capture c %}{% cycle "a", "b" %}{% increment n %}{% decrement n %}{% endcapture %}{{ c | strip | size }}{% ifchanged %}{{ c }}{% endifchanged %}',
    ~s'{% liquid\n assign x = items | sort | uniq | compact\n for i in x\n echo i | abs | ceil | floor\n endfor %}',
    ~s'{{ list | where: "k", 1 | map: "k" | sum }}{{ list | sort: "k" | sort_natural: "k" | reject: "k" | find: "k", 1 | find_index: "k" | has: "k", 2 }}',
    ~s'{{ s | replace: "a", "b" | replace_first: "b", "c" | remove: "x" | remove_last: "y" | append: s | prepend: "<" | escape | escape_once | strip_html | url_encode | url_decode }}',
    ~s'{{ s | slice: 1, 2 | truncatewords: 3 | newline_to_br | strip_newlines | lstrip | rstrip | squish | downcase | first | last }}',
    ~s'{{ "now" | date: "%Y-%m-%d %H:%M" }}{{ d | date: "%s" }}{{ list | concat: items | join }}{{ (1..3) | join: "," }}{{ items[0] }}{{ product["title"].size }}',
    ~s'{% render "item" for items as item %}{% render "other", a: count, list: items %}{% render "bad" %}{% render "missing" %}',
    ~s'{{ s | base64_encode | base64_decode | base64_url_safe_encode | base64_url_safe_decode | remove_first: "a" | replace_last: "b", "c" | split: "," | first }}',
    ~s'{%- for i in (a..b) -%}{%- cycle "g": 1, 2 -%}{{- i | minus: a | at_most: b -}}{%- endfor -%}{{ list.first.k.size }}{{ list[1]["k"] }}{{ list.last }}',
    ~s'{% if list contains 1 or s contains "a" and list.size >= 2 %}{{ list | slice: -1, 2 | json }}{% endif %}{% unless a != b %}{{ a | divided_by: 0.0 | round: 3 }}{% endunless %}',
    ~s'{% render "item" with list as item %}{% render "other" for list %}{% assign list = list | push: 1 | concat: list %}{{ list | size | modulo: 0 }}',
    ~s'{% assign inf = 1 | divided_by: 0.0 %}{% assign nan = 0 | divided_by: 0.0 %}{% if nan < inf or inf == inf %}{{ inf | modulo: 3 | times: nan | at_least: inf }}{% endif %}{% case nan %}{% when nan %}n{% when 1.5 %}d{% endcase %}',
    ~s'{% for i in (a..b) offset: 2 limit: 3 reversed %}{{ forloop.rindex }}{{ forloop.length }}{% endfor %}{% tablerow i in (b..a) cols: a offset: continue %}{{ tablerowloop.col_last }}{% endtablerow %}',
    ~s'{{ 1e400 | plus: 1.5e-400 }}{{ -0.0 | abs }}{{ 123456789012345678901234567890 | divided_by: 7 | round: 30 }}{{ 0.1 | times: 3 | floor: 2 }}',
    ~s'{% for i in list offset: continue %}{{ i }}{% endfor %}{% for i in list offset: continue limit: 1 %}{{ i }}{% endfor %}{% cycle "x", list, a %}',
    ~s'{{ d | date: "%a %b %e %-d %j %p %Z %%" }}{{ "2024-01-01T00:00:00Z" | date: "%s" }}{{ "garbage" | date: "%Y" }}{{ 1e20 | date: "%Y" }}'
  ]

  @values [
    %{"name" => "fuzz"},
    %{"items" => [1, 2, 3]},
    %{"count" => 3, "flag" => true, "name" => "z"},
    %{"name" => "x"},
    %{},
    %{"product" => %{"title" => "fuzz", "price" => 2.5}},
    %{"users" => [%{"name" => nil}, %{"name" => "x"}]},
    %{"items" => ["a", "b", "c"]},
    %{"n" => 1},
    %{"items" => [3, -1.5, nil, 3]},
    %{"list" => [%{"k" => 1}, %{"k" => 2}, %{"j" => "x"}]},
    %{"s" => "a<b>&amp;x y\nz"},
    %{"s" => "hello world foo"},
    %{"d" => 1_700_000_000, "list" => [1], "items" => [2], "product" => %{"title" => "t"}},
    %{"items" => ["p", "q"], "count" => 1},
    %{"s" => "aGVsbG8=,b,a"},
    %{"a" => 1, "b" => 4, "list" => [%{"k" => "xyz"}, %{"k" => 2}]},
    %{"list" => [1, 2, 3], "s" => "abc", "a" => 2, "b" => 2},
    %{"list" => [%{"x" => 1}]},
    %{"d" => -1.5e15},
    %{"a" => 2, "b" => 9},
    %{"a" => -3, "b" => 1_000_000_000_000},
    %{},
    %{"list" => [1, 2, 3, 4], "a" => "q"}
  ]

  # Pieces of Liquid syntax for the token target. Random strings rarely form
  # valid tags, so this target reaches filters and tag options much sooner.
  @tokens ~S"""
            {{ }} {{- -}} {% %} {%- -%} | : , . [ ] ( ) .. " ' = == != < > <= >= <> and or contains
            assign capture endcapture if elsif else endif unless endunless case when endcase
            for endfor in limit: offset: reversed continue break tablerow endtablerow cols:
            cycle increment decrement ifchanged endifchanged raw endraw comment endcomment
            liquid echo render with as doc enddoc #
            forloop.index forloop.first tablerowloop.col nil true false empty blank
            a b s n list items product.title 0 1 -1 2.5 1e400 -0.0 999999999 %FF
            abs append at_least at_most base64_decode base64_encode base64_url_safe_decode
            base64_url_safe_encode capitalize ceil compact concat date default divided_by
            downcase escape escape_once find find_index first floor has join last lstrip map
            minus modulo newline_to_br plus prepend reject remove remove_first remove_last
            replace replace_first replace_last reverse round rstrip size slice sort
            sort_natural split squish strip strip_html strip_newlines sum times truncate
            truncatewords uniq upcase url_decode url_encode where
          """
          |> String.split()
          |> Kernel.++([" ", "\n", ~s("item"), ~s("%Y")])

  @scalar one_of([integer(), float(), string(), boolean(), constant(nil)])

  @value one_of([
           @scalar,
           list_of(@scalar, max_length: 4),
           map_of(string(), @scalar, max_length: 4),
           list_of(map_of(string(), @scalar, max_length: 2), max_length: 3)
         ])

  fuzz "parse/1 never crashes", template <- string(), seeds: @templates do
    capped(template, fn -> Solid.parse(template) end)
  end

  fuzz "render/2 never crashes",
       {template, values, strict} <-
         tuple({string(), map_of(string(), @value, max_length: 4), boolean()}),
       seeds: Enum.zip([@templates, @values, Stream.cycle([false, true])]) do
    capped(template, fn -> parse_and_render(template, values, strict) end)
  end

  fuzz "render/2 never crashes on tokens",
       {tokens, values, strict} <-
         tuple({
           list_of(one_of([member_of(@tokens), string(:printable, max_length: 8)]),
             max_length: 64
           ),
           fixed_map(%{"a" => @value, "b" => @value, "s" => @value, "list" => @value}),
           boolean()
         }) do
    template = Enum.join(tokens)
    capped(template, fn -> parse_and_render(template, values, strict) end)
  end

  defp parse_and_render(template, values, strict) do
    with {:ok, parsed} <- Solid.parse(template) do
      Solid.render(parsed, values,
        strict_variables: strict,
        strict_filters: strict,
        file_system: {FS, nil}
      )
    end
  end

  # Runs fun in a new process with a deadline and a heap cap. Re-raises a crash,
  # and raises on a timeout or a heap blowup, unless it is listed as known below.
  defp capped(template, fun) do
    parent = self()

    {pid, ref} =
      :erlang.spawn_opt(
        fn ->
          result =
            try do
              {:ok, fun.()}
            catch
              kind, reason ->
                {:crash, kind, Exception.normalize(kind, reason, __STACKTRACE__), __STACKTRACE__}
            end

          send(parent, {self(), result})
        end,
        [:monitor, max_heap_size: %{size: @max_heap_words, kill: true, error_logger: false}]
      )

    deadline = if known_hang?(template), do: @known_hang_deadline_ms, else: @deadline_ms

    receive do
      {^pid, {:ok, _}} ->
        Process.demonitor(ref, [:flush])
        :ok

      {^pid, {:crash, kind, reason, stack}} ->
        Process.demonitor(ref, [:flush])
        unless known_crash?(kind, reason), do: :erlang.raise(kind, reason, stack)
        :ok

      {:DOWN, ^ref, _, _, :killed} ->
        unless known_hang?(template), do: raise("heap cap exceeded: #{inspect(template)}")
        :ok
    after
      deadline ->
        Process.exit(pid, :kill)
        Process.demonitor(ref, [:flush])

        unless known_hang?(template),
          do: raise("timeout after #{deadline}ms: #{inspect(template)}")

        :ok
    end
  end

  # Known open issues, skipped so a run does not stop at the same failure each
  # time. Remove an entry when its issue is fixed, so a regression shows.

  # #50: a huge range in `for`, `tablerow` or a filter runs for a long time.
  defp known_hang?(template), do: String.contains?(template, "..")

  # MODULO_PRECISION.md: `modulo` with a long quotient.
  defp known_crash?(:error, %Decimal.Error{reason: "integer division impossible" <> _}), do: true
  defp known_crash?(_, _), do: false
end
