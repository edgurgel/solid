module
public import Lynx
public import Elixir.Enum
public import Erlang.lists
@[expose] public section

/-! Lemmas about proper lists, `lists:flatten/1` and `Enum.reverse/1`, shared by
the list filter laws. -/

namespace Solid.Laws.Lists

open Lynx

/-- Elements that `flatten` leaves alone: anything that is not a list. -/
def Atomic (x : Term) : Prop := Erlang.erlang.«is_list/1» x = .ok Term.false

theorem reverse2_list (xs ys : List Term) :
    Erlang.lists.«reverse/2» (Term.list xs) (Term.list ys) = .ok (Term.list (xs.reverse ++ ys)) := by
  induction xs generalizing ys with
  | nil => simp [Erlang.lists.«reverse/2»]
  | cons x xs ih =>
    simp only [Erlang.lists.«reverse/2»]
    have := ih (x :: ys)
    simpa using this

theorem do_flatten_flat (xs ys : List Term) (atomic : ∀ x ∈ xs, Atomic x) :
    Erlang.lists.«do_flatten/2» (Term.list xs) (Term.list ys) = .ok (Term.list (xs ++ ys)) := by
  induction xs with
  | nil => rw [Erlang.lists.«do_flatten/2».eq_def]; simp
  | cons x xs ih =>
    have hx : Atomic x := atomic x (by simp)
    have rest := ih (fun y m => atomic y (by simp [m]))
    rw [Erlang.lists.«do_flatten/2».eq_def]
    simp [Atomic] at hx
    simp [hx, rest]


theorem do_flatten_atomic (l : Term) (ys : List Term) (F : Term)
    (atomic : ∀ y ∈ ys, Atomic y)
    (flattened : Erlang.lists.«do_flatten/2» l (Term.list ys) = .ok F) :
    ∃ zs, F = Term.list zs ∧ ∀ z ∈ zs, Atomic z := by
  rw [Erlang.lists.«do_flatten/2».eq_def] at flattened
  match l with
  | .nil => simp at flattened; exact ⟨ys, flattened.symm, atomic⟩
  | .cons h t =>
    simp at flattened
    have kind : Erlang.erlang.«is_list/1» h = .ok Term.true ∨ Atomic h := by
      unfold Atomic; cases h <;> simp [Erlang.erlang.«is_list/1»]
    cases ht : Erlang.lists.«do_flatten/2» t (Term.list ys) with
    | error e => rcases kind with k | k <;> simp [Atomic] at k <;> simp [k, ht] at flattened
    | ok T =>
      obtain ⟨zs, rfl, flat⟩ := do_flatten_atomic t ys T atomic ht
      rcases kind with k | k
      · simp [Term.true, k, ht] at flattened
        exact do_flatten_atomic h zs F flat flattened
      · simp [Atomic, Term.false] at k
        simp [k, ht] at flattened
        refine ⟨h :: zs, by simp [flattened], ?_⟩
        intro z m
        simp at m
        rcases m with rfl | m
        · simp [Atomic, k, Term.false]
        · exact flat z m
  | .integer _ | .atom _ | .float _ | .bitstring _ _ _ | .tuple _ | .map _ | .pid _
  | .reference _ | .function _ _ _ _ _ =>
    simp at flattened


theorem flatten_list_nil :
    ∀ l F, Erlang.lists.«flatten/1» l = .ok F →
      ∃ zs, F = Term.list zs ∧ ∀ z ∈ zs, Atomic z := by
  intro l F flat
  simp [Erlang.lists.«flatten/1»] at flat
  cases l <;> simp [Erlang.erlang.«is_list/1», Term.true, Term.false] at flat <;>
    exact do_flatten_atomic _ [] F (by simp) flat

theorem is_list_list (xs : List Term) : Erlang.erlang.«is_list/1» (Term.list xs) = .ok Term.true := by
  cases xs <;> simp [Erlang.erlang.«is_list/1», Term.true]

theorem flatten_flat (xs : List Term) (atomic : ∀ x ∈ xs, Atomic x) :
    Erlang.lists.«flatten/1» (Term.list xs) = .ok (Term.list xs) := by
  have := do_flatten_flat xs [] atomic
  simp only [List.append_nil] at this
  rw [Erlang.lists.«flatten/1»]
  simp [is_list_list, Term.true, this]

theorem enum_reverse_list (d : Dispatcher) (xs : List Term) :
    Elixir.Enum.«reverse/1» d (Term.list xs) = .ok (Term.list xs.reverse) := by
  match xs with
  | [] => simp [Elixir.Enum.«reverse/1»]
  | [a] => simp [Elixir.Enum.«reverse/1»]
  | [a, b] => simp [Elixir.Enum.«reverse/1»]
  | a :: b :: c :: r =>
    simp [Elixir.Enum.«reverse/1»]
    have := reverse2_list (c :: r) [b, a]
    simpa using this

end Solid.Laws.Lists
