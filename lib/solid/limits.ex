defmodule Solid.Limits do
  @moduledoc false
  # Limits shared by parsing and rendering. This module depends on nothing, so
  # the modules that read it at compile time don't recompile with the rest

  # How many levels blocks can nest when parsing, and partials and loops when
  # rendering
  def max_depth, do: 100
end
