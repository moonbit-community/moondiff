# Top-Level Alignment Principles

[中文版](./INTERNAL_CN.md)

Top-level alignment decides which declarations in an old MoonBit source file correspond to which declarations in a new source file. Because it runs before fine-grained diffing inside declarations, its choices determine whether a change appears as an **edit** to an existing declaration, a **deletion**, an **insertion**, or a **move/reordering**.

> **Core design philosophy:** Prefer predictable false negatives over misleading false positives. Pairing two unrelated declarations makes a rewrite look like a small edit, which is far more confusing than showing a clean deletion and insertion. Every accepted pair must have a clear identity story; uncertain cases remain visibly uncertain.

---

## Mental Model

A source file is modeled as an ordered sequence of **declaration units**:

- Each unit wraps one top-level declaration plus its parser-visible leading material (such as doc comments and separators).
- Standalone parser-visible material at the end of a file stays as its own unit so nothing is silently dropped.
- Every unit records an exact zero-based, half-open line range from its first visible CST node through its last visible CST node. Later stages never recompute ranges from sliced text or neighboring units.
- Blank-only lines **inside** a unit's span stay in that unit. Blank-only gaps before the first unit, between units, or after the last unit are not assigned to any unit.

Top-level alignment has **two jobs** (and intentionally leaves intra-declaration changes to the structural or lexical diff):

1. Establish declaration identity between old and new versions.
2. Decide whether the detailed diff should run **per declaration** (`PerUnit`) or across the **whole root list / file** (`RootList` / `Whole`).

---

## Guiding Principles

1. **Identity before similarity** — Direct identity evidence always beats structural or visual resemblance (explicit identity marker > semantic role > unique exact structure > fuzzy similarity). A similar-looking new declaration cannot steal the counterpart of a declaration whose identity is already known.
2. **Stronger matches become anchors** — Once a strong stage establishes a pair, that pair is locked as an anchor. Anchors partition the file into regions; later heuristic matching only compares candidates within the same anchor region, preventing a move across a known declaration from being misread as an in-place rename.
3. **Ambiguity means no match** — Heuristic matching requires a strict mutual best match (old prefers new *and* new prefers old). Ties are never broken by source order; equally plausible candidates remain deleted and inserted.
4. **Determinism over global optimization** — Matching runs in a fixed evidence hierarchy where each stage consumes only remaining unmatched units. Adding an unrelated declaration will not reshuffle already established pairs.
5. **Graceful degradation** — Alignment improves presentation, but is never required to produce output. Parse failures, exhausted budgets, or zero trustworthy pairs fall back cleanly to a `Whole` comparison while keeping the selected scope complete.

---

## Staged Evidence Hierarchy

The matcher consumes unmatched declarations from strongest evidence to weakest:

| Stage | Evidence | How ties / edge cases work |
| --- | --- | --- |
| **1. Explicit identity** | Stable identity metadata (such as `///\|UUID(...)`). | Authoritative even across moves and major rewrites. Duplicate IDs pair deterministically in occurrence order. Partial metadata creates anchors for the rest. When `--ignore-comments` is active, comment-based identity metadata is ignored so ignored comments cannot alter declaration identity. |
| **2. Semantic identity** | Declaration category, name, receiver, trait context, and ownership boundary. | Handles insertions, deletions, and reordering regardless of line numbers. Repeated identical semantic identities pair deterministically by occurrence order rather than body similarity. |
| **3. Exact structural identity** | Complete structural fingerprint that is identical and **unique** on both sides. | Pairs moved or anonymous declarations without semantic names. Duplicated fingerprints remain unpaired because equivalence alone does not identify which occurrence maps to which. |
| **4. Constrained fuzzy similarity** | Structural continuity (with name separated from body) + name resemblance. | Restricted to the same declaration category, receiver/ownership kind (e.g., reference vs. value receiver cannot cross-match), and anchor region. Rejects conflicting explicit IDs, ties, non-mutual matches, and anchorless global guessing. |

---

## Special Case: Helper Extraction Continuity

When an old declaration is refactored into two new declarations—a small **wrapper** keeping the original name plus a newly named **helper** carrying most of the old body—semantic identity favors the wrapper while body continuity favors the helper.

Alignment conservatively favors implementation continuity **only when all of the following hold**:

- The wrapper directly delegates at its tail to one nearby helper.
- The helper lives in the same declaration context / ownership boundary.
- The wrapper is small relative to the old implementation.
- The helper distinctively preserves a strong portion of the old computation structure (discounting incidental changes like comments and the helper's new name).
- No other old declaration is an equally plausible source for that helper.

When accepted, the old declaration pairs with the helper, and the wrapper is shown as inserted (and excluded from later rematching). If any condition is weak—non-local helper, conditional delegation, ownership mismatch, substantial body left in the wrapper, or competing candidates—the normal semantic pairing stands. This targets one clear refactoring shape, not arbitrary many-to-many splits or merges.

---

## From Alignment Plan to Diff Output

```text
Parse & collect units
  ├── Parse error / top-level budget exceeded      ──► Whole fragment (lexical fallback)
  ├── UUID matching enabled & all units have UUIDs ──► PerUnit → TopLevelDiff (separate deletes/inserts even with 0 matches)
  ├── Otherwise, zero trustworthy correspondences  ──► RootList → Whole fragment
  └── Otherwise, ≥ 1 trustworthy correspondence    ──► PerUnit → TopLevelDiff (independent sections)
```

### Sectioned (`PerUnit`) output

- Paired declarations are diffed against each other; unpaired old units become `Deleted`; unpaired new units become `Inserted`.
- The result stores a stable section table alongside independent `old_order` and `new_order` sequences.
- Each section's `HunkDocument` uses **local, zero-based coordinates**; original file line coordinates live solely in the section's `LineRange`.
- **In sectioned Lexical mode:** Every section with a text change emits a single local hunk spanning its complete old and new declaration ranges (ignoring `context_lines`); unchanged sections stay empty. No synthetic sections are created for unassigned blank-only gaps, so changes confined to those gaps produce no hunks and `DiffStatus::NoStructuralChanges`.

### Pure reordering

Reliably matched declarations stay in the result even when their local hunk documents are empty. When `old_order` and `new_order` cross, `reordered` is set and status becomes `DiffStatus::Reordered`—without falling back to a whole-file text diff or turning moves into delete+insert pairs.

---

## Resource Bounds & Scoped Budgets

Similarity work can grow quickly on large unmatched regions, so each phase runs inside an independently budgeted scope using the same configured per-scope ceiling (`ScopeBudget`):

| Scope | What it covers | Behavior when exhausted |
| --- | --- | --- |
| **Top-level planning** | Alignment heuristics across declaration units. | Aborts partial planning and falls back to one `Whole` lexical fragment. |
| **`RootList` comparison** | Whole root-list AST diff when no `PerUnit` anchors exist. | Falls back to one `Whole` lexical fragment. |
| **`PerUnit` section** | Each declaration section gets its own fresh scope (not charged to a shared file total). | Only that section degrades to lexical diff and records a `FallbackReason` on its fragment; all other sections remain structural. |

> **Context radius note:** `Whole` lexical diffs and AST-fallback lexical fragments use the caller's compact `context_lines` radius, unlike sectioned Lexical mode's full-declaration hunks.

---

## Expected Behavior in Common Scenarios

| Scenario | Conceptual Result |
| --- | --- |
| New declaration inserted before unchanged ones | Existing declarations keep their identities; new one is inserted. |
| Top-level declarations reordered | Strong identities follow declarations regardless of line position; pure moves yield `Reordered`. |
| Declaration renamed beside stable neighbors | May pair via constrained fuzzy similarity within the same anchor region. |
| Similar declaration moves across a stable anchor | Stays deleted + inserted instead of guessing a rename. |
| Multiple candidates are equally similar | No heuristic pair is created. |
| Identical anonymous content appears once per side | Paired via exact structural identity. |
| Identical anonymous content is duplicated | Left unpaired at the structural-fingerprint stage. |
| Large body extracted into a nearby helper | Helper continues the old declaration; small wrapper appears inserted. |
| Distant text edits inside one aligned declaration (Lexical mode) | One local hunk covers the entire declaration, including stable interior lines. |
| Blank-only lines edited before, between, or after aligned declarations | Sectioned Lexical mode emits no hunks (`NoStructuralChanges`); `Whole` lexical mode still reports them. |
| Parsing or top-level alignment hits a limit | Falls back to a single `Whole` fragment. |
| One declaration hits a local diff limit | Only that section falls back to lexical diff; other sections stay AST-diffed. |

---

## Deliberate Limitations

The matcher intentionally does **not**:

- Treat similarity alone as proof of identity.
- Match heuristically across established anchor boundaries.
- Use source order to break similarity ties.
- Guess correspondences among duplicated exact structures.
- Reconsider strong matches after weaker evidence appears.
- Model arbitrary many-to-many declaration splits or merges.
- Synthesize sections for whitespace-only gaps outside visible unit ranges.
- Sacrifice output completeness when precise alignment is unavailable.
