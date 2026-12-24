defmodule Solid.Range do
  @moduledoc """
  Range representation

  (first..last)
  (1..5)
  """
  alias Solid.Parser.Loc

  alias Solid.{Argument, Lexer}

  @type t :: %__MODULE__{
          loc: Loc.t(),
          start: Argument.t(),
          finish: Argument.t()
        }

  @enforce_keys [:loc, :start, :finish]
  defstruct [:loc, :start, :finish]

  defimpl String.Chars do
    def to_string(range) do
      "(#{range.start}..#{range.finish})"
    end
  end

  @spec parse(Lexer.tokens()) :: {:ok, t, Lexer.tokens()} | {:error, binary, Lexer.loc()}
  def parse(tokens) do
    case Argument.parse(tokens) do
      {:ok, %__MODULE__{} = range, rest} -> {:ok, range, rest}
      _ -> {:error, "Range expected", Solid.Parser.meta_head(tokens)}
    end
  end
end
