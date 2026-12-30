# 从 Dijkstra 最短路算法到 AST Diff

Moondiff 的核心结构差异算法参考了 [difftastic](https://github.com/Wilfred/difftastic)，将「计算两棵语法树之间的最小差异」转化为「在有向加权编辑图上求最短路径」的问题。本文结合当前代码实现（主要位于 `internal/syntax/`、`internal/astdiff/` 和 `internal/alignment/`），介绍这一算法从建模到落地的完整思路。

## 1. 为什么用图最短路做 AST Diff？

传统的逐行 diff（例如 Myers 或 Patience）只把代码看作一维字符串序列，很容易被缩进变化、换行重排、新增外层括号或大括号干扰。例如把一段代码包进一个新的 `if` 块里，行级 diff 往往会标出整段删除与重写，而结构 diff 只需要标出新增的 `if { ... }` 包裹层，内部语句保持未变化。

为了表达「进入/退出括号或代码块」「保持内部节点不变」「替换注释或字符串」等结构性操作，我们可以把两棵语法树的同步遍历过程建模为一个有向无环图（DAG）：

- **顶点（`Vertex`）** 表示当前同时遍历两棵树时所处的状态。
- **有向边（`Edge`）** 表示一步编辑决策（匹配、进入分隔符、标记新增/删除、替换注释或字符串），并附带一个非负代价（cost）。
- **起点到终点的最短路径** 就是总代价最小的 AST 对齐方案，使用 Dijkstra 算法即可找到。

---

## 2. 语法树表示：`Syntax`

在进入图搜索之前，`internal/elab/` 会将 MoonBit 解析器生成的 CST 转化为统一的轻量语法树 `Syntax`（定义在 `internal/syntax/syntax.mbt`）：

- **`Atom`（原子节点）**：标识符、关键字、字面量、标点、字符串、注释等不可再分的内容，记录单行源码位置 `position`、文本 `content` 和种类 `AtomKind`。
- **`List`（列表节点）**：带有起止分隔符的复合结构（如 `(...)`、`{...}`、函数体、语句块等），记录 `open_content`、`close_content`、子节点数组 `children`，以及用于区分同类分隔符的 `ListKind`（保留原 CST 节点种类，不参与渲染但参与匹配）。

每个节点还会通过 `SyntaxInfo` 预先填充遍历所需的辅助信息：

- 图搜索通过 `next_sibling` 移动到下一个兄弟节点。退出列表时，从分隔符栈取回列表节点，再读取它的 `parent_id`。子节点无需持有父节点的引用。
- `num_ancestors`：节点深度，用于计算深度差惩罚。
- `unique_id`：单侧唯一的节点编号。
- `content_id`：基于归一化内容分配的顺序 ID（多行注释会先归一化缩进），用于 `O(1)` 判断两棵子树是否完全一致。

---

## 3. 编辑图的状态建模：`Vertex` 与 `EnteredDelimiter` 栈

基本想法是：我们在旧树（LHS）和新树（RHS）上各维护一个游标（cursor），指向下一处尚未匹配的语法节点。除了两个游标之外，每个顶点还维护一个 **已进入的分隔符栈**（`parents : Stack[EnteredDelimiter]`，定义在 `internal/astdiff/graph.mbt`）：

```text
Vertex {
  lhs_syntax    : Syntax?                  // 旧树当前游标（None 表示当前列表已到达末尾）
  rhs_syntax    : Syntax?                  // 新树当前游标
  parents       : Stack[EnteredDelimiter]  // 记录如何进入当前嵌套层级，决定退出时的合法方式
  lhs_parent_id : SyntaxId?                // 当前旧树所在 List 的节点 ID
  rhs_parent_id : SyntaxId?                // 当前新树所在 List 的节点 ID
}
```

### 为什么需要 `EnteredDelimiter` 栈？

假设我们遇到了一个带括号或大括号的 `List` 节点，有两种进入方式，分别压入不同的栈元素：

1. **`PopBoth(lhs_delim, rhs_delim)`**：两侧**同时**进入了内容匹配的分隔符（`EnterUnchangedDelimiter`）。退出时两侧必须**同时**弹出，不能一侧提前出去。否则下面这种结构变更就会被错误判定为「无变化」：
   ```text
   Old: (a b c)
   New: (a b) c
   ```
2. **`PopEither(lhs_delims, rhs_delims)`**：某侧**单独**进入了一个新增或删除的包裹层（`EnterNovelDelimiterLHS` / `EnterNovelDelimiterRHS`）。由于外层本身就是新增/删除的，它内部维护左右两个独立子栈，退出时允许各自独立弹出，从而让被包裹在内的代码仍能与另一侧匹配。

当 `lhs_syntax`、`rhs_syntax` 均为 `None` 且 `parents` 栈为空时（`Vertex::is_end()`），说明两棵树都已完整遍历完毕，搜索到达终点。

### 顶点等价与状态数控制

严格来说，两个顶点的 `parents` 栈完全相同才算同一状态；但如果按整条栈做哈希，状态空间会随嵌套深度指数级膨胀。因此 `internal/astdiff/graph.mbt` 做了两项工程折中：

1. `Vertex` 的 `Eq` / `Hash` 只比较当前游标、直接父节点 ID 以及栈顶是否处于 `PopEither` 状态（`can_pop_either_parent`）。
2. `Search::intern` 对每个键最多创建两个栈状态。一旦出现第二种栈，后续访问该键时都复用第二个状态。

---

## 4. 边类型与代价设计：`Edge`

从当前顶点出发，算法按需生成所有合法的后继边（`Search::expand`），不同边具有精心权衡的代价（`Edge::cost`）：

| 边类型 | 含义 | 代价公式 | 设计意图 |
| --- | --- | --- | --- |
| `UnchangedNode` | 匹配两个完全相同的节点（子树 `content_id` 相同或相同原子） | `min(40, depth_diff + 1) + (200 if punctuation else 0)` | 代价最低，优先保留未改动代码；对深度差做小幅惩罚；对纯标点额外加 200，避免为匹配一个逗号而拆散变量名。 |
| `EnterUnchangedDelimiter` | 两侧分隔符匹配，同时进入子列表（压入 `PopBoth`） | `100 + min(40, depth_diff)` | 鼓励优先匹配外层括号/代码块，再比较内部。 |
| `NovelAtomLHS` / `NovelAtomRHS` | 将旧侧或新侧当前原子标记为删除/新增 | `300` | 通用保底操作，任何节点都可以被标记为 novel。 |
| `EnterNovelDelimiterLHS` / `EnterNovelDelimiterRHS` | 单侧进入新增或删除的分隔符（压入 `PopEither`） | `300` | 允许把新增/删除的包裹层剥离出来，继续对齐内部代码。 |
| `ReplacedComment` / `ReplacedString` | 将两侧对应的注释或字符串配对为「原地修改」 | `500 + (100 - levenshtein_pct)` | 代价落在 `[500, 600]`，低于「删除 + 新增」的 `600`，且相似度越高代价越低，因此更倾向于把相似注释/字符串配对起来做行内细粒度对比。 |

当某侧游标到达当前 `List` 的末尾（`None`）时，算法会根据 `parents` 栈顶规则尝试弹出外层 `List` 并跳到它的 `next_sibling`，继续向上回溯，直到到达终点。

---

## 5. Dijkstra 搜索与加速优化

`internal/astdiff/dijkstra.mbt` 使用最小堆（通过 `@cmp.Reverse` 包装标准 `PriorityQueue`）执行 Dijkstra 搜索：

1. 从起始顶点（距离 0）开始，每次弹出累计代价最小的队列项。如果该项记录的距离已经过时，直接跳过，避免重复扣除比较预算。
2. 若该顶点满足 `is_end()`，立即结束并沿 `predecessor` 回溯还原最短路径与边序列。
3. 否则调用 `Search::expand` 展开邻接边，松弛后继顶点的最短距离。

为了在大文件上依然保持良好性能，Moondiff 在纯 Dijkstra 之外配合了多层预处理、后处理与资源护栏：

### 前置裁剪：顶层对齐与不变子树跳过

1. **顶层声明对齐（`internal/alignment/`）**：先按显式身份（如 `///|UUID(...)`）、语义身份、结构指纹和受约束相似度将顶层声明配对，再对每个配对的声明分别运行 AST diff，大幅缩小单次搜索的树规模。详见 [顶层声明匹配原理](../internal/alignment/INTERNAL_CN.md)。
2. **共享前后缀与根级 LCS（`internal/astdiff/unchanged.mbt`）**：在进入图搜索前，直接剥离 `content_id` 相同的首尾节点，并对中间片段做根级 LCS 切分，只对真正发生变化的区间运行 Dijkstra。

### 后处理：Slider 修正（`internal/astdiff/sliders.mbt`）

最短路径有时存在总代价相同的等价解（例如连续多行重复语句或相似空行周围的改动）。`sliders.mbt` 会在图搜索完成后调整这些可滑动的匹配区域，使变化块尽可能紧凑、自然地贴合相邻代码边界。

### 预算与降级护栏

- **图规模上限（`--graph-limit`，默认 `3,000,000`）**：一旦已发现顶点键数 `seen.length()` 超过上限，立即中止并返回 `GraphLimitExceeded`。
- **计算预算（`internal/computation/`）**：在顶层对齐、编辑距离（`levenshtein.mbt`）与图展开过程中持续扣减独立作用域预算，超限时抛出 `ScopeLimitExceeded`。
- **局部降级**：若单个顶层声明超限，仅该声明降级为词法 diff（`internal/tokdiff/`），文件中其他声明依然保留完整的 AST diff 结果。

---

## 6. 从匹配路径到最终展示

得到最短路径上的 `(Edge, Vertex)` 序列后：

1. 将每条边映射为节点的 `ChangeKind`（`Unchanged` / `Novel` / `ReplacedComment` / `ReplacedString`），存入 `ChangeMap`；其中 `ReplacedComment` / `ReplacedString` 仅在相似度百分比大于 `20` 时保留为替换，否则两侧均标为 `Novel`。
2. 提取所有源码单行位置，交由 `internal/alignment/ast_hunks/` 构造行级配对表、稀疏变化核心与上下文窗口（详见 [AST 行匹配与 Hunk 构造](../internal/alignment/ast_hunks/INTERNAL_CN.md)）。
3. 最终生成与渲染器无关的 `@model.DiffResult`，供给终端、HTML、Unified 或 Moondiff Review 前端使用。
