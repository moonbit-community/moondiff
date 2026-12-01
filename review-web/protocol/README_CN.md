# Moondiff Review 协议 v2

[English](README.md) | 简体中文

`moonbit-community/moondiff-review-web-protocol` 是独立的 workspace 模块，由前端和后端统一通过 `@protocol` 引用。支持 **JS、Wasm、Wasm GC 和 Native**，仅包含纯数据类型、JSON 编解码和无副作用校验辅助函数。

---

## 传输格式

### 统一响应封装与枚举编码

所有 JSON API 响应均采用 `Response[T]`（`/healthz` 返回纯文本 `ok`，页面与静态资源直接返回对应内容）：

```json
{"$tag":"Success","value":...}
{"$tag":"Failure","error":{"status":403,"code":"permission_denied","message":"No access"}}
```

- 所有枚举显式派生 `FromJson(style="legacy")` 与 `ToJson(style="legacy")`：位置载荷使用 `"0"` 字段，命名参数保留标签，可选记录字段在 `None` 时省略。
- 评论 ID 为正 `Int64`，编码为**十进制字符串**，保证超过 JavaScript 安全整数范围时依然无损。
- `ApiSource` 包含 `{base64, size, content_type}`；`ApiSource::decode` 会同时校验 Base64 合法性与解码后的精确字节数。

### RPC 请求与响应

`POST /api/rpc` 使用 `{"v":2,"request":GitHubRequest}` 封装全部 **23** 种操作，成功时返回强类型的 `RpcValue`：

```json
// 请求示例
{"v":2,"request":{"$tag":"CommitGet","0":{"owner":"alice","repo":"repo","sha":"123abcd","page":1}}}

// 成功响应示例
{"$tag":"Success","value":{"$tag":"Commit","0":{"sha":"123abcd","html_url":"https://github.com/alice/repo/commit/123abcd","commit":{"message":"Example"},"parents":[],"stats":{"additions":0,"deletions":0,"total":0},"files":[]}}}
```

### 完整 `GitHubRequest` 清单

| 分类 | 请求 | 除 `owner`、`repo` 外的参数 | `RpcValue` 结果变体 |
| --- | --- | --- | --- |
| **首页** | `ViewerPullsGet` | `kind`、可选 `cursor` *（无需 `owner`/`repo`）* | `ViewerPulls(ApiViewerPulls)` |
| **首页** | `PullCommitsGet` | `number`、可选 `cursor` | `PullCommits(ApiPullCommits)` |
| **Diff / 源码** | `CommitGet` | `sha`、`page` | `Commit(ApiCommit)` |
| **Diff / 源码** | `PullGet` | `number` | `Pull(ApiPull)` |
| **Diff / 源码** | `PullSnapshotGet` | `number` | `PullSnapshot(ApiPullSnapshotResult)` |
| **Diff / 源码** | `CompareGet` | `base`、`head` | `Compare(ApiCompare)` |
| **Diff / 源码** | `RangeCompareGet` | SHA `base`、SHA `head`、`page` | `RangeCompare(ApiRangeCompare)` |
| **Diff / 源码** | `PullCommitPageGet` | `number`、`page`（1–3） | `PullCommitPage(Array[ApiRangeCommit])` |
| **Diff / 源码** | `ResolveShaGet` | 短或完整 `sha` | `ResolvedSha(String)` |
| **Diff / 源码** | `PullFiles` | `number`、`page` | `Files(Array[ApiFile])` |
| **Diff / 源码** | `ContentGet` | `path`、`revision` | `Content(ApiSource)` |
| **Viewed** | `PullViewedGet` | `number` | `PullViewed(ApiPullViewed)` |
| **Viewed** | `PullFileViewedSet` | `number`、`path`、`viewed`、`base_sha`、`head_sha` | `FileViewed(ApiFileViewedResult)` |
| **合并 / CI** | `PullMergeStatusGet` | `number`、`expected_base_sha`、`expected_head_sha` | `PullMergeStatus(ApiPullMergeStatus)` |
| **合并 / CI** | `PullRebaseMerge` | `number`、`expected_base_sha`、`expected_head_sha` | `PullMergeResult(ApiPullMergeResult)` |
| **评论** | `CommentsList` | `target`（`Commit` / `Pull` / `PullCommit`） | `Comments(ApiCommentBundle)` |
| **评论** | `IssueCommentCreate` | `number`、`body` | `IssueComment(ApiIssueComment)` |
| **评论** | `ReviewCommentCreate` | `number`、`commit_id`、`path`、`line`、`side`（`Left` / `Right`）、`body` | `ReviewComment(ApiReviewComment)` |
| **评论** | `CommitCommentCreate` | `sha`、`path`、`position`、`body` | `CommitComment(ApiCommitComment)` |
| **评论** | `ReviewReplyCreate` | `number`、`comment_id`、`body` | `ReviewComment(ApiReviewComment)` |
| **评论** | `IssueCommentDelete` | `comment_id` | `Deleted(DeleteResult)` |
| **评论** | `ReviewCommentDelete` | `comment_id` | `Deleted(DeleteResult)` |
| **评论** | `CommitCommentDelete` | `comment_id` | `Deleted(DeleteResult)` |

---

## PR 快照与提交区间

### `PullSnapshotGet`（登录后冷读取）

- 返回 `Complete(ApiPullSnapshot)`（包含 metadata、comparison、files 和版本签名）；当 PR 超过 **300 个文件** 或编码响应超过 **8 MiB** 时返回 `MetadataOnly(ApiPull)`，由前端回退到原有分页加载。
- 比较与文件分页最多并发 **2** 个上游读取，完成后独立复核 metadata，发生版本漂移时最多重建 **1** 次。
- 全进程 **64 MiB LRU** 按会话与认证代次隔离；即便命中缓存也会重新核对最新 metadata。

### 提交区间（`RangeCompareGet`、`PullCommitPageGet`、`ResolveShaGet`）

- `RangeCompareGet` 按每页 100 个提交读取 GitHub compare API，返回起点与 merge base SHA、提交总数、提交摘要（含父提交 SHA）以及可选文件列表（仅第一页返回，上限 300 个；第一页达到 300 个文件时前端不提供区间 review）。终点沿用请求中的固定 SHA（GitHub 不返回 `head_commit`）。
- PR 区间选择器对 ≤ **250** 个提交的 PR 使用 `PullCommitPageGet`（每页 100 条），每页后核对 base/head/仓库/提交数；更大 PR 或缺少计数时改用固定 SHA compare 分页。仅当完整提交列表构成从 merge base 到 PR head 的单父提交链时启用区间选择（分叉或合并历史仍保留完整 PR diff）。
- `ResolveShaGet` 使用 GitHub SHA 媒体类型，仅接受与输入前缀匹配的完整 SHA。

---

## 登录后首页

### `ViewerPullsGet`

- 仅接受 `kind`（`{"$tag":"ReviewRequested"}` 或 `{"$tag":"Authored"}`）与可选签名 `cursor`，浏览器不能提交用户名或自定义搜索表达式。
- 服务端固定查询 `is:pr is:open` 叠加 `user-review-requested:@me` 或 `author:@me`，按更新时间倒序、每页 50 条，覆盖当前用户 GitHub App 授权可读仓库（不含仅团队请求 Review，包含本人草稿）。
- 返回 `{items, total_count, next_cursor?, incomplete?}`，每条摘要含 `{owner, repo, number, title, author, updated_at, draft}`。
  - 原始搜索窗口首次获得完整响应（`incomplete_results=false`）前，`total_count` 为暂定值；确认后在后续分页与拆分窗口中保持固定。
  - 超过 1,000 条时拆分互不重叠的更新时间窗口并保留边界秒内结果；单秒超限、上游不完整或窗口探索达到上限时，通过 `incomplete` 明确提示并保留 `next_cursor` 与已加载行。

### `PullCommitsGet`

- ≤ 250 条提交使用 PR 的 GraphQL `commits` connection；超过时从第 1 页起使用分页 [REST compare](https://docs.github.com/en/rest/commits/commits#compare-two-commits)（在 base 仓库按完整 base/head SHA 查询，支持 fork PR）。整次遍历固定同一数据源，每页 100 条。
- 返回 `{items, total_count, next_cursor?, base_sha, head_sha}`，提交摘要仅含 `sha`、首行 `message`、`author`、`committed_at`（不含 diff）。
- 每页前后校验 base/head 与提交总数；拒绝 GraphQL 部分成功或不一致计数；发生漂移返回 `409 pull_commits_changed`，前端从第 1 页重启（刷新期间保留旧行，反复变化时提供手动重试）。

### 游标失效与首页缓存

- 游标经认证并绑定会话代次、操作类型以及（对提交列表）仓库/PR/快照/数据源/位置。
- 带游标请求收到 `invalid_cursor` 时自动从第 1 页重启该列表（刷新期仅重置暂存页，常规分页清空该列表；同时可恢复因他标签页重新登录导致的游标失效）。第 1 页自身返回 `invalid_cursor` 时显示错误和 **Retry**，不自动死循环。
- 首页内存缓存跨越历史导航保留；刷新按原展示深度重建并复核展开提交；退出、切账号或会话过期时立即清空。

---

## 合并状态与 Rebase 合并

### `PullMergeStatusGet`

- 要求登录并校验 PR base/head SHA 与页面快照一致（不一致返回 `409 pull_snapshot_changed`）。
- 返回 open/draft/merged、可选 `mergeable`/`rebaseable`、`mergeable_state` 及固定 head commit 的 CI 汇总。
- 聚合分页的 **Check Runs** 与 combined **Commit Statuses**（各上限 100 页 × 100 项），归一化为 `Failure > Pending > Success > Neutral`（无检查项时为空）。两路独立容错，任一路失败时通过 `ci_warnings` 提示。

### `PullRebaseMerge`

- 要求登录、Origin 与 CSRF 的写操作。后端重新读取 PR，拒绝快照变化、已关闭/已合并/草稿或未知/不可合并状态，再以预期 head SHA 与 `merge_method: "rebase"` 调用 GitHub 合并接口。
- 返回 `{merged, sha?, message}`，稳定区分认证过期、权限不足、仓库规则、冲突、快照漂移、合并被拒、限流与上游故障。
- **前端防误操作**：每次点击合并前先拉取最新合并/CI 状态并更新卡片，仅当快照仍匹配且可操作时才提交写入。非必需 CI 失败/运行中不在本地拦截，由 GitHub 在合并接口执行仓库规则。合并状态未定时按 `2、4、8、16、30、30 秒` 轮询并在页面恢复时刷新；轮询与普通刷新绝不会触发合并。

---

## Viewed 同步

- `PullViewedGet` 与 `PullFileViewedSet` 均要求登录（写入同时校验 Origin/CSRF）。PR 编号以十进制字符串传输，范围需符合 GraphQL 正 `Int`（`1–2,147,483,647`）。
- `ApiPullViewed` 返回 `{base_sha, head_sha, files}`（PR 的 base/head，非 diff merge base），状态为 `Viewed`、`Unviewed` 或 `Dismissed`（查看后有新改动）。写入传入当前路径（重命名取新路径）与布尔值 `viewed`。
- **后端执行**：后端持有固定 GraphQL 查询与 mutation，解析 PR node ID，每页读 100 文件（上限 3,000），拒绝重复游标/重复路径/部分错误，并在分页期间和写入前后核对快照（`409 pull_snapshot_changed`）。因 GitHub [`markFileAsViewed`](https://docs.github.com/en/graphql/reference/pulls#markfileasviewed) 不支持条件 SHA，并发 push 无法原子阻止，但检测到漂移后会停止标记直至重载。
- **单进程每 PR FIFO 队列**：按 `(GitHub 用户 ID, 不区分大小写的仓库, PR 编号)` 跨会话串行调度 Viewed 读写；写操作从预检到结果校验全程占位，浏览器断连也不提前释放。
- **前端持久化确认**：发送写入前将 `{operation_id, user_id, repo, pr, 原始路径, target_state, base_sha, head_sha}` 写入 `sessionStorage`（写入失败则取消请求；不存凭据、源码、评论或折叠状态）。
  - 明确失败时回滚 Viewed 状态（及未改动的展开状态）。
  - 超时或断网进入 **Waiting for GitHub confirmation（等待 GitHub 确认）**，保留乐观状态、展开与草稿，永不自动重发写入。
  - 立即读取确认后按 `2、4、8、16、30、30 秒` 自动重查（同时仅一条在途），遇限流、认证失败或快照变化暂停（可通过 **Recheck Viewed** / **Load latest** 恢复），仅当读到目标状态才解锁。`sessionStorage` 仅限当前标签页，无跨设备同步或超时过期。

---

## 认证接口

| 接口 | 请求体 | 响应 | 说明 |
| --- | --- | --- | --- |
| `GET /api/auth/status` | — | `Response[ApiAuthStatus]` | 不创建会话或 Cookie；无有效会话时不含 `csrf_token`（持有未登录会话时仍返回 `csrf_token`）。 |
| `POST /api/auth/session` | `{}` | `Response[ApiAuthStatus]` | 要求精确匹配配置的 Origin；创建或复用登录会话。 |
| `POST /api/auth/device/start` | `DeviceStart`（`{attempt_id}`） | `Response[DeviceResponse]` | 返回 `{request_id, status}`；复用已有尝试时 `status.device_flow.id` 可能与 `attempt_id` 不同。 |
| `POST /api/auth/device/poll` | `DeviceAuthorization`（`{authorization_id}`） | `Response[DeviceResponse]` | `request_id` 与 `status.device_flow.id` 均须匹配。 |
| `POST /api/auth/device/cancel` | `DeviceAuthorization`（`{authorization_id}`） | `Response[DeviceResponse]` | 同样接受初始 `attempt_id`。 |
| `POST /api/auth/logout` | — | `Response[Unit]`（`value: null`） | 客户端随后重查 `/api/auth/status`。 |

`device_flow` 字段：`{id, phase, user_code, verification_uri, expires_at（Unix 秒）, retry_after（秒）, message}`；阶段为 `Starting`、`Pending`、`Verifying`、`Completed`、`Cancelled`、`Expired`、`Denied` 或 `Failed`。

---

## 严格校验与客户端调度

- **往返严格 JSON 解码（`decode_request`）**：解码后将重编码 JSON 与原始输入比对再做语义校验——拒绝多余字段、缺失必填字段、未知标签、整数位小数值与溢出。
- **参数边界**：页码 `1–10,000`；行号/位置为正 `Int`；ID 为有符号 64 位正整数；评论非纯空白且 `1–65,536` UTF-8 字节；设备 ID 为 `16–128` 位 `[A-Za-z0-9_-]`。
- **仓库路径规则（`valid_repository_path`）**：用于源码读取、行内评论和 Viewed 路径。拒绝空串、NUL、首尾 `/`、空/`. `/`..` 段及长度 > 4,096；原样保留反斜杠、换行、制表符、DEL、Unicode、空格和 `%?#`（不裁剪、不归一化），源码 URL 对每个 `/` 分段单独做 UTF-8 百分号编码，评论与 GraphQL 直接传原始 JSON 字符串。静态/本地路径继续沿用更严格的 `valid_path` 以及 realpath/符号链接逃逸检查。
- **上下游数据防护**：后端移除上游 `null` 字段、在数值转换前保留十进制 ID、只解码已建模字段，异常上游返回 `invalid_github_response`；客户端收到异常响应或非预期变体返回 `invalid_server_response`。
- **前端职责边界**：`frontend/internal/github_client` 统一管理 CSRF、请求代次、认证版本、状态序号、待完成 start、取消与唯一共享轮询任务。浏览器 FFI 只提供 `fetch`、流/文本读取、`AbortController` 和定时器；应用在 `pagehide` 与卸载时清理，并在重新激活时恢复。

---

## 验证命令

在仓库根目录执行：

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
