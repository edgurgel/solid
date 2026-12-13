module
public import Lynx
public import Elixir.Solid.StandardFilter
public import Erlang.program
public import Lists
@[expose] public section

/-! `compact/1` without a property: `Enum.reject/2` with its nil-rejecting closure
on a proper list is `List.filter`. -/

namespace Solid.Laws.Compact

open Lynx


def NotNil : Term → Bool
  | .atom "nil" => false
  | _ => true

theorem notNil_iff (x : Term) : NotNil x = false ↔ x = Term.atom "nil" := by
  unfold NotNil; split <;> simp_all

theorem reject_compact (depth : Nat) (xs : List Term) :
    Elixir.Enum.«reject_list/2» (Dispatcher.ofTable Erlang.program.fun_table depth) (Term.list xs)
        (Term.function false "Elixir.Solid.StandardFilter" "-compact/2-fun-0-" 1 #[]) =
      .ok (Term.list (xs.filter NotNil)) := by
  induction xs with
  | nil => simp [Elixir.Enum.«reject_list/2»]
  | cons x xs ih =>
    rw [Elixir.Enum.«reject_list/2»]
    simp [Erlang.program.«Elixir.Solid.StandardFilter:-compact/2-fun-0-/1».pure,
      Elixir.Solid.StandardFilter.«-compact/2-fun-0-/1», Erlang.erlang.«==/2», ih]
    by_cases h : x = Term.atom "nil"
    · subst h; simp [NotNil]
    · have k : NotNil x = true := by
        cases e : NotNil x
        · exact absurd ((notNil_iff x).1 e) h
        · rfl
      simp [h, k]

theorem member_nil_filtered (ys : List Term) (none : ∀ y ∈ ys, NotNil y = true) :
    Erlang.lists.«member/2» (Term.atom "nil") (Term.list ys) = .ok Term.false := by
  induction ys with
  | nil => simp [Erlang.lists.«member/2»]
  | cons y ys ih =>
    simp only [Erlang.lists.«member/2»]
    have hy := none y (by simp)
    have ne : y ≠ Term.atom "nil" := fun e => by simp [e, NotNil] at hy
    have neq : ¬ (Term.compareExact ((Term.atom "nil").fuel y) (Term.atom "nil") y = .eq) := by
      intro e
      exact ne ((Term.compareExact_eq_atom y "nil").1 (Term.compareExact_eq_symm e))
    simp only [Term.equalExact_eq_decide, neq, decide_false, Bool.false_eq_true, ite_false]
    exact ih (fun z m => none z (by simp [m]))

theorem to_array_list (d : Dispatcher) (list : Term) (zs : List Term)
    (isl : Erlang.erlang.«is_list/1» list = .ok Term.true)
    (hf : Erlang.lists.«flatten/1» list = .ok (Term.list zs)) :
    Elixir.Solid.StandardFilter.«to_array/1» d list = .ok (Term.list zs) := by
  cases list <;> simp [Erlang.erlang.«is_list/1», Term.true, Term.false] at isl <;>
    simp [Elixir.Solid.StandardFilter.«to_array/1», Elixir.Solid.StandardFilter.«to_enum/1»,
      Erlang.erlang.«is_list/1», Elixir.List.«flatten/1», hf, Term.true]

end Solid.Laws.Compact
