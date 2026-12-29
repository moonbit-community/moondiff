# Moondiff Review

English | [简体中文](README_CN.md)

Moondiff Review is a self-hosted GitHub pull-request and commit code review web application powered by Moondiff's syntax-aware diff engine. It consists of three MoonBit workspace modules (`protocol`, `frontend`, `backend`) defined in `review-web/moon.work`.

---

## Quick Start (Local Development)

### Prerequisites

- **Node.js 22.2.0+**
- **MoonBit toolchain** (`moon` and `moonrun`)

Install dependencies from the repository root:

```sh
cd review-web
moon update
npm ci
```

Run the commands in this section from `review-web/` unless noted otherwise.

### Workspace dependency policy

`review-web/moon.work` links only `./protocol`, `./frontend`, and `./backend`. The frontend imports the published `moonbit-community/moondiff` version declared in `frontend/moon.mod`—upgrade that version explicitly after publishing `moondiff` changes. CI and Docker builds enforce this via `moon run --target wasm scripts/check-workspace.mbtx` from the repository root.

- **Testing unpublished `moondiff` changes locally:** Temporarily add `".."` to `members` in `review-web/moon.work`, run your checks/tests, then **remove `".."` before committing** and rerun checks and the release build against the published registry dependency.
- **Validating `moondiff` standalone:** Run `MOON_WORK=off moon check --target all` and `MOON_WORK=off moon test --target all` from the repository root.

### Runtime configuration (`.env`)

Create `review-web/.env` with your [GitHub App settings](#github-app-setup) and a persistent 64-byte token encryption key.

> **Note on `.env` loading:** `npm run dev` loads `review-web/.env` automatically (without overwriting already-exported shell variables). For `npm start` or running `moonrun` directly, export these variables in the environment first—the server binary itself does not read `.env`. Relative paths resolve against the process working directory (`review-web/` for npm scripts); absolute paths are also accepted.

| Variable | Required | Default (Local / Docker) | Description |
| --- | --- | --- | --- |
| `MOONDIFF_LISTEN` | No | `127.0.0.1:4173` / `0.0.0.0:4173` | HTTP listener `IP:port` (no URL scheme). Use `127.0.0.1` locally or behind a host reverse proxy; keep `0.0.0.0:4173` inside Docker. |
| `MOONDIFF_PUBLIC_URL` | No | `http://localhost:4173` | Exact browser-facing origin (`scheme://host[:port]`, no subpath/query/fragment). Used for Origin checks and `Secure` cookies. Production requires `https://`; `http://` is allowed only for `localhost`, `127.0.0.1`, and `[::1]`. Proxy headers never override this. |
| `MOONDIFF_STATIC_DIR` | No | `dist/static` / `/app/static` | Built frontend static assets directory (created by `npm run build`; must exist at startup). |
| `MOONDIFF_DATABASE` | No | `moondiff.sqlite3` / `/var/lib/moondiff/moondiff.sqlite3` | SQLite database for sessions, encrypted GitHub credentials, and pending device flows. Parent directory must exist and be writable. Run one server process per database. |
| `MOONDIFF_ANONYMOUS_SESSION_LIMIT` | No | `512` | Max unexpired unsigned-in sessions (range `1–100000`). Creation returns HTTP 429 (`session_limit`) when full. |
| `MOONDIFF_TOKEN_KEY` | **Yes** | — | Base64 of **exactly 64 random bytes** (`openssl rand -base64 64 \| tr -d '\n'`). Encrypts & authenticates stored tokens. Keep private, back up separately, and keep identical for an existing DB—changing it fails startup and requires a fresh DB. |
| `MOONDIFF_GITHUB_CLIENT_ID` | **Yes** | — | GitHub App **Client ID** (not the numeric App ID). Used for Device Flow and token refresh. |
| `MOONDIFF_GITHUB_INSTALL_URL` | **Yes** | — | Installation URL for the same GitHub App (must start with `https://github.com/apps/`). Shown so users can grant repo access. |

Example `review-web/.env`:

```sh
MOONDIFF_LISTEN=127.0.0.1:4173
MOONDIFF_PUBLIC_URL=http://localhost:4173
MOONDIFF_STATIC_DIR=dist/static
MOONDIFF_DATABASE=moondiff.sqlite3
MOONDIFF_ANONYMOUS_SESSION_LIMIT=512
MOONDIFF_TOKEN_KEY=replace-with-base64-encoded-64-random-bytes
MOONDIFF_GITHUB_CLIENT_ID=replace-with-github-app-client-id
MOONDIFF_GITHUB_INSTALL_URL=https://github.com/apps/your-app/installations/new
```

### Build and run locally

```sh
npm run dev
```

Open `http://localhost:4173` (or your configured `MOONDIFF_PUBLIC_URL`—note that `localhost` and `127.0.0.1` are distinct origins). `npm run dev` builds once and starts the server without file watching; press `Ctrl+C` to stop. You can also run `node review-web/scripts/dev.mjs` from the repository root. `.env` is optional when all required variables are already exported.

---

## GitHub App Setup

### 1. Enable Device Flow

Enable **Device Flow** in your GitHub App settings. The backend obtains and refreshes user access tokens using only the Client ID—no client secret, App private key, installation token, or web OAuth callback is used. See GitHub's [Device Flow](https://docs.github.com/en/apps/creating-github-apps/authenticating-with-a-github-app/generating-a-user-access-token-for-a-github-app#using-the-device-flow-to-generate-a-user-access-token-for-a-github-app) and [token refresh](https://docs.github.com/en/apps/creating-github-apps/authenticating-with-a-github-app/refreshing-user-access-tokens#refreshing-a-user-access-token-with-a-refresh-token) docs.

### 2. Configure repository permissions

| Permission | Access | Purpose |
| --- | --- | --- |
| **Contents** | Read & write | Reading source, [deleting commit comments](https://docs.github.com/en/rest/commits/comments#delete-a-commit-comment), and rebase merging. |
| **Pull requests** | Read & write | Reading PRs, review comments, Viewed state, and [PR discussion comments](https://docs.github.com/en/rest/issues/comments#create-an-issue-comment). |
| **Checks** | Read-only | Reporting GitHub Check Runs in the merge card. |
| **Commit statuses** | Read-only | Reporting combined Commit Statuses in the merge card (if either CI API fails, the card marks CI results incomplete). |
| **Metadata** | Read-only | Mandatory GitHub App permission. |

After changing permissions, existing installations must reauthorize in GitHub. Install the App on repositories users need to review; private repository reads and all writes also require the signed-in user's own GitHub permissions.

### 3. Anonymous public reads vs. signed-in reads

- **Anonymous visitors (public repos):** The browser reads commits, PRs, comparisons, file lists, revision sources, and comments directly from `api.github.com` without cookies or tokens, using the visitor's [60 req/hr per-IP GitHub limit](https://docs.github.com/en/rest/using-the-rest-api/rate-limits-for-the-rest-api). Browser CORS, network, or rate-limit errors are shown directly and never proxied through the backend.
- **Signed-in users:** Reads and writes go through the backend so private repos and mutations are supported. Sign-in displays a verification code; clicking **Copy code and open GitHub** copies it and opens GitHub's authorization page in a new window while the review app polls automatically. Unexpired codes survive page reload; cancel an active sign-in before starting a new attempt.

---

## Docker Deployment

### Running the published image

Requires Docker with the Compose v2 plugin (no local Node.js or MoonBit toolchain required). The supplied [compose.yaml](compose.yaml) runs `ghcr.io/moonbit-community/moondiff-review-web:latest`.

1. Create `review-web/.env` with your GitHub App settings and persistent `MOONDIFF_TOKEN_KEY`. Keep `MOONDIFF_PUBLIC_URL=http://localhost:4173` for local access, or set your external `https://` origin and configure Nginx on the host using [deploy/nginx.conf](deploy/nginx.conf).
2. Run from `review-web/`:

```sh
docker compose pull
docker compose up -d
docker compose ps
```

Useful operational notes:

- **Env overrides:** Compose loads `.env` via `env_file`, while `compose.yaml` overrides `MOONDIFF_LISTEN=0.0.0.0:4173`, `MOONDIFF_STATIC_DIR=/app/static`, and `MOONDIFF_DATABASE=/var/lib/moondiff/moondiff.sqlite3` inside the container.
- **Loopback host binding vs. container listener:** `127.0.0.1:4173:4173` exposes the container only on the host loopback for Nginx to proxy. Keep `MOONDIFF_LISTEN=0.0.0.0:4173` inside the container so Docker port forwarding can reach it.
- **Health check & logs:** The image probes `/healthz` on the configured listener port. Follow logs with `docker compose logs --follow moondiff`.
- **Upgrades & persistence:** Run `docker compose pull && docker compose up -d` to upgrade while keeping the named `moondiff-data` volume (typically `review-web_moondiff-data`, mounted at `/var/lib/moondiff`). Keep the same Compose project name and `MOONDIFF_TOKEN_KEY`. Use `docker compose down` without `--volumes` to stop while preserving the DB. If using a bind mount, make it writable by UID/GID `10001:10001`. Always run only **one** container per database.

### Building the image locally

Run from the **repository root** so the build context includes `review-web/moon.work`, workspace members, and root scripts:

```sh
docker build -f review-web/Dockerfile -t moondiff-review-web:local .
```

Set `services.moondiff.image` in `review-web/compose.yaml` to `moondiff-review-web:local` and start from the repository root:

```sh
docker compose -f review-web/compose.yaml up -d --pull never
```

- Pass `--build-arg MOONBIT_VERSION=<version>` to pin a specific MoonBit release (defaults to `latest`, matching CI).
- The runtime stage ships `moonrun`, CA certificates, the Wasm backend, and static assets running as UID/GID `10001:10001`. `.env`, local databases, dependencies, and build outputs are excluded by `.dockerignore`.
- CI's `review-web-image` workflow builds a `linux/amd64` image, runs container smoke checks (health, static assets, direct change link, auth status) on PRs and pushes to `main`, and publishes `ghcr.io/<owner>/<repository>-review-web:latest` and `:sha-<full-commit-sha>` on `main`.

### Static asset compression & caching

- **Content-hashed assets:** `npm run build` minifies the release JS with esbuild, hashes the final JS/CSS bytes into `index.<sha256>.js` and `styles.<sha256>.css`, rewrites `index.html`, and prints raw / minified / gzip-5 sizes. Hashed assets are served with `Cache-Control: public, max-age=31536000, immutable`.
- **HTML & API caching:** HTML uses `no-cache` with a content ETag (`304 Not Modified` on matching `If-None-Match`); unversioned static files also revalidate via ETag; API responses use `no-store`. Always deploy `index.html` and its hashed assets together, and preserve backend cache headers at proxies/CDNs.
- **Nginx gzip:** [deploy/nginx.conf](deploy/nginx.conf) enables gzip level 5 for `text/javascript`, `application/javascript`, `text/css`, `image/svg+xml`, and HTML, with `Vary: Accept-Encoding`. Direct requests to port 4173 are uncompressed; updating the Docker image does not update host Nginx config. Reload Nginx after changes:

```sh
sudo nginx -t && sudo nginx -s reload
```

Verify gzip, identity, and `gzip;q=0` responses against your deployed HTTPS origin:

```sh
MOONDIFF_ORIGIN=https://diff.example
MOONDIFF_CHECK_DIR=$(mktemp -d)
curl --fail --silent --show-error --compressed \
  -o "$MOONDIFF_CHECK_DIR/index.html" "$MOONDIFF_ORIGIN/"
for asset in $(sed -nE 's@.*"/((index|styles)\.[0-9a-f]{64}\.(js|css))".*@\1@p' "$MOONDIFF_CHECK_DIR/index.html"); do
  curl --fail --silent --show-error --compressed -H 'Accept-Encoding: gzip' \
    -D - -w 'gzip transfer: %{size_download} bytes\n' \
    -o "$MOONDIFF_CHECK_DIR/$asset.decoded" "$MOONDIFF_ORIGIN/$asset"
  curl --fail --silent --show-error -H 'Accept-Encoding: identity' \
    -D - -w 'identity transfer: %{size_download} bytes\n' \
    -o "$MOONDIFF_CHECK_DIR/$asset.identity" "$MOONDIFF_ORIGIN/$asset"
  curl --fail --silent --show-error -H 'Accept-Encoding: gzip;q=0' \
    -D - -o "$MOONDIFF_CHECK_DIR/$asset.q0" "$MOONDIFF_ORIGIN/$asset"
  cmp "$MOONDIFF_CHECK_DIR/$asset.decoded" "$MOONDIFF_CHECK_DIR/$asset.identity"
  cmp "$MOONDIFF_CHECK_DIR/$asset.q0" "$MOONDIFF_CHECK_DIR/$asset.identity"
done
rm -r "$MOONDIFF_CHECK_DIR"
```

Confirm gzip responses return `Content-Encoding: gzip` + `Vary: Accept-Encoding` with smaller transfer sizes, identity / `gzip;q=0` responses omit `Content-Encoding`, and both `cmp` checks pass. For repeatable first-paint comparisons, use a cold browser cache, 10 Mbps / 100 ms throttling, and the same anonymous auth-status response.

---

## Sessions & Backup

### Session lifetimes

- **Unsigned-in session:** Created only when sign-in starts; expires after **20 minutes**.
- **Device authorization:** Starting a new authorization extends the session through the authorization's fixed **15-minute** deadline plus a **5-minute** grace period. Reusing an active authorization repairs a shorter session to that same fixed deadline without sliding it on repeated starts.
- **Signed-in session:** Successful sign-in extends expiry to **30 days** atomically.
- **Logout:** Ends the current Moondiff Review session without uninstalling the GitHub App or revoking other GitHub sessions.

### Backup & restore

Always back up **both the SQLite database and the original `MOONDIFF_TOKEN_KEY`** (storing the key in a separate secret store). Copying a live DB file directly is unsafe, especially in WAL mode.

- **Online backup:**
  ```sh
  sqlite3 /var/lib/moondiff/moondiff.sqlite3 '.backup /secure-backups/moondiff.sqlite3'
  ```
- **Offline backup:** Stop the service, checkpoint the WAL (`sqlite3 /var/lib/moondiff/moondiff.sqlite3 'PRAGMA wal_checkpoint(TRUNCATE);'`), copy the DB file, then restart.
- **Restore:** Stop the service, restore both DB and matching key, fix file ownership/permissions, start a single instance, and verify `/healthz`. Old backups may hold rotated GitHub refresh tokens requiring re-login. There is no in-place key rotation command—losing or replacing the key requires starting with a fresh DB.

---

## HTTP Contract

### Endpoints

| Method & Path | Purpose & Response |
| --- | --- |
| `GET /api/auth/status` | Restores a valid session or returns anonymous status without writing to SQLite or setting a cookie: `{$tag:"Success",value:{authenticated,user_id?,login?,install_url?,csrf_token?,device_flow?}}`. |
| `POST /api/auth/session` | Body `{}`; reuses a valid session or creates a 20-minute sign-in session (setting a cookie when created). Enforces `MOONDIFF_ANONYMOUS_SESSION_LIMIT` inside a SQLite transaction (`429 session_limit` when full). |
| `POST /api/auth/device/start` | Body `{attempt_id}`; creates or reuses the session's active authorization. Returns `{$tag:"Success",value:{request_id,status}}`. |
| `POST /api/auth/device/poll` | Body `{authorization_id}`; advances the authorization when due. Returns `{request_id,status}`. |
| `POST /api/auth/device/cancel` | Body `{authorization_id}` (also accepts initial `attempt_id`); cancels the authorization and returns `{request_id,status}`. |
| `POST /api/auth/logout` | Ends the session and returns `Success(value=null)`; client re-queries status. Requires Origin + `X-CSRF-Token`. |
| `POST /api/rpc` | Authenticated session required for every operation. Body `{v:2,request:GitHubRequest}` → `{$tag:"Success",value:RpcValue}` or `{$tag:"Failure",error:{status,code,message}}`. |
| `GET /healthz` | Returns `ok` once the database and HTTP listener are ready. |
| `GET` / `HEAD` routes | Serves static assets and the SPA entry at `/`, `/owner/repo/commit/sha`, `/owner/repo/pull/number`, `/owner/repo/pull/number/commits/sha`, `/owner/repo/compare/base..head`, and `/owner/repo/pull/number/compare/base..head`. Unknown paths return 404. |

### Auth, security & RPC constraints

- **Origin & CSRF:** `POST /api/auth/session` requires exact configured `Origin` and `Content-Type: application/json`. All device POSTs, logout, and write RPCs require the session cookie, configured `Origin`, and `X-CSRF-Token`. Production [deploy/nginx.conf](deploy/nginx.conf) also rate-limits session creation and device starts to 2 req/min per IP (burst 10).
- **Device flow state:** `attempt_id` is client-generated (16–128 chars from `[A-Za-z0-9_-]`). `device_flow` exposes `{id, phase, user_code, verification_uri, expires_at, retry_after, message}` where `phase` is `Starting`, `Pending`, `Verifying`, `Completed`, `Cancelled`, `Expired`, `Denied`, or `Failed`. Device codes and tokens stay encrypted on the server; server timing survives restarts, respects GitHub's minimum interval (+≥5 s on `slow_down`), backs off on transient errors, and caps attempts at 15 minutes.
- **Typed RPC protocol:** All **23** `GitHubRequest` operations and `RpcValue` results are defined in the [shared protocol module](protocol/README.md) (`@protocol`). Strict decoding compares re-encoded JSON before semantic validation (rejecting extra fields, fractional integers, and overflows). Comment IDs use decimal strings for 64-bit precision; source responses use `{base64, size, content_type}`.
- **Limits & error codes:** Source responses ≤ 1 MiB per side; upstream JSON ≤ 8 MiB; RPC request bodies ≤ 128 KiB; comment pagination ≤ 100 pages × 100. Distinguishes `authentication_required`, `permission_denied`, `rate_limit`, `not_found_or_not_installed`, `invalid_comment_anchor`, `source_too_large`, `pagination_limit`, `invalid_github_response`, and `invalid_server_response`. Users may only delete their own comments.
- **Public reads & caching:** Browser public reads share REST path construction and validation with the backend, omit `X-GitHub-Api-Version` (using GitHub's [default API version](https://docs.github.com/en/rest/about-the-rest-api/api-versions)), coalesce identical in-flight fetches, and share a 32 MiB session-memory LRU for immutable SHA sources and PR snapshots (plus two recent parsed pages). Signed-in cold reads use `PullSnapshotGet` (see [snapshot loading](frontend/internal/github_client/README.md)). The [public GitHub contract workflow](../.github/workflows/public-github-contract.yml) verifies public response shapes and CORS on pushes to `main`.

---

## Checks & Tests

> **Production smoke test:** Real GitHub App authorization and installation must be smoke-tested against your live App.

### 1. MoonBit checks & server tests (from `review-web/`)

```sh
moon -C frontend check --target js --deny-warn
moon -C frontend test --target js
moon -C backend check --deny-warn
npm run test:server
```

- `test:server` runs protocol tests, `github_client` JS tests, backend MoonBit tests, backend integration tests, and HTTP efficiency/snapshot tests.
- Server test fixtures automatically set `MOONDIFF_TEST_MODE=1` together with loopback-only `MOONDIFF_TEST_GITHUB_URL` and `MOONDIFF_TEST_OAUTH_URL` overrides. Leave all three unset in normal development and production.
- After editing MoonBit code, run `moon info` per module and review `.mbti` diffs.

### 2. Browser tests (Playwright)

Stop any local dev server on port 4173 first—browser tests start their own Wasm server with temporary SQLite databases and local GitHub/OAuth stubs (no real GitHub credentials needed):

```sh
npm ci
npx playwright install chromium firefox   # add --with-deps if system libs are missing
npm run test:views                        # isolated MoonBit DOM component fixtures (no backend)
npm run test:e2e                          # page integration suite (*.spec.mjs)
```

- **How `test:views` works:** DOM view fixtures are MoonBit white-box tests marked `#skip("browser DOM: npm run test:views")`. The runner compiles them with `moon test --build-only --include-skipped` and executes each unmodified artifact in a fresh Chromium page.
- **Interactive UI & config checks:** Use `npm run test:e2e:ui` for interactive Playwright debugging, and `npm run test:e2e-config` for browser-free test-harness checks.
- **Rendering & responsiveness stress suite:** Run separately via `npm run test:e2e:stress` (or `npm run test:review-web:stress` from the root). Runs all 9 stress cases across `rendering.stress.mjs` (8) and `responsiveness.stress.mjs` (1) with one worker and preserves JSON performance attachments.

### 3. Extensions & release artifact verification

```sh
npm run test:extension
npm run build
npm --prefix .. run test:artifacts
```

- `test:artifacts` rejects leaked test probes and enforces `index.<sha256>.js` size limits (≤ 2,500,000 bytes raw; ≤ 500,000 bytes at gzip level 5).
- `test:extension` runs Chrome unit + Chromium E2E tests followed by Firefox unit + Firefox E2E tests (use `:unit`, `:e2e`, `:chrome:e2e`, `:firefox:e2e`, or `lint:extension:firefox` for targeted runs).
- **From the repository root**, the equivalent commands are `npm run test:server`, `npm run test:views`, `npm run test:review-web`, `npm run test:review-web:stress`, `npm run test:extension`, `npm run build`, and `npm run test:artifacts`.
- **CI split:** `.github/workflows/check.yml` runs non-browser tests, release builds, and `test:artifacts`. `.github/workflows/playwright.yml` runs `review-views`, four `review-e2e` shards, Chrome/Firefox `extension-e2e`, and `rendering-stress` in separate jobs.

---

## Further Reading

- [Shared RPC protocol v2](protocol/README.md) ([简体中文](protocol/README_CN.md))
- [Backend design & security invariants](backend/INTERNAL.md) ([简体中文](backend/INTERNAL_CN.md)) and [backend package layering](backend/internal/README.md)
- [Frontend rendering regions & performance](frontend/internal/rendering/README.md)
- [Snapshot loading & prefetch](frontend/internal/github_client/README.md)
- [Comment state invariants](frontend/internal/comments/README.md)
- [Browser host bindings](frontend/internal/browser/README.md)
- [Browser test synchronization](frontend/tests/README.md)
- [Chrome & Firefox redirect extensions](../extension/README.md)
