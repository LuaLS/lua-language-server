# 事实台账：cast（`---@cast` 语句式 / `--[[@as T]]` 内联式）

格式同 `narrowing.md`：断言 / 证据 / 代码 / 状态。

## F1 内联 `--[[@as T]]` cast（作用于当次读取）
- 断言：`f(x--[[@as T]])` 的这次读取值是 `T`（覆盖推断），**且只作用于这一次读取**
  （后续读同一个变量仍是原值——语义是「表达式类型覆盖」，不是变量收窄）
- 证据：test/vm/evaluation.lua（读值 = cast 类型 / 后续读取保持原类型 / 普通长注释不参与）；
  test/feature/diagnostic/param-type-mismatch.lua 末 4 例（cast 生效 + 对照组不带 cast 必报）；
  test/parser/ast/exp.lua（`a --[[@as integer]]`、`t[1] --[[@as string]]` 挂在该表达式上）
- 代码：
  - parser：`Ast:parseInlineCast`（`script/parser/ast/exp.lua`），在 `parseTerm` 的链循环里
    **`skipSpace` 之前**调用（`skipSpace` 会把注释吃掉）；类型写成 `exp.catAs`；
    注释照常登记进 `parsedComments`/`comments`/`delayComments`
  - coder：`T:appendRef` 见到 `source.catAs` 就在 ref 之后发一条 cast
    （`{'cast', id, nil, typeKey, nil, alias}`，alias = 该读取点的 uniqueKey）
  - walker：`W:traceCast` 带 alias 时**不写回收窄栈**，只把结果写回该读取点
- 已踩过的坑（改动时注意）：
  - `lexer:moveTo(x)` 之后的下一次取词从 `x + 1` 开始（注释末尾要传「最后一个字符的下标」，
    多传 1 会把后面的 `)` 吃掉 → `miss-symbol`）
  - 类型解析用 `moveTo` + `parseCatExp()`（`---@cast` 走 `parseCat` 的老路），要临时把
    `self.status` 切到 `'Cats'`
  - 测试里写 `--[[@as T]]` 的片段必须用 `[==[ ... ]==]` 长括号，否则 `]]` 会提前结束字符串
  - `coder.map` 是严格表：alias 只在 `coder.compiled[varSource]` 为真时记，
    `---@cast x T` 注解里的名字没有运行时节点，记了会 `No such key`
- 状态：成立（2026-09-22，随 `tonumber` 重载一起：目标工程 377 → 375，移除 2 / 新增 0）
- 已知未覆盖：`---@as T`（短注释内联式）与「作用于整个二元表达式」的写法（如 `a + b --[[@as T]]`
  会挂在 `b` 上）；目标工程里那 1 处 `---@as` 写在语句行首，语义不明，暂不处理

## F2 内联 cast 挂在**索引读取**上时有效（含条件位置）

- 断言：`t[i]--[[@as T]]` 的这次读取值为 `T`；即使该调用出现在**条件位置**
  （`if matchKey(t[i]--[[@as T], x) then`，即 truthy 检测会做「实参反推」的那条路）也有效。
- 证据：`test/project/repro/inline-cast-index.lua`（三种形态 `return` / `if` / 无 cast 对照，0 诊断）
- 用途/结论：目标工程 `core/completion/completion.lua` 1166 / 1861 / 1884 用这种写法断言
  luadoc 构造节点的 `[1]`（`parser.object|any` 那层注解太宽）——**这是目标工程侧的正解**，
  不要当成我们的缺口去改引擎。
- 排查教训（省时间）：诊断的 **range（列）** 才是出问题的那一个实参 ——
  `completion.lua:1861` 的区间是第 2 个实参 `name`，不是第一个 `source[1]`；
  先看列再下结论（我第一次改错了一个实参，白跑两趟扫描）。
- 状态：成立（2026-09-27；目标工程 220 → 218，移除 2 / 新增 0）

## F3 `canCast` 的递归深度必须有上限（超限按 unknown 宽松放行）

- 断言：`Node:canCast` 的递归层数 SHALL 有上限；超限 SHALL 按「unknown（宽松 `true`）」返回
  （与 `castCache` 命中 `'unknown'` 同义），SHALL NOT 无限下探。
- 为什么必须有：`castCache` 的环保护键是**身份路径** `{self, other}`，而这条链**每层都新建节点**
  （`intersection.buildValues` → `rt.intersection(parts)`），身份永不重复 ⇒ 剪枝无从生效。
- 证据（2026-09-30 实测；触发场景 = 重放 F2 依赖边补丁，见 `returns.md` F2）：
  - **147014 层栈溢出**，栈形：`undefined-field provider → … → intersection.onCanCast
    → .value → #self.values → values getter → getValues → buildValues → rt.intersection → __init`；
    `logOverflow` 落盘的 traceback 里可见 `node.lua:261 canCast ↔ union.lua:55 onCanCast ↔
    node.lua:261 ↔ table.lua:405 onCanBeCast ↔ node.lua:267`，`skipping 8833 / 9989 / 11982 levels`。
  - 插桩（临时，已撤）：`values` getter **嵌套**最大值 `maxNesting=9`、构造嵌套 `maxInitNesting=1`、
    守卫计数 `maxD=19`、`bailDepth=0`、`states=0 / tasks=0 / rts=1`（单 state、无 task、单 runtime）
    ⇒ `intersection` 的 `DEPTH_LIMIT=64` **从未触发**：它只数自己 getter 的嵌套，
    而失控发生在 `canCast` 那一层（护栏装错了层）。
- 代码：`script/node/node.lua` 的 `CAST_DEPTH_LIMIT = 64`（`M:canCast` 包装 + 模块级 `castImpl`）；
  计数挂 `rt.castDepth`，**只在 pass 边界复位**：`ls.feature.diagnostic` 入口 + `Runtime:reset`
- 坑（2026-10-08 实测踩过）：计数 **SHALL NOT 在失效点清零**（曾写在 `Runtime:flushCacheNow` 里）——
  依赖边（`addReturnList → flushCache`）会让失效**在递归中途**频繁发生，一清就等于把护栏关掉：
  同样的补丁立刻复现 `intersection.lua:151` 栈溢出；去掉那行即恢复（154 → 149 / 0 新增）。
  异常穿出的泄漏改用 **pass 边界**复位来兜（而不是失效点）。
- 数字：**仅护栏** ⇒ 目标工程 154 → 154（移除 0 / 新增 0，批量零行为变化）；
  **护栏 + 重放 F2 依赖边补丁** ⇒ 154 → 149（移除 5 / 新增 0）且**不再爆栈**
  ⇒ F2 的依赖边方案（`f:addRef(call)` + `addReturnList → flushCache`）从此可采用。
- 试过但未采用：
  - 用**结构签名键**替代身份键剪枝（按 `typeName`/`kind` 组合）：能命中「每层结构相同」的环，
    但会改变正常路径的裁剪时机（未实测），且与 `castCache` 的身份键语义并成两套判定；
  - 调大 `intersection` 的 `DEPTH_LIMIT`：护栏不在那条链上（`bailDepth=0`），无效。
- 状态：成立（2026-09-30）

## F4 语句式 `---@cast` 在后续读取点转换值

- 断言：无运算符时以指定类型替换当前值；`+T` 并入 `T`；`-T` 按同名成员移除，不移除子类。控制流分支合流保留各路径的转换结果，写入使先前 cast 失效。
- 证据：`test/vm/narrowing.lua`（替换、追加、移除、分支合流、写入失效及派生类保留）。
- 代码：`script/vm/ast.lua` 绑定 cast 目标；`script/vm/flow.lua` 传播可达路径上的 cast 状态；`script/vm/semantic.lua` 在读取点应用转换。
- 状态：成立。`?` 和 `+?` 增加 nil，`-?` 移除 nil；局部、字段及多路径表别名由 `test/vm/narrowing.lua` 覆盖。

## F8 逻辑运算符续行前的 `---@cast`

- 断言：在操作数之后、续行的 `and` 或 `or` 之前，`---@cast` 不截断表达式或改变运算符优先级。多个转换按源码顺序作用于实际进入右操作数的路径；短路跳过时不应用，独立语句位置的转换不变。
- 证据：`test/parser/snapshot.lua` 验证比较之后的两条注解仍归属外层 `and`；`test/vm/narrowing.lua` 验证进入与跳过右侧、条件真分支和字段转换。
- 代码：`script/parser/expression.lua` 保留二元运算的前两个子节点，在右操作数之后挂转换注解；`script/vm/ast.lua` 复用转换目标绑定，`script/vm/flow.lua` 在短路右侧入口依次复用转换流点。
- 状态：成立。外部目标 `a58fc7b01` 的语法错误 11 → 1，总诊断 667 → 657，逐项对账无新增。

## F7 多路径表别名上的字段转换

- 断言：别名可能指向两个确定表时，对别名字段的转换对各表是可能写入；读取任一表应合并转换值和原值，不污染第三个表。相同别名在读写间保持相同来源时，必经转换覆盖别名自己的全部可能对象；条件转换仍合并原值，重绑后不能当成同一读点。后续确定写入或转换可覆盖先前结果；多级别名和嵌套对象别名按对象身份传播。
- 证据：`test/vm/narrowing.lua` 的多路径字段转换、普通写入、第三对象隔离、后续转换和多级别名回归。
- 代码：`script/vm/field.lua` 匹配联合中的确定表对象，将多目标普通字段写入标记为条件写入；不改变环境写入的既有处理。
- 状态：成立（2026-12-08）；修复前多路径别名转换导致读取未完成，目标工程语义诊断基线不可测。

2026-12-10 补充：同一局部别名经必经转换后条件重绑到 `first`，再次读该别名只得到 `string | 1`，修复前混入 `second` 的旧值 `2`。普通写入后若另一变量能将同一个 `second` 对象重新引入，则保留 `2`；多目标赋值中同语句的局部重绑以字段接收者取值时间为界。证据：`test/vm/narrowing.lua` 的条件重绑及多目标赋值回归。

## F5 VM 的内联 cast 尚未接入

- 断言：`---@type string?` 的局部变量经 `value --[[@as string]]` 读取时，VM 返回未完成，而不是 `string`。
- 证据：`test/parser/snapshot.lua` 覆盖内联注解的快照结构；临时用 VM 求上述返回表达式，`complete` 实测为 `false`。旧引擎的对照行为见 F1。
- 代码：`script/parser/expression.lua` 生成 `annotated-expression`，`script/vm/semantic.lua` 尚未求值该节点。
- 状态：历史缺口；修复后的VM 行为见 F6。

## F6 VM 的内联 cast 只覆盖当前表达式

- 断言：变量或字段的内联 `@as` 以注解类型覆盖当前表达式，后续读取及普通注释仍使用原类型；泛型调用实参消费覆盖后的类型。显式 `nil` 和 `false` 保留，无法解析的类型保持未完成。
- 证据：`test/vm/evaluation.lua` 的变量、字段、泛型调用、真假值及未解析类型回归；接入前第一个注解表达式求值未完成。
- 代码：`script/vm/semantic.lua` 对 `annotated-expression` 解析 `cat-as` 类型，不改写流状态。
- 状态：成立。目标工程语义诊断入口未恢复，基线不可测。

## 2026-12-14 转换位置的流类型与诊断

- `test/vm/narrowing.lua` 验证等值分支中转换目标读到转换前的字面量，后续读点采用替换类型并继续收窄。
- `test/feature/diagnostic-vm.lua` 覆盖普通转换、内联转换和部分重叠。增减式不报类型不相交，未绑定目标只报告未定义。无初值的全局声明和显式写入 nil 分开判断。

## 转换目标和类型的分界（2026-12-18）

- `test/parser/snapshot.lua` 验证 `@cast` 目标与匿名表类型用空白分隔时，目标为读取节点，表属于独立的转换项。修复前目标被解析为 Lua 的省略括号调用。
- `test/vm/narrowing.lua` 验证嵌套表中索引后读取字段得到 integer，字段转换为字符串字面量后保留字面量类型。

## 非空断言与连续访问（2026-12-19）

- 证据：`a8122ebcf` 的本仓 stdio LSP。形参 o 的可选字段 item 为 Item，数组形参 list 的元素为可空 Item。`---@cast o.item -?` 和 `---@cast o.item -nil` 后读取字段都得到 Item，`---@cast list[1] -?` 对固定下标有效。与 `test/vm/narrowing.lua` 中固定字段的转换行为一致。
- 反例：下标为整数形参 i 时，`---@cast list[i] -?` 后读取同一下标仍为 `Item | nil`。`---@cast find() -?` 后再次调用也仍为 `Item | nil`。使用 `find() --[[@as Item]].id` 可读到整数，后续独立调用仍可空。把行内的 Item 换成 `-?` 或 `-nil` 均报 `syntax-expected-cat-integer`。
- 对照：可选字段类型含 Item 和 false 时，语句式 `-?` 与 `-nil` 都保留 `Item | false`。`assert(o.item)` 的结果只有 Item，后续独立读取原字段仍为 `Item | false | nil`。
- 代码：`script/parser/cats.lua` 的 `parseCast` 支持增减转换，`@as` 解析类型表达式。`script/vm/semantic.lua` 的 `applyCastSequence` 处理语句式转换，标准库 `meta/template/basic.lua` 通过真值签名声明 assert。
- 状态：实测现状。未修改语法或诊断范围。

## 基础类型子类与字面量断言（2026-12-29）

- `test/feature/diagnostic-vm.lua` 中整数、字符串、布尔字面量显式转换到对应基础类型派生类，包括可选目标，无不相交诊断。小数和字符串转整数派生类、两个不同整数常量之间的转换保留诊断。
