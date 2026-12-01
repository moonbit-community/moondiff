# Moondiff Redirect Extension for Chrome

A minimal Manifest V3 Chrome extension that adds a floating black **Open in Moondiff** button to the bottom-right corner of GitHub commit and pull-request pages. Clicking it opens the matching page in your self-hosted [Moondiff Review](../../review-web/README.md).

The extension contains **no** review UI, GitHub API client, OAuth flow, or credentials—authentication and commenting belong entirely to the review app backend.

---

## Build & Install

### Development build (unpacked)

From the repository root:

```sh
MOONDIFF_REVIEW_URL=https://diff.example npm run build:extension:chrome
```

1. Open `chrome://extensions` and enable **Developer mode**.
2. Click **Load unpacked** and select `extension/chrome/dist/`.

Development builds also accept loopback HTTP origins such as `http://localhost:4173`. Non-root subpaths, non-empty query strings or fragments, credentials, and non-loopback HTTP are rejected (inputs are parsed with `URL()` and normalized to `origin + "/"`). This command copies only extension scripts, generated config, and icons—it does not compile MoonBit or the review-web frontend.

### Chrome Web Store ZIP

```sh
MOONDIFF_REVIEW_URL=https://diff.example npm run package:extension:chrome
```

- Requires an `https://` root URL.
- Writes the release ZIP to `extension/chrome/artifacts/`.
- Bump `extension/chrome/scripts/version.mjs` before cutting a new release.
- The destination origin is fixed at build time; rebuild to point at a different instance.

---

## Supported URLs & Tab Reuse

### Canonical URL mapping

Each click reads the current GitHub URL and normalizes repository/SHA casing, stripping query parameters and comment anchors so duplicate destinations are never created:

| GitHub Page | Canonical Moondiff Review Path |
| --- | --- |
| `/owner/repo/pull/<n>` (home), `/files`, `/commits` | `/owner/repo/pull/<n>` |
| `/owner/repo/pull/<n>/commits/<sha>` or `/changes/<sha>` | `/owner/repo/pull/<n>/commits/<sha>` |
| `/owner/repo/commit/<sha>` | `/owner/repo/commit/<sha>` |

### Interaction & lifecycle guarantees

- **Click-only navigation:** Initial loads and GitHub SPA transitions show, hide, or restore the button without opening or activating review tabs.
- **Accessible & resilient:** Supports mouse and keyboard activation, disables itself while a request is in flight, and lets the user click again to retry if opening fails.
- **Safe tab reuse:** Mappings are keyed by `(source GitHub tab ID, canonical path)` in `chrome.storage.session` so they survive service-worker restarts.
  - Concurrent clicks for the same change share one open operation.
  - Clicking again activates the existing tab **only if** it is still at the exact matching origin and path.
  - Closed or navigated-away tabs are forgotten—the extension never overwrites an existing tab's content or open draft.
  - Separate source GitHub tabs maintain independent mappings.

---

## Permissions

Permissions are intentionally minimal:

- `storage` — persists per-tab mappings in `chrome.storage.session`.
- Content script on `https://github.com/*` — injects the floating button on GitHub pages.
- Host permission for the configured `MOONDIFF_REVIEW_URL` origin — allows the service worker to inspect a candidate tab's URL before reusing it (see [Chrome `tabs` API docs](https://developer.chrome.com/docs/extensions/reference/api/tabs)).

There is no broad `tabs` permission and no GitHub API or OAuth host permission.

---

## Tests

From the repository root:

```sh
npm --prefix review-web ci
cd review-web && npx playwright install chromium && cd ..
npm run test:extension:chrome
```

- **Unit tests (`tests/extension.test.mjs`):** URL aliases, permission/config validation, concurrent opens, service-worker restart, and tab lifecycle.
- **Browser tests (`tests/navigation.spec.mjs`):** Loads the built extension in Chromium against local GitHub and review-app fixtures, covering button visibility, click-only opening, SPA transitions, DOM redraws, safe tab reuse, closed/navigated tabs, independent source tabs, trusted mouse/keyboard input, pending states, and retries.

Review-app frontend tests live separately under `review-web/frontend/tests/`.
