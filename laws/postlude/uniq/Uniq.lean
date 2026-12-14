module
public import Lynx
public import Elixir.Solid.StandardFilter
public import Erlang.program
public import Lists
@[expose] public section

/-! `uniq/1` without a property: `Enum.uniq/1` on a proper list is `model`, which
keeps each element no earlier element or seen key matches exactly (`=:=`, as map
keys compare). Its output has no such matches, so `model` leaves it alone. -/

namespace Solid.Laws.Uniq

open Lynx


/-- Whether `a =:= b`, as map keys compare. -/
def Same (a b : Term) : Bool := decide (Term.compareExact (Term.fuel a b) a b = .eq)

/-- `Enum.uniq/1` on a proper list, with the keys already seen in the order
`maps:put/3` binds them (a new key goes last). -/
def model (seen : List Term) : List Term → List Term
  | [] => []
  | x :: xs => if seen.any (Same x ·) then model seen xs else x :: model (seen ++ [x]) xs

/-- `maps:put/3` binds a key no entry matches after every entry. -/
theorem put_fresh (x : Term) (seen : List Term) (fresh : seen.any (Same x ·) = false) :
    Term.mapPut x (Term.atom "true") (seen.map fun k => (k, Term.atom "true")) =
      (seen ++ [x]).map fun k => (k, Term.atom "true") := by
  induction seen with
  | nil => simp [Term.mapPut]
  | cons k seen ih =>
    simp only [List.any_cons, Bool.or_eq_false_iff, Same] at fresh
    simp only [Same] at ih
    simp [Term.mapPut, Term.equalExact_eq_decide, fresh.1, ih fresh.2]

theorem lookup_seen (x : Term) (seen : List Term) :
    Term.getMapKeys [x] (.map (seen.map fun k => (k, Term.atom "true"))) =
      if seen.any (Same x ·) then [Term.atom "true"] else [] := by
  rw [Term.getMapKeys_single]
  induction seen with
  | nil => simp [Term.mapLookup]
  | cons k seen ih =>
    simp only [Term.mapLookup, List.map_cons, List.find?_cons, List.any_cons] at ih ⊢
    by_cases h : Same x k
    · simp only [Same] at h
      simp [h, Same]
    · simp only [Same] at h
      simp only [Term.equalExact_eq_decide, h, Same, Bool.false_or]
      simpa [Same] using ih


theorem uniq_list_model (depth : Nat) (xs seen : List Term) :
    Elixir.Enum.«uniq_list/3» (Dispatcher.ofTable Erlang.program.fun_table depth) (Term.list xs)
        (.map (seen.map fun k => (k, Term.atom "true")))
        (Term.function false "Elixir.Enum" "-uniq/1-fun-0-" 1 #[]) =
      .ok (Term.list (model seen xs)) := by
  induction xs generalizing seen with
  | nil => simp [Elixir.Enum.«uniq_list/3», model]
  | cons x xs ih =>
    rw [Elixir.Enum.«uniq_list/3»]
    by_cases h : seen.any (Same x ·)
    · simp [Erlang.program.«Elixir.Enum:-uniq/1-fun-0-/1».pure, Elixir.Enum.«-uniq/1-fun-0-/1»,
        lookup_seen, h, model, ih]
    · simp only [Bool.not_eq_true] at h
      simp only [Erlang.program.«Elixir.Enum:-uniq/1-fun-0-/1».pure,
        Elixir.Enum.«-uniq/1-fun-0-/1», lookup_seen, h, model]
      have h2 : ¬ ∃ y, y ∈ seen ∧ Same x y = true := by simpa using h
      have next := ih (seen ++ [x])
      simp only [List.map_append, List.map_cons, List.map_nil] at next
      simp [Erlang.maps.«put/3», put_fresh x seen h, next, h2]

theorem model_sub (seen xs : List Term) : ∀ y ∈ model seen xs, y ∈ xs := by
  induction xs generalizing seen with
  | nil => simp [model]
  | cons x xs ih =>
    intro y m
    unfold model at m
    split at m
    · exact List.mem_cons_of_mem _ (ih seen y m)
    · simp at m
      rcases m with rfl | m
      · simp
      · exact List.mem_cons_of_mem _ (ih _ y m)

/-- What `model` returns: no element matches an earlier one or a seen key. -/
def Distinct (seen : List Term) : List Term → Prop
  | [] => True
  | y :: ys => seen.any (Same y ·) = false ∧ Distinct (seen ++ [y]) ys

theorem model_distinct (seen xs : List Term) : Distinct seen (model seen xs) := by
  induction xs generalizing seen with
  | nil => simp [model, Distinct]
  | cons x xs ih =>
    unfold model
    split
    · exact ih seen
    · rename_i h
      exact ⟨by simpa using h, ih _⟩

theorem model_fixed (seen ys : List Term) (distinct : Distinct seen ys) : model seen ys = ys := by
  induction ys generalizing seen with
  | nil => simp [model]
  | cons y ys ih =>
    obtain ⟨fresh, rest⟩ := distinct
    simp [model, fresh, ih _ rest]

theorem uniq_to_enum (d : Dispatcher) (list : Term) (zs : List Term)
    (isl : Erlang.erlang.«is_list/1» list = .ok Term.true)
    (hf : Erlang.lists.«flatten/1» list = .ok (Term.list zs)) :
    Elixir.Solid.StandardFilter.«to_enum/1» d list = .ok (Term.list zs) := by
  simp [Elixir.Solid.StandardFilter.«to_enum/1», isl, Elixir.List.«flatten/1», hf, Term.true]

end Solid.Laws.Uniq
