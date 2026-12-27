defmodule Solid.BundleTest do
  use ExUnit.Case, async: true

  alias Solid.Bundle
  alias Solid.FileSystem.Prepared

  describe "build/2 and indexing" do
    test "parses entries once, wraps in Prepared, and builds exact and extension aliases" do
      templates = %{
        "partials/card.liquid" => "<div>{{ title }}</div>",
        "header" => "<header>{{ name }}</header>",
        "assets/style.css" => "body { color: red; }"
      }

      assert {:ok, %Bundle{} = bundle} = Bundle.build(templates)
      assert Bundle.size(bundle) == 3
      assert tuple_size(bundle.by_index) == 3
      assert map_size(bundle.entries) == 3
      assert bundle.grammar == Solid.FileSystem.grammar([])
      assert bundle.default_extension == ".liquid"
      assert is_binary(bundle.digest) and byte_size(bundle.digest) == 64

      # Exact lookup and extension alias both resolve to the same entry and index
      assert {:ok, idx_card} = Bundle.fetch_index(bundle, "partials/card.liquid")
      assert {:ok, ^idx_card} = Bundle.fetch_index(bundle, "partials/card")
      assert {:ok, %Prepared{} = card} = Bundle.fetch(bundle, "partials/card")
      assert card === Bundle.get_by_index(bundle, idx_card)
      assert card === bundle.entries["partials/card.liquid"]
      assert card.source == "<div>{{ title }}</div>"
      assert card.grammar == nil
      assert {:ok, %Solid.Template{} = card_tpl} = card.parsed
      assert {:ok, _} = card.result
      assert {:ok, ^card_tpl} = Bundle.template(bundle, "partials/card")

      # Extensionless template gets .liquid alias
      assert {:ok, idx_header} = Bundle.fetch_index(bundle, "header")
      assert {:ok, ^idx_header} = Bundle.fetch_index(bundle, "header.liquid")

      # Non-default extension does not gain a .liquid alias
      assert {:ok, _} = Bundle.fetch(bundle, "assets/style.css")
      assert :error = Bundle.fetch(bundle, "assets/style.css.liquid")
      assert :error = Bundle.fetch(bundle, "assets/style")

      # Out-of-bounds index and missing names
      assert Bundle.get_by_index(bundle, -1) == nil
      assert Bundle.get_by_index(bundle, 3) == nil
      assert Bundle.get_by_index(bundle, :bad) == nil
      assert :error = Bundle.fetch(bundle, "missing")
      assert :error = Bundle.fetch_index(bundle, "missing")
      assert {:error, :not_found} = Bundle.template(bundle, "missing")
    end

    test "exact name always wins over extension alias" do
      templates = %{
        "item" => "exact",
        "item.liquid" => "with_ext"
      }

      assert {:ok, bundle} = Bundle.build(templates)
      assert {:ok, idx_exact} = Bundle.fetch_index(bundle, "item")
      assert {:ok, idx_ext} = Bundle.fetch_index(bundle, "item.liquid")
      refute idx_exact == idx_ext
      assert Bundle.get_by_index(bundle, idx_exact).source == "exact"
      assert Bundle.get_by_index(bundle, idx_ext).source == "with_ext"
    end

    test "disabling default_extension turns off aliasing" do
      assert {:ok, bundle} =
               Bundle.build(%{"a.liquid" => "hi", "b" => "yo"}, default_extension: nil)

      assert bundle.default_extension == ""
      assert {:ok, _} = Bundle.fetch(bundle, "a.liquid")
      assert :error = Bundle.fetch(bundle, "a")
      assert {:ok, _} = Bundle.fetch(bundle, "b")
      assert :error = Bundle.fetch(bundle, "b.liquid")
    end

    test "custom default_extension aliases cleanly" do
      assert {:ok, bundle} = Bundle.build(%{"card.html" => "hi"}, default_extension: ".html")
      assert {:ok, idx} = Bundle.fetch_index(bundle, "card.html")
      assert {:ok, ^idx} = Bundle.fetch_index(bundle, "card")
    end

    test "computes deterministic length-prefixed SHA-256 digest and accepts explicit digest" do
      {:ok, b1} = Bundle.build(%{"a" => "1", "b" => "2"})
      {:ok, b2} = Bundle.build([{"b", "2"}, {"a", "1"}])
      assert b1.digest == b2.digest

      {:ok, b3} = Bundle.build(%{"a" => "12", "b" => ""})
      {:ok, b4} = Bundle.build(%{"a" => "1", "b" => "2"})
      refute b3.digest == b4.digest

      # Boundary collision check: {"a", "bc"} vs {"ab", "c"}
      refute Bundle.compute_digest([{"a", "bc"}]) == Bundle.compute_digest([{"ab", "c"}])

      {:ok, b5} = Bundle.build(%{"a" => "1"}, digest: "custom-digest")
      assert b5.digest == "custom-digest"
    end

    test "records parse errors inside Prepared by default and fails on strict: true" do
      templates = %{
        "good.liquid" => "ok {{ x }}",
        "bad.liquid" => "{% if unclosed %}"
      }

      assert {:ok, bundle} = Bundle.build(templates)
      assert {:ok, %Solid.Template{}} = Bundle.template(bundle, "good")
      assert {:error, %Solid.TemplateError{}} = Bundle.template(bundle, "bad")
      assert {:ok, bad_prepared} = Bundle.fetch(bundle, "bad.liquid")
      assert bad_prepared.result === bad_prepared.parsed

      assert {:error, [{"bad.liquid", %Solid.TemplateError{}}]} =
               Bundle.build(templates, strict: true)

      assert_raise ArgumentError, ~r/failed to build Solid.Bundle/, fn ->
        Bundle.build!(templates, strict: true)
      end
    end

    test "applies transform callback and recompiles render plan" do
      transform = fn name, %Solid.Template{} = template ->
        assert name == "greeting.liquid"

        rewritten =
          Enum.map(template.parsed_template, fn
            %Solid.Text{text: text} = node -> %{node | text: String.replace(text, "OLD", "NEW")}
            other -> other
          end)

        %{template | parsed_template: rewritten}
      end

      assert {:ok, bundle} =
               Bundle.build(%{"greeting.liquid" => "OLD {{ who | upcase }}"},
                 transform: transform
               )

      assert {:ok, tpl} = Bundle.template(bundle, "greeting")
      assert IO.iodata_to_binary(Solid.render!(tpl, %{"who" => "world"})) == "NEW WORLD"

      # Transform can also turn a single static text into something else and vice versa
      static_transform = fn _name, tpl ->
        %{
          tpl
          | parsed_template: [
              %Solid.Text{text: "STATIC", loc: %Solid.Parser.Loc{line: 1, column: 1}}
            ]
        }
      end

      assert {:ok, static_bundle} =
               Bundle.build(%{"x" => "{{ who }}"}, transform: static_transform)

      assert {:ok, static_tpl} = Bundle.template(static_bundle, "x")
      assert static_tpl.plan == nil
      assert IO.iodata_to_binary(Solid.render!(static_tpl, %{"who" => "ignored"})) == "STATIC"
    end

    test "forwards grammar/parse options and isolates bundle options" do
      opts = [filters_in_conditional_tags: true]
      {:ok, bundle} = Bundle.build(%{"t.liquid" => "hi"}, opts)
      assert bundle.grammar == Solid.FileSystem.grammar(opts)
    end

    test "rejects invalid options and non-binary template names or sources" do
      assert_raise ArgumentError, fn -> Bundle.build(%{"a" => "b"}, transform: :nope) end
      assert_raise ArgumentError, fn -> Bundle.build(%{"a" => "b"}, digest: 123) end
      assert_raise ArgumentError, fn -> Bundle.build(%{"a" => "b"}, default_extension: 123) end
      assert_raise ArgumentError, fn -> Bundle.build(%{atom_key: "b"}) end
      assert_raise ArgumentError, fn -> Bundle.build(%{"a" => :not_binary}) end

      assert_raise ArgumentError, fn ->
        Bundle.build(%{"a" => "b"}, transform: fn _, _ -> :not_a_template end)
      end
    end

    test "does not create dynamic atoms from template names or contents" do
      # Warm up lazy module loading before checking the atom table.
      {:ok, _} = Bundle.build(%{"warm.liquid" => "{{ warm_var }}"})
      unique = "no_atom_bundle_#{System.unique_integer([:positive])}_#{:rand.uniform(999_999)}"

      {:ok, bundle} =
        Bundle.build(%{
          "#{unique}.liquid" => "{{ #{unique}_var }}"
        })

      assert {:ok, _} = Bundle.fetch(bundle, unique)
      assert {:ok, _} = Bundle.fetch(bundle, "#{unique}.liquid")
      assert_raise ArgumentError, fn -> String.to_existing_atom(unique) end
      assert_raise ArgumentError, fn -> String.to_existing_atom("#{unique}_var") end
    end
  end

  describe "Solid.FileSystem behaviour" do
    test "renders nested partials by alias, forwarding explicit arguments" do
      bundle =
        Bundle.build!(%{
          "outer.liquid" => "[{% render 'inner', val: name %}]",
          "inner.liquid" => "{{ val | upcase }}{{ name }}"
        })

      opts = [file_system: {Bundle, bundle}]
      page = Solid.parse!("{% render 'outer', name: name %}")
      assert {:ok, output, []} = Solid.render(page, %{"name" => "ada"}, opts)
      assert IO.iodata_to_binary(output) == "[ADA]"

      assert {:error, %Solid.FileSystem.Error{reason: "No such template 'missing'"}} =
               Bundle.read_template_file("missing", bundle)

      assert {:ok, _, [%Solid.FileSystem.Error{}]} =
               Solid.render(Solid.parse!("{% render 'missing' %}"), %{}, opts)
    end

    test "repeated names keep the last source and do not leave unreachable indices" do
      bundle = Bundle.build!([{"x", "old"}, {"x", "new"}])
      assert Bundle.size(bundle) == 1
      assert Bundle.get_by_index(bundle, 0).source == "new"
      assert bundle.digest == Bundle.compute_digest([{"x", "new"}])
    end

    test "transforms apply to partial plans as well as root templates" do
      bundle =
        Bundle.build!(%{"row" => "old {{ x }}"},
          transform: fn _name, template ->
            [text, object] = template.parsed_template
            %{template | parsed_template: [%{text | text: "new "}, object]}
          end
        )

      page = Solid.parse!("{% render 'row', x: 'value' %}")

      for strict <- [true, false] do
        assert {:ok, [[["new ", "value"]]], []} =
                 Solid.render(page, %{}, file_system: {Bundle, bundle}, strict_variables: strict)
      end
    end
  end
end

defmodule Solid.BundlePersistentStoreTest do
  # Modifies global :persistent_term registry state.
  use ExUnit.Case, async: false

  alias Solid.Bundle

  setup do
    prefix = "test_bundle_#{System.unique_integer([:positive])}_"

    track = fn key ->
      on_exit(fn -> Bundle.retire_persistent(key) end)
      key
    end

    {:ok, prefix: prefix, track: track}
  end

  test "put, get, get_or_build, update, retire, and evict_oldest", %{prefix: prefix, track: track} do
    k1 = track.(prefix <> "1")
    k2 = track.(prefix <> "2")
    k3 = track.(prefix <> "3")
    k4 = track.(prefix <> "4")

    b1 = Bundle.build!(%{"a.liquid" => "1"})
    b2 = Bundle.build!(%{"a.liquid" => "2"})
    b3 = Bundle.build!(%{"a.liquid" => "3"})
    b4 = Bundle.build!(%{"a.liquid" => "4"})

    assert Bundle.persistent_count() == 0

    assert Bundle.get_persistent(k1) == nil
    assert :ok = Bundle.put_persistent(k1, b1, max_bundles: 3)
    assert Bundle.get_persistent(k1) === b1
    assert Bundle.persistent_count() == 1

    # get_or_build hits cache without calling builder
    assert {:ok, ^b1} =
             Bundle.get_or_build_persistent(k1, fn -> flunk("builder should not run") end,
               max_bundles: 3
             )

    # get_or_build propagates errors without storing
    k_err = prefix <> "err"

    assert {:error, :boom} =
             Bundle.get_or_build_persistent(k_err, fn -> {:error, :boom} end, max_bundles: 3)

    assert Bundle.get_persistent(k_err) == nil
    assert Bundle.persistent_count() == 1

    # get_or_build accepts a template map
    assert {:ok, built} =
             Bundle.get_or_build_persistent(k2, %{"a.liquid" => "2"}, max_bundles: 3)

    assert built.digest == b2.digest
    assert Bundle.persistent_count() == 2

    assert :ok = Bundle.put_persistent(k3, b3, max_bundles: 3)
    assert Bundle.persistent_count() == 3

    # Updating k1 refreshes its age so k2 becomes the oldest
    b1_v2 = Bundle.build!(%{"a.liquid" => "1v2"})
    assert :ok = Bundle.put_persistent(k1, b1_v2, max_bundles: 3)
    assert Bundle.get_persistent(k1) === b1_v2
    assert Bundle.persistent_count() == 3

    # Inserting k4 with max_bundles: 3 evicts k2 (the oldest)
    assert :ok = Bundle.put_persistent(k4, b4, max_bundles: 3)
    assert Bundle.persistent_count() == 3
    assert Bundle.get_persistent(k2) == nil
    assert Bundle.get_persistent(k3) === b3
    assert Bundle.get_persistent(k1) === b1_v2
    assert Bundle.get_persistent(k4) === b4

    # Explicit evict_oldest removes oldest first
    assert [^k3] = Bundle.evict_oldest(1)
    assert Bundle.get_persistent(k3) == nil
    assert Bundle.persistent_count() == 2
    assert [] = Bundle.evict_oldest(0)

    # retire_persistent is idempotent
    assert :ok = Bundle.retire_persistent(k1)
    assert :ok = Bundle.retire_persistent(k1)
    assert Bundle.get_persistent(k1) == nil
    assert Bundle.persistent_count() == 1
  end

  test "supports batched eviction when max_bundles is exceeded", %{prefix: prefix, track: track} do
    keys = for i <- 1..5, do: track.(prefix <> "batch_#{i}")

    for key <- Enum.take(keys, 4) do
      assert :ok = Bundle.put_persistent(key, Bundle.build!(%{"x" => key}), max_bundles: 4)
    end

    assert Bundle.persistent_count() == 4

    # Inserting the 5th with evict_batch: 2 evicts the 2 oldest entries at once.
    assert :ok =
             Bundle.put_persistent(List.last(keys), Bundle.build!(%{"x" => "5"}),
               max_bundles: 4,
               evict_batch: 2
             )

    assert Bundle.persistent_count() == 3
    assert Bundle.get_persistent(Enum.at(keys, 0)) == nil
    assert Bundle.get_persistent(Enum.at(keys, 1)) == nil
    assert Bundle.get_persistent(Enum.at(keys, 2)) != nil
    assert Bundle.get_persistent(Enum.at(keys, 3)) != nil
    assert Bundle.get_persistent(Enum.at(keys, 4)) != nil
  end

  test "survives caller process exit and concurrent get_or_build_persistent", %{
    prefix: prefix,
    track: track
  } do
    key = track.(prefix <> "shared")

    Task.async(fn ->
      Bundle.put_persistent(key, Bundle.build!(%{"x" => "from_dead_proc"}))
    end)
    |> Task.await()

    assert %Bundle{} = Bundle.get_persistent(key)
    key_race = track.(prefix <> "race")
    parent = self()

    tasks =
      for index <- 1..4 do
        Task.async(fn ->
          Bundle.get_or_build_persistent(key_race, fn ->
            send(parent, {:building, self()})

            receive do
              :go -> Bundle.build!(%{"x" => Integer.to_string(index)})
            end
          end)
        end)
      end

    for %{pid: pid} <- tasks, do: assert_receive({:building, ^pid}, 1_000)
    for %{pid: pid} <- tasks, do: send(pid, :go)
    [{:ok, first} | rest] = Enum.map(tasks, &Task.await/1)
    assert Enum.all?(rest, fn {:ok, b} -> b === first end)
    assert Bundle.get_persistent(key_race) === first
    assert Bundle.persistent_count() == 2
  end

  test "a restarted writer recovers insertion order", %{prefix: prefix, track: track} do
    k1 = track.(prefix <> "older")
    k2 = track.(prefix <> "newer")
    bundle = Bundle.build!(%{"x" => "data"})
    :ok = Bundle.put_persistent(k1, bundle)
    :ok = Bundle.put_persistent(k2, bundle)
    GenServer.stop(Solid.Bundle.Store)
    assert Bundle.get_persistent(k1) == bundle
    assert Bundle.persistent_count() == 2
    assert [^k1] = Bundle.evict_oldest()
    assert Bundle.get_persistent(k2) == bundle
  end

  test "validates max_bundles and evict_batch options", %{prefix: prefix} do
    bundle = Bundle.build!(%{"a" => "1"})

    assert_raise ArgumentError, fn ->
      Bundle.put_persistent(prefix <> "bad_max", bundle, max_bundles: 0)
    end

    assert_raise ArgumentError, fn ->
      Bundle.put_persistent(prefix <> "bad_batch", bundle, evict_batch: 0)
    end
  end
end
