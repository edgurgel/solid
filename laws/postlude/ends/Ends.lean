module
public import Lynx
public import Elixir.Solid.StandardFilter
public import Erlang.program
public import Lists
@[expose] public section

/-! `List.first/1` and `List.last/1` on proper lists are `head?` and `getLast?`. -/

namespace Solid.Laws.Ends

open Lynx

theorem list_first (xs : List Term) :
    Elixir.List.«first/1» (Term.list xs) = .ok (xs.head?.getD (.atom "nil")) := by
  cases xs <;> simp [Elixir.List.«first/1», Elixir.List.«first/2»]

theorem list_last2 : ∀ (xs : List Term) (d : Term),
    Elixir.List.«last/2» (Term.list xs) d = .ok (xs.getLast?.getD d)
  | [], d => by rw [Elixir.List.«last/2».eq_def]; simp
  | [a], d => by rw [Elixir.List.«last/2».eq_def]; simp
  | [a, b], d => by rw [Elixir.List.«last/2».eq_def]; simp
  | a :: b :: c :: rest, d => by
    rw [Elixir.List.«last/2».eq_def]
    simpa [List.getLast?_cons_cons] using list_last2 (c :: rest) d

theorem list_last : ∀ xs : List Term,
    Elixir.List.«last/1» (Term.list xs) = .ok (xs.getLast?.getD (.atom "nil"))
  | [] => by simp [Elixir.List.«last/1»]
  | [a] => by simp [Elixir.List.«last/1»]
  | a :: b :: rest => by
    rw [Elixir.List.«last/1».eq_def]
    simpa [List.getLast?_cons_cons] using list_last2 (b :: rest) (.atom "nil")



end Solid.Laws.Ends
