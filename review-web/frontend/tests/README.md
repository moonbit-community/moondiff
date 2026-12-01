# Browser Test Synchronization Guide

All Playwright specs under `review-web/frontend/tests/` import `test` and `expect` from `../../tests/browser-test.mjs`.

The shared fixture observes requests passively (without installing extra interception rules), attaches request/timer/render diagnostics on failure, releases open gates, waits for in-flight requests to settle or retire with their document, and unroutes Page then Context routes with `behavior: 'wait'` under a shared **5-second** real-clock teardown budget (including closed popups). Ordinary specs run with 4 workers and 0 retries; `static-cache.spec.mjs` installs no routes so real browser HTTP caching is exercised.

> **Golden rule:** Never use `page.waitForTimeout(...)` for synchronization. Wait for explicit request phases, business state, render settlement, scroll completion, or controlled clock deadlines instead.

---

## 1. Requests, Gates & Document Retirement

- **Gates (`createGate('label')` in `browser-control.mjs`):** Use instead of ad-hoc Promises to hold responses. Both `release()` and alias `resolve()` are idempotent, and all gates release automatically on teardown—even after assertion failures.
- **Checkpoints & waits:** Capture `const cp = requestsFor(page).checkpoint()` before triggering an action, then await `requestsFor(page).wait({ after: cp, operation, target, generation, phase, predicate })`. `generation` counts requests for the same `(operation, url, arguments)`.
- **Route tracking:** Wrap route handlers with `trackRoute(route)` (already built into `metadataFallbackRoute`) so only confirmed request cancellation or page closure is ignored.

### Request lifecycle phases

| Phase | Meaning |
| --- | --- |
| `entered` | Playwright observed the outgoing request. |
| `sent` | Fixture fulfilled the route. |
| `response` | Browser received response headers. |
| `received` | Browser finished receiving the body (`requestfinished`). |
| `cancelled` / `failed` | Browser reported a terminal transport failure. |
| `closed` | Page closed before another terminal phase arrived. |
| `retired` | Document commit, frame detach, or page close ended the request's owner (cleanup evidence only, *not* a transport result). |

### Interpreting phases correctly

- A `cancelled` or `retired` request never proves receipt, and `received` does not prove the app accepted the payload. For late-response tests, await the terminal phase and then assert the resulting app state (account, route, version, write permissions) rather than relying on a handler's boolean flag.
- Records carry `(frameId, documentId, ownership: 'document' | 'pending-navigation' | 'unknown')`. Only unfinished requests from a replaced document retire; `unknown` ownership continues blocking teardown.
- `tests/browser-lifecycle.mjs` encapsulates Playwright's private Frame `navigated` contract (requiring `newDocument` without error; hash/history updates and synthetic `pagehide/pageshow` never retire the document). Run `npm run test:e2e-config` and `browser-lifecycle.spec.mjs` whenever upgrading Playwright.
- Tests asserting application-initiated cancellation must still observe a real `cancelled` event (e.g., dispatch `pagehide` and await `cancelled` before reloading).

---

## 2. Virtual Time (`installClock`)

For timer-dependent specs, call `installClock(page)` **before navigation** (other specs use real time). All facility deadlines still use Node's real clock; waiting on real network responses never advances virtual time.

| Helper | Behavior |
| --- | --- |
| `clock.timer(ms, { after, predicate })` | Waits for the newest matching pending timer (carrying absolute deadline, state, and generation/read serials so stale timers can be filtered). |
| `clock.before(timer)` / `clock.fire(timer)` | Advances to 1 ms before the deadline (assert nothing fired yet), then to the exact deadline. |
| `clock.frames(n)` | Advances `n` animation frames. |
| `clock.until(read, label)` | Advances time *only* while the instrumented renderer reports pending work. Keep `read` non-blocking (return `false` if unmounted; use immediate DOM reads or `locator.isVisible()`, never auto-waiting `isEnabled()`). |
| `clock.jump(ms)` / `clock.advance(ms)` | Models long suspension vs. firing all timers in a short interval. After cancellation, advance past the old deadline and confirm request counts stayed flat. |

---

## 3. Business State, DOM Commits & Native Scrolling

Temporary test bundles inject `instrumentRenderProbe` before minification to publish detached scalar snapshots (cache keys, generations, scheduler state, accepted Viewed/CI state; rejected in release builds by `test:artifacts`).

- **`waitForPrefetch(page, { owner, repo, number, sources })`:** Waits until the PR snapshot and exact source keys are cached and DOM commits settle. Use `waitForPrefetchRound` (passing `{ afterRound }` on refreshes) for whole-round budget assertions.
- **`waitForState(page, predicate, label)` & `settleRegions` (`render-sync.mjs`):** `waitForState` waits for a business condition and then calls `settleRegions` (two consecutive frames with no pending central/regional paints or layout work). Render idleness alone does not prove network completion or acceptance—check business state and settled DOM separately.
- **`scrollAndWait(page, action)`:** Registers `scroll` and `scrollend` listeners *before* triggering wheel/key input, waits for scroll start + end plus three identical frames, after which you assert exact scroll position, focus, and selection.

---

## 4. Commands & Performance Reports

From `review-web/`:

```sh
# Harness unit & browser-control checks
npm run test:browser-controls
npm run test:e2e -- browser-control.spec.mjs

# Targeted flake/CPU-throttled checks
npm run test:e2e -- --workers=4 --repeat-each=10 --grep 'business probe reports accepted generations|Viewed confirmation timers stop after account change'
MOONDIFF_TEST_CPU_RATE=6 npm run test:e2e -- --workers=4 --repeat-each=10 --grep 'stable (hover|keyboard focus)|wheel cancels history restoration during queued|PR authenticated limit drains|late restored validation cannot'

# Full suites
npm run test:e2e
npm run test:e2e:stress
```

- **Performance reports (`writePerformanceReport`):** Writes JSON under `testInfo.outputPath` with raw samples, counts, P50/P95, fixture parameters, and CPU rates (using 2 AB/BA rounds with 1 warm-up + 2 samples/mode for two-mode comparisons). Timings are informational; functional correctness, budgets, concurrency, render isolation, and cleanup remain the blocking assertions. Response bytes are counted from serialized fixture payloads only after browser receipt.
- **Trace settings & parallel runs:** Stress tests omit per-action DOM/network snapshots to avoid serialization overhead at 6× CPU while retaining action traces, screenshots, and JSON request/render snapshots; ordinary specs keep full failure traces. When running multiple suites concurrently, pass distinct `PORT` and `--output` directories.
