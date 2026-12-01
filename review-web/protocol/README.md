# Moondiff Review Protocol v2

English | [简体中文](README_CN.md)

`moonbit-community/moondiff-review-web-protocol` is a standalone workspace module imported as `@protocol` by both `frontend` and `backend`. It targets **JS, Wasm, Wasm GC, and Native** and contains only pure data types, JSON codecs, and validation helpers.

---

## Wire Format

### Envelopes & enum encoding

Every JSON API response uses `Response[T]` (`/healthz` returns plain text `ok`, and pages/static assets are served directly):

```json
{"$tag":"Success","value":...}
{"$tag":"Failure","error":{"status":403,"code":"permission_denied","message":"No access"}}
```

- All enums derive `FromJson(style="legacy")` and `ToJson(style="legacy")`: positional payloads use `"0"`, named arguments keep their labels, and optional record fields are omitted when `None`.
- Comment IDs are positive `Int64` values encoded as **decimal strings** so values above JavaScript's safe integer limit stay lossless.
- `ApiSource` carries `{base64, size, content_type}`; `ApiSource::decode` verifies both the Base64 encoding and the exact decoded byte length.

### RPC requests & responses

`POST /api/rpc` wraps one of **23** `GitHubRequest` variants in `{"v":2,"request":...}` and returns a typed `RpcValue` inside `Response`:

```json
// Request
{"v":2,"request":{"$tag":"CommitGet","0":{"owner":"alice","repo":"repo","sha":"123abcd","page":1}}}

// Success response
{"$tag":"Success","value":{"$tag":"Commit","0":{"sha":"123abcd","html_url":"https://github.com/alice/repo/commit/123abcd","commit":{"message":"Example"},"parents":[],"stats":{"additions":0,"deletions":0,"total":0},"files":[]}}}
```

### Complete `GitHubRequest` table

| Category | Request | Parameters beyond `owner`, `repo` | `RpcValue` result |
| --- | --- | --- | --- |
| **Homepage** | `ViewerPullsGet` | `kind`, optional `cursor` *(no `owner`/`repo`)* | `ViewerPulls(ApiViewerPulls)` |
| **Homepage** | `PullCommitsGet` | `number`, optional `cursor` | `PullCommits(ApiPullCommits)` |
| **Diff / Source** | `CommitGet` | `sha`, `page` | `Commit(ApiCommit)` |
| **Diff / Source** | `PullGet` | `number` | `Pull(ApiPull)` |
| **Diff / Source** | `PullSnapshotGet` | `number` | `PullSnapshot(ApiPullSnapshotResult)` |
| **Diff / Source** | `CompareGet` | `base`, `head` | `Compare(ApiCompare)` |
| **Diff / Source** | `RangeCompareGet` | SHA `base`, SHA `head`, `page` | `RangeCompare(ApiRangeCompare)` |
| **Diff / Source** | `PullCommitPageGet` | `number`, `page` (1–3) | `PullCommitPage(Array[ApiRangeCommit])` |
| **Diff / Source** | `ResolveShaGet` | short or full `sha` | `ResolvedSha(String)` |
| **Diff / Source** | `PullFiles` | `number`, `page` | `Files(Array[ApiFile])` |
| **Diff / Source** | `ContentGet` | `path`, `revision` | `Content(ApiSource)` |
| **Viewed** | `PullViewedGet` | `number` | `PullViewed(ApiPullViewed)` |
| **Viewed** | `PullFileViewedSet` | `number`, `path`, `viewed`, `base_sha`, `head_sha` | `FileViewed(ApiFileViewedResult)` |
| **Merge / CI** | `PullMergeStatusGet` | `number`, `expected_base_sha`, `expected_head_sha` | `PullMergeStatus(ApiPullMergeStatus)` |
| **Merge / CI** | `PullRebaseMerge` | `number`, `expected_base_sha`, `expected_head_sha` | `PullMergeResult(ApiPullMergeResult)` |
| **Comments** | `CommentsList` | `target` (`Commit` / `Pull` / `PullCommit`) | `Comments(ApiCommentBundle)` |
| **Comments** | `IssueCommentCreate` | `number`, `body` | `IssueComment(ApiIssueComment)` |
| **Comments** | `ReviewCommentCreate` | `number`, `commit_id`, `path`, `line`, `side` (`Left` / `Right`), `body` | `ReviewComment(ApiReviewComment)` |
| **Comments** | `CommitCommentCreate` | `sha`, `path`, `position`, `body` | `CommitComment(ApiCommitComment)` |
| **Comments** | `ReviewReplyCreate` | `number`, `comment_id`, `body` | `ReviewComment(ApiReviewComment)` |
| **Comments** | `IssueCommentDelete` | `comment_id` | `Deleted(DeleteResult)` |
| **Comments** | `ReviewCommentDelete` | `comment_id` | `Deleted(DeleteResult)` |
| **Comments** | `CommitCommentDelete` | `comment_id` | `Deleted(DeleteResult)` |

---

## PR Snapshots & Commit Intervals

### `PullSnapshotGet` (signed-in cold read)

- Returns `Complete(ApiPullSnapshot)` (metadata, comparison, files, and version signature), or `MetadataOnly(ApiPull)` when a PR exceeds **300 files** or an **8 MiB** encoded response (falling back to existing frontend pagination).
- Comparison and file pages overlap with at most **2** concurrent upstream reads, followed by an independent metadata check and at most **1** rebuild on snapshot drift.
- Cached in a process-wide **64 MiB LRU** isolated by session and auth epoch; even cache hits revalidate fresh metadata.

### Commit intervals (`RangeCompareGet`, `PullCommitPageGet`, `ResolveShaGet`)

- `RangeCompareGet` paginates GitHub's compare API at 100 commits/page, returning base/merge-base SHAs, total count, commits (with parent SHAs), and an optional file list (page 1 only, capped at 300 files—the frontend declines interval review when page 1 hits 300 files). The requested head SHA is kept from the request since GitHub omits `head_commit`.
- The PR interval selector fetches up to **250 commits** via `PullCommitPageGet` (100/page), checking base/head/repos/commit count after every page; larger PRs or missing counts use fixed-SHA compare pages. Intervals are enabled only when the complete commit list forms a single-parent chain from merge base to PR head (branched/merged PRs keep full PR diff).
- `ResolveShaGet` requests GitHub's SHA media type and accepts only a full SHA matching the requested prefix before comparing a shared interval.

---

## Signed-In Homepage

### `ViewerPullsGet`

- Accepts `kind` (`{"$tag":"ReviewRequested"}` or `{"$tag":"Authored"}`) and an optional signed `cursor`; browsers cannot supply usernames or arbitrary search expressions.
- Fixed server query: `is:pr is:open` plus `user-review-requested:@me` or `author:@me`, sorted by updated time descending, 50 PRs/page, scoped to repos accessible via the user's GitHub App authorization (excludes team-only review requests; includes authored drafts).
- Returns `{items, total_count, next_cursor?, incomplete?}` where each summary has `{owner, repo, number, title, author, updated_at, draft}`.
  - `total_count` is provisional until the first complete response (`incomplete_results=false`) for the initial window, after which it stays fixed across later pages and split windows.
  - Searches over 1,000 results split into disjoint update-time windows preserving boundary seconds. Overflowing a single second, incomplete upstream results, or bounded window-discovery exhaustion populate `incomplete` while keeping `next_cursor` to retry/continue and preserving already loaded rows.

### `PullCommitsGet`

- Uses the PR's GraphQL `commits` connection for ≤ 250 commits, or paginated [REST compare](https://docs.github.com/en/rest/commits/commits#compare-two-commits) from page 1 using full base/head SHAs in the PR's base repo (including fork PRs) for larger PRs. Each traversal sticks to one source at 100 commits/page.
- Returns `{items, total_count, next_cursor?, base_sha, head_sha}` with lightweight commit summaries (`sha`, first-line `message`, `author`, `committed_at`, no diffs).
- Validates base/head and commit count before and after every page; rejects partial GraphQL responses or inconsistent compare totals; returns `409 pull_commits_changed` on drift so the frontend restarts from page 1 (retaining visible rows during refresh and offering manual retry on repeated drift).

### Cursor invalidation & homepage caching

- Cursors are authenticated and bound to session epoch, operation, and (for commits) repo/PR/snapshot/source/position.
- `invalid_cursor` on a cursor-bearing request restarts that list from page 1 (resetting only staged pages during refresh, or clearing that list outside refresh; also recovers after sign-out/re-login in another tab). If page 1 itself returns `invalid_cursor`, the list shows an error + **Retry** without looping.
- In-memory homepage caches survive history navigation; refresh rebuilds each list to its prior visible depth and revalidates expanded commits; logout, account switch, or session expiry clears caches immediately.

---

## Merge Status & Rebase Merge

### `PullMergeStatusGet`

- Requires authentication and verifies PR base/head SHAs match the displayed snapshot (`409 pull_snapshot_changed` on mismatch).
- Returns open/draft/merged flags, optional `mergeable`/`rebaseable`, `mergeable_state`, and aggregated CI for the pinned head commit.
- Aggregates paginated **Check Runs** and combined **Commit Statuses** (each capped at 100 pages × 100 entries) into normalized states (`Failure > Pending > Success > Neutral`, omitted if none reported). Each source fails independently, attaching `ci_warnings` when one cannot be read.

### `PullRebaseMerge`

- Authenticated write enforcing Origin + CSRF. Re-reads the PR, rejects changed snapshots, closed/merged/draft PRs, or unknown/false mergeability, then calls GitHub's merge API with expected head SHA and `merge_method: "rebase"`.
- Returns `{merged, sha?, message}` with stable error codes covering auth expiry, permissions, repo rules, conflicts, snapshot drift, rejection, rate limits, and upstream failures.
- **Client guardrails:** Every explicit merge click re-fetches fresh merge/CI status first and submits only if the snapshot still matches and remains actionable. Non-required CI checks do not locally block merging—GitHub enforces repository rules at merge time. Pending mergeability polls at `2, 4, 8, 16, 30, 30 s` and on page reactivation; polls/refreshes never trigger a merge.

---

## Viewed Synchronization

- Both `PullViewedGet` and `PullFileViewedSet` require sign-in (`PullFileViewedSet` also requires Origin + CSRF). PR numbers are decimal strings within positive GraphQL `Int` range (`1–2,147,483,647`).
- `ApiPullViewed` returns `{base_sha, head_sha, files}` (PR base/head, not merge base) where each file state is `Viewed`, `Unviewed`, or `Dismissed` (changed since viewed). Writes pass the current file path (new path for renames) and Boolean `viewed`.
- **Backend execution:** Fixed GraphQL queries/mutations resolve the PR node ID, read 100 files/page up to 3,000 files, reject duplicate cursors/paths/partial GraphQL errors, and validate snapshot SHAs across pages and before/after writes (`409 pull_snapshot_changed`). Because GitHub's [`markFileAsViewed`](https://docs.github.com/en/graphql/reference/pulls#markfileasviewed) has no conditional SHA argument, concurrent pushes cannot be prevented atomically, but detected drift halts marking until reload.
- **Per-PR FIFO queue:** Within the single backend process, Viewed reads and writes serialize FIFO per `(GitHub user ID, case-insensitive repo, PR number)` across all sessions; writes hold their slot from preflight through post-mutation validation even if the browser disconnects.
- **Frontend durable confirmation:** Before sending a write, the frontend persists `{operation_id, user_id, repo, pr, verbatim path, target_state, base_sha, head_sha}` to `sessionStorage` (failing before write if storage fails; never storing credentials, code, comments, or folding).
  - Explicit failure rolls back Viewed state (and expansion if untouched).
  - Timeout/network interruption enters **Waiting for GitHub confirmation**, preserving optimistic state, expansion, and drafts without ever auto-replaying the mutation.
  - Confirmation reads run immediately, then at `2, 4, 8, 16, 30, 30 s` (one in flight), pausing on rate limits, auth errors, or snapshot drift (`Recheck Viewed` / `Load latest` resume). Matching records unlock only when a read observes the target state. Note that `sessionStorage` is tab-scoped with no cross-device coordination or time-based expiry.

---

## Authentication Endpoints

| Endpoint | Payload | Response | Notes |
| --- | --- | --- | --- |
| `GET /api/auth/status` | — | `Response[ApiAuthStatus]` | Never creates a session or cookie; omits `csrf_token` only when no valid session exists (an unsigned-in session still receives `csrf_token`). |
| `POST /api/auth/session` | `{}` | `Response[ApiAuthStatus]` | Requires exact configured Origin; creates or reuses a sign-in session. |
| `POST /api/auth/device/start` | `DeviceStart` (`{attempt_id}`) | `Response[DeviceResponse]` | Returns `{request_id, status}`. Canonical `status.device_flow.id` may differ when reusing an active attempt. |
| `POST /api/auth/device/poll` | `DeviceAuthorization` (`{authorization_id}`) | `Response[DeviceResponse]` | Must match both `request_id` and `status.device_flow.id`. |
| `POST /api/auth/device/cancel` | `DeviceAuthorization` (`{authorization_id}`) | `Response[DeviceResponse]` | Also accepts initial `attempt_id`. |
| `POST /api/auth/logout` | — | `Response[Unit]` (`value: null`) | Client re-queries `/api/auth/status` afterward. |

`device_flow` fields: `{id, phase, user_code, verification_uri, expires_at (Unix s), retry_after (s), message}`, where `phase` is `Starting`, `Pending`, `Verifying`, `Completed`, `Cancelled`, `Expired`, `Denied`, or `Failed`.

---

## Strict Validation & Client Scheduling

- **Round-trip strict JSON decoding (`decode_request`):** Decodes then compares re-encoded JSON against the input before semantic checks—rejecting extra fields, missing required fields, unknown tags, fractional numbers for integers, and overflows.
- **Field limits:** Pages `1–10,000`; lines/positions positive `Int`; IDs positive signed 64-bit; comments non-whitespace `1–65,536` UTF-8 bytes; device IDs `16–128` chars from `[A-Za-z0-9_-]`.
- **Repository paths (`valid_repository_path`):** Used for source reads, inline comments, and Viewed paths. Rejects empty strings, NUL, leading/trailing `/`, empty/`.`/`..` segments, and lengths > 4,096. Preserves literal filename characters (`\`, newlines, tabs, DEL, Unicode, spaces, `%?#`) without trimming or normalizing; source URLs UTF-8 percent-encode per `/` segment while comments/GraphQL pass the raw JSON string. Static/local files keep stricter `valid_path` plus realpath and symlink-escape checks.
- **Upstream & client hygiene:** Backend strips upstream `null` fields, preserves decimal IDs before numeric parsing, decodes only modeled fields, and reports malformed upstream data as `invalid_github_response`. Clients report unexpected response shapes as `invalid_server_response`.
- **Frontend ownership:** `frontend/internal/github_client` owns CSRF, request generations, auth versions, status sequencing, pending starts, cancellation, and one shared poll task. Browser FFI handles only `fetch`, text/stream reads, `AbortController`, and timers; cleanup runs on `pagehide` and unload, and restores on reactivation.

---

## Verification

From the repository root:

```sh
moon -C review-web check protocol --target all --deny-warn
moon -C review-web test protocol --target all
moon -C review-web/frontend test internal/github_client --target js
moon -C review-web/frontend test --target js
npm run test:server
npm run test:review-web
npm run build
npm run test:artifacts
```
