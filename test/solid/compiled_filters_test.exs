defmodule Solid.CompiledFiltersTest do
  use ExUnit.Case, async: true

  alias Solid.{CompiledFilters, StandardFilter, WrongFilterArityError}
  @loc %Solid.Parser.Loc{line: 2, column: 7}

  defmodule Filters do
    def upcase(x), do: "override:" <> x
    def append(a, b, c), do: a <> b <> c
    def wrap(value, %{"left" => l, "right" => r}), do: l <> value <> r
    def join_four(a, b, c, d), do: Enum.join([a, b, c, d], "/")
    def pack(a, b, c, d, e), do: Enum.join([a, b, c, d, e], "|")
    def fail(_), do: raise(ArgumentError, "custom")
    def invalid(_), do: raise(Solid.ArgumentError, message: "invalid")
    def broken(_), do: apply(Map, :missing, [])
    def __helper__(x), do: x
    def zero, do: 0
  end

  defmodule Compiled do
    use Solid.CompiledFilters, custom: Filters
  end

  test "the table holds only public filters with an input, under both names" do
    table = Compiled.__solid_filter_table__()
    assert CompiledFilters.build_table(Filters) == table
    assert CompiledFilters.build_table(StandardFilter) == %{}
    assert CompiledFilters.resolve(table, "upcase", 1) == {:custom, &Filters.upcase/1}
    assert Compiled.resolve(:upcase, 1) == {:custom, &Filters.upcase/1}
    assert Compiled.resolve("pack", 5) == {:custom, &Filters.pack/5}
    refute Compiled.resolve("zero", 0)
    refute Compiled.resolve("__helper__", 1)
    refute Compiled.resolve("append", 2)
  end

  test "dispatch matches the module for overrides, built-ins and errors" do
    for {name, args} <- [
          {"upcase", ["a"]},
          {"append", ["a", "b"]},
          {"downcase", ["A"]},
          {"pack", ~w(a b c d e)},
          {"missing", ["x"]},
          {"fail", [1]},
          {"invalid", [1]},
          {"broken", [1]}
        ],
        strict? <- [false, true] do
      opts = [strict_filters: strict?]
      result = StandardFilter.apply(name, args, @loc, [custom_filters: Filters] ++ opts)
      assert Compiled.apply_filter(name, args, @loc, opts) === result
      assert StandardFilter.apply(name, args, @loc, [custom_filters: Compiled] ++ opts) === result
    end

    assert {:error, %WrongFilterArityError{filter: :append, expected_arity: 3, arity: 2}} =
             Compiled.apply_filter("append", ["x", "!"], @loc, [])

    assert {:error, %WrongFilterArityError{filter: :broken, expected_arity: 1, arity: 1}} =
             Compiled.apply_filter("broken", ["x"], @loc, [])
  end

  test "direct calls preserve built-in overrides, arity checks and filter errors" do
    assert {:ok, "override:hi"} = Compiled.apply1("upcase", "hi", @loc, [])
    assert {:ok, "HI"} = Compiled.apply1("upcase", "hi", @loc, [], :builtin)
    assert {:ok, "HI"} = Compiled.apply_filter("upcase", ["hi"], @loc, [], :builtin)
    assert {:ok, "[x]"} = Compiled.apply2("wrap", "x", %{"left" => "[", "right" => "]"}, @loc, [])
    assert {:ok, "abc"} = Compiled.apply3("append", "a", "b", "c", @loc, [])
    assert {:ok, "a/b/c/d"} = Compiled.apply4("join_four", "a", "b", "c", "d", @loc, [])

    for name <- ~w(fail invalid broken no_such_filter) do
      opts = [custom_filters: Filters, strict_filters: true]

      assert Compiled.apply1(name, "hi", @loc, opts) ===
               StandardFilter.apply(name, ["hi"], @loc, opts)
    end
  end

  test "ordinary filter modules keep their public names and diagnostics" do
    assert {:ok, 42} = StandardFilter.apply("__helper__", [42], @loc, custom_filters: Filters)

    assert {:error, %WrongFilterArityError{filter: :zero, expected_arity: 0}} =
             StandardFilter.apply("zero", [42], @loc, custom_filters: Filters)
  end

  test "a wrapper requires a custom module" do
    assert_raise ArgumentError, ~r/requires a :custom module/, fn ->
      Code.compile_string("defmodule BadCompiledFilters do use Solid.CompiledFilters end")
    end
  end

  test "a compiled module works in outputs, assignments and conditions" do
    template =
      Solid.parse!(
        """
        {%- assign x = s | upcase | wrap: left: '<', right: '>' -%}
        {%- if s | upcase == 'override:a' -%}{{ x | escape }}{%- endif -%}
        {{- s | pack: "b", "c", "d", "e" -}}
        """,
        filters_in_conditional_tags: true
      )

    for mod <- [Filters, Compiled], strict <- [true, false] do
      assert {:ok, out, []} =
               Solid.render(template, %{"s" => "a"}, custom_filters: mod, strict_filters: strict)

      assert IO.iodata_to_binary(out) == "&lt;override:a&gt;a|b|c|d|e"
    end
  end

  test "a filter name in a template never creates an atom" do
    name = "unknown_filter_#{System.unique_integer([:positive])}"
    template = Solid.parse!("{{ 'x' | #{name} }}")

    for mod <- [StandardFilter, Filters, Compiled] do
      assert {:error, [%Solid.UndefinedFilterError{filter: ^name}], ["x"]} =
               Solid.render(template, %{}, custom_filters: mod, strict_filters: true)
    end

    assert_raise ArgumentError, fn -> String.to_existing_atom(name) end
  end
end
