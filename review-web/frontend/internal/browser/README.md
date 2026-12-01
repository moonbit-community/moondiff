# Browser Host Bindings

All frontend business policy, diff algorithms, and interaction state live in pure MoonBit. `internal/browser` is the **sole production package** containing `extern "js"` declarations: it supplies the small set of browser host primitives not covered by Rabbita's public DOM APIs (currently `moonbit-community/rabbita@0.17.2`).

This package has **no** dependency on `application`, `rendering`, or `view`.

---

## What JavaScript Handles Here

| Category | Host Primitives | Boundary Rule |
| --- | --- | --- |
| **DOM & Events** | Focusability checks, URL resolution, CSS numeric parsing, textarea selection, synthetic mouse events, and direct property helpers (`property`, `set_property`, `event_property`). | Thin wrappers only; never execute arbitrary scripts or hold business state. |
| **Time & IDs** | Browser `Date` parsing, clock reads, UTC/`Intl` formatting, and cryptographic UUIDs. | Preserves native browser timezone, locale, and RNG behavior. |
| **Session Storage** | `sessionStorage` reads/writes with native JS exceptions converted into checked MoonBit errors. | Record encoding, validation, and policy stay in MoonBit. |
| **Networking & Promises** | `fetch`, response headers/metadata, stream reads, `AbortController`, and `subscribe` (adapting native Promises to callbacks, routing success-callback throws to the rejection handler). | Byte budgets, accumulation, encoding, timeouts, and error classification belong to `internal/github_client`. |

---

## Test Metrics & Test-Only Bindings

- **Diagnostics (`__moondiffMetrics`):** Layout and editor state are owned by `internal/rendering`. Optional scalar snapshots are written to `globalThis.__moondiffMetrics` *only* when a browser test installs it—never retaining DOM nodes or closures—to assert idle frames, pending work, record counts, and listener cleanup.
- **Test-only FFI:** Node fixture-file reads and DOM cloning live outside this package (for example, DOM cloning lives in `internal/view/html_fixture_wbtest.mbt`). No other production frontend package contains `extern "js"` declarations.
