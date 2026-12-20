defmodule Solid.GoldenLiquidTest do
  @moduledoc """
  The Golden Liquid conformance suite, one test per case.

  Run only this suite with `mix test --only golden`, and update it with
  `mix golden.update`. See `Solid.GoldenLiquid` and `test/golden_liquid/skips.exs`.
  """
  use ExUnit.Case, async: true

  alias Solid.GoldenLiquid

  @moduletag :golden

  @external_resource GoldenLiquid.suite_file()
  @external_resource GoldenLiquid.skips_file()

  @cases GoldenLiquid.cases()
  @skips GoldenLiquid.skips()
  @names MapSet.new(@cases, & &1["name"])

  for golden <- @cases do
    with {:skip, reason} <- GoldenLiquid.skip(golden, @names, @skips) do
      @tag skip: reason
    end

    @tag golden: golden["name"]
    test golden["name"] do
      case GoldenLiquid.run(unquote(Macro.escape(golden))) do
        :pass -> :ok
        {:fail, description} -> flunk(description)
      end
    end
  end

  test "every case in skips.exs is in the suite" do
    assert Enum.reject(Map.keys(@skips.cases), &MapSet.member?(@names, &1)) == []
  end

  test "every tag in skips.exs is in the suite" do
    tags = @cases |> Enum.flat_map(&(&1["tags"] || [])) |> MapSet.new()
    assert Enum.reject(Map.keys(@skips.tags), &MapSet.member?(tags, &1)) == []
  end
end
