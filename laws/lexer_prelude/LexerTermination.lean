module
public import Lynx
public import Lynx.Modules.Erlang.erlang
public import Lynx.Runner.Elab
public meta import Lean
public section

namespace Solid.Laws.Lexer

open Lynx

/-- A slice of a binary measures no more than the binary. -/
theorem extract_sizeOf_le (bytes : ByteArray) (a b : Nat) (v v') :
    sizeOf (Term.bitstring (bytes.extract a b) 0 v') ≤ sizeOf (Term.bitstring bytes 0 v) := by
  simp only [Lynx.Term.Bitstring.bitstring_sizeOf, Lynx.Term.Bitstring.bitSize]
  have hs : (bytes.extract a b).size ≤ bytes.size := by simp [ByteArray.size_extract]; omega
  generalize (bytes.extract a b).size = n at *
  by_cases e1 : n = 0 <;> by_cases e2 : bytes.size = 0 <;> simp [e1, e2] <;> omega

/-- Whatever `binary_part/3` returns measures no more than its input. -/
theorem binary_part_sizeOf_le {r p l r' : Lynx.Term}
    (h : Erlang.erlang.«binary_part/3» r p l = .ok r') : sizeOf r' ≤ sizeOf r := by
  unfold Erlang.erlang.«binary_part/3» at h
  split at h
  · rename_i bytes _ position length
    simp only at h
    by_cases ok : 0 ≤ (if length < 0 then position + length else position) ∧
        (if length < 0 then position + length else position) ≤ (if length < 0 then position else position + length) ∧
        (if length < 0 then position else position + length) ≤ (bytes.size : Int)
    · rw [ite_eq_left ok] at h
      cases h; exact extract_sizeOf_le _ _ _ _ _
    · rw [ite_eq_right ok] at h
      cases h
  · cases h

open Lean Meta Elab Tactic in
/-- Record `sizeOf r' ≤ sizeOf r` for every `binary_part/3 r _ _ = .ok r'` in context. -/
elab "binary_part_facts" : tactic => do
  liftMetaTactic fun goal => goal.withContext do
    let mut goal := goal
    for declaration in (← getLCtx) do
      if declaration.isImplementationDetail then continue
      unless (← instantiateMVars declaration.type).isAppOfArity ``Eq 3 do continue
      try
        let proof ← mkAppM ``binary_part_sizeOf_le #[declaration.toExpr]
        let fact ← zetaReduce (← instantiateMVars (← inferType proof))
        let (_, next) ← (← goal.assert `sliced fact proof).intro1P
        goal := next
      catch _ => pure ()
    return [goal]

-- Recursion on a slice of the bits left by an extraction decreases too.
macro_rules
  | `(tactic| decreasing_trivial) =>
    `(tactic| (binary_part_facts; lynx_injected_extraction_facts; omega))

end Solid.Laws.Lexer
