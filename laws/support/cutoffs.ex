defmodule Solid.Laws.Cutoffs do
  @moduledoc """
  Cutoffs shared by Solid's law groups. Call inside a `laws` block after
  `import Solid.Laws.Cutoffs`.

  A cutoff replaces a function with one that never returns, so a wrong cutoff
  makes the proof fail instead of passing: each group here must be unreachable
  for the inputs the law allows.
  """

  # Every consolidated Enumerable implementation except List
  @non_list_enumerables [
    Date.Range,
    File.Stream,
    Function,
    GenEvent.Stream,
    HashDict,
    HashSet,
    IO.Stream,
    Map,
    MapSet,
    Range,
    Stream
  ]

  @doc """
  Enumerables other than lists. Consolidated `Enumerable` dispatches to every
  implementation: `File.Stream`/`IO.Stream` call back into `Enum` (a cyclic
  module call Lynx rejects), and ranges, streams and sets fold in ways whose
  termination Lean cannot infer. Use when the law only enumerates lists.
  """
  defmacro only_list_enumerables do
    impl_cutoffs =
      for impl <- @non_list_enumerables,
          {fun, arity} <- [count: 1, member?: 2, slice: 1, reduce: 3] do
        module = Module.concat(Enumerable, impl)

        quote do
          cutoff &(unquote(module).unquote(fun) / unquote(arity))
        end
      end

    quote do
      unquote_splicing(impl_cutoffs)
      # Range -> list conversions
      cutoff &Enum.map_range/4
      cutoff &Enum.reduce_range/5
      cutoff &:lists.seq/2
      cutoff &:lists.seq/3
      cutoff &Protocol.UndefinedError.exception/1
    end
  end

  @doc "Error formatting, for laws whose inputs never raise."
  defmacro no_error_formatting do
    quote do
      cutoff &ArgumentError.exception/1
      cutoff &Kernel.inspect/1
      cutoff &:elixir_erl_pass.no_parens_remote/2
    end
  end
end
