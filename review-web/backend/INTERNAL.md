# Moondiff Review Backend Design

English | [简体中文](INTERNAL_CN.md)

This document explains the runtime architecture, security invariants, persistence model, and upstream networking design of `moonbit-community/moondiff-review-web-server`. For package layering, see [internal/README.md](internal/README.md).

---

## 1. Authentication & Session Lifecycle

### GitHub Device Flow & token refresh

- Users authorize via the [GitHub App Device Flow](https://docs.github.com/en/apps/creating-github-apps/authenticating-with-a-github-app/generating-a-user-access-token-for-a-github-app#using-the-device-flow-to-generate-a-user-access-token-for-a-github-app) using only the **Client ID** (no browser callback or client secret).
- Token refreshes use the Client ID, refresh token, and refresh grant type. Concurrent refresh requests coalesce and persist their rotated token pair in a single SQLite transaction.

### Authorization reservation & state machine

- **Reserve before network:** An authorization record is written to SQLite before the first outbound OAuth request, storing session ID, authorization ID, state version, phase, encrypted credentials, public user code, verification URL, expiry, interval, next deadline, and retry backoff.
- **One active attempt per session:** A partial unique index enforces at most one active authorization per session; overlapping starts reuse it via alias records.
- **Cancellation durability:** Cancelled attempts stay recorded until expiry (including attempts cancelled before their `/start` arrives), so late requests cannot recreate them. Each attempt lasts at most **15 minutes** (GitHub may shorten it).
- **Shared task & timing:** Pending operations share one async task per authorization and continue even if an individual waiting HTTP request disconnects. Deadlines are stored in milliseconds while browser waits round up to whole seconds so rounding never violates GitHub's polling interval. Each `slow_down` adds ≥ 5 seconds; transient network/5xx/rate-limit errors back off (respecting `Retry-After` seconds) and survive restarts. Denial, expiry, invalid codes, and config errors terminate the attempt and wipe its encrypted credentials.
- **Two-step completion:** After redeeming the device code, encrypted tokens and their issue timestamp are persisted and the flow enters `Verifying` before querying the GitHub user identity. Transient identity failures can retry across restarts without re-redeeming the device code or extending token lifetime. Tokens are installed onto the session only after identity verification succeeds—completing the flow, updating tokens, extending expiry to 30 days, and bumping the session state version in one transaction so stale refreshes cannot overwrite a new sign-in.

### Session cookies, lifetimes & CSRF

- **Anonymous reads stay stateless:** `GET /api/auth/status` restores a valid session without ever creating one or setting a cookie.
- **Explicit sign-in session:** `POST /api/auth/session` (requiring exact configured `Origin` and `{}`) prunes expired rows, enforces `MOONDIFF_ANONYMOUS_SESSION_LIMIT` inside a write transaction, and creates a **20-minute** unsigned-in session.
  - Starting a new device authorization bumps the session state version and extends expiry to its fixed 15-minute deadline + 5-minute grace period.
  - Reusing an active authorization repairs a shorter session to that same fixed deadline without sliding it on repeated starts.
  - Successful sign-in extends expiry to **30 days** atomically.
- **Browser credential & origin enforcement:** The browser holds only a random `HttpOnly; SameSite=Lax` cookie (`Secure` on HTTPS, host-only). SQLite stores its SHA-256 digest, GitHub user ID, CSRF token, and encrypted token pair. All writes require `Origin` matching `MOONDIFF_PUBLIC_URL` (never inferred from proxy headers) plus the session `X-CSRF-Token`.
- **Account continuity & logout:** Retaining the GitHub user ID when tokens fail or expire lets re-login to the same account keep drafts; switching accounts clears prior data/drafts. Logout deletes the session and pending authorizations so late device/refresh tasks cannot resurrect it.
- **Verification URL allowlist:** Production accepts only GitHub's official device verification page; test mode accepts only the verification page on the configured loopback OAuth origin.

---

## 2. Token Encryption & Constant-Time Comparison

- **Authenticated encryption:** Token envelopes use **AES-256-CBC** with PKCS#7 padding and a fresh 16-byte random IV per encryption. The 64-byte `MOONDIFF_TOKEN_KEY` splits into independent 32-byte encryption and HMAC keys.
- **Context binding:** **HMAC-SHA256** authenticates `(envelope version, session digest, GitHub user ID, IV, ciphertext)`. Pending device envelopes substitute a device-marked authorization ID for the user ID, binding secrets to both session and authorization.
- **Verify-then-decrypt:** HMAC verification runs in constant time *before* any decryption or unpadding. A persisted key check fails startup immediately if opened with a different key.
- **Constant-time comparison:** Both HMAC and CSRF checks use the same routine: equal-length buffers visit every byte and accumulate bitwise differences before deciding; length mismatches return early since lengths are public. *(Note: re-verify runtime timing characteristics whenever changing compiler or execution target.)*

---

## 3. SQLite Persistence & Single-Process Ownership

- **Target differences:**
  - **Wasm (`moonrun`):** The Wasm SQLite host interface does not expose PRAGMA tuning; new databases keep SQLite's default journal mode while existing WAL databases keep WAL. SQL triggers enforce authorization/session ownership and cascading deletion independently of `PRAGMA foreign_keys`.
  - **Native:** Explicitly enables WAL mode, foreign keys, and a 5-second busy timeout.
- **Permissions & exclusive lock:** Database files are created with `0o600` (owner read/write only), and both Wasm and Native hold an exclusive lock on `<database>.lock` for the server's lifetime so two processes cannot share a database (refresh coalescing and Viewed queues are in-process). See [Sessions & backup](../README.md#sessions--backup) for backup procedures.

---

## 4. Upstream GitHub Networking & Concurrency

### Request hygiene & public vs. authenticated transport

- Every `/api/rpc` call requires an authenticated session; unknown operations and extra arguments are rejected; comment deletion verifies the author's GitHub user ID. The backend never accepts arbitrary upstream URLs or follows HTTP redirects.
- Anonymous public reads bypass the backend entirely—the browser calls `api.github.com` directly using path builders and validators shared in `@protocol`, without cookies, tokens, or `X-GitHub-Api-Version`, and without falling back to the backend.

### Bounded fixed-origin HTTP/1.1 pools (`internal/httpclient`)

| Pool | Max Connections | Idle TTL | Fixed Headers |
| --- | --- | --- | --- |
| GitHub API | **8** | 15 s | `User-Agent: moondiff` only |
| GitHub OAuth | **2** | 15 s | `User-Agent: moondiff` only |

- Connections are created lazily; connecting, borrowed, and idle connections all share the pool capacity. Expired idle connections are pruned on borrow/return, and all connections close on server shutdown.
- `Authorization`, `Accept`, and body headers are set per request.
- A connection stays exclusively borrowed until the bounded response body, chunk trailers, and gzip stream are fully consumed. Any transport error, body-size limit, timeout, cancellation, `Connection: close`, or close-delimited body discards the connection.
- **30-second shared deadline & safe retry:** Queueing, connecting, reading, and recovery share one 30 s deadline. Only `GET`/`HEAD` on a *reused* connection that disconnects before complete response headers arrive may retry once on a fresh connection. Timeouts, protocol errors, HTTP errors, and all mutating methods (`POST`/`PUT`/`PATCH`/`DELETE`) are never retried by the transport layer.

### Coalesced PR snapshots & parallel pagination

- **Shared `PullSnapshotGet` (`Lazy` task):** Registered before the first metadata request, keyed by `(app instance, session, auth epoch, normalized repo, PR number)` with a **60-second** deadline. Cancelling one waiter leaves others running; cancelling all waiters aborts the read and immediately clears the entry (with generation checks preventing stale cleanup from removing replacements). Each waiter re-verifies its session before returning. Uses a process-wide **64 MiB LRU** with fresh metadata revalidation and at most one rebuild on drift.
- **Parallel page chains:** PR issue/review comment chains run concurrently, and CI check-run/commit-status chains run concurrently (each chain still pages sequentially). CI branches preserve independent partial failures (`ci_warnings`) and merge deterministically in check-run then commit-status order.

---

## 5. Static Assets, SPA Routes & Readiness

- `GET`/`HEAD` serve static assets from `MOONDIFF_STATIC_DIR` (rejecting path traversal and symlinks escaping the static root) and serve the SPA HTML entry for valid change routes (`/`, `/owner/repo/commit/sha`, `/owner/repo/pull/number`, `/owner/repo/pull/number/commits/sha`, `/owner/repo/compare/base..head`, `/owner/repo/pull/number/compare/base..head`).
- Requests have a 60-second server timeout (`internal/server/server.mbt`) and emit standard security headers (`X-Content-Type-Options: nosniff` and `Referrer-Policy: no-referrer` on all responses; `Cache-Control: no-store` and `X-Frame-Options: DENY` on API, `/healthz`, and error responses; CSP `frame-ancestors 'none'` on static responses).
- `/healthz` responds `200 ok` only after SQLite initialization and the HTTP listener are ready.
