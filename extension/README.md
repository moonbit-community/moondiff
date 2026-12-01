# Moondiff Redirect Extensions

Desktop browser extensions for **Chrome** and **Firefox** that add an **Open in Moondiff** button to supported GitHub pull-request and commit pages, opening the matching canonical change URL in your self-hosted [Moondiff Review](../review-web/README.md) instance.

- [Chrome extension guide & Chrome Web Store packaging](chrome/README.md)
- [Firefox extension guide & AMO packaging](firefox/README.md)

The two extensions intentionally keep independent source, build, test, and version files so browser-specific releases can evolve and be reviewed without coupling their runtimes.

---

## Configuration

Both builds require `MOONDIFF_REVIEW_URL`, which is embedded into the generated extension manifest and config:

- **Development builds:** accept an `https://` root origin or a loopback `http://` origin (e.g., `http://localhost:4173`).
- **Production packages:** require an `https://` root origin only.
- Non-root subpaths, non-empty query strings or fragments, credentials, and non-loopback HTTP are rejected (inputs are parsed with `URL()` and normalized to `origin + "/"`, so empty `?`/`#` or paths like `/sub/..` that normalize to `/` resolve to the root origin).

---

## Commands (from the repository root)

Commands without a browser suffix process **Chrome first, then Firefox**:

```sh
# Build unpacked extensions (extension/{chrome,firefox}/dist/)
MOONDIFF_REVIEW_URL=https://diff.example npm run build:extension

# Run unit + browser Playwright suites for both browsers
npm run test:extension

# Build store upload ZIPs (extension/{chrome,firefox}/artifacts/)
MOONDIFF_REVIEW_URL=https://diff.example npm run package:extension
```

### Targeted commands

| Command | Scope |
| --- | --- |
| `npm run build:extension:chrome` / `:firefox` | Build one browser's unpacked extension. |
| `npm run package:extension:chrome` / `:firefox` | Package one browser's release ZIP (HTTPS only). |
| `npm run lint:extension:firefox` | Run `web-ext` linting for the Firefox build. |
| `npm run test:extension:unit` | Run Chrome and Firefox Node unit tests without launching a browser. |
| `npm run test:extension:e2e` | Run both Playwright browser suites. |
| `npm run test:extension:chrome:e2e` / `:firefox:e2e` | Run one browser's Playwright suite. |

In CI, the `check` workflow runs `test:extension:unit`, while the `playwright` workflow runs the Chrome and Firefox browser suites in independent jobs.
