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
      ensures: StandardFilter.size(list) === length(list),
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
    postlude "postlude/reverse"

    # flatten/1 succeeds only on proper lists and returns a flat one, which
    # flatten/1 leaves alone; Enum.reverse/1 on a proper list is List.reverse.
    law reverse_involution(list),
      requires: is_list(list) and is_list(List.flatten(list)),
      ensures: StandardFilter.reverse(StandardFilter.reverse(list)) === List.flatten(list),
      proof: ~LEAN"""
      refine ⟨0, fun depth _ => ?_⟩
      simp [«reverse_involution:requires/1», Lynx.Except.andAlso] at requires
      have isl : Erlang.erlang.«is_list/1» list = .ok Lynx.Term.true := by
        cases list <;> simp [Erlang.erlang.«is_list/1», Lynx.Term.true, Lynx.Term.false] at requires ⊢
      cases hf : Erlang.lists.«flatten/1» list with
      | error e => simp [isl, Lynx.Term.true, Elixir.List.«flatten/1», hf] at requires
      | ok F =>
        obtain ⟨zs, rfl, flat⟩ := Solid.Laws.Lists.flatten_list_nil list F hf
        have flat_rev := Solid.Laws.Lists.flatten_flat zs.reverse (by simpa using flat)
        simp [Lynx.apply, «reverse_involution:ensures/1», Elixir.Solid.StandardFilter.«reverse/1»,
          Elixir.Solid.StandardFilter.«to_enum/1», isl, Elixir.List.«flatten/1», hf, Lynx.Term.true,
          Solid.Laws.Lists.enum_reverse_list, flat_rev]
      """
  end

  laws "compact" do
    only_list_enumerables()
    no_error_formatting()
    # Without a property, items are never inspected
    cutoff &StandardFilter.fetch_property/2
    postlude "postlude/compact"

    # compact/1 on a list is List.filter over the flattened list (see Compact.lean).
    law compact_removes_nils(list),
      requires: is_list(list) and is_list(List.flatten(list)),
      ensures: nil not in StandardFilter.compact(list),
      proof: ~LEAN"""
      refine ⟨0, fun depth _ => ?_⟩
      simp [«compact_removes_nils:requires/1», Lynx.Except.andAlso] at requires
      have isl : Erlang.erlang.«is_list/1» list = .ok Lynx.Term.true := by
        cases list <;> simp [Erlang.erlang.«is_list/1», Lynx.Term.true, Lynx.Term.false] at requires ⊢
      cases hf : Erlang.lists.«flatten/1» list with
      | error e => simp [isl, Lynx.Term.true, Elixir.List.«flatten/1», hf] at requires
      | ok F =>
        obtain ⟨zs, rfl, -⟩ := Solid.Laws.Lists.flatten_list_nil list F hf
        have none : ∀ y ∈ zs.filter Solid.Laws.Compact.NotNil, Solid.Laws.Compact.NotNil y = true := by
          intro y m; exact (List.mem_filter.1 m).2
        simp [«compact_removes_nils:ensures/1», Elixir.Solid.StandardFilter.«compact/1»,
          Elixir.Solid.StandardFilter.«compact/2», Solid.Laws.Compact.to_array_list _ list zs isl hf,
          Elixir.Enum.«reject/2», Lynx.Term.true,
          Solid.Laws.Compact.reject_compact, Elixir.Enum.«__in__/2»,
          Solid.Laws.Compact.member_nil_filtered _ none, Erlang.erlang.«not/1», Lynx.Term.false]
      """

    law compact_idempotent(list),
      requires: is_list(list) and is_list(List.flatten(list)),
      ensures:
        StandardFilter.compact(StandardFilter.compact(list)) === StandardFilter.compact(list),
      proof: ~LEAN"""
      refine ⟨0, fun depth _ => ?_⟩
      simp [«compact_idempotent:requires/1», Lynx.Except.andAlso] at requires
      have isl : Erlang.erlang.«is_list/1» list = .ok Lynx.Term.true := by
        cases list <;> simp [Erlang.erlang.«is_list/1», Lynx.Term.true, Lynx.Term.false] at requires ⊢
      cases hf : Erlang.lists.«flatten/1» list with
      | error e => simp [isl, Lynx.Term.true, Elixir.List.«flatten/1», hf] at requires
      | ok F =>
        obtain ⟨zs, rfl, flat⟩ := Solid.Laws.Lists.flatten_list_nil list F hf
        have flat' := Solid.Laws.Lists.flatten_flat (zs.filter Solid.Laws.Compact.NotNil)
          (fun y m => flat y (List.mem_filter.1 m).1)
        simp [«compact_idempotent:ensures/1», Elixir.Solid.StandardFilter.«compact/1»,
          Elixir.Solid.StandardFilter.«compact/2», Solid.Laws.Compact.to_array_list _ list zs isl hf,
          Solid.Laws.Compact.to_array_list _ _ _ (Solid.Laws.Lists.is_list_list _) flat',
          Elixir.Enum.«reject/2», Lynx.Term.true,
          Solid.Laws.Compact.reject_compact, List.filter_filter]
      """
  end

  laws "uniq" do
    only_list_enumerables()
    no_error_formatting()
    # Without a property, items are never inspected
    cutoff &StandardFilter.fetch_property/2
    postlude "postlude/uniq"

    # uniq/1 on a list is a pure model over the flattened list (see Uniq.lean).
    law uniq_idempotent(list),
      requires: is_list(list) and is_list(List.flatten(list)),
      ensures: StandardFilter.uniq(StandardFilter.uniq(list)) === StandardFilter.uniq(list),
      proof: ~LEAN"""
      refine ⟨0, fun depth _ => ?_⟩
      simp [«uniq_idempotent:requires/1», Lynx.Except.andAlso] at requires
      have isl : Erlang.erlang.«is_list/1» list = .ok Lynx.Term.true := by
        cases list <;> simp [Erlang.erlang.«is_list/1», Lynx.Term.true, Lynx.Term.false] at requires ⊢
      cases hf : Erlang.lists.«flatten/1» list with
      | error e => simp [isl, Lynx.Term.true, Elixir.List.«flatten/1», hf] at requires
      | ok F =>
        obtain ⟨zs, rfl, flat⟩ := Solid.Laws.Lists.flatten_list_nil list F hf
        have once := Solid.Laws.Uniq.uniq_list_model depth zs []
        have flat' := Solid.Laws.Lists.flatten_flat (Solid.Laws.Uniq.model [] zs)
          (fun y m => flat y (Solid.Laws.Uniq.model_sub [] zs y m))
        have fixed := Solid.Laws.Uniq.model_fixed [] _ (Solid.Laws.Uniq.model_distinct [] zs)
        have twice := Solid.Laws.Uniq.uniq_list_model depth (Solid.Laws.Uniq.model [] zs) []
        rw [fixed] at twice
        simp only [List.map_nil] at once twice
        simp [«uniq_idempotent:ensures/1», Elixir.Solid.StandardFilter.«uniq/1»,
          Elixir.Solid.StandardFilter.«uniq/2», Solid.Laws.Uniq.uniq_to_enum _ list zs isl hf,
          Solid.Laws.Uniq.uniq_to_enum _ _ _ (Solid.Laws.Lists.is_list_list _) flat',
          Elixir.Enum.«uniq/1», Elixir.Enum.«uniq_by/2», Lynx.Term.true,
          once, twice]
      """
  end

  laws "first and last" do
    only_list_enumerables()
    no_error_formatting()
    postlude "postlude/ends"
    # Lists never take the binary clauses
    cutoff &String.first/1
    cutoff &String.last/1
    # Only the map clause of first/1 takes from an enumerable
    cutoff &Enum.take/2

    law first_of_reverse_is_last(list),
      requires: is_list(list) and is_list(List.flatten(list)),
      ensures:
        StandardFilter.first(StandardFilter.reverse(list)) ===
          StandardFilter.last(List.flatten(list)),
      proof: ~LEAN"""
      refine ⟨0, fun depth _ => ?_⟩
      simp [«first_of_reverse_is_last:requires/1», Lynx.Except.andAlso] at requires
      have isl : Erlang.erlang.«is_list/1» list = .ok Lynx.Term.true := by
        cases list <;> simp [Erlang.erlang.«is_list/1», Lynx.Term.true, Lynx.Term.false] at requires ⊢
      cases hf : Erlang.lists.«flatten/1» list with
      | error e => simp [isl, Lynx.Term.true, Elixir.List.«flatten/1», hf] at requires
      | ok F =>
        obtain ⟨zs, rfl, -⟩ := Solid.Laws.Lists.flatten_list_nil list F hf
        simp [«first_of_reverse_is_last:ensures/1», Elixir.Solid.StandardFilter.«reverse/1»,
          Elixir.Solid.StandardFilter.«to_enum/1», isl, Elixir.List.«flatten/1», hf, Lynx.Term.true,
          Solid.Laws.Lists.enum_reverse_list, Elixir.Solid.StandardFilter.«first/1»,
          Elixir.Solid.StandardFilter.«last/1»,
          Solid.Laws.Ends.list_first, Solid.Laws.Ends.list_last]
      """
  end

  laws "concat" do
    only_list_enumerables()
    no_error_formatting()
    postlude "postlude/concat"
    # List arguments never reach the "requires an array argument" raise
    cutoff &Kernel.Utils.raise/1
    # size/1 never takes the binary clause on a list
    cutoff &String.length/1
    # concat/2 retries itself after converting ranges or wrapping a non-list input,
    # which Lean cannot see terminate. List inputs reach the first clause in at most
    # one retry; the proofs unfold it with its equation.
    termination_suffix &StandardFilter.concat/2, ~LEAN"partial_fixpoint"

    law concat_nil_left(list),
      requires: is_list(list),
      ensures: StandardFilter.concat(nil, list) === list,
      proof: ~LEAN"""
      refine ⟨0, fun depth _ => ?_⟩
      simp only [«concat_nil_left:requires/1»] at requires
      simp [«concat_nil_left:ensures/1», Solid.Laws.Concat.concat_nil _ _ requires]
      """

    law concat_empty_left(list),
      requires: is_list(list),
      ensures: StandardFilter.concat([], list) === list,
      proof: ~LEAN"""
      refine ⟨0, fun depth _ => ?_⟩
      simp only [«concat_empty_left:requires/1»] at requires
      simp [«concat_empty_left:ensures/1», Solid.Laws.Concat.concat_empty _ _ requires]
      """

    law concat_size(left, right),
      requires:
        is_list(left) and is_list(List.flatten(left)) and is_list(right) and
          is_integer(length(right)),
      ensures:
        StandardFilter.size(StandardFilter.concat(left, right)) ===
          length(List.flatten(left)) + length(right),
      proof: ~LEAN"""
      refine ⟨0, fun depth _ => ?_⟩
      have isl : Erlang.erlang.«is_list/1» left = .ok Lynx.Term.true := by
        cases left <;> simp [«concat_size:requires/2», Erlang.erlang.«is_list/1», Lynx.Except.andAlso,
          Lynx.Term.true, Lynx.Term.false] at requires ⊢
      cases hf : Erlang.lists.«flatten/1» left with
      | error e =>
        simp [«concat_size:requires/2», Lynx.Except.andAlso, isl, Lynx.Term.true, Elixir.List.«flatten/1», hf]
          at requires
      | ok F =>
        obtain ⟨zs, rfl, -⟩ := Solid.Laws.Lists.flatten_list_nil left F hf
        cases hr : Erlang.erlang.«length/1» right with
        | error e =>
          simp [«concat_size:requires/2», Lynx.Except.andAlso, isl, Elixir.List.«flatten/1», hf,
            Lynx.Term.true] at requires
          cases right <;> simp [Erlang.erlang.«is_list/1», Lynx.Term.true, Lynx.Term.false, hr] at requires
        | ok v =>
          have proper : ∃ n, v = .integer n := by
            cases v <;> simp [«concat_size:requires/2», Lynx.Except.andAlso, isl,
              Elixir.List.«flatten/1», hf, Lynx.Term.true] at requires
            all_goals first
              | exact ⟨_, rfl⟩
              | cases right <;> simp [Erlang.erlang.«is_list/1», Erlang.erlang.«is_integer/1», Lynx.Term.true,
                  Lynx.Term.false, hr] at requires
          obtain ⟨n, rfl⟩ := proper
          obtain ⟨ws, rfl⟩ := Solid.Laws.Concat.proper_of_length _ n hr
          have isr := Solid.Laws.Lists.is_list_list ws
          simp [«concat_size:ensures/2», Solid.Laws.Concat.concat_lists _ left _ isl isr,
            Elixir.List.«flatten/1», hf, Solid.Laws.Concat.append_list, Solid.Laws.Concat.foldr_cons_list,
            Solid.Laws.Concat.size_list]
      """
  end
end
