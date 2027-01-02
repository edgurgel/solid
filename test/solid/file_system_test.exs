defmodule Solid.FileSystemTest do
  use ExUnit.Case, async: true

  alias Solid.FileSystem.Error

  describe "Error.message/1" do
    test "is the reason" do
      assert Exception.message(%Error{reason: "No such template 'x'"}) == "No such template 'x'"
    end

    test "inspects a reason that is not a string" do
      assert Exception.message(%Error{reason: :enoent}) == ":enoent"
    end

    test "is the reason for an error from the render tag" do
      fs = Solid.LocalFileSystem.new("/nonexistent")

      {:ok, _result, [error]} =
        "{% render 'missing' %}"
        |> Solid.parse!()
        |> Solid.render(%{}, file_system: {Solid.LocalFileSystem, fs})

      assert Exception.message(error) == "No such template 'missing'"
    end

    test "is the reason in the message render! raises" do
      # A file system error alone doesn't raise. An undefined variable under
      # strict_variables does, and the message lists every error
      error =
        assert_raise Solid.RenderError, fn ->
          "{{ undefined }}{% render 'missing' %}"
          |> Solid.parse!()
          |> Solid.render!(%{}, strict_variables: true)
        end

      assert error |> Exception.message() |> String.split("\n") |> List.last() ==
               "This solid context does not allow includes."
    end
  end
end
