# Frontend Test Fixtures

Offline source and commit snapshots used by Playwright rendering, alignment, and stress tests so browser suites never contact live GitHub.

| Fixture | Source & Purpose | Used By |
| --- | --- | --- |
| **`parser-836b5e03.json.gz`** | Gzipped (mtime 0) snapshot of [moonbitlang/parser PR #183, commit `836b5e03`](https://github.com/moonbitlang/parser/pull/183/changes/836b5e037954fee5e8b233aca8e3587621842875) and parent `30f28586`. JSON shape: `{ sha, base, message, files, sources }` (with `sources` keyed by `SHA:path`). Places the ignored reproduction file at index `0` for stable selectors. Upstream license: `parser-LICENSE`. | `rendering.spec.mjs`, `rendering.stress.mjs` |
| **`array_get_view.mbt`** | 44-line `Array::get_view` declaration from MoonBit core (`builtin/arrayview.mbt`). Tests inserting an intrinsic attribute after doc comments in both directions; verifies 45 rows in Token mode with identical docs paired in Split and emitted once in Unified. | `ignored-comment-alignment.spec.mjs` |
| **`hex_decode.before.mbt`** | Baseline `encoding/hex/decode.mbt` from `moonbitlang/core` PR #5013 (`d8e54e1fe4`). Tests rewriting doc comments directly above a newly added `#visibility(change_to="abstract")` attribute with **Ignore comments** enabled across Token/Tree and Split/Unified views. | `malformed-ignored-comments.spec.mjs` |

### Running stress fixtures

`rendering.stress.mjs` combines `parser-836b5e03.json.gz` with configurable synthetic fixtures. Run stress tests separately from regular regressions:

```sh
cd review-web
npm run test:e2e:stress
```
