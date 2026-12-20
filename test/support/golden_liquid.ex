defmodule Solid.GoldenLiquid do
  @moduledoc """
  Runs the Golden Liquid conformance suite (`test/golden_liquid`).

  Each case renders `template` with `data`, and `templates` as the file system.
  A case passes when the output is `result` (or one of `results`), or, when the
  case is `invalid`, when Solid reports a parse or render error.

  Skipped cases are listed in `test/golden_liquid/skips.exs`, by tag or by name.
  See `skip/3` for how they are matched.
  """

  @dir "test/golden_liquid"
  @suite_file Path.join(@dir, "golden_liquid.json")
  @skips_file Path.join(@dir, "skips.exs")

  def suite_file, do: @suite_file
  def skips_file, do: @skips_file

  def cases, do: @suite_file |> File.read!() |> Jason.decode!() |> Map.fetch!("tests")

  def skips do
    {skips, _binding} = Code.eval_file(@skips_file)
    skips
  end

  defmodule FileSystem do
    @moduledoc false
    @behaviour Solid.FileSystem

    @impl true
    def read_template_file(name, templates) do
      case Map.fetch(templates, name) do
        {:ok, template} -> {:ok, template}
        :error -> {:error, %Solid.FileSystem.Error{reason: "template not found: #{name}"}}
      end
    end
  end

  @doc """
  How a case is treated, given every case name in the suite:

    * `{:skip, reason}` - not run. A case with a tag listed under `tags`, a
      case listed under `cases`, or a lax case with a twin named
      `"<name>, strict2"`: Solid follows the strict one
    * `:run` - must pass
  """
  def skip(test, names, skips) do
    tag = Enum.find(test["tags"] || [], &Map.has_key?(skips.tags, &1))

    cond do
      tag ->
        {:skip, "#{tag}: #{skips.tags[tag]}"}

      reason = skips.cases[test["name"]] ->
        {:skip, reason}

      MapSet.member?(names, test["name"] <> ", strict2") ->
        {:skip, "Solid parses strictly, see \"#{test["name"]}, strict2\""}

      true ->
        :run
    end
  end

  @doc "Renders a case: `:pass` or `{:fail, description}`"
  def run(test) do
    got = render(test)

    if pass?(test, got) do
      :pass
    else
      {:fail, describe(test, got)}
    end
  end

  defp render(test) do
    opts = [file_system: {FileSystem, test["templates"] || %{}}]

    with {:ok, template} <- Solid.parse(test["template"]) do
      case Solid.render(template, test["data"] || %{}, opts) do
        {:ok, output, []} -> {:ok, IO.iodata_to_binary(output)}
        {:ok, output, errors} -> {:ok_with_errors, IO.iodata_to_binary(output), errors}
        {:error, errors, _output} -> {:error, errors}
      end
    end
  rescue
    exception -> {:crash, Exception.format(:error, exception, __STACKTRACE__)}
  end

  # A render that reports errors and keeps going counts as an error for an
  # invalid case, and is compared by its output otherwise
  defp pass?(%{"invalid" => true}, {:error, _}), do: true
  defp pass?(%{"invalid" => true}, {:ok_with_errors, _, _}), do: true
  defp pass?(%{"invalid" => true}, _got), do: false
  defp pass?(test, {:ok, output}), do: output in expected(test)
  defp pass?(test, {:ok_with_errors, output, _}), do: output in expected(test)
  defp pass?(_test, _got), do: false

  defp expected(%{"results" => results}), do: results
  defp expected(%{"result" => result}), do: [result]

  defp describe(test, got) do
    expected =
      if test["invalid"], do: "an error", else: Enum.map_join(expected(test), " or ", &inspect/1)

    """
    template: #{inspect(test["template"])}
    data:     #{inspect(test["data"] || %{})}
    expected: #{expected}
    got:      #{describe_got(got)}
    """
  end

  defp describe_got({:ok, output}), do: inspect(output)

  defp describe_got({:ok_with_errors, output, errors}),
    do: "#{inspect(output)} with errors #{inspect(errors)}"

  defp describe_got({:error, errors}), do: "error #{inspect(errors)}"
  defp describe_got({:crash, stacktrace}), do: "crash\n" <> stacktrace
end
