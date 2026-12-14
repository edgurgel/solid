# Lynx laws for Solid

Working notes for proving properties of Solid with [Lynx](https://github.com/josevalim/lynx)
(Erlang/Elixir → Lean 4). Agents iterating here: read this file first, then append to the
**Log** at the bottom when you finish a session.

## Status

| Group (`laws/standard_filter_test.exs`) | Law | Status |
| --- | --- | --- |
| size of lists | `size(list) === length(list)` | ✅ proven |
| reverse | `reverse(reverse(list)) === List.flatten(list)` | ✅ proven |
| compact | `nil not in compact(list)` | ✅ proven |
| compact | `compact(compact(list)) === compact(list)` | ✅ proven |
| uniq | `uniq(uniq(list)) === uniq(list)` | ✅ proven |
| first and last | `first(reverse(list)) === last(List.flatten(list))` | ✅ proven, reviewed 2026-12-14 |
| concat | `concat(nil, list) === list` (any `is_list`, improper too) | ✅ proven, reviewed 2026-12-14 |
| concat | `concat([], list) === list` (any `is_list`, improper too) | ✅ proven, reviewed 2026-12-14 |
| concat | `size(concat(left, right)) === length(List.flatten(left)) + length(right)` | ✅ proven, reviewed 2026-12-14 |
| lexer object totality (`laws/lexer_test.exs`, tag `:probe`) | `tokenize_object("{{" <> text)` returns `{:ok, …}` or `{:error, …}` for every binary | ⏳ translates and terminates, proof open (`sorry`). Likely true since the float fix (#260). See **Lexer probe** |

🆕 marks a statement written by an agent and not yet approved by a human (ground rule 1). None
are open: the three from 2026-12-13 were approved on 2026-12-14.

"Translates" means Lynx turns the law and everything it reaches into Lean, and Lean accepts all
of it except the `sorry`. What's left is proof work only.

## Ground rules

- **Humans own the statements, agents own the proofs.** Don't weaken `requires:` or change
  `ensures:` to make a proof go through. If a law looks false, show a concrete counterexample
  (`MIX_ENV=laws mix run -e ...`) in the Log and stop.
- **Proofs may not use `sorry` or new axioms.** Lynx rejects them.
- **Every `cutoff` must be unreachable for the law's inputs.** Add a comment saying why. A
  wrong cutoff makes the proof fail rather than pass, so cutoffs are safe but must be honest.
- **Don't edit `lib/` to make a proof easier.** Propose the change in the Log instead (example:
  the Lexer refactor under Backlog).
- **Avoid Decimal for now.** Every numeric filter goes through `Decimal`, whose context lives in
  the process dictionary. That makes those laws *sequential*, which is much harder. Decimal
  3.2.1 proves its own laws with Lynx, in its GitHub repo under `laws/` (not in the Hex
  package). Read those first when numeric filters come up.
- **No git commits or pushes.** The user does that.

## Setup

- Toolchain: `mise.toml` pins Erlang 29.2 and Elixir 1.20.5-otp-29 (Lynx needs Elixir 1.18+;
  its CI runs 1.20 on OTP 29). `lean-toolchain` pins Lean 4.36.0, which `elan` installs.
- `{:lynx, "~> 0.3", only: :laws}`. Laws run in their own `:laws` Mix env. Solid's `:test` env
  turns off protocol consolidation (`test/solid/matcher_test.exs` defines impls at runtime), and
  Lynx can't translate unconsolidated protocols. A `cutoff` can't route around this, because Lynx
  loads the module before it checks cutoffs.
- Layout:
  - `laws/*_test.exs`: law groups (`use Lynx.Case`)
  - `laws/support/cutoffs.ex`: shared cutoff macros (`only_list_enumerables/0`,
    `no_error_formatting/0`). `:elixir_erl_pass.no_parens_remote/2` is built into Lean since
    0.3.0, so it can no longer be cut off.
  - `laws/postlude/<group>/`: Lean lemmas about translated code, one directory per group
    (`postlude "postlude/<group>"`). Lynx allows only one postlude directory per group, so
    shared lemmas live in `laws/postlude/shared/` and each group's directory symlinks them.
    `Lists.lean` covers `flatten`, `Enum.reverse` and `is_list` on proper lists.
  - `laws/lexer_prelude/`: the prelude that lets `tokenize/4` terminate (see **Lexer probe**).
  - `laws/test_helper.exs`
- Docs: `MIX_ENV=laws mix help Lynx` (the full guide) and `MIX_ENV=laws mix help Lynx.Case`.
  Worked examples are in `deps/lynx/examples/` (`elixir/*.exs`, `deps/decimal.exs`,
  `elixir/task.exs` for cutoff lists).
- The Lean model of the runtime is in `deps/lynx/Lean/Lynx/`. Useful files:
  - `Term/DataTypes.lean`: `Lynx.Term`. Lists are `.nil` / `.cons head tail`.
  - `Modules/Erlang/lists.lean`: `«reverse/2»` and other modeled list functions.
  - `Modules/Erlang/erlang/Guards.lean`: `«=:=/2_self»` (simp) and the `«=:=/2_comm»` and
    `«=:=/2_trans»` lemmas.

## Commands

```sh
MIX_ENV=laws mix test                                  # every group
MIX_ENV=laws mix test laws/standard_filter_test.exs:N  # one group (N = line of `laws "..."`)
LYNX_CACHE=0 MIX_ENV=laws mix test ...                 # bypass the verification cache
LYNX_DEBUG=lean MIX_ENV=laws mix test ...              # per-module timings + write .lean files
mix test                                               # normal suite, unaffected by laws/
```

On failure, Lynx writes the translated sources to
`tmp/Solid.Laws.StandardFilterTest/laws-<group-slug>/`:
- the theorem: `Elixir/Solid/Laws/StandardFilterTest/laws.lean`
- the law's predicates: `Elixir/Solid/Laws/StandardFilterTest.lean`
- Solid's translated code: `Elixir/Solid/StandardFilter.lean` (and other modules alongside)

Lean errors print the unsolved goal, so the loop is: edit the proof, run the group, read the goal.
One group takes about 3–10 s.

**Faster loop for lemmas: compile a scratch file against the translation.**
`LYNX_DEBUG=olean MIX_ENV=laws mix test <group>` leaves compiled `.olean` files in the group's
`tmp/…` directory. A scratch `.lean` file can then `import Elixir.Solid.Laws.StandardFilterTest`
and `import Erlang.program`, and check in 1–5 s:

```sh
LEAN_PATH=$PWD/tmp/Solid.Laws.StandardFilterTest/laws-<group>:$PWD/deps/lynx/Lean/.lake/build/lib/lean \
  ELAN_TOOLCHAIN=leanprover/lean4:v4.36.0 lean Scratch.lean
```

Write the lemmas and the law theorem there (copy the statement from `laws.lean`), then move the
lemmas to the group's postlude and the tactic block into `proof:`.

## Proof notes

- **Embedding level decides the theorem's shape.** List filters are at the `apply` level, so
  the goal is `∃ bound, ∀ depth ≥ bound, Lynx.apply «law:ensures/1» Erlang.program.fun_table
  depth x = .ok true`. Use `refine ⟨0, fun depth _ => ?_⟩` when no closures run on the path;
  otherwise pick a bound that covers the nesting.
- **Worked example (`size_is_length`):**
  1. `cases list` plus `simp [...requires..., is_list/1] at requires` keeps only `nil` and `cons`.
  2. Terms like `length/1` on `cons head tail` don't compute. Split with
     `cases length_eq : Erlang.erlang.«length/1» (.cons head tail)`, and use `requires` to kill the
     error branch.
  3. Then `simp [Lynx.apply, «law:ensures/1», <translated defs>, <guard BIFs>, length_eq,
     Lynx.Except.andAlso, Lynx.Except.orElse]`. Matching both sides closes by `«=:=/2_self»`.
- **Translated function names** look like `Elixir.Solid.StandardFilter.«size/1»`. Private helpers
  are there too (`«to_enum/1»`). Closures look like `«-abs/1-fun-0-/2»`.
- **`split` fails** until `simp only [...]` has exposed the `match`. Simplify first.
- **Simp hygiene** (from `mix help Lynx`): prefer `simp [...] at h ⊢` over `simp_all`. Use
  `options: [maxHeartbeats: N]` on the group if elaboration runs out.
- **The list-law recipe** (used by reverse, compact, uniq, first/last and concat):
  1. Get `is_list list = ok true` and `flatten list = ok F` out of `requires`.
  2. `Lists.flatten_list_nil` turns `F` into `Term.list zs` with every element non-list
     (`Atomic`).
  3. State the filter on `Term.list xs` as a pure Lean list function, proved by induction on `xs`.
     Examples: `Compact.reject_compact` is `List.filter`, and `Uniq.uniq_list_model` is a
     seen-list model.
  4. Finish with one `simp` over the ensures predicate and those lemmas. `=:=` of equal terms
     closes by `«=:=/2_self»`.
- **Closures through the dispatcher** rewrite with the generated equation
  `Erlang.program.«Elixir.Mod:-fun-name-/arity».pure`. Bound `0` works when the filter calls the
  closure directly; `Dispatcher.pure` consumes no depth.
- **Map-based sets** (`Enum.uniq`): `maps:put/3` prepends, and `Term.getMapKeys_single` turns a
  lookup into `Term.mapLookup`. Model the set as `seen.map (·, true)`.
- **`=:=` with the atom on the left:** use `Term.compareExact_eq_symm` before
  `Term.compareExact_eq_atom`.
- **"failed to generate equational theorem"** (overlapping clauses, e.g. `List.last/2`): unfold
  with `rw [f.eq_def]` instead of `simp [f]`.
- **Recursive lemmas** can't be `have`s in a proof. Put them in a postlude as top-level theorems
  with pattern-matching recursion; Lean finds the structural recursion on `Term`/`List`.

## Gotchas found so far

- **Proper lists.** `is_list/1` is true for improper lists like `[1 | 2]`, where `List.flatten/1`
  and `length/1` raise. Laws require `is_list(List.flatten(list))` or `is_integer(length(list))`.
  A `requires:` that raises excludes the input.
- **Whole functions get translated, including clauses a law never takes.**
  - `size/1`'s binary clause reaches `String.length` → `String.Unicode`. Cut off
    `String.length/1`. `String.Unicode` itself does verify with `options: [maxRecDepth:
    10_000]`, but slowly (about 34 s; upstream #66). Prefer a cutoff when the law never needs it.
  - `compact/1` and `uniq/1` have a `property \\ nil` default, so the property clause
    (`fetch_property/2`, which does string handling) is translated too. Cut off
    `StandardFilter.fetch_property/2`.
- **Consolidated `Enumerable` dispatches to every impl.** Cut off `count`, `member?`, `slice` and
  `reduce` for every non-list impl (`only_list_enumerables()`), plus `:lists.seq` for ranges.
- **Regex is unsupported (`:re`).** On OTP 28+, `~r` compiles to an inline `:re.import/1` call,
  so cut off that as well as `Regex.*`. Embedded regex literals also need
  `options: [maxRecDepth: 100_000]`.
- **Unsupported BIFs seen so far (Lynx 0.2.0 from Hex, not rechecked on 0.3.0):**
  - `:erlang.split_binary/2` (`Integer.parse`)
  - `:erlang.list_to_bitstring/1` (some `String` functions). Modeled since 0.3.0, so the
    `String.first/1` and `String.last/1` cutoffs may no longer be needed.
  - the `:unicode` module's NIFs (e.g. `characters_to_binary`, behind `String.Chars.List`). Not
    modeled on `main` either (checked 2026-12-12 at `fc77a1e`), and no issue or PR is open
    upstream.

  Find a cutoff, or file an issue upstream (the user files GitHub issues).
- **Maps bind each key once since 0.3.0.** `maps:put/3` is `Term.mapPut`: it replaces a bound
  key in place and appends a new key after every entry. `Uniq.lean` models the seen set in that
  order (`seen ++ [x]`).
- **Cyclic module calls are rejected, permanently.** Upstream #51 closed as a design choice:
  cycles "should be fixed in the library". Examples here: `String.Chars` impls in Solid that call
  each other, `String.Chars.Decimal` → `Decimal` → `String.Chars`, and `Parser` ↔ tag modules.
  Only a code change removes them.
- **Cutoffs can target private functions:** `cutoff &Mod.private_fun/2` works.
- **More cutoffs for list laws:**
  - `first/1` and `last/1` reach `String.first/1` and `String.last/1` (`list_to_bitstring`).
  - `first/1`'s map clause reaches `Enum.take/2`, which forms an `Enum` ↔ `IO` cycle.
  - `raise %Solid.ArgumentError{}` reaches `Kernel.Utils.raise/1`, which leads into the
    `String.Chars.Decimal` cycle.
- **`concat/2` retries itself** after `Enum.to_list` or after wrapping its input, which isn't
  structural. `termination_suffix … "partial_fixpoint"` verifies quickly here (small function),
  and the proofs unfold it with `«concat/2».eq_def`.
- **`mix format`**: `prelude`/`postlude` are in `.formatter.exs` `locals_without_parens`.

## Backlog

Roughly easiest first. Each needs its statement reviewed by a human before the proof work.

1. ~~Finish the open list laws.~~ Done 2026-12-13.
2. ~~Review the 🆕 statements.~~ Done 2026-12-14. Next, more list filters on the same recipe.
   Candidates:
   - `size(reverse(l)) === length(List.flatten(l))`
   - `uniq(reverse(l))` against `reverse(uniq(l))`. Not equal in general: decide the statement
     first.
   - `compact(uniq(l)) === uniq(compact(l))`
   - `concat(l, []) === List.flatten(l)`
   - `join` is blocked: `to_str` reaches the `String.Chars` impls and their Decimal cycle.
3. **Totality for the crash classes found by fuzzing** (`FUZZ_FINDINGS.md` on the fuzz branch).
   Example: `compact/2` and `map/2` with a property never raise for lists of maps.
4. **Lexer**: see **Lexer probe** below. The float-overflow crash is fixed (#260), so the
   totality law is ready for proof work.

Out of reach for now:
- Decimal-based numeric filters (sequential level).
- `Solid.parse/1` end to end (the `Parser` ↔ tag modules cycle).
- Regex filters (`strip_html`, `escape_once`).
- `date`.

## Lexer probe

`laws/lexer_test.exs` states totality of `Lexer.tokenize_object/1` for every binary after `{{`.
It's tagged `:probe` and excluded by default. Run it with
`MIX_ENV=laws mix test laws/lexer_test.exs --include probe --timeout 600000`.

**What translates fine:** everything else the object path reaches. That covers:
- `String.to_integer/1`, `String.to_float/1` and `String.to_atom/1`;
- `binary_part/3` and the binary pattern matches;
- `Map.fetch!/2` on the special-token map.

Lean also proved termination on its own for every recursive helper except one: `number_end`,
`identifier_end`, `string_end`, `drop` and the others all passed.

**Blockers, in order:**
1. ✅ **Error messages: resolved 2026-12-12 by a `lib/solid/lexer.ex` change.**
   - The old messages interpolated `String.first(text)` and `[quotes]`. That pulled in every
     `String.Chars` impl (including the `String.Chars.Decimal` → `Decimal` cycle), Unicode
     tables and `:unicode` NIFs.
   - They now build the message with `<>`, using `first_char/1` (a `::utf8` match that falls
     back to the first byte) and `<<quotes>>`. Use `<>`, not `#{}`: interpolation compiles a
     `String.Chars` fallback that Lynx translates even though it's never taken.
   - The probe translates with no `PROBE ONLY` cutoffs.
   - The only user-visible change is in "Unexpected character": a character made of several
     codepoints is quoted up to its first one. See CHANGELOG "Enhancements" and the
     `test/solid/lexer_test.exs` case "errors quote the first codepoint…".
2. ✅ **Termination of `tokenize/4`: solved on 2026-12-13 by a `lib/solid/lexer.ex` change.**
   - **Why it failed:** Lynx 0.2.0 translates `{:string, …, rest, …} = tokenize_string(…)` as a
     `match` with no equation. In the decreasing goal, `rest` is therefore unrelated to the input,
     and no `decreasing_by` can prove it shorter. The number and identifier branches have the
     same problem: `len` comes from a tuple match, so Lean can't know it is positive. Lean
     reports only the first failing call.
   - **The fix (about 30 lines in `tokenize/4`, applied 2026-12-13):**
     - The quote branch calls `string_end/5` itself.
     - Every multi-byte branch slices its `rest` out of the tail its own pattern matched
       (`<<first, after::binary>>`), never out of `text`.
     - `binary_part` never grows its input, so the recursion shrinks by at least one byte
       whatever `len` is.
   - **The prelude (`laws/lexer_prelude/LexerTermination.lean`):**
     - proves `binary_part/3`'s result measures no more than its input;
     - adds a `binary_part_facts` tactic;
     - extends `decreasing_trivial`.

     With both, `Elixir.Solid.Lexer` verifies in 1.3 s with **no `termination_suffix`**.
     `partial_fixpoint` timed out after 220 s.
   - **Behaviour is unchanged.**
     - 985/985 tests pass, integration included.
     - A differential fuzz over 300k random inputs from a lexer-heavy alphabet gives identical
       results. It compares old and new `tokenize_object`, `tokenize_tag` and the liquid-tag mode.
     - `tokenize_for_liquid_tag/4` is unchanged: the object law doesn't reach it. It needs the
       same change before any tag law.
   - **Performance is unchanged:** `binary_part/3` and `<<x, rest::binary>>` both make O(1)
     sub-binaries. An A/B run of `Solid.parse` (bench fixtures, a 2,000-line token-heavy
     template, 50 KB tokens) differed by −2.0% to +0.1%, within noise.
   - `laws/lexer_test.exs` uses `prelude "lexer_prelude"` and no `termination_suffix`.
   - **Upstream context:** Lynx `main` hit the same `partial_fixpoint` blow-up (`c84bc03`, reverted
     in `e58a6e0`). That revert relies on a Lean nightly fix (lean4#17086/#17087), and `main`
     still pins v4.36.0.

   History of the original problem: the quoted-string branch (`lexer.ex:283`) recurses on the
   `rest` returned by `tokenize_string/3`, and Lean can't see that it's shorter.
   - `termination_suffix … ~LEAN"partial_fixpoint"` is accepted, but its monotonicity check
     timed out at `lexer.ex:243`. That was after 220 s at `maxHeartbeats: 4_000_000`, 20× the
     default.
   - The translated `tokenize/4` is 576 lines of Lean, out of 1,232 for the whole Lexer.
3. ✅ **The law was false: fixed on main by #260 (2026-12-13).** `String.to_float/1` raised on
   literals that overflow a double:

   ```elixir
   Solid.parse("{{ " <> String.duplicate("9", 400) <> ".0 }}")
   # ** (ArgumentError) … not a textual representation of a float
   ```

   The tag path raises too (`{% if 999….0 %}`). Fuzzing never generates 300+ digit floats, so
   it missed this. Per the ground rules, proof work stopped. It needs one of these, decided by a
   human:
   - a `lib/` fix: return `{:error, "Invalid number", …}` or similar, which makes the law true;
   - a weaker `requires:`, which would hide a real crash.

   Integers are fine, since bignums never overflow.

   **The fix:** `number_token/3` now calls `to_float/1`, which rescues the `ArgumentError` and
   returns `%Decimal{coef: :inf}` with the literal's sign, as Liquid Ruby renders `Infinity`.
   The counterexample now parses, and the negative one renders `-Infinity`. Two changes in the
   probe follow from it:
   - It no longer uses `no_error_formatting()`. That cuts off `ArgumentError.exception/1`, which
     the rescue now reaches.
   - It cuts off `IO.warn/1`. `String.starts_with?/2` warns only on an empty prefix, and the
     lexer always passes `"-"`. Without the cutoff, Lynx rejects the `IO` ↔ `Enum` cycle.

   Once the law is true, the proof is induction over `tokenize/4`'s about 13 branches. It's
   the same shape as `size_is_length` but much bigger. `tokenize_for_liquid_tag/4` (tags) is a
   near-copy with the same issues.

**Upstream status (checked 2026-12-12):** no open issue or PR on Unicode support. That's why
blocker 1 was fixed in Solid rather than waiting on Lynx: `:unicode` NIFs aren't modeled, and
cycles through `String.Chars` won't be supported (upstream #51).

**Gates before investing:**
- ~~`reverse` is proven (induction over translated recursion).~~ Done, 2026-12-13.
- One law over binaries is proven (recursion on bitstrings).
- ~~The float-overflow crash is resolved, or the law restated (see blocker 3).~~ Fixed by #260.
- ~~The termination patch is approved.~~ Applied, 2026-12-13.
- ~~The user has approved the error-message refactor.~~ Done, 2026-12-12.
- Ideally a lexer change is coming up, so the effort goes into proving the new lexer agrees with
  a reference version. That's worth more than totality, which fuzzing already covers well
  (82.6M inputs without a crash, though it missed the float overflow).

## Log

- **2026-12-12:** Set up the worktree, the `:laws` env and the shared cutoffs. Moved off Decimal
  (the `abs` law reached sequential Decimal code). Proved `size_is_length`. Translated `reverse`,
  `compact` (×2) and `uniq`; their proofs are open.
- **2026-12-12:** Lexer probe (`laws/lexer_test.exs`, `:probe`). Translation works apart from
  the error-message interpolations. `tokenize/4` termination is the wall: `partial_fixpoint`
  monotonicity didn't finish in 220 s at 4M heartbeats. Findings are in **Lexer probe**.
- **2026-12-12:** Applied the lexer error-message refactor (`first_char/1`, `<<quotes>>`), with a
  test and a CHANGELOG entry. Removed the probe's `PROBE ONLY` cutoffs. Blocker 1 is resolved;
  the next wall is `tokenize/4` termination.
- **2026-12-13:** Lexer:
  - Found why `tokenize/4` termination fails: tuple matches carry no equations.
  - Reshaped `tokenize/4` so each branch slices `rest` from its own match, plus a prelude.
    The Lexer now verifies in 1.3 s with no suffix. Behaviour checked by tests and a
    differential fuzz; speed by an A/B benchmark. Applied to `lib/` after approval.
  - **The totality law is false:** a 400-digit float literal makes `Solid.parse` raise. Proof
    work on it stopped.

  List laws:
  - Proved `reverse`, both `compact` laws and `uniq` with shared postlude lemmas.
  - Added and proved three new laws (🆕, awaiting statement review): `first`/`last` via
    `reverse`, `concat(nil, l)`, and the size of `concat`.
  - Added `prelude`/`postlude` to `.formatter.exs`.
  - `MIX_ENV=laws mix test`: 6 groups pass, with the probe excluded.
- **2026-12-13:** Rebased on `main` (Solid 1.5.2) and moved to Lynx 0.3.0 and Decimal 3.2.1.
  - `expects:` became `ensures:`.
  - Removed the `no_parens_remote/2` cutoff (built into Lean now).
  - Fixed `Uniq.lean` for the new `maps:put/3`, which appends new keys.
  - The lexer prelude calls `lynx_injected_extraction_facts` (renamed upstream) and
    `ite_eq_left`/`ite_eq_right` (`if_pos`/`if_neg` are deprecated).
  - Dropped simp arguments 0.3.0 made unused: `simp` now evaluates `is_list/1` on known lists.
  - `MIX_ENV=laws mix test`: 6 groups pass. The probe still fails only on its `sorry`.
- **2026-12-13:** Rebased on `main` again, which brings the float-overflow fix (#260) and the
  huge-range fix (#259). The probe needed `cutoff &IO.warn/1` and no `no_error_formatting()`
  (see blocker 3). It translates and terminates; only its `sorry` fails. The 6 groups still pass.
- **2026-12-14:** Concat review:
  - `concat_nil_left` approved. Added `concat_empty_left` (`concat([], l) === l`), approved with
    it and proved through the new `Concat.concat_empty` lemma.
  - Added six `concat` lines to the filter integration scenario (empty list, empty string, a
    nested right side); all match the reference renderer.
  - `first_of_reverse_is_last` approved, after adding four `first`/`last`/`reverse` lines to the
    filter scenario (nested and empty lists) that match the reference renderer.
  - `concat_size` approved, after adding two mixed nested/flat `concat … | size` lines to the
    filter scenario that match the reference renderer. No agent-written statement awaits review.
  - `MIX_ENV=laws mix test`: 6 groups pass, with the probe excluded.
