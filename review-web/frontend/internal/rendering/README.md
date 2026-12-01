# Independent Review App Regions & Rendering Architecture

The application reducer owns the single authoritative business model. `internal/rendering` splits the UI into independently mounted reactive regions (using Rabbita's public API—currently `moonbit-community/rabbita@0.17.2`—without modifying the framework) so local interactions never reconstruct or diff unrelated file cards.

---

## 1. Region Boundaries & Ownership

| Region | Invalidating Inputs |
| --- | --- |
| **Shell** | generation, phase, file identities, drawer state, width, layout signature |
| **Toolbar** | URL, landing auth state, file count, drawer, display options |
| **File tree** | path/status metadata, tree controls, Viewed markers |
| **Navigation** | generation, whether any expanded unviewed file has changes, rebase button availability/disabled/submitting state |
| **Viewed summary** | auth, Viewed aggregate, snapshot staleness |
| **Overall discussion** | overall comments, auth/refresh notices, permission summary, overall draft |
| **File & fallback discussions** | that `FileState` identity, display options, its Viewed state, its comment group & draft, permission summary |

### Isolation invariants

- **No deep comparisons:** Region inputs never compare source text, diff documents, or the entire `Model`.
- **Stable mount identity:** File identity is `(generation, path)` plus a mount instance ID that rejects callbacks from retired roots. Local updates may scan file metadata but must never inspect unrelated diff rows or build/traverse unrelated VDOM.
- **Independent Rabbita roots:** The central root renders empty host containers (`display: contents`); each region mounts its own Rabbita root/scheduler after hosts commit, forwarding business events and async results back to the central scheduler.
- **Memory hygiene:** Disposal invalidates callbacks, releases waiting UI actions/observers, removes hosts, and drops derived inputs/caches. Completed commit callbacks clear captured payloads, and central messages empty their envelopes on receipt so scheduler slots never pin retired source snapshots or child roots.

---

## 2. Commit Coordination & Navigation Sequencing

### `AfterCommit` scopes

After-commit actions specify a target region, wait scope, and navigation policy:

- **`Region`:** Ordinary focus restoration and Viewed `sessionStorage` persistence (Viewed still completes ownership cleanup across navigation).
- **`PageLayout`:** `OpenFile`, `NavigateChange`, preview shortening, manual comment collapse/expansion, and footnote navigation.
- **`HistoryLayout`:** Cancellable history restoration.

### Navigation barriers & tickets

- The coordinator assigns a monotonically increasing navigation sequence and replaces its single pending navigation as soon as the reducer accepts a valid request (before projection or commit).
- Navigation waits for the latest central revision plus every scheduled region update in the current generation (new updates join the wait; in-flight network requests do not), without invalidating unrelated files.
- Region tickets carry `(generation, mount_instance, revision)` so stale callbacks cannot acknowledge newer revisions.
- Central and regional commits are acknowledged *after* the shared layout batch measures dirty regions and writes sticky offsets (regions explicitly mark geometry dirty on commit rather than trusting `ResizeObserver` ordering). Before executing, navigation re-checks sequence, generation, target mount, and pending updates; route changes or unmounts cancel it cleanly.

---

## 3. Shared Layout Batch, Containment & Comment Controls

All layout measurements, read/write batching, editor interaction capture, and file-tree pointer sessions live in typed MoonBit coordinator records (no JavaScript business globals; missing DOM primitives stay isolated in `../browser`).

- **`content-visibility` containment:** The shared layout batch measures each file card's real content-box height, writes it as the intrinsic block-size fallback, and only then enables `content-visibility`. On a file commit, containment is cleared before measurement and restored after writing the exact new height—keeping scroll/sticky math exact while skipping offscreen diff subtrees during unrelated height changes (such as expanding CI details).
- **Editor capture/restore:** Captured from the registered draft node at the event boundary and restored in the same region commit before another browser event can mutate the replacement editor.
- **5-line comment previews & collapse:** Layout batch clips links, code blocks, table scrollers, and explicit `tabindex` elements inside collapsed previews, restoring attributes on expansion. Manually collapsed cards keep Markdown nodes in hidden containers (out of Tab order) and skip preview measurement until reopened. Footnotes expand collapsed comments idempotently before fragment scrolling/focus; HTTP(S) Markdown links open in a new tab so open drafts stay intact.
- **PR interval links:** Plain clicks and Enter carry the page generation to the reducer; modified clicks, middle clicks, context menus, and drags keep native browser behavior via capture-phase synchronization of `(generation, href?)`.

---

## 4. Progressive PR Source Prefetch & Viewport Expansion

- **Continuous signed-in prefetch:** Signed-in PR overviews prefetch all recognized MoonBit source sides (≤ 4 concurrent sides) through the shared transport, prioritizing changed `pkg.generated.mbti` files (which lead the diff list), initial expansions, and explicit selections. Initial expansion caps at 20 files total (signed-in expands all changed interfaces first, using remaining slots for other MoonBit files; anonymous loads only initially expanded, manually opened, or scrolled-into-view files). Prefetched later sides stay validated in `ChangeView` without computing diffs/highlights until expanded.
- **Viewport-driven expansion:** One `IntersectionObserver` watches eligible collapsed PR cards with a bottom margin of `100vh`. After scrolling, the shared layout batch remeasures and expands up to **2** cards in or just below the viewport, waiting for regional commits before repeating. Viewed files and manually collapsed files are excluded; navigation, history restoration, and comment editing pause auto-expansion until fresh wheel/touch/pointer/scroll-key input arrives.
- **Rate-limit & visibility pauses:** Rate limits pause both schedulers (no retry button/timer; in-flight successes stay readable; signing in resumes after PR validation). Hidden tabs and identity checks pause new automatic reads; generation changes retire old requests.

---

## 5. Reading Anchor Recovery

Authentication refreshes, page reactivation, manual comment refresh, and rate-limit recovery share a `ReadingRecovery` lifetime separate from navigation:

- **Tracking ongoing work:** Status/device requests register `(request_id, auth_revision)` and settle via their single `finished` hook; Viewed/merge use `(epoch, serial)`; comments use `refresh_id`. Source prefetch and follow-up CI polls do not extend recovery (a first Pending CI result finishes its read).
- **Anchor capture & compensation:** Before affected paints, binary search over visible `[data-reading-row]` tables in the loaded file at the reading edge locates the first unobscured row below sticky headers (falling back to the file card; behind a sign-in modal backdrop, card geometry at the same reading edge is used). Each layout batch compensates `currentTop - savedTop` immediately without taking the navigation slot or stealing focus.
- **Anchoring ownership & cancellation:** History and reading share inline `overflow-anchor` save/restore ownership. Any user scroll/click/key/input intent cancels recovery synchronously (excluding private non-bubbling scheduler clicks). Recovery retires automatically once registered requests finish and two consecutive animation frames see no central, regional, or layout work.

---

## 6. Instrumentation, Verification & Benchmarks

### Test suites & diagnostics

- **Diagnostics:** Opt-in scalar snapshots on `globalThis.__moondiffMetrics` (`layout`, `editor`, render counters) injected by `../../../tests/render-probe.mjs` only into temporary test bundles (rejected by `test:artifacts`).
- **Unit & functional suites:** `region_wbtest.mbt`, `commit_wbtest.mbt`, `pull_sources_wbtest.mbt`, plus Playwright specs `rendering.spec.mjs`, `navigation-commit.spec.mjs`, `reading-recovery.spec.mjs`, `pull-progressive.spec.mjs`, `range.spec.mjs`, `comment-body.spec.mjs`, and `comment-collapse.spec.mjs`.
- **Stress suite (`npm run test:review-web:stress` / `npm --prefix review-web run test:e2e:stress`):** Runs in its own single-worker Playwright config (`*.stress.mjs`, separate from `*.spec.mjs`), executed by the `rendering-stress` job in `.github/workflows/playwright.yml`:
  - `rendering.stress.mjs` (**8 cases**): 3 fixtures (`parser-836b5e03`, `synthetic-small` 4×12, `synthetic-large` 12×80) × 2 CPU rates (1×, 6×), plus CI disclosure `content-visibility` containment, plus the 60-file / >32 MiB large-PR prefetch & GC test.
  - `responsiveness.stress.mjs` (**1 case**): fixed-latency cold, 5-minute repeat, and history navigation benchmark.

### Repeatable bundle benchmark

Compare two built workspaces with:

```sh
node review-web/tests/benchmark-rendering.mjs /path/to/baseline/workspace results.json
```

Reference local Chromium comparison (1280×720, uninstrumented release bundles) before vs. after the regional rendering refactor (baseline commit `eed1cc8`):

| Fixture | CPU | Median input-to-commit (ms) | Longest main-thread task (ms) |
| --- | --- | --- | --- |
| `parser-836b5e03` (21 files, 3,973 rows) | 1× | 156 → **12** | 201 → **none ≥ 50** |
| `parser-836b5e03` (21 files, 3,973 rows) | 6× | 828 → **9** | 1,115 → **291** |
| `synthetic-small` (4 files, 144 rows) | 1× | 28 → **16** | none ≥ 50 → **none ≥ 50** |
| `synthetic-small` (4 files, 144 rows) | 6× | 105 → **18** | 181 → **83** |
| `synthetic-large` (12 files, 3,520 rows) | 1× | 313 → **7** | 396 → **55** |
| `synthetic-large` (12 files, 3,520 rows) | 6× | 1,985 → **10** | 2,471 → **436** |

> *Note:* Timings are reference measurements, not hard CI thresholds; deterministic render-isolation counters (zero unrelated view/patch/projection/diff/highlight work) and WeakRef GC checks are the blocking regression contract.
