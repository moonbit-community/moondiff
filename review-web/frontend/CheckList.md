# Rabbita 复选框同步失败回滚后的 DOM 不一致问题记录

> **版本说明：** 本调查与独立复现记录完成于 **2026-10-16**（当时 `review-web/frontend/moon.mod` 使用 `moonbit-community/rabbita@0.16.5`）。当前 [`moon.mod`](moon.mod) 已升级至 `moonbit-community/rabbita@0.17.2`，应用内的区域提交顺序规避方案与浏览器回归测试仍在生效。

## 摘要

在实现 PR 文件的 Viewed 复选框时观察到：浏览器已原生切换 `<input type="checkbox">` 的 `checked` 属性，但若应用的乐观更新与同步失败回滚都发生在下一次 DOM 更新之前，可能出现**「模型已回滚，但复选框 DOM 仍停留在操作后的状态」**。

- 已完成脱离业务逻辑的独立复现（覆盖双向切换与 4 种输入方式），验证了 `Rabbita 0.16.5` 中的该现象。
- Moondiff Review 通过**等待对应文件区域的 DOM patch 提交后再执行存储**规避了该问题，相关浏览器回归全部通过。
- 尚未确认 Rabbita 对这类受控表单的完整 API 契约，也尚未向上游提交 issue 或修改框架源码；应区分「已证实的 DOM 与模型失同步」与「上游是否将其定性为框架缺陷」。

---

## 问题触发背景与现象

1. 用户点击 Viewed 复选框后，应用先乐观修改文件的 Viewed 与展开状态，再将待确认记录写入 `sessionStorage`；只有存储成功才会发送 GitHub mutation。
2. `sessionStorage.setItem` 可能**同步失败**（如 `QuotaExceededError`），此时应用应提示错误、立即回滚 Viewed 及展开状态，且不发送 mutation。
3. 最初使用默认时机（`Immediately`）的 `@cmd.custom_cmd` 执行存储时，乐观切换与同步回滚被合并在同一次渲染周期之前，导致实际 DOM `input.checked` 停留在被浏览器原生修改后的值：

| 阶段 | 应用模型 | 上次已提交虚拟状态 | 实际 DOM `input.checked` |
| --- | --- | --- | --- |
| 操作前 | `true` | `true` | `true` |
| 原生点击后、应用处理前 | `true` | `true` | `false` |
| 应用乐观取消 Viewed | `false` | `true` | `false` |
| 存储同步失败，立即回滚 | `true` | `true` | `false` |
| 下一次渲染评估 | `true` | `true` | 视图复用或属性前后相等跳过写入 → 仍为 `false` |

仅断言错误提示、mutation 数量或 reducer 返回值无法发现此问题，必须读取真实 DOM 的 `input.checked`。

---

## 依赖源码核查（Rabbita 0.16.5）

以下路径相对于本文件指向 `review-web/.mooncakes`（需先在 `review-web/` 下安装依赖）：

- [`html/html_utils.mbt`](../.mooncakes/moonbit-community/rabbita/html/html_utils.mbt)（`push_checked`）与 [`html/attrs.mbt`](../.mooncakes/moonbit-community/rabbita/html/attrs.mbt)（`Attrs::checked`）均将 `checked` 作为 DOM property 设置。
- [`cmd/commands.mbt`](../.mooncakes/moonbit-community/rabbita/cmd/commands.mbt) 中，`custom_cmd` 默认时机为 `Immediately`；`AfterRender` 在当前 flush 的 DOM patch 完成后执行。
- [`internal/runtime/host_browser.mbt`](../.mooncakes/moonbit-community/rabbita/internal/runtime/host_browser.mbt) 中，微任务内同步执行 `LegacyEffect(Immediately, f)` 后再通过 `requestAnimationFrame` 调度 DOM 更新，允许同步副作用的消息在下一次 patch 前把模型改回原值。
- [`internal/vdom/diff.mbt`](../.mooncakes/moonbit-community/rabbita/internal/vdom/diff.mbt) 的 `diff_props` 仅比较前后虚拟值（`value1 != value2`），不会读取当前真实 DOM 值。

**值得向上游讨论的设计问题：** 当应用显式传入 `checked` 时，框架是否承诺在原生交互后始终将 DOM 纠正为模型值（即使两次已提交虚拟值相同）？若承诺，仅比较虚拟值可能不够；若不承诺，则需明确受控表单的事件处理与命令时机契约。

---

## 当前应用的规避方案

Moondiff Review 在应用层通过文件区域的提交队列保证执行顺序（未修改 Rabbita 源码）：

1. [`internal/application/transition.mbt`](internal/application/transition.mbt) 的 `ui_after_commit` 在接受 Viewed 切换后，将 `viewed_persist_request` 注册为以该文件为目标、`scope: Region` 的 `AfterCommit` 动作。
2. [`internal/rendering/commit.mbt`](internal/rendering/commit.mbt) 与 [`internal/rendering/region.mbt`](internal/rendering/region.mbt) 等待对应文件区域自身的 `BrowserHost` 完成 `after_render` 与布局处理后再释放该命令。
3. [`internal/application/viewed_storage.mbt`](internal/application/viewed_storage.mbt) 中的 `viewed_persist_request` 执行存储并派发 `Viewed(Stored(...))`：

```moonbit
let epoch = model.viewed.epoch
@cmd.custom_cmd(scheduler => {
  let ok = viewed_storage_put(
    record.key(),
    ToJson::to_json(record).stringify(),
  )
  scheduler.add(emit(Viewed(Stored(epoch, index, record, ok))))
})
```

这样，对于仍挂载的文件区域，乐观值（如 `false`）先提交到 DOM 与渲染器缓存，随后同步存储失败触发回滚（`false -> true`）时就会产生真实的虚拟属性差异，促使渲染器重新写入 `checked`。

- **安全约束不变：**「存储成功才发送 mutation」仍由 [`internal/application/reducer_viewed.mbt`](internal/application/reducer_viewed.mbt) 的 `Stored` 分支强制保证；因动作使用 `navigation: Continue`，迟到结果仍经页面 epoch 与操作 ID 校验。
- **放弃的方案：** 曾尝试在 checkbox 点击处理器中调用 `prevent_default()`，但破坏了正常勾选/取消勾选行为而撤回；目前 [`internal/view/viewed_view.mbt`](internal/view/viewed_view.mbt) 仅保留 `stop_propagation()`。

---

## 回归测试入口

[`tests/viewed.spec.mjs`](tests/viewed.spec.mjs) 包含用例 `session storage failure sends no mutation and preserves draft selection and expansion`，以及文末提到的 3 个身份检查草稿保留用例。可在 `review-web/` 目录下单独运行：

```sh
./node_modules/.bin/playwright test frontend/tests/viewed.spec.mjs \
  --grep 'session storage failure sends no mutation|a delayed identity check retains' \
  --workers=1
```

该用例验证：注入 `QuotaExceededError` 后显示错误提示、复选框恢复可操作且真实 DOM 仍为已勾选、展开与草稿选择状态保留、mutation 数为 0 且无残留待确认存储记录。*（由于当前代码已包含区域提交等待队列，此命令是应用回归入口而非框架复现入口。）*

---

## Rabbita 0.16.5 独立复现矩阵（2026-10-16）

在无业务逻辑的最小 MoonBit + Chromium 实验中，对 3 种处理方式 × 2 个初始方向（已勾选/未勾选）× 4 种输入（鼠标点击、空格键、label 点击、合成 `MouseEvent('click')`）共 24 个组合进行了验证：

| 处理方式 | 组合数 | 模型与真实 `checked` 不一致 | 结论 |
| --- | --- | --- | --- |
| 默认时机 `Immediately`，乐观切换后同步回滚 | 8 | 8 | 双向、四种输入均复现 |
| `AfterRender` 时机，乐观切换后回滚 | 8 | 0 | 全部恢复为操作前状态 |
| 直接拒绝事件，模型保持不变 | 8 | 8 | 双向、四种输入均复现 |

> 局限：该临时实验未覆盖异步失败、Firefox/WebKit、文本输入或 IME 组合状态，其源码暂未纳入仓库。

---

## 向上游反馈前的待办清单

- [x] 记录触发条件、真实 DOM 异常与用户可见影响。
- [x] 核对 `checked` 属性生成、命令调度与 property diff 源码。
- [x] 在应用内通过文件区域 `AfterCommit` 队列规避并验证回归通过。
- [x] 建立无业务依赖的最小复现并完成 24 组矩阵测试。
- [ ] 将临时独立复现整理为可持久保存、可一键运行的复现包。
- [ ] 在新版 Rabbita（`0.17.2`+）上复测并区分「跳过视图计算」与「属性相等跳过写入」两条路径。
- [ ] 覆盖异步失败场景与其他浏览器（Firefox / WebKit）。
- [ ] 明确上游对受控 `checked` 的语义，并评估任何补丁对其他表单控件、光标/选区和 IME 组合状态的影响后再提交报告。

---

## 区分：身份检查期间草稿编辑器失焦问题

同一轮开发中也曾遇到身份检查期间草稿编辑器失焦，但它属于**应用层视图条件问题**而非 Rabbita 问题：`AuthChecking` 曾复用 `can_comment` 控制编辑器挂载，导致身份检查期间编辑器被卸载重建、丢失焦点与选区。

现已通过 [`internal/comments/comments.mbt`](internal/comments/comments.mbt) 的 `draft_visible()` 与 [`internal/comments/update.mbt`](internal/comments/update.mbt) 的 `IdentityChecking` 状态，将「编辑区可见性」与「提交权限」分离：检查期间保留原编辑器 DOM、焦点与选区，仅禁用提交按钮。该行为由 `tests/viewed.spec.mjs` 中针对 `inline`、`reply`、`overall` 三种编辑器的回归用例持续验证。
