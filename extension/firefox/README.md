# Moondiff Redirect Extension for Firefox

A minimal Manifest V3 extension for desktop **Firefox 140+** that adds a floating black **Open in Moondiff** button to GitHub commit and pull-request pages. A trusted mouse or keyboard activation opens the matching canonical path in your self-hosted [Moondiff Review](../../review-web/README.md).

The extension contains **no** review UI, GitHub API client, OAuth flow, credentials, or telemetry.

---

## Build & Temporary Install

Install the locked Node dependencies and build from the repository root:

```sh
npm --prefix review-web ci
MOONDIFF_REVIEW_URL=https://diff.example npm run build:extension:firefox
```

Development builds also accept loopback HTTP origins such as `http://localhost:4173`. Non-root subpaths, non-empty query strings or fragments, credentials, and non-loopback HTTP are rejected (inputs are parsed with `URL()` and normalized to `origin + "/"`).

### Load in desktop Firefox

1. Open `about:debugging#/runtime/this-firefox`.
2. Select **Load Temporary Add-on…** and pick `extension/firefox/dist/manifest.json`.
3. Open any GitHub PR or commit page and verify that navigation alone does not open a review tab.
4. Activate **Open in Moondiff** via mouse or keyboard and confirm it opens the canonical path at your review app.

Temporary add-ons are removed when Firefox closes. The generated Manifest V3 event page loads classic scripts in order (`config.js`, `target.js`, `background.js`) and calls Firefox's native `browser.*` Promise API.

---

## Packaging for AMO

From the repository root:

```sh
MOONDIFF_REVIEW_URL=https://diff.example npm run package:extension:firefox
```

Packaging rebuilds in `amo` mode (rejecting loopback HTTP), runs `web-ext lint --warnings-as-errors`, and creates `extension/firefox/artifacts/moondiff-firefox-<version>.zip` (currently `0.1.0`; update `extension/firefox/scripts/version.mjs` for new releases).

- **Desktop-only lint note:** `web-ext` currently emits a known Android-142 compatibility false positive for desktop-only Firefox 140+ manifests that omit `gecko_android` ([mozilla/web-ext#3561](https://github.com/mozilla/web-ext/issues/3561)). The lint wrapper (`scripts/lint.mjs`) allows *only* that exact warning under those exact manifest conditions; all other warnings remain fatal errors.
- **Manual upload & signing:** This repository contains no Mozilla API credentials, store automation, or signing keys. Upload the ZIP manually to addons.mozilla.org; permanent installation in release Firefox requires Mozilla signing.

---

## Data Collection Declaration

The manifest declares required `browsingActivity` data collection (see Mozilla's [built-in data consent categories](https://extensionworkshop.com/documentation/develop/firefox-builtin-data-consent/)):

- **What is sent:** Only after the user activates the button, the extension navigates to a URL at the configured review app containing the repository `owner/repo` and the PR number or commit SHA.
- **What is never sent:** GitHub page content, cookies, credentials, comments, drafts, telemetry, click analytics, or general browsing history.
- **Permissions:** Content script limited to `https://github.com/*`; permissions limited to `storage` and the configured review app origin.

---

## Supported URLs & Tab Reuse

| GitHub Page | Canonical Moondiff Review Path |
| --- | --- |
| `/owner/repo/pull/<n>` (home), `/files`, `/commits` | `/owner/repo/pull/<n>` |
| `/owner/repo/pull/<n>/commits/<sha>` or `/changes/<sha>` | `/owner/repo/pull/<n>/commits/<sha>` |
| `/owner/repo/commit/<sha>` | `/owner/repo/commit/<sha>` |

- Initial loads and GitHub SPA transitions update the button without opening or activating review tabs.
- Repository/SHA casing, query strings, and comment anchors are normalized away.
- Mappings are keyed by `(source GitHub tab, canonical path)` in `browser.storage.session` so they survive event-page suspension.
- Concurrent requests share one open operation. Existing tabs are activated only when they still match the expected origin and path; closed or navigated tabs are forgotten, and page content is never overwritten.

---

## Tests

From the repository root:

```sh
cd review-web && npx playwright install firefox && cd ..
npm run test:extension:firefox
MOONDIFF_REVIEW_URL=https://diff.example npm run lint:extension:firefox
```

- **Unit tests (`tests/extension.test.mjs`, `tests/dockerignore.test.mjs`):** URL parsing, message validation and Promise responses, concurrent opens, tab reuse/cleanup, event-page restart, manifest generation, strict production URL checks, AMO linting, and ZIP output location.
- **Browser tests (`tests/navigation.spec.mjs`):** Runs the content script in Firefox via Playwright to test button display, SPA transitions, redraws, trusted mouse/keyboard activation, pending request disabling, and failure retries.
