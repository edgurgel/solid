Code.require_file("../../bench/support.exs", __DIR__)

defmodule Solid.BenchmarkFixturesTest do
  use ExUnit.Case, async: true

  for fixture <- ~w(002 004 005) do
    @fixture fixture

    test "benchmark fixture #{@fixture} renders the complete page" do
      dir = Path.expand("../../bench/fixtures/#{@fixture}", __DIR__)
      templates = Path.join(dir, "templates")
      data = dir |> Path.join("data.json") |> File.read!() |> Jason.decode!()
      page = templates |> Path.join("index.liquid") |> File.read!() |> Solid.parse!()

      assert {:ok, output, []} =
               Solid.render(page, data, Bench.FileSystem.options(templates, "disk"))

      assert {:ok, ^output, []} =
               Solid.render(
                 %{page | plan: nil},
                 data,
                 Bench.FileSystem.options(templates, "memory")
               )

      for mode <- ["memory", "cached", "prepared", "bundle"] do
        opts = Bench.FileSystem.options(templates, mode)
        assert {:ok, ^output, []} = Solid.render(page, data, opts)
      end

      expected = File.read!(Path.join(dir, "expected_result.txt"))
      assert IO.iodata_to_binary(output) == reference(@fixture, expected)
    end
  end

  @tag :tmp_dir
  test "memory mode reads the snapshot, supports nested names and never falls back to disk", %{
    tmp_dir: root
  } do
    File.mkdir!(Path.join(root, "shop"))
    path = Path.join(root, "shop/card.liquid")
    File.write!(path, "Hello {{ name }}")
    opts = Bench.FileSystem.options(root, "memory")
    refute Keyword.has_key?(opts, :cache_module)

    File.write!(path, "changed")
    File.write!(Path.join(root, "later.liquid"), "added")

    page =
      Solid.parse!(
        "{% render 'shop/card', name: name %}|{% render 'shop/card.liquid', name: 'Bob' %}"
      )

    output = Solid.render!(page, %{"name" => "Ana"}, opts)
    assert IO.iodata_to_binary(output) == "Hello Ana|Hello Bob"

    assert {:ok, _, [%Solid.FileSystem.Error{reason: "No such template 'later.liquid'"}]} =
             Solid.render(Solid.parse!("{% render 'later' %}"), %{}, opts)
  end

  @tag :tmp_dir
  test "comparison batches render cached partials with fresh data", %{tmp_dir: root} do
    File.write!(Path.join(root, "welcome.liquid"), "Welcome {{ name }}")
    opts = Bench.FileSystem.options(root, "cached")
    assert opts[:cache_module] == Bench.PartialCache

    for name <- ~w(Ana Bob), metric <- [:render, :parse, :total] do
      fixture = {"{% render 'welcome', name: name %}", %{"name" => name}, opts, metric}
      assert {:ok, {:ok, output, []}, time} = Bench.Compare.batch(fixture, 2)
      assert time >= 0
      assert IO.iodata_to_binary(output) == "Welcome " <> name
    end
  end

  # The upstream HTML snapshots have a final newline absent from the source
  # and were recorded in 2025. The templates use "now" for the copyright year.
  defp reference("002", expected) do
    expected
    |> String.replace("&copy; 2025 ", "&copy; #{Date.utc_today().year} ")
    |> String.replace_suffix("</html>\n", "</html>")
  end

  defp reference(_, expected), do: expected
end
