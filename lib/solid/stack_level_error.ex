defmodule Solid.StackLevelError do
  @moduledoc """
  Scopes are nested too deep while rendering: a partial that renders itself
  without end, or `for` loops and partials nested more than 100 levels.
  """
  @type t :: %__MODULE__{}
  defexception [:loc]

  @impl true
  def message(%{loc: loc}), do: "Liquid error (line #{loc.line}): Nesting too deep"
end
