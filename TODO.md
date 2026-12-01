# Project Roadmap & TODO

This file tracks active engineering tasks, known limitations, and completed milestones across the `moondiff` core engine and `review-web`.

---

## High Priority

### 1. Homepage startup cost (static shell & lazy-loaded diff engine)

*Source: page-load performance analysis (2026-10-08), item 3.*  
*Affected areas:* `review-web/frontend/public/index.html`, `review-web/frontend/main/`, `review-web/scripts/build.mjs`, `review-web/frontend/internal/change/`, `review-web/frontend/internal/highlight/`.

- [ ] Show a static loading shell while the startup script downloads and executes.
- [ ] Define loading boundaries that keep the diff engine, parser, lexer, and language highlighters out of the homepage's initial bundle; load them only when opening a diff.
- [ ] Evaluate moving diff computation into a Web Worker after establishing lazy loading, ensuring the full computation bundle is downloaded only when needed.
- [ ] Measure cold-cache FCP, initial JS transfer size, and deferred bundle request timing; verify navigation and diff behavior with browser tests.

### 2. Remaining serial initialization & observability work

*Source: page-load performance analysis (2026-10-08), item 4.*  
*Affected areas:* `review-web/frontend/internal/application/lifecycle.mbt`, `review-web/frontend/internal/application/load_flow.mbt`, `review-web/frontend/internal/application/home_state.mbt`, `review-web/backend/internal/httpclient/`, `review-web/backend/internal/github/`, `review-web/backend/internal/home/`.

- [x] Server-side aggregation of PR initialization requests (`PullSnapshotGet` with bounded 300-file / 8 MiB responses, parallel compare + file-list reads, and final metadata validation).
- [x] Bounded fixed-origin HTTP/1.1 connection pools for authenticated backend GitHub API and OAuth traffic (`review-web/backend/internal/httpclient/pool.mbt`).
- [ ] Start the auth-status request from a lightweight bootstrap before the main bundle finishes loading; fetch private data only after identity is confirmed.
- [ ] Instrument static downloads, auth status, GitHub upstream requests, JSON processing, and diff computation separately. For homepage Search requests, distinguish time spent in serial search-window queries from local processing (e.g., via request waterfalls or `Server-Timing`).

### 3. Persistent source caching & short-lived homepage PR caches

*Source: page-load performance analysis (2026-10-08), item 5.*  
*Affected areas:* `review-web/frontend/internal/change/`, `review-web/frontend/internal/application/`, `review-web/frontend/internal/github_client/`.

- [x] Prioritize visible/navigation targets and bound concurrent source-content fetches (4 concurrent sides through the shared source scheduler, prioritizing `pkg.generated.mbti` interfaces, initial expansions, and explicit selections).
- [ ] Extend the bounded in-memory anonymous content cache to reuse immutable `(repository, path, full commit SHA)` payloads across page reloads with explicit capacity limits and eviction.
- [ ] Add short-lived homepage PR-list caches isolated by user and permissions: render cached results immediately, refresh in the background, and invalidate on identity changes or sign-out.
- [ ] Measure time to first visible file, request counts, peak concurrency, and cache hit rates across reloads; add regressions for prioritization and identity-dependent cache invalidation.

### 4. Worst-case similarity performance beyond budget fallbacks

*Affected areas:* `internal/astdiff/graph.mbt`, `internal/astdiff/levenshtein.mbt`, `internal/astdiff/dijkstra.mbt`, `internal/astdiff/unchanged.mbt`, `internal/syntax/positions.mbt`.

- [ ] Replace full-matrix similarity computation with banded or thresholded edit-distance algorithms (or early-termination variants).
- [ ] Check the remaining computation budget before generating expensive graph neighbors.
- [ ] Add a regression/performance test for large strings that differ only near the end.

---

## Medium Priority

### 5. Keep changed-file navigation responsive at the 3,000-file limit

*Affected areas:* `review-web/frontend/internal/view/file_tree.mbt`, `review-web/frontend/internal/view/view.mbt`, `review-web/frontend/tests/review-web.spec.mjs`.

*Background:* A worst-case probe renders 9,001 tree rows, 3,000 file cards, and ~66,000 DOM elements; entering a 13-character search took ~2.5 s in headless Chromium. Builds on the independent file-card rendering refactor.

- [x] Cache the file-tree structure and avoid rebuilding every file card on each search keystroke.
- [ ] Debounce search updates and/or virtualize the file-tree and file-card lists.
- [ ] Add a browser performance regression test covering the unfiltered 3,000-file view and sequential search input.

### 6. Ensure real textual changes never produce empty CLI output

*Affected areas:* `internal/alignment/root_alignment.mbt`, `internal/cli_diff/render.mbt`, `main.mbt`.

- [x] Render an explicit summary for `DiffStatus::Reordered` (top-level declaration reordering without fragment-local changes).
- [ ] Define and implement a non-empty output contract for `DiffStatus::NoStructuralChanges` (currently `render_moonbit` in `internal/cli_diff/render.mbt` still returns `""` for `Whole(_)` and empty `TopLevel` fragments).
- [ ] For formatting-only / whitespace-only changes with no AST change, report clearly that the text changed without structural differences.
- [ ] Add regression tests covering reordered top-level declarations and ignored Unicode whitespace changes.

### 7. Reuse exact parent-stack matches before capping graph states

*Affected area:* `internal/astdiff/graph.mbt` (`allocate_if_new`).

- [ ] Search `existing` for an exact `parents` stack match before enforcing the two-state limit (`existing.length() >= 2`).
- [ ] Apply the two-state limit only when no exact parent-stack state already exists.
- [ ] Add a regression test verifying that the first stored state is reused even after two states exist for the same graph key.

---

## Testing & Engineering

## Deferred / Known Issues

### Documentation-example syntax highlighting can overflow the lexer stack

- **Status:** Intentionally deferred; no current plan to fix.
- **Affected areas:** `review-web/frontend/internal/highlight/moonbit/docs.mbt`, `review-web/frontend/internal/highlight/moonbit/classify.mbt`, `review-web/frontend/internal/change/diff_cache.mbt`.
- **Reproduction:** A MoonBit fenced code example inside `///` doc comments whose string interpolation contains ~4,000 string literals (~16 KB total file size).
- **Root cause:** `collect_docs` masks comment prefixes (`///`) and re-lexes the example as MoonBit code. The lexer's mutually recursive interpolation scanners throw `RangeError: Maximum call stack size exceeded`; the highlighter's `depth >= 32` guard only bounds nested doc-comment recursion, not recursion inside the lexer itself.
- **Impact:** Token and Tree diff calculations succeed, but the subsequent highlighting step throws and leaves the browser displaying `Loading file contents…`.

---

## Recently Completed

### Independent file-card rendering refactor

- [x] Replaced the single whole-model `app_view` subscription with independent reactive regions (`Shell`, `Toolbar`, `FileTree`, `Navigation`, `ViewedSummary`, `OverallDiscussion`, and per-file `FileCard` regions) with stable `(generation, path)` identity and lifecycle disposal.
- [x] Moved canonical patch parsing, review-row projection, inline discussion placement, and diff-row construction into per-file boundaries, preserving diff/highlight caches and skipping VDOM construction/traversal for unchanged files.
- [x] Scoped sticky-layout measurement, batched DOM reads/writes, and added deterministic render-counter + performance regression tests (`rendering.spec.mjs`, `navigation-commit.spec.mjs`, `rendering.stress.mjs`).
- See [review-web/frontend/internal/rendering/README.md](review-web/frontend/internal/rendering/README.md) for architecture details and benchmark results.
