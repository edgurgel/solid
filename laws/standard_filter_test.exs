defmodule Solid.Laws.StandardFilterTest do
  use ExUnit.Case, async: true
  use Lynx.Case

  import Solid.Laws.Cutoffs
  alias Solid.StandardFilter

  # Laws over Solid's list filters. Each group verifies on its own, so one
  # unfinished proof does not block the others. See LYNX.md for status.
  #
  # Domain note: `is_list/1` is also true for improper lists such as `[1 | 2]`,
  # where `List.flatten/1` and `length/1` raise. Laws that flatten require
  # `is_list(List.flatten(list))`, which holds only when every nested list is
  # proper (a requires: that raises excludes the input).

  laws "size of lists" do
    only_list_enumerables()
    no_error_formatting()
    # Lists never take the binary clause
    cutoff &String.length/1

    law size_is_length(list),
      requires: is_list(list) and is_integer(length(list)),
      expects: StandardFilter.size(list) === length(list),
      proof: ~LEAN"""
      refine ⟨0, fun depth _ => ?_⟩
      cases list <;> simp [«size_is_length:requires/1», Erlang.erlang.«is_list/1»] at requires
      case nil =>
        simp [Lynx.apply, «size_is_length:ensures/1», Elixir.Solid.StandardFilter.«size/1»,
          Elixir.Enum.«count/1», Erlang.erlang.«is_list/1», Erlang.erlang.«is_map/1»,
          Erlang.erlang.«not/1», Erlang.erlang.«length/1», Lynx.Except.andAlso,
          Lynx.Except.orElse]
      case cons head tail =>
        cases length_eq : Erlang.erlang.«length/1» (.cons head tail) <;>
          simp [length_eq] at requires
        simp [Lynx.apply, «size_is_length:ensures/1», Elixir.Solid.StandardFilter.«size/1»,
          Elixir.Enum.«count/1», Erlang.erlang.«is_list/1», Erlang.erlang.«is_map/1»,
          Erlang.erlang.«not/1», length_eq, Lynx.Except.andAlso, Lynx.Except.orElse]
      """
  end

  laws "reverse" do
    only_list_enumerables()
    no_error_formatting()

    law reverse_involution(list),
      requires: is_list(list) and is_list(List.flatten(list)),
      expects: StandardFilter.reverse(StandardFilter.reverse(list)) === List.flatten(list),
      proof: ~LEAN"sorry"
  end

  laws "compact" do
    only_list_enumerables()
    no_error_formatting()
    # Without a property, items are never inspected
    cutoff &StandardFilter.fetch_property/2

    law compact_removes_nils(list),
      requires: is_list(list) and is_list(List.flatten(list)),
      expects: nil not in StandardFilter.compact(list),
      proof: ~LEAN"sorry"

    law compact_idempotent(list),
      requires: is_list(list) and is_list(List.flatten(list)),
      expects:
        StandardFilter.compact(StandardFilter.compact(list)) === StandardFilter.compact(list),
      proof: ~LEAN"sorry"
  end

  laws "uniq" do
    only_list_enumerables()
    no_error_formatting()
    # Without a property, items are never inspected
    cutoff &StandardFilter.fetch_property/2

    law uniq_idempotent(list),
      requires: is_list(list) and is_list(List.flatten(list)),
      expects: StandardFilter.uniq(StandardFilter.uniq(list)) === StandardFilter.uniq(list),
      proof: ~LEAN"sorry"
  end
end
