---
name: pypolars-test-parity
description: Use when adding or reviewing tests for any Polars.jl function that wraps a
  py-polars/upstream-polars capability — after filling an API gap, before considering a wrapped
  operation done, or when auditing an existing testset for gaps or for tests that add nothing.
---

# py-polars test parity

## Overview

Port the cases that a mistake in *this repository* could break, and leave the rest upstream (see
"What to port").

For those, the upstream input data IS the test — copy it verbatim, don't invent your own. py-polars'
`test_rle`'s input is `[1, 1, 2, 1, None, 1, 3, 3]`: the value `1` appears on **both sides of a
null** specifically to prove a null breaks a run instead of merging it. A hand-written
`[1, 1, 2, 2, 3]` passes against a broken implementation that merges runs across nulls — and ours
could be broken like that, as `rle` in `c-polars/src/expr/mod.rs` is a workaround of our own. Our
first-draft tests are consistently happy-path only (clean finite in-domain values); upstream
deliberately drives null / NaN / domain-edge / empty / wrong-dtype cases. What counts is how much one
case can detect, not how many cases there are.

## What to port — only what a mistake here could break

A sweep that ported everything left 39,000 checks. Three quarters were taken out again, most of them
because they tested polars rather than Polars.jl, and polars runs those tests itself. Before porting a
case, ask:

> **Which line of `src/` or `c-polars/src/` would have to be wrong for this case to fail, while the
> cases we already have still pass?**

If there is none, don't port it. Lines that can be wrong here, and what each needs:

| What can be wrong here | What to test |
|---|---|
| the call itself: wrong function, argument order, a Cargo feature that is off | **one real call to every wrapped function, always**, with its values checked |
| an option that is dropped, or passed as another one | each keyword with a value other than its default *and* once without it, on input where the two differ |
| an option that picks other compiled code (a compression, a join type, an engine) | each of its values once, since each can be behind its own Cargo feature |
| forms of an argument: `String`, `Symbol`, `Expr`, vector, curried, eager and lazy | each form that has its own method |
| values going in and out of Julia: `missing`, `NaN`, dates, lists, structs, non-ASCII text | each type once *per conversion* (reading a column, building one, a literal), not once per function |
| errors: a bad input must raise, not abort the process | one per function, see Step 5 |
| code of our own: argument checks, workarounds (`grep -rn "polars 0.55" c-polars/src src`) | in depth, every branch. Here all of upstream's edge cases count |

Not worth porting: one kernel over many sizes, dtypes or null patterns; what the optimizer does with a
plan; how expressions combine when each is tested already; regression tests of polars' own bugs.
`test_filter`, for example, filters every length from 0 to 63 and three longer ones, because polars
reads the mask 64 bits at a time. Our `filter` does the same for all of them, so no mistake here fails
one length and not another.

What this gives up is noticing that a new polars version changed a result. A bug of polars that a user
of Polars.jl ran into is worth one small test, with a comment that says so.

## Step 1 — locate the upstream test (do not guess paths)

py-polars is not installed locally and should not be pip-installed. Guessing wastes time
(`py-polars/tests/unit/operations/test_math.py` looks right for trig and 404s — trig lives in
`series/test_series.py`).

```bash
gh api -X GET search/code -f q='"arccos" repo:pola-rs/polars path:py-polars/tests' --jq '.items[].path'
```

The search often returns several files (a dedicated `test_<fn>.py` plus incidental hits where the
function is just used inside a test of something else, e.g. searching `pct_change` also turns up
`test_with_columns.py`). Prefer the file whose name matches the function; open the incidental hits
only to confirm they don't add a fixture the dedicated file lacks — usually they don't and can be
skipped.

To enumerate the whole tree instead:

```bash
curl -sSL "https://api.github.com/repos/pola-rs/polars/git/trees/main?recursive=1" \
  | python3 -c "import json,sys; [print(e['path']) for e in json.load(sys.stdin)['tree'] \
      if e['path'].startswith('py-polars/tests/unit/') and e['path'].endswith('.py')]"
```

## Step 2 — fetch raw, not rendered

```bash
curl -sSL -o test_rle.py \
  https://raw.githubusercontent.com/pola-rs/polars/main/py-polars/tests/unit/operations/test_rle.py
```

Use `curl` against `raw.githubusercontent.com`, **never WebFetch** — WebFetch converts to markdown
and mangles source. Cache fetched files on real disk (e.g. `/home/simba/workspace/pypolars-ref/`),
not `/tmp` (tmpfs here) or in-repo.

## Step 3 — extract the fixture before touching Julia

For each upstream test that is worth porting, record verbatim: input values, expected output values,
any pinned dtype (`pl.get_index_type()` → `UInt32` here). Write this into a parity note first, so the
Julia test is derived from upstream, not from whatever the implementation happens to return.

## Step 4 — classify every upstream test

"What to port" decides first. A "yes" below is for cases that pass it.

| Category | Port? | Notes |
|---|---|---|
| Tests polars itself | no | nothing in this repository could make it fail; write it down as skipped, with the reason in a few words |
| Happy path | once per function | usually already covered |
| Null, NaN, domain edge | in the input of the happy path | one column with a `missing`, a `NaN` and an edge value does it, e.g. `arccos(π)`→NaN, `log10(0)`→-Inf. Tests of their own only where code of ours handles them |
| Non-default parameter value (offset, ties-mode, ddof, negative `n`, …) | yes | e.g. `pct_change(n=-1)`, `rank(method=...)` — these are exactly the "our test only exercises the default" gap this sweep targets; classify as this, not "happy path" |
| Empty input | if code of ours sees it | e.g. building or reading a column without values |
| Wrong-dtype raises | **yes, high priority**, one per function | see Step 5 |
| Property-based (`@given`/hypothesis) | no | doesn't port mechanically |
| Exact upstream error-message text | no | our messages come from Rust and differ |
| numpy/pandas/Arrow interop, `to_numpy` | no | not applicable |
| `collect(engine="streaming")` | no | the engine is polars' own; `test/lazyframe/streaming.jl` checks that `engine = :streaming` reaches it, though only for a query with a Julia function in it |
| Argument-type overload we don't have (e.g. passing a `pl.Series`/expression where our binding only accepts a literal) | no | py-polars-only API surface; note it under Step 8 as a divergence, don't force it into another row |

## Step 5 — wrong-dtype tests are process-abort checks here, not input validation

Upstream `test_trigonometric_invalid_input` asserts `sin()` on a String series raises — routine
input validation in Python. Here it is load-bearing: `polars_series_get` and
`polars_dataframe_show` both used to **abort the entire Julia process** on a bad input path before
being converted to the out-param + error-pointer FFI convention (see `CLAUDE.md`). An upstream
"raises on wrong dtype" test becomes a `@test_throws PolarsError` here, worth porting even when the
happy path is already covered — it is the only thing standing between "raises cleanly" and "kills
the process," and only a live run proves which one currently happens. One per function is enough: the
other dtypes take the same way back through the C ABI.

## Step 6 — idiom translation

| py-polars | Polars.jl |
|---|---|
| `None` | `missing` |
| `assert_frame_equal(a, b)` | column-wise `@test r[:col] == …` |
| exact compare, any `missing`/`NaN` present | `isequal(actual, expected)`, never `==` — `==` against a `missing`-bearing vector silently evaluates to `missing`, not `false`, and the `@test` reports it as non-boolean rather than as a mismatch |
| float compare, all-finite | `≈` |
| float compare, mixed `missing`/`NaN`/finite | `approx_or_missing(actual, expected)` (`test/fixtures.jl`) |
| `pytest.raises(E, match=…)` | `@test_throws PolarsError` — **do not assert the message text**, ours comes from Rust and differs |
| `pl.get_index_type()` | `UInt32` |
| `.unnest("a")` on a struct-returning result | Struct field access, see `test/datatypes/structs.jl` |
| `np.log1p(x)` | `Base.log1p.(x)` |

## Step 7 — verify live before asserting, always

Never write an expected value copied from upstream without first running it and observing the
actual output — a clean `cargo build` is not evidence a path is safe (`CLAUDE.md` documents
`decompress`/panic bugs that only surface at runtime), and this sweep deliberately drives `NaN`,
empty, and wrong-dtype inputs that have aborted this process before.

| Live result vs. upstream | Action |
|---|---|
| Matches | Assert it |
| Differs, Julia-side cause (wrapper/marshalling/missing kwarg) | Fix `src/`, then assert upstream's value |
| Differs, Rust/FFI/Cargo-feature cause | `@test_broken` + a parity-note entry explaining why, do not silently skip |

A running Julia session does not pick up a `cargo build` — restart it after any Rust change before
re-testing.

**Then check that the test can fail.** Leave the option out of the call, or flip it: if the test still
passes, it checks nothing. Options that often change no value can still show elsewhere:
`maintain_order` and `stable` in `explain(...)`, compression and row group sizes in the size of the
file. Two ways to end up with a test that can't fail: only checking `isa` or that nothing was thrown,
and a write followed by a read, which gives the same values whatever the options were.

## Step 8 — record API divergences the upstream tests reveal

Reading upstream tests surfaces API surface you didn't know existed — e.g. `df.get_column("x",
default=…)` returns the default instead of raising. When this happens, either implement it or
write down the deliberate omission. Never leave it silently divergent.

## Step 9 — don't conflate same-named functions

`Expr.item()` (aggregation, errors on N≠1 values) and `DataFrame.item()` (1×1 accessor) share a
name upstream but are different functions. Confirm which one the upstream test actually exercises
before porting its assertions.

## Output format

Per function: upstream file + test name, the fixture (input/expected), Step-4 category, whether our
test already covered it. A test that is skipped as polars' own gets a line too, so that the next sweep
doesn't look at it again. Draft the note with Steps 1-4 before touching Julia — the live-verify
outcome (Step 7) is filled in afterward, once the test is actually patched and run; leave it as
"TBD" until then rather than skipping the field. Keep a running ledger (one row per swept function:
`function | our test file | upstream file::test | status | note`) so a sweep spanning many
functions is resumable.

## Common mistakes

- Porting a whole upstream file because it is there. Expect to skip most of it.
- Adding a loop over dtypes × sizes × options where only the options go through code of ours.
- Guessing an upstream path instead of searching (`test_math.py` doesn't exist; see Step 1).
- Using WebFetch instead of raw `curl` — it mangles Python source.
- `==` instead of `isequal` on a vector containing `missing`/`NaN` — passes silently instead of
  failing, because `missing == missing` is `missing`, not `true`.
- Asserting Rust error message text instead of just the exception type.
- Porting `@given`/hypothesis, `to_numpy`/pandas interop, or `engine="streaming"` cases.
- Skipping the live-verify step and trusting upstream's expected value blindly — the two live
  incidents this exists to catch never look like a compile error.
