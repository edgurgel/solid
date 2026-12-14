module
public import Lynx
public import Elixir.Solid.StandardFilter
public import Erlang.program
public import Lists
@[expose] public section

/-! `concat/2` on lists is `flatten/1` then `++/2`; with `nil` it retries with `[]`, which flattens to itself. `++/2`, `length/1` and `size/1` on proper lists are `List.append` and `List.length`. -/

namespace Solid.Laws.Concat

open Lynx


theorem append_list (xs : List Term) (right : Term) :
    Erlang.erlang.«++/2» (Term.list xs) right = .ok (xs.foldr Term.cons right) := by
  induction xs with
  | nil => simp [Erlang.erlang.«++/2»]
  | cons x xs ih => simp [Erlang.erlang.«++/2», ih]

theorem foldr_cons_list (xs ws : List Term) : xs.foldr Term.cons (Term.list ws) = Term.list (xs ++ ws) := by
  induction xs <;> simp_all

theorem length_list (xs : List Term) :
    Erlang.erlang.«length/1» (Term.list xs) = .ok (.integer xs.length) := by
  induction xs with
  | nil => simp [Erlang.erlang.«length/1»]
  | cons x xs ih => simp [Erlang.erlang.«length/1», ih]

theorem proper_of_length : ∀ (r : Term) (n : Int),
    Erlang.erlang.«length/1» r = .ok (.integer n) → ∃ ws : List Term, r = Term.list ws
  | .nil, _, _ => ⟨[], rfl⟩
  | .cons h t, n, e => by
    simp only [Erlang.erlang.«length/1»] at e
    cases et : Erlang.erlang.«length/1» t with
    | error x => simp [et] at e
    | ok v =>
      cases v <;> simp [et] at e
      obtain ⟨ws, rfl⟩ := proper_of_length t _ et
      exact ⟨h :: ws, rfl⟩
  | .integer _, _, e | .atom _, _, e | .float _, _, e | .bitstring _ _ _, _, e | .tuple _, _, e
  | .map _, _, e | .pid _, _, e | .reference _, _, e | .function _ _ _ _ _, _, e => by
    simp [Erlang.erlang.«length/1»] at e


theorem concat_lists (d : Dispatcher) (input right : Term)
    (li : Erlang.erlang.«is_list/1» input = .ok Term.true)
    (lr : Erlang.erlang.«is_list/1» right = .ok Term.true) :
    Elixir.Solid.StandardFilter.«concat/2» d input right =
      (Elixir.List.«flatten/1» input >>= fun flat => Erlang.erlang.«++/2» flat right) := by
  rw [Elixir.Solid.StandardFilter.«concat/2».eq_def]
  simp [li, lr, Lynx.Except.andAlso, Term.true]

theorem concat_empty (d : Dispatcher) (right : Term)
    (lr : Erlang.erlang.«is_list/1» right = .ok Term.true) :
    Elixir.Solid.StandardFilter.«concat/2» d .nil right = .ok right := by
  rw [concat_lists d .nil right (by simp [Erlang.erlang.«is_list/1», Term.true]) lr]
  simp [Elixir.List.«flatten/1», Erlang.lists.«flatten/1», Erlang.lists.«do_flatten/2»,
    Erlang.erlang.«is_list/1», Term.true, Erlang.erlang.«++/2»]

theorem concat_nil (d : Dispatcher) (right : Term)
    (lr : Erlang.erlang.«is_list/1» right = .ok Term.true) :
    Elixir.Solid.StandardFilter.«concat/2» d (.atom "nil") right = .ok right := by
  have step : Elixir.Solid.StandardFilter.«concat/2» d (.atom "nil") right =
      Elixir.Solid.StandardFilter.«concat/2» d .nil right := by
    rw [Elixir.Solid.StandardFilter.«concat/2».eq_def]
    cases right <;> simp [Erlang.erlang.«is_list/1», Term.true, Term.false] at lr <;>
      simp [Erlang.erlang.«is_list/1», Erlang.erlang.«is_map/1», Lynx.Except.andAlso, Term.true,
        Term.false]
  rw [step, concat_empty d right lr]

theorem size_list (d : Dispatcher) (xs : List Term) :
    Elixir.Solid.StandardFilter.«size/1» d (Term.list xs) = .ok (.integer xs.length) := by
  cases xs <;>
    simp [Elixir.Solid.StandardFilter.«size/1», Elixir.Enum.«count/1», Erlang.erlang.«is_list/1»,
      Erlang.erlang.«is_map/1», Erlang.erlang.«not/1», Lynx.Except.andAlso, Lynx.Except.orElse,
      Term.true, Term.false]
  all_goals (rw [length_list]; simp)



end Solid.Laws.Concat
