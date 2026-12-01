# Snapshot Loading, Caching & Prefetch

`internal/github_client` owns frontend transport coordination, auth/session sequencing, immutable caching, PR snapshot loading, source scheduling, and homepage prefetching.

---

## 1. Auth & Request Lifecycle Guarantees

- **Guaranteed completion hooks:** Auth status and device commands accept an optional `finished` callback, queued **once** after the business result (including failures); cancellation queues only `finished`. Recovery bookkeeping must track `finished`, never business-result counts. Commands without `finished` can still emit multiple results (e.g., cached snapshot followed by fresh validation).
- **Immediate supersession:** Starting a newer identity check or accepting a valid device response immediately aborts and settles superseded status requests—even if their HTTP responses never arrive—so late responses can never restore old auth or CSRF state.

---

## 2. Caching & Version Validation

### Two-tier session-memory caches

| Cache | Capacity / Scope | What It Stores | Validation & Eviction |
| --- | --- | --- | --- |
| **Shared payload LRU** | **32 MiB** (session memory) | Complete PR snapshots and immutable full-SHA source payloads. Metadata uses a separate key so metadata refreshes never overwrite a complete snapshot. | Complete snapshots have no hard expiry; **30 s** minimum background revalidation interval. Every actual PR visit independently validates metadata before enabling writes. |
| **Recent parsed pages** | **2** most recent non-current `ChangeView` pages (≤ **4 MiB** source each) | Source, diff, and highlight results scoped by `(account, route, exact version)`. | Larger pages fall back to lightweight restoration. No DOM, editor, renderer, or request objects are retained. Drafts keep lightweight metadata for their original version even after eviction. |

### Safe snapshot replacement

- **Same version:** Refreshes title, URL, and stats in place without dropping file caches or draft anchors.
- **Changed version:** Prepares the new snapshot and first target file while keeping the current page readable. Immediately before swapping, rechecks for open drafts, comment writes, Viewed writes, merges, and active identity checks; if blocked, keeps the old version and offers retry once the operation finishes. Validation or source errors keep readable content and disable writes.

---

## 3. Signed-In `PullSnapshotGet` & Shared In-Flight Reads

- **`snapshot_loader.mbt`:** Signed-in cold PR loads without a reusable task/cache call `PullSnapshotGet` (`Complete(ApiPullSnapshot)` up to **300 files** / **8 MiB** encoded, or `MetadataOnly(ApiPull)` falling back to frontend pagination; PRs above GitHub's 3,000-file limit use the interval selector). Anonymous loads continue using direct public GitHub REST transport.
- **Bounded overlap & validation:** Both backend aggregate and foreground fallback overlap the fixed-SHA comparison with sequential file pagination (at most **2** upstream reads), followed by an independent metadata check after both finish and at most **1** rebuild on drift. The backend's process-wide **64 MiB LRU** is isolated by session and auth epoch and still validates fresh metadata on hits.
- **`shared_reads.mbt`:** Deduplicates in-flight reads by `(resource, stage, session epoch)` (validation uses unique keys). Foreground visits attach and promote running background tasks before releasing homepage subscriptions. Fixed-SHA content keys include actual repository and exact path.

---

## 4. Source Scheduling & Rate-Limit Handling

- **Concurrency & priority:** At most **4** concurrent source sides. Priority order: changed `pkg.generated.mbti` interfaces → first displayed file / replacement target / explicitly selected file → default expansions. Changed interfaces lead the file list in their original order (including renames matching either path).
- **Initial expansion budget (20 files):**
  - **Anonymous visits:** Share a 20-file cap across interfaces and other MoonBit files (≤ 40 source sides).
  - **Confirmed signed-in visits:** Expand *all* changed interfaces, with remaining slots of the 20-file budget going to other MoonBit files. Signing in preserves restored or manually toggled folding.
- **Rate-limit pause:** Hitting a rate limit pauses both source schedulers and settles queued reads as paused (no retry button or automatic timer); in-flight successes stay readable, and scrolling/selection/visibility changes cannot bypass the pause.
  - Anonymous visitors are prompted to sign in; signing in resumes missing sources after PR validation (or immediately for fixed revisions).
  - Authenticated visitors are asked to refresh later.
  - Rate-limit results carry dispatch identity so late anonymous errors cannot pause signed-in loading.

---

## 5. Homepage Prefetch

- **Trigger & budget:** Starts **250 ms** after homepage commit (only when visible and authenticated with a resolved user ID), selecting up to **5** distinct PRs from the active tab:
  - Up to **2** receive a complete snapshot (≤ 300 files) plus the first target file's source pair (preferring the first changed interface, respecting merge base, forks, and renames) immediately before moving to the next candidate.
  - The remaining candidates fetch metadata only.
  - A **100 ms** stable hover or keyboard focus promotes an eligible candidate within the same budget; metadata fetched within 30 s can start pinned compare/files directly while still running final validation.
- **Politeness & cleanup:** Background upstream concurrency is **1**. Leaving home or hiding the page cancels remaining background subscriptions while preserving completed cache entries and promoted foreground reads; returning waits for commit + 250 ms again. Rate limits stop the round; sign-out, reauth, account switches, and auth invalidation clear private caches, saved pages, and tasks (drafts are retained across auth expiry and same-account reauth, and cleared only on explicit sign-out or a confirmed account switch).

---

## 6. Metrics & Verification

When a browser test installs `globalThis.__moondiffMetrics`, diagnostics record:

- `timings`: `click_to_diff`, `click_to_diff_cold`, `click_to_diff_prefetch`, `back_restore` (samples + P50/P95 ms).
- `prefetch`: payload bytes, visits, hits, hit rate.
- `counters`: request/response bytes, snapshot/metadata/source hits, `page_cache_hits`, joins, evictions, promoted tasks.

Key suites: `prefetch.spec.mjs`, `responsiveness.spec.mjs`, and `responsiveness.stress.mjs` (models 25 ms browser RTT + 25 ms per upstream stage across 8 rounds; set `MOONDIFF_BASELINE_JS` to interleave a baseline release bundle):

```sh
moon -C review-web/frontend test --target js
npm run test:review-web
npm run test:review-web:stress -- responsiveness.stress.mjs
npm run test:server
```
