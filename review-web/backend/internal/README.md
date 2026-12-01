# Backend Package Layering

The `review-web/backend` module root intentionally has no package. The `main/` executable imports `internal/server`, and internal packages follow a strict bottom-up dependency order from infrastructure to HTTP transport:

| Layer | Packages | Responsibility |
| --- | --- | --- |
| **1. Security primitives** | `crypto` | AES-256-CBC + HMAC-SHA256 token envelopes and constant-time comparison. |
| **2. Shared errors & JSON** | `protocol` | Backend `RpcError` mapping and GitHub JSON adaptation over `@protocol`. |
| **3. Config & bounded I/O** | `config`, `httpio` | Environment loading/validation and size-bounded HTTP stream readers. |
| **4. Upstream pooling** | `httpclient` | Fixed-origin bounded HTTP/1.1 connection pools, deadlines, and safe `GET`/`HEAD` recovery. |
| **5. Persistence & app state** | `storage` | SQLite schema/triggers, process state, session/device stores, and caches. |
| **6. Core workflows** | `auth`, `github`, `device` | Session cookies/CSRF, authenticated GitHub API/GraphQL access, and Device Flow tasks. |
| **7. Feature domains** | `home`, `merge`, `viewed` | Homepage PR/commit feeds, merge/CI checks & rebase merge, and Viewed sync queues. |
| **8. RPC dispatch** | `rpc` | Validates and routes `GitHubRequest` variants without owning feature logic. |
| **9. HTTP transport** | `server` | HTTP routing, static asset serving, timeouts, and process/lock lifecycle. |

### Dependency rule

Dependencies may only point **upward to earlier layers** (lower numbers). Feature packages (`home`, `merge`, `viewed`) must never import one another—move any shared behavior down to a lower layer.

See [backend/INTERNAL.md](../INTERNAL.md) ([简体中文](../INTERNAL_CN.md)) for runtime behavior and security invariants.
