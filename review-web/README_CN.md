# Moondiff Review

[English](README.md) | 简体中文

Moondiff Review 是基于 Moondiff 语法感知 diff 引擎构建的自托管 GitHub Pull Request 与 Commit 代码审阅 Web 应用，由 `review-web/moon.work` 定义的三个 MoonBit workspace 模块（`protocol`、`frontend`、`backend`）组成。

---

## 快速开始（本地开发）

### 环境要求

- **Node.js 22.2.0+**
- **MoonBit 工具链**（`moon` 和 `moonrun`）

在仓库根目录安装依赖：

```sh
cd review-web
moon update
npm ci
```

除特别说明外，本节后续命令均在 `review-web/` 目录下执行。

### Workspace 依赖策略

`review-web/moon.work` 只关联 `./protocol`、`./frontend` 和 `./backend`。前端固定使用 `frontend/moon.mod` 中声明的已发布 `moonbit-community/moondiff` 版本；`moondiff` 发布新版本后再显式升级该依赖。CI 和 Docker 构建会在仓库根目录执行 `moon run --target wasm scripts/check-workspace.mbtx` 来校验这一点。

- **本地联调未发布的 `moondiff` 修改**：可临时在 `review-web/moon.work` 的 `members` 中加入 `".."`，运行相关检查与测试；**提交前必须移除 `".."`**，并用已发布依赖重新执行检查和发布构建。
- **单独验证 `moondiff`**：在仓库根目录运行 `MOON_WORK=off moon check --target all` 和 `MOON_WORK=off moon test --target all`。

### 运行时配置（`.env`）

创建 `review-web/.env`，填入 [GitHub App 配置](#github-app-配置) 以及持久保存的 64 字节令牌加密密钥。

> **`.env` 加载说明**：`npm run dev` 会自动加载 `review-web/.env`（并保留终端里已导出的环境变量）。使用 `npm start` 或直接运行 `moonrun` 时，请先在环境中导出这些变量——服务端二进制本身不会读取 `.env`。相对路径以进程工作目录为准（npm 脚本为 `review-web/`），也可使用绝对路径。

| 环境变量 | 必填 | 默认值（本地 / Docker） | 说明 |
| --- | --- | --- | --- |
| `MOONDIFF_LISTEN` | 否 | `127.0.0.1:4173` / `0.0.0.0:4173` | 后端 HTTP 监听的 `IP:端口`（不含协议前缀）。本地或反向代理后建议用 `127.0.0.1`，容器内保持 `0.0.0.0:4173`。 |
| `MOONDIFF_PUBLIC_URL` | 否 | `http://localhost:4173` | 浏览器访问的精确源地址（`协议://主机[:端口]`，不含路径/查询/片段），用于 Origin 校验和 Cookie `Secure` 属性。生产环境必须使用 `https://`，仅 `localhost`、`127.0.0.1`、`[::1]` 允许 `http://`。代理请求头不会覆盖该值。 |
| `MOONDIFF_STATIC_DIR` | 否 | `dist/static` / `/app/static` | 前端静态构建产物目录（由 `npm run build` 生成，启动前必须存在）。 |
| `MOONDIFF_DATABASE` | 否 | `moondiff.sqlite3` / `/var/lib/moondiff/moondiff.sqlite3` | 保存会话、加密 GitHub 凭据与设备登录状态的 SQLite 文件。父目录需提前存在且可写；每个数据库仅允许单个服务进程使用。 |
| `MOONDIFF_ANONYMOUS_SESSION_LIMIT` | 否 | `512` | 未过期未登录会话数量上限（范围 `1–100000`），满额时创建会话返回 HTTP 429（`session_limit`）。 |
| `MOONDIFF_TOKEN_KEY` | **是** | — | **恰好 64 个随机字节**的 Base64 编码（`openssl rand -base64 64 \| tr -d '\n'`），用于加密和校验已保存令牌。需妥善保密并单独备份；对已有数据库必须保持同一密钥，更换会导致启动失败且需要全新数据库。 |
| `MOONDIFF_GITHUB_CLIENT_ID` | **是** | — | GitHub App 的 **Client ID**（注意不是数字 App ID），用于设备流授权与令牌刷新。 |
| `MOONDIFF_GITHUB_INSTALL_URL` | **是** | — | 对应同一个 GitHub App 的安装链接（必须以 `https://github.com/apps/` 开头），展示在页面中便于用户授予仓库权限。 |

`review-web/.env` 示例：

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

### 本地构建并启动

```sh
npm run dev
```

打开 `http://localhost:4173`（或配置的 `MOONDIFF_PUBLIC_URL`——注意 `localhost` 与 `127.0.0.1` 属于不同的源）。`npm run dev` 构建一次并启动服务，不会监听文件变更；按 `Ctrl+C` 停止。也可在仓库根目录运行 `node review-web/scripts/dev.mjs`。若已导出全部必填环境变量，可以不创建 `.env`。

---

## GitHub App 配置

### 1. 启用设备授权流程（Device Flow）

在 GitHub App 设置中开启 **Device Flow**。后端仅使用 Client ID 获取和刷新用户访问令牌，不需要 Client Secret、App 私钥、安装访问令牌或网页回调 URL。协议细节见 GitHub 的[设备授权协议](https://docs.github.com/en/apps/creating-github-apps/authenticating-with-a-github-app/generating-a-user-access-token-for-a-github-app#using-the-device-flow-to-generate-a-user-access-token-for-a-github-app)与[令牌刷新协议](https://docs.github.com/en/apps/creating-github-apps/authenticating-with-a-github-app/refreshing-user-access-tokens#refreshing-a-user-access-token-with-a-refresh-token)。

### 2. 配置仓库权限

| 权限 | 访问级别 | 用途 |
| --- | --- | --- |
| **Contents** | 读写 | 读取源码、[删除提交评论](https://docs.github.com/en/rest/commits/comments#delete-a-commit-comment)以及 rebase 合并。 |
| **Pull requests** | 读写 | 读取 PR、行内审阅评论、Viewed 状态以及[PR 讨论区评论](https://docs.github.com/en/rest/issues/comments#create-an-issue-comment)。 |
| **Checks** | 只读 | 在合并卡片中展示 GitHub Check Runs。 |
| **Commit statuses** | 只读 | 在合并卡片中展示 Commit Statuses（任一 CI 接口失败时卡片会明确标记结果不完整）。 |
| **Metadata** | 只读 | GitHub App 必选基础权限。 |

修改权限后，已有安装必须在 GitHub 中重新授权确认。将 App 安装到需要审阅的仓库；访问私有仓库和执行写操作同时要求登录用户自身拥有对应权限。

### 3. 公开仓库匿名读取与登录后读取

- **匿名访客（公开仓库）**：浏览器直接向 `api.github.com` 读取提交、PR、比较、文件列表、源码和评论，不携带 Cookie 或令牌，使用访客 IP 的 [GitHub 匿名限额（每小时 60 次）](https://docs.github.com/en/rest/using-the-rest-api/rate-limits-for-the-rest-api)。遇到 CORS、网络或限流错误时直接报错，不会经由后端代理。
- **已登录用户**：读写请求通过后端转发，以支持私有仓库和写操作。登录时页面展示验证码，点击 **Copy code and open GitHub** 会复制验证码并在新窗口打开授权页，页面自动轮询更新状态。未过期验证码在刷新页面后会自动恢复；发起新一轮登录前请先取消当前流程。

---

## Docker 部署

### 使用已发布镜像

需要 Docker 及 Compose v2 插件（无需本机安装 Node.js 或 MoonBit）。随附的 [compose.yaml](compose.yaml) 使用 `ghcr.io/moonbit-community/moondiff-review-web:latest`。

1. 参考[运行时配置](#运行时配置env)创建 `review-web/.env`。本地访问保留 `MOONDIFF_PUBLIC_URL=http://localhost:4173`；生产环境设为外部 `https://` 源地址，并参考 [deploy/nginx.conf](deploy/nginx.conf) 配置宿主机 Nginx。
2. 在 `review-web/` 目录下启动：

```sh
docker compose pull
docker compose up -d
docker compose ps
```

运维要点：

- **环境变量覆盖**：Compose 通过 `env_file` 加载 `.env`，并由 `compose.yaml` 在容器内将 `MOONDIFF_LISTEN`、`MOONDIFF_STATIC_DIR`、`MOONDIFF_DATABASE` 覆盖为 `0.0.0.0:4173`、`/app/static`、`/var/lib/moondiff/moondiff.sqlite3`。
- **宿主机回环映射与容器监听地址**：`127.0.0.1:4173:4173` 仅将端口暴露在宿主机回环供 Nginx 转发；容器内必须保持 `0.0.0.0:4173`，否则 Docker 端口转发无法到达后端。
- **健康检查与日志**：镜像会定期探测监听端口上的 `/healthz`；使用 `docker compose logs --follow moondiff` 跟踪日志。
- **升级与持久化**：再次执行 `docker compose pull && docker compose up -d` 即可平滑替换容器并保留命名卷 `moondiff-data`（默认名为 `review-web_moondiff-data`，挂载在 `/var/lib/moondiff`）。升级时保持 Compose 项目名与 `MOONDIFF_TOKEN_KEY` 不变；停止服务时执行 `docker compose down` 且不要附加 `--volumes`。若改用绑定挂载，需赋予 UID/GID `10001:10001` 写权限。同一数据库严禁多个容器并发访问。

### 本地构建镜像

在**仓库根目录**执行，确保构建上下文包含 `review-web/moon.work`、工作区成员与根目录脚本：

```sh
docker build -f review-web/Dockerfile -t moondiff-review-web:local .
```

将 `review-web/compose.yaml` 中的 `services.moondiff.image` 改为 `moondiff-review-web:local`，然后在仓库根目录启动：

```sh
docker compose -f review-web/compose.yaml up -d --pull never
```

- 可传入 `--build-arg MOONBIT_VERSION=<version>` 指定 MoonBit 版本（默认 `latest`，与 CI 一致）。
- 运行时镜像包含 `moonrun`、受信任 CA 证书、Wasm 后端与静态资源，以 UID/GID `10001:10001` 运行；`.env`、本地数据库、依赖与构建产物已通过 `.dockerignore` 排除。
- CI 的 `review-web-image` 工作流在每次 PR 和推送到 `main` 时构建 `linux/amd64` 镜像并完成健康检查、静态资源、直达链接与认证接口冒烟验证；在 `main` 上通过后自动发布 `:latest` 和 `:sha-<full-commit-sha>` 到 GHCR。

### 静态资源压缩与缓存

- **内容哈希资源**：`npm run build` 使用 esbuild 压缩 release JS，按最终字节计算哈希生成 `index.<sha256>.js` 与 `styles.<sha256>.css`，更新 `index.html` 引用并打印原始 / minify / gzip-5 体积。哈希资源使用 `Cache-Control: public, max-age=31536000, immutable`。
- **HTML 与 API 缓存**：HTML 使用 `no-cache` + 内容 ETag（匹配 `If-None-Match` 返回 `304`）；其他固定名静态文件同样使用 ETag 重新验证；API 响应始终返回 `no-store`。部署时务必同步更新 HTML 与哈希资源，代理/CDN 应透传后端缓存头。
- **Nginx gzip**：[deploy/nginx.conf](deploy/nginx.conf) 为 `text/javascript`、`application/javascript`、`text/css`、`image/svg+xml` 和 HTML 开启 gzip level 5 及 `Vary: Accept-Encoding`。直连 4173 端口返回未压缩内容；升级容器镜像不会自动更新宿主机 Nginx 配置。修改后执行：

```sh
sudo nginx -t && sudo nginx -s reload
```

可通过以下命令验证线上 HTTPS 源地址的 gzip、identity 与 `gzip;q=0` 响应：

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

确认 gzip 响应包含 `Content-Encoding: gzip` 与 `Vary: Accept-Encoding` 且体积更小，identity 和 `gzip;q=0` 不带 `Content-Encoding`，两次 `cmp` 校验均通过。复测首屏时使用冷缓存、10 Mbps / 100 ms 网络模拟与相同匿名状态响应。

---

## 会话与备份

### 会话有效期

- **未登录会话**：仅在发起登录时创建，有效期 **20 分钟**。
- **设备授权期间**：发起新授权将会话延长至该授权固定的 **15 分钟**期限加 **5 分钟**宽限期；复用活动授权仅将较短会话补足至同一固定期限，不会随重复 start 滑动顺延。
- **已登录会话**：登录成功时在同一数据库事务中将有效期延长至 **30 天**。
- **退出登录**：仅结束当前 Moondiff Review 会话，不会卸载 GitHub App 或撤销其他 GitHub 会话。

### 备份与恢复

备份时必须**同时保存 SQLite 数据库与原始 `MOONDIFF_TOKEN_KEY`**（并将密钥单独存放在受保护的密钥存储中）。直接复制运行中的主数据库文件并不安全（尤其是 WAL 模式）。

- **在线备份**：
  ```sh
  sqlite3 /var/lib/moondiff/moondiff.sqlite3 '.backup /secure-backups/moondiff.sqlite3'
  ```
- **离线备份**：先停止服务，执行 `sqlite3 /var/lib/moondiff/moondiff.sqlite3 'PRAGMA wal_checkpoint(TRUNCATE);'` 完成 WAL 检查点，再复制文件并重启。
- **恢复**：停止服务，恢复数据库及对应密钥，修正文件属主与权限，启动单实例并检查 `/healthz`。旧备份中的刷新令牌可能已被 GitHub 轮换，用户可能需要重新登录。当前版本不提供原地轮换密钥命令——丢失或更换密钥需使用全新数据库。

---

## HTTP 接口约定

### 端点总览

| 方法与路径 | 用途与响应 |
| --- | --- |
| `GET /api/auth/status` | 恢复有效会话，无会话时仅返回匿名状态（不写数据库、不设 Cookie）：`{$tag:"Success",value:{authenticated,user_id?,login?,install_url?,csrf_token?,device_flow?}}`。 |
| `POST /api/auth/session` | 请求体 `{}`；复用有效会话或创建 20 分钟登录会话（新建时设置 Cookie）。在 SQLite 事务中执行 `MOONDIFF_ANONYMOUS_SESSION_LIMIT` 检查（满额返回 `429 session_limit`）。 |
| `POST /api/auth/device/start` | 请求体 `{attempt_id}`；创建或复用当前会话的活动授权，返回 `{$tag:"Success",value:{request_id,status}}`。 |
| `POST /api/auth/device/poll` | 请求体 `{authorization_id}`；到达轮询时间后推进授权，返回 `{request_id,status}`。 |
| `POST /api/auth/device/cancel` | 请求体 `{authorization_id}`（也接受初始 `attempt_id`）；取消授权并返回 `{request_id,status}`。 |
| `POST /api/auth/logout` | 结束会话并返回 `Success(value=null)`，客户端随后重查状态。要求 Origin 与 `X-CSRF-Token`。 |
| `POST /api/rpc` | 所有操作均要求已登录会话。请求体 `{v:2,request:GitHubRequest}` → `{$tag:"Success",value:RpcValue}` 或 `{$tag:"Failure",error:{status,code,message}}`。 |
| `GET /healthz` | 数据库与 HTTP 监听器初始化完成后返回 `ok`。 |
| `GET` / `HEAD` 页面与静态资源 | 提供静态资源，以及 `/`、`/owner/repo/commit/sha`、`/owner/repo/pull/number`、`/owner/repo/pull/number/commits/sha`、`/owner/repo/compare/base..head`、`/owner/repo/pull/number/compare/base..head` 的 SPA 入口；未知路径返回 404。 |

### 认证、安全与 RPC 约束

- **Origin 与 CSRF**：`POST /api/auth/session` 要求精确匹配配置的 `Origin` 与 `Content-Type: application/json`。全部设备接口、退出登录和写 RPC 均要求会话 Cookie、配置 `Origin` 和 `X-CSRF-Token`。生产 [deploy/nginx.conf](deploy/nginx.conf) 另按连接 IP 对会话创建和设备启动限流（每分钟 2 次、突发 10 次）。
- **设备授权状态**：`attempt_id` 由浏览器生成（16–128 位 `[A-Za-z0-9_-]`）。`device_flow` 返回 `{id, phase, user_code, verification_uri, expires_at, retry_after, message}`，阶段为 `Starting`、`Pending`、`Verifying`、`Completed`、`Cancelled`、`Expired`、`Denied` 或 `Failed`。设备凭据与 GitHub 令牌始终加密保存在服务端；计时在刷新与重启后保留，遵守最小轮询间隔（`slow_down` 后至少 +5 秒），临时故障退避重试，单次尝试最长 15 分钟。
- **强类型 RPC 协议**：全部 **23** 种 `GitHubRequest` 操作与 `RpcValue` 响应统一定义在[共享协议模块](protocol/README_CN.md)（`@protocol`）。严格解码先比较重编码 JSON 再校验参数约束（拒绝额外字段、小数截断与越界）；评论 ID 使用十进制字符串保留 64 位精度；源码响应为 `{base64, size, content_type}`。
- **大小限制与错误码**：单侧源码 ≤ 1 MiB；上游 JSON ≤ 8 MiB；RPC 请求体 ≤ 128 KiB；评论最多 100 页 × 100 条。稳定区分 `authentication_required`、`permission_denied`、`rate_limit`、`not_found_or_not_installed`、`invalid_comment_anchor`、`source_too_large`、`pagination_limit`、`invalid_github_response` 和 `invalid_server_response`。用户只能删除自己的评论。
- **公开读取与缓存**：浏览器公开读取与后端共享 REST 路径构造与校验，不发送 `X-GitHub-Api-Version`（使用 GitHub [默认 API 版本](https://docs.github.com/en/rest/about-the-rest-api/api-versions)），合并相同并发请求，并共用 32 MiB 会话内存 LRU 缓存固定 SHA 源码与 PR 快照（另保留最近两个已解析页面）。登录冷读取使用 `PullSnapshotGet`（详见[快照加载说明](frontend/internal/github_client/README.md)）。[契约检查工作流](../.github/workflows/public-github-contract.yml)会在推送到 `main` 时校验公开响应结构与 CORS。

---

## 检查与测试

> **生产冒烟验证**：生产环境的 GitHub App 授权与安装流程需使用实际 App 进行冒烟测试。

### 1. MoonBit 检查与服务端测试（在 `review-web/` 下执行）

```sh
moon -C frontend check --target js --deny-warn
moon -C frontend test --target js
moon -C backend check --deny-warn
npm run test:server
```

- `test:server` 会依次运行协议测试、`github_client` JS 测试、后端 MoonBit 测试、后端集成测试以及 HTTP 传输/快照测试。
- 服务端测试夹具会自动设置 `MOONDIFF_TEST_MODE=1` 及仅限回环地址的 `MOONDIFF_TEST_GITHUB_URL`、`MOONDIFF_TEST_OAUTH_URL`；常规开发和生产环境请勿设置这三个变量。
- 修改 MoonBit 代码后，在各模块中执行 `moon info` 并检查 `.mbti` 变更。

### 2. 浏览器测试（Playwright）

运行前请先停止监听 4173 端口的本地开发服务——测试会自行启动 Wasm 服务端、临时 SQLite 与本地 GitHub/OAuth 模拟服务（无需真实 GitHub 凭据）：

```sh
npm ci
npx playwright install chromium firefox   # 缺少系统库时可加 --with-deps
npm run test:views                        # 独立 MoonBit DOM 组件夹具（不启动后端）
npm run test:e2e                          # 页面集成测试套件（*.spec.mjs）
```

- **`test:views` 原理**：DOM 视图夹具以 `#skip("browser DOM: npm run test:views")` 标记为 MoonBit 白盒测试，由运行器使用 `moon test --build-only --include-skipped` 编译并在独立 Chromium 页面中直接执行。
- **交互调试与配置检查**：`npm run test:e2e:ui` 启动交互式界面；`npm run test:e2e-config` 单独运行不启动浏览器的配置与测试框架检查。
- **渲染与响应压力测试**：单独运行 `npm run test:e2e:stress`（或在根目录执行 `npm run test:review-web:stress`），以单 worker 运行 `rendering.stress.mjs`（8 项）和 `responsiveness.stress.mjs`（1 项）共 9 个压力用例并保留性能 JSON 附件。

### 3. 跳转扩展与发布产物验证

```sh
npm run test:extension
npm run build
npm --prefix .. run test:artifacts
```

- `test:artifacts` 拒绝包含测试探针的产物，并限制 `index.<sha256>.js` 原始体积 ≤ 2,500,000 字节、gzip level 5 后 ≤ 500,000 字节。
- `test:extension` 先执行 Chrome 单元与 Chromium E2E 测试，再执行 Firefox 单元与 Firefox E2E 测试（支持 `:unit`、`:e2e`、`:chrome:e2e`、`:firefox:e2e` 及 `lint:extension:firefox`）。
- **在仓库根目录**可使用 `npm run test:server`、`npm run test:views`、`npm run test:review-web`、`npm run test:review-web:stress`、`npm run test:extension`、`npm run build` 和 `npm run test:artifacts`。
- **CI 分工**：`.github/workflows/check.yml` 负责所有无浏览器测试、发布构建与 `test:artifacts`；`.github/workflows/playwright.yml` 独立运行 `review-views`、4 个 `review-e2e` 分片、Chrome/Firefox `extension-e2e` 和 `rendering-stress`。

---

## 延伸阅读

- [共享 RPC 协议 v2](protocol/README_CN.md)（[English](protocol/README.md)）
- [后端设计与安全不变量](backend/INTERNAL_CN.md)（[English](backend/INTERNAL.md)）及[后端包分层](backend/internal/README.md)
- [前端独立渲染区域与性能](frontend/internal/rendering/README.md)
- [快照加载与预取](frontend/internal/github_client/README.md)
- [评论状态不变量](frontend/internal/comments/README.md)
- [浏览器宿主绑定](frontend/internal/browser/README.md)
- [浏览器测试同步机制](frontend/tests/README.md)
- [Chrome 与 Firefox 跳转扩展](../extension/README.md)
