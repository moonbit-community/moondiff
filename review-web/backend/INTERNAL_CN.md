# Moondiff Review 后端设计说明

[English](INTERNAL.md) | 简体中文

本文说明 `moonbit-community/moondiff-review-web-server` 的运行时架构、安全不变量、持久化模型及上游网络设计。后端内部包分层见 [internal/README.md](internal/README.md)。

---

## 1. 认证与会话生命周期

### GitHub 设备授权流程与令牌刷新

- 用户通过 [GitHub App Device Flow](https://docs.github.com/en/apps/creating-github-apps/authenticating-with-a-github-app/generating-a-user-access-token-for-a-github-app#using-the-device-flow-to-generate-a-user-access-token-for-a-github-app) 授权，全流程仅使用 **Client ID**（无需浏览器回调或客户端密钥）。
- 刷新令牌仅使用 Client ID、refresh token 与刷新授权类型；并发刷新会合并，并在同一 SQLite 事务中持久化轮换后的令牌对。

### 授权预留与状态机

- **先落库再联网**：在发起首次 OAuth 网络请求前，后端先在 SQLite 预留授权记录，保存会话 ID、授权 ID、状态版本、阶段、加密凭据、公开验证码、验证 URL、过期时间、轮询间隔、下次执行时间与退避状态。
- **每会话单一活动授权**：通过部分唯一索引约束每个会话最多只有一个进行中的授权；并发的 `/start` 请求通过别名记录复用该授权。
- **取消记录持久化**：已取消的尝试会保留到过期（包括在 `/start` 到达前即已取消的尝试），迟到请求无法重新创建。每次尝试最长持续 **15 分钟**（GitHub 可缩短）。
- **共享异步任务与精准计时**：每个授权的待完成操作共享一个异步任务，不会因单个等待结果的 HTTP 请求断开而中止。截止时间以毫秒持久化，返回浏览器的等待秒数向上取整，避免亚秒取整违反 GitHub 间隔要求。每次 `slow_down` 至少增加 5 秒；临时网络故障、5xx 与限流按退避重试（遵守 `Retry-After` 秒数）并在重启后保留。拒绝、过期、无效代码或配置错误会终止尝试并清除加密凭据。
- **两阶段完成**：设备码兑换令牌后，先保存加密令牌响应与签发时间并进入 `Verifying` 阶段，再查询用户身份。身份查询若遇临时故障，重启后可直接续试，无需重兑设备码也不会延长令牌寿命。仅当身份确认成功后，才在同一事务中写入会话令牌、完成授权、将会话延长至 30 天并递增状态版本，防止旧刷新覆盖新登录。

### 会话 Cookie、有效期与 CSRF

- **匿名读取无状态**：`GET /api/auth/status` 仅恢复有效会话，绝不创建会话或设置 Cookie。
- **显式创建登录会话**：`POST /api/auth/session`（要求精确匹配配置 `Origin` 且请求体为 `{}`）在写事务中清理过期记录、检查 `MOONDIFF_ANONYMOUS_SESSION_LIMIT`，并创建 **20 分钟**未登录会话。
  - 预留新设备授权时递增会话状态版本，并延长至固定的 15 分钟期限 + 5 分钟宽限期。
  - 复用活动授权仅按该授权原期限补足较短会话，重复 start 不会滑动顺延。
  - 登录成功时在同一事务中延长至 **30 天**。
- **浏览器凭据与来源校验**：浏览器仅持有随机 `HttpOnly; SameSite=Lax` Cookie（HTTPS 下加 `Secure` 且限当前主机）。SQLite 保存其 SHA-256 摘要、GitHub 用户 ID、CSRF 令牌与加密令牌对。所有写操作必须匹配 `MOONDIFF_PUBLIC_URL`（绝不从代理头推断）并携带会话 `X-CSRF-Token`。
- **账户连续性与退出**：凭据过期时保留账户 ID 以便重登同账号保留草稿；切账号清除前账户数据与草稿。退出登录会删除会话及待完成授权，迟到的设备/刷新任务无法复活会话。
- **验证 URL 白名单**：生产环境仅接受 GitHub 官方设备验证页；测试模式仅接受配置的回环 OAuth 源地址下的验证页。

---

## 2. 令牌加密与恒定时间比较

- **认证加密**：令牌封装采用 **AES-256-CBC** + PKCS#7 填充，每次加密生成新的 16 字节随机 IV。64 字节 `MOONDIFF_TOKEN_KEY` 拆分为独立的 32 字节加密密钥与 32 字节 HMAC 密钥。
- **上下文绑定**：**HMAC-SHA256** 校验 `(封装版本, 会话摘要, GitHub 用户 ID, IV, 密文)`。待完成设备授权封装改用带设备标记的授权 ID，将凭据同时绑定到会话和授权。
- **先验签再解密**：先通过恒定时间比较校验 HMAC，再进行解密和去填充。持久化密钥校验值会拒绝使用不同密钥启动服务。
- **恒定时间比较**：HMAC 与 CSRF 共用同一比较实现：长度相同时遍历全部字节累计差异后再判断；长度公开因此长度不同直接返回。*（更换编译器或目标平台时需重新确认实际运行时耗时特性。）*

---

## 3. SQLite 持久化与单进程独占

- **编译目标差异**：
  - **Wasm（`moonrun`）**：宿主 SQLite 接口不支持 PRAGMA 调优，新库采用默认日志模式，已有 WAL 库保留 WAL。触发器独立于 `PRAGMA foreign_keys` 强制授权/会话归属与级联删除。
  - **Native**：显式开启 WAL、外键约束及 5 秒繁忙等待超时。
- **权限与进程锁**：数据库文件权限固定为 `0o600`（仅属主可读写）；Wasm 与 Native 均在服务生命周期内持有 `<database>.lock` 排他锁，禁止多进程共享同一数据库（刷新合并与 Viewed 队列为进程内协调）。备份步骤见[会话与备份](../README_CN.md#会话与备份)。

---

## 4. 上游 GitHub 网络与并发控制

### 请求边界与公开/认证分流

- 所有 `/api/rpc` 调用均要求已登录会话，拒绝未知操作和多余参数，删除评论会校验作者 GitHub 用户 ID；服务端不接受任意上游 URL 且不跟随重定向。
- 匿名公开读取完全绕过后端，由浏览器借助 `@protocol` 的共享路径构造与校验直连 `api.github.com`，不发 Cookie、令牌或 `X-GitHub-Api-Version`，也不回退到后端。

### 固定源地址的有界 HTTP/1.1 连接池（`internal/httpclient`）

| 连接池 | 最大连接数 | 空闲超时 | 连接级固定头 |
| --- | --- | --- | --- |
| GitHub API | **8** | 15 秒 | 仅 `User-Agent: moondiff` |
| GitHub OAuth | **2** | 15 秒 | 仅 `User-Agent: moondiff` |

- 连接按需建立，建连中、借用中与空闲连接共享容量上限；借出/归还时淘汰超过 15 秒的空闲连接，服务退出时关闭全部连接。
- `Authorization`、`Accept` 和请求体头按每次请求设置。
- 连接保持独占直到受限响应体、分块尾部与 gzip 流完整消费完毕；遇传输故障、超限、超时、取消、`Connection: close` 或连接关闭定界响应即丢弃连接。
- **30 秒共享截止时间与安全恢复**：排队、建连、读取和重试共用 30 秒期限。仅当**复用连接**上的 `GET`/`HEAD` 在收到完整响应头前断开时，才允许使用新连接重试一次；超时、协议错误、HTTP 错误及所有写方法（`POST`/`PUT`/`PATCH`/`DELETE`）绝不由传输层自动重放。

### 合并 PR 快照与并发分页

- **共享 `PullSnapshotGet`（`Lazy` 任务）**：在首次 metadata 请求前按 `(应用实例, 会话, 认证代次, 规范化仓库, PR 编号)` 登记，单任务限时 **60 秒**。单个等待者取消不影响他人；全部取消则立即中止读取并移除登记（通过代次校验防误删新任务）。每个等待者返回前复核会话状态。配合进程级 **64 MiB LRU**，命中仍复核最新 metadata，漂移时最多重建一次。
- **并行分页链**：PR 的 issue/review comments 两条分页链并行，CI 的 check runs/commit statuses 两条分页链并行（每条链内部顺序翻页）。CI 分支各自保留部分失败告警（`ci_warnings`）并按 check runs 在前、commit statuses 在后的稳定顺序合并。

---

## 5. 静态资源、SPA 路由与就绪探针

- `GET`/`HEAD` 从 `MOONDIFF_STATIC_DIR` 提供静态资源（拒绝路径穿越和指向目录外的符号链接），并为有效页面路由（`/`、`/owner/repo/commit/sha`、`/owner/repo/pull/number`、`/owner/repo/pull/number/commits/sha`、`/owner/repo/compare/base..head`、`/owner/repo/pull/number/compare/base..head`）返回 SPA 入口。
- 请求总超时 60 秒（`internal/server/server.mbt`），统一附加安全响应头（全局 `X-Content-Type-Options: nosniff`、`Referrer-Policy: no-referrer`；API、`/healthz` 与错误响应附加 `Cache-Control: no-store` 与 `X-Frame-Options: DENY`；静态响应通过 CSP 的 `frame-ancestors 'none'` 限制嵌入）。
- `/healthz` 仅在数据库初始化和 HTTP 监听就绪后返回 `200 ok`。
