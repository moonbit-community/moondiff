# Comment State & Invariants

`internal/comments` is a pure, immutable state machine for PR, commit, and inline review discussions—with **no** dependency on the browser, RPC transport, or Rabbita.

- **`Session::new`** creates an empty session whose fields are read-only externally; editor state, context, receipts, and mutable collections are private.
- **`update(session, event)`** is the sole state-transition entry point; it never mutates previous sessions.
- **`Session::comments`** returns detached copies; views read immutable projections via `read_view`, `file_comments`, `file_threads`, and `file_commit_discussions` (`ReadView.refresh_busy` exposes active refresh state).

---

## Core State Invariants

| Invariant | Implementation Owner |
| --- | --- |
| **Single active draft** (including empty drafts); the persistent overall composer becomes a draft only on first non-empty input (`OverallDraftBodyChanged`), disabling itself when another draft is active. | `editor.mbt`, `permissions.mbt`, `comment_submission.mbt` |
| **Editing vs. submitting mutual exclusion:** posted text is frozen while in flight. | Private `EditorState` and `Operation` in `editor.mbt` |
| **Stable draft identity:** reopening the same `(path, side, line)` preserves identity; file index is display-only. | `DraftId`, `same_draft_target` |
| **Retryable failed writes:** failures keep the draft editable and retryable. | `update.mbt`, `model_updates.mbt` |
| **Strict async ownership:** responses must match generation, operation serial, and phase; duplicate or stale responses are no-ops. | `owns_response`, `owns_submission`, stage guards |
| **Atomic write & list reconciliation:** writes invalidate an in-flight list immediately; deletion tombstones prevent old/eventually-consistent lists from reviving deleted comments; issue/commit receipts overlay until observed without duplicate IDs. | `merge_cache` in `cache.mbt` |
| **Published PR review sync (`SyncingReview`):** keeps the frozen editor in Posting state until a validated metadata/list/metadata refresh confirms the comment by ID (then replaces it atomically). Published reviews cannot be edited, cancelled, or re-submitted; failed sync lets Refresh retry the read without repeating the write, and Load latest remains available if the PR drifted. | `editor.mbt`, `permissions.mbt`, `cache.mbt` |
| **Snapshot binding & reply rules:** verified comments and inline drafts belong to a `Snapshot`; only live root comments accept replies (`ReviewThread.id` always keeps the original root ID even after root deletion). | `Snapshot`, `verified_snapshot`, `valid_reply_target` |
| **Unified permission gate:** UI buttons and reducer transitions share `permission(session, action) -> Allowed \| Denied(reason)`. | `permissions.mbt` |

---

## Application Boundary & Lifecycle

- **Auth separation:** `application/auth_types.mbt` and the auth reducer own device login, sessions, and GitHub user IDs; comments receive only permission state and the resolved login. The application translates route/generation/snapshot changes into `ContextChanged`, runs side effects in `comment_effects.mbt`, and keeps RPC shapes in `internal/comment_requests`.
- **Identity & auth transitions:**
  - Same-account `IdentityChecking` keeps an open editor visible and editable (preventing DOM unmount / focus loss) while keeping submission disabled until identity resolves.
  - Session expiry, reauthorization, or cancelled sign-in retain active/route drafts under the last verified user ID; interrupted writes call `RecoverInterrupted` to retire callbacks without replaying mutations.
  - Route changes, explicit logout, and confirmed account switches reset via a new generation and clear drafts. Never construct comment state directly in application code or tests—always send domain events.
- **SPA navigation:** `export_navigation` carries only draft data, receipts, and deletion tombstones (never reading/collapse choices). `RestoreNavigation` assigns a fresh `DraftId` in the new generation and resolves inline targets by exact path; published review receipts restore silently without an editor. `SnapshotFreshnessChanged` gates both reducer permissions and read projections.
- **Adding new async operations:** Allocate a fresh serial when starting, capture `(generation, serial)` in the response constructor, consume it only in its expected phase, and fold write acknowledgements through `merge_cache` rather than mutating the list and scheduling invalidation separately.

---

## Projection, Folding & Editor Focus

- **Single-placement projection (`view/review_projection.mbt`):** Before HTML rendering, maps each `(file, side, line)` to the first expanded, visible fragment and source-row ordinal (unaffected by hunk-heading visibility). When declarations share a line, folding the first moves its discussions and draft to the next expanded declaration, falling back to the file discussion area (or overview if the path is missing). Rendering never mutates a `shown` flag.
- **Declaration folding (`change/FileState.collapsed_sections`):** Keys use `(old_range, new_range, pre-filter duplicate ordinal)`. Summary clicks/Enter/Space prevent native toggle and dispatch `LoadMsg.ToggleSection`. Preserved across layout/algorithm/filter changes and background refreshes; reset on new snapshots; never persisted to URL or storage.
- **Manual comment collapse (`Session.collapsed_comments`):** Independent per-comment collapse for line comments and replies (separate typed IDs for review vs. commit comments; usable anonymously). Hides body/actions without affecting 5-line preview expansion, deletion state, or reply editors; pruned when comments disappear and reset on route/snapshot changes. Overall issue comments and fileless commit comments have no manual toggle.
- **Stable DOM keys & focus restoration (`rendering/editor.mbt`):** Lists, threads, drafts, source rows, sections, and file cards use stable keys (keeping the overall `<textarea>` mounted when acquiring/clearing a draft via `data-draft-id`). `rendering/editor.mbt` captures selection direction, scroll, and focus before updates and restores them on remount keyed by `DraftId`—while ordinary refreshes must keep the existing DOM node intact (including during IME composition).

---

## Verification

- **Unit & projection tests:** `session_wbtest.mbt`, `application/*` cross-flow and `section_collapse_wbtest.mbt`, and `view/review_projection_wbtest.mbt`.
- **Browser E2E tests:** `review-web/frontend/tests/review.spec.mjs`, `comment-body.spec.mjs`, `comment-collapse.spec.mjs`, and `overall-comment.spec.mjs`.

Run `moon -C review-web/frontend test --target js`, `npm run test:review-web`, and `npm run test:server` (plus `moon -C review-web/frontend info --target js` after interface changes).
