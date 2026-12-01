# moondiff

A syntax-aware diff tool and code review suite for the MoonBit programming language, inspired by [difftastic](https://github.com/Wilfred/difftastic).

Try the web review app online: **https://moondiff.moonbitlang.com/**

## What's in this repository

| Component | Location | Description |
| --- | --- | --- |
| **Core CLI & Library** | Root (`moon.mod`), `mbtdiff/`, `linediff/`, `model/`, `render/` | Syntax-aware MoonBit AST/lexical diff engine, Patience line diff, and terminal/HTML/unified renderers. |
| **Moondiff Review** | [review-web/](review-web/README.md) ([简体中文](review-web/README_CN.md)) | Self-hosted GitHub pull-request & commit review web app (MoonBit frontend + Wasm backend + shared protocol). |
| **Browser Extensions** | [extension/](extension/README.md) | Desktop [Chrome](extension/chrome/README.md) and [Firefox](extension/firefox/README.md) extensions that add an **Open in Moondiff** button to GitHub PR and commit pages. |

## CLI Usage

Run the standalone CLI against two files from the repository root:

```sh
moon run --target wasm . -- <old-file> <new-file>
```

### Options

| Flag | Default | Description |
| --- | --- | --- |
| `-g, --graph-limit <N>` | `3000000` | Maximum visited edit-graph vertex keys (`0`–`2147483647`; each key stores up to 2 delimiter-nesting states) before falling back to lexical token diff (`tokdiff`). |
| `--no-color` | off | Disable ANSI color output. |
| `--ignore-comments` | off | Ignore MoonBit comment-only and blank-line-only differences. |
| `--ignore-tests` | off | Ignore comparisons where either path ends in `*_test.mbt` / `*_wbtest.mbt`, plus top-level MoonBit `test` / `async test` blocks. |

Files where both paths end in `.mbt` use the MoonBit syntax-aware pipeline (with automatic fallback to token diff on parse errors or budget limits); other file pairs use a plain Patience line diff, except when `--ignore-tests` matches a test-file suffix on either side.

## Library Packages

The root module (`moonbit-community/moondiff`) exposes these public packages:

- **`mbtdiff`** — MoonBit source diff entry point (`diff`, `DiffMode::{Ast, Lexical}`, `DiffOptions`), re-exporting core model types.
- **`linediff`** — Renderer-neutral Patience line diff with bounded whitespace-word refinement.
- **`model`** — Renderer-neutral diff document types (`DiffResult`, `DiffDocument`, `TopLevelDiff`, `HunkDocument`, `FallbackReason`, etc.).
- **`render/terminal`**, **`render/html`**, **`render/unified`** — Formatters for terminal ANSI output, HTML tables, and unified diff text.
- **`version`** — Exposes the current module version (`MOONDIFF_VERSION`).

For algorithm internals, see:
- [From Dijkstra's Shortest Path to AST Diff (中文)](docs/FromDijkstraToASTDiff.md)
- [Top-Level Alignment Principles](internal/alignment/INTERNAL.md) ([中文版](internal/alignment/INTERNAL_CN.md))
- [AST Line Alignment and Hunk Construction](internal/alignment/ast_hunks/INTERNAL.md) ([中文版](internal/alignment/ast_hunks/INTERNAL_CN.md))

## Local Development

### Standalone `moondiff` module

The review app workspace lives in `review-web/moon.work` and is intentionally decoupled from the root module. To check, test, and update interfaces for the standalone `moondiff` module from the repository root:

```sh
MOON_WORK=off moon check --target all
MOON_WORK=off moon test --target all
MOON_WORK=off moon info
bash scripts/cli_test.sh && git diff --exit-code cli_test
```

### Working on Moondiff Review

See [review-web/README.md](review-web/README.md#quick-start-local-development) ([中文版](review-web/README_CN.md#快速开始本地开发)) for the published dependency policy, temporary local integration testing with unpublished `moondiff` changes, runtime configuration, Docker deployment, and browser/server test suites.
