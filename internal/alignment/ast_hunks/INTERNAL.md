# AST Line Alignment and Hunk Construction

[中文版](./INTERNAL_CN.md)

The `ast_hunks` package bridges **syntax-level match positions** and **line-level display geometry**. The AST matcher tells us which source spans are `Unchanged` or `Novel`; renderers instead need ordered left/right rows, compact changed hunks, and context windows.

It intentionally does **not** decide syntax identity, compute intraline highlight spans, validate out-of-bounds positions, choose fallback policies, or build final `DiffBlock` values—those remain with the AST matcher and the surrounding `internal/alignment` pipeline.

---

## Core Design: Two Parallel Products

`ast_hunks` constructs two separate structures from the same input positions:

1. **Complete line-pair table** (`all_matched_lines_filled`) — Every displayable line from both sides in monotonic order, including lines with no syntax spans (blank lines, whitespace, etc.).
2. **Sparse changed cores** (`matched_pos_to_hunks`) — Compact `AstHunk` regions recording only lines implicated by `Novel` spans.

Later, `contextual_index_range_for_hunk` locates each sparse core inside the complete table and expands it by the caller's context radius. Keeping the complete display geometry separate from changed cores prevents context or syntax-free lines from ever being mistaken for changes.

---

## Input & Coordinate Model

Each side supplies an ordered stream of `MatchedPos` items, each carrying a single-line span and one of two kinds:

- **`Unchanged`** — Carries an array of opposite-side spans (which may be empty after source filtering).
- **`Novel`** — Marks syntax with no unchanged counterpart.

**Coordinate convention:** Input spans use **1-based** line numbers. Every line index exposed by `ast_hunks` is converted to a **0-based** index into the caller's source-line array (declaration-local in per-unit diffs, file-local in whole diffs).

### Display rows `(Int?, Int?)`

| Pair | Meaning |
| --- | --- |
| `(Some(lhs), Some(rhs))` | Show both source lines on the same row. |
| `(Some(lhs), None)` | Show a left-only row. |
| `(None, Some(rhs))` | Show a right-only row. |
| `(None, None)` | Invalid; never intentionally emitted. |

> **Important:** A paired row `(Some(lhs), Some(rhs))` does **not** prove the two lines have identical text. It may come from an unchanged anchor, a changed line that retains unchanged tokens, or single-line gap compaction. Callers must check novel-line sets and exact text equality to classify context vs. change.

### `AstHunk` structure

- `lines`: sparse, ordered changed core (no context lines).
- `novel_lhs`: set of left line indexes containing at least one `Novel` span in this hunk.
- `novel_rhs`: corresponding set for the right side.

Because `novel_lhs` and `novel_rhs` are side-specific, a paired row can be novel on only one side (e.g., when a line keeps unchanged tokens while gaining or losing others).

---

## Stage 1: Building the Complete Line-Pair Table

### 1. Conservative unchanged anchors

All `Unchanged` span pairs are collapsed to line-to-line relations. A two-sided anchor is accepted **only** when:

- The relation is **unique in both directions** (current line maps to one opposite line, and that opposite line maps back only to the current line), and
- Accepted anchors increase monotonically on both sides.

Ambiguous many-to-many or crossing relations are never guessed; their lines are inserted later as one-sided rows so content is preserved without inventing dubious alignments.

### 2. Restoring every observable line

Starting from accepted anchors, the builder merges all syntax-referenced lines and uses the source-line arrays to restore remaining lines:

- Leading and trailing lines pair positionally while both sides have lines, with excess lines emitted one-sided.
- Exactly empty lines (`""`, not whitespace-only) immediately before a two-sided anchor are paired backward on both sides.
- Missing indexes between observed lines are filled as one-sided rows so every side stays contiguous and strictly increasing (ignoring `None`).

### 3. Compacting 1-for-1 replacement gaps

If filling creates a run of left-only rows followed by right-only rows with **exactly one line on each side**, those two rows compact into a single paired row so simple 1-line replacements render side by side. Larger runs remain separate one-sided rows rather than speculatively pairing lines without AST evidence.

---

## Stage 2: Building Changed Hunk Cores

### 1. Collecting and ordering novel lines

Every line containing a `Novel` span is a changed line. Between consecutive unchanged anchors, novel lines are ordered deterministically:

1. Novel positions on the **previous anchor line** come first.
2. Lines with **no unchanged line relation** come next.
3. Positions attached to the **following anchor** come last.

Changed lines that also carry unchanged syntax can reuse the next increasing opposite-line relation to share a row; lines without that evidence remain one-sided. Afterwards, all novel-line sets are merged back so no changed line is ever lost for lacking an anchor.

### 2. Enforcing strict monotonicity

Candidate rows are normalized so both sides increase strictly. If one side's coordinate repeats or moves backward, only that coordinate becomes `None` while the other side is kept; a row is dropped only if both sides disappear.

### 3. Grouping into raw hunks

Normalized changed rows group into raw hunks using a fixed **4-line proximity threshold** (independent of `context_lines`): a row joins the current hunk if its left coordinate is within 4 lines of the core's latest left coordinate **or** its right coordinate is within 4 lines of the latest right coordinate. Being side-aware lets insertions and deletions stay grouped whenever either side is locally continuous.

---

## Stage 3: Slicing Context & Merging Hunks

1. **Locate the core:** Fill line-number gaps between consecutive core pairs, then locate the first and last rows in the complete table touching any core line on either side.
2. **Expand context (`contextual_index_range_for_hunk`):** Expand that half-open table-index range by the caller's radius (counted in **aligned table rows**, not raw file lines) and clamp to table bounds. If a core cannot be located, defensively return the whole table.
3. **Merge touching/overlapping hunks (`merge_adjacent_hunks`):** Compute windows with `context_lines + 1` and merge any hunks whose windows touch or overlap so adjacent rendered hunks do not produce redundant separators:
   - Union `novel_lhs` and `novel_rhs`.
   - Concatenate changed cores.
   - Deduplicate line indexes independently per side, replacing only a duplicated coordinate with `None` so the non-duplicate opposite side is preserved.

---

## Pipeline Integration

`internal/alignment` drives `ast_hunks` in five steps:

```text
1. Validate & map AST spans into the filtered local source view
2. all_matched_lines_filled   ──► Complete render-row table
3. matched_pos_to_hunks       ──► Raw sparse hunk cores
   └─► merge_adjacent_hunks   ──► Merged display regions
4. contextual_index_range_for_hunk ──► Slice context rows from the complete table
5. Classify Context vs. Change using novel sets + text equality; apply novel spans for intraline highlights
```

---

## Expected Behavior in Common Scenarios

| Scenario | Conceptual Result |
| --- | --- |
| A line adds a token while keeping unchanged tokens | Old and new lines can share a row; only the side with the novel span is marked novel. |
| Multiple unchanged spans on one line map to the same opposite line | De-duplicated 1-to-1 relation still forms an anchor. |
| One line maps to multiple opposite lines | No unchanged anchor is asserted. |
| Unchanged relations cross | Later non-increasing coordinates are dropped instead of reordering lines. |
| Completely empty lines immediately precede matching syntax | Paired backward as stable context. |
| A gap has 1 unanchored line on each side | Compacted into a single paired row. |
| A gap has >1 unanchored lines on either side | Kept as separate one-sided rows. |
| Changed rows are ≤ 4 lines apart on either side | Stay in the same raw hunk. |
| Separate raw hunks have overlapping or touching context windows | Merged into one rendered hunk without duplicate line numbers. |

---

## Deliberate Limitations

`ast_hunks` intentionally does **not**:

- Run textual LCS or line similarity matching to invent line correspondences.
- Treat a paired row as proof of equal text.
- Disambiguate many-to-many unchanged relations by guessing.
- Preserve crossing or duplicate coordinates at the expense of monotonic display order.
- Pair multi-line replacement blocks without AST evidence.
- Treat whitespace-only lines as empty when pairing leading blank lines.
- Scale the 4-line raw-hunk threshold with `context_lines`.
- Validate out-of-bounds spans, select fallback policy, or convert local indexes back to file-wide coordinates.

> **Central invariant:** Every two-sided semantic anchor has an unambiguous, strictly increasing identity story. Everything else remains visible, but only with the weaker status of visual compaction or a one-sided row.
