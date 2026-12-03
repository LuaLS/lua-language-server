# 测试迁移交接（2026-12-03）

## 当前优先事项

- 用户于 2026-12-02 确认：按 `test/parser`、`test/coder`、`test/node`、`test/feature` 顺序迁移旧测试；四个目录完成前，不做其他开发或迁移，也不推进其他 OpenSpec 任务。
- Parser 与 coder 阶段已完成；coder 的旧 `custom.lua` 因依赖旧 `--[[@@@]]` DSL 而按确认范围排除。Node 旧测试已审计，依赖旧 Node runtime 且新引擎没有相应内部 API，因此不迁移。
- 当前继续 `test/feature`。新 feature 测试通过 `bin\lua-language-server.exe --test feature` 验证；本次交接前工作区干净，分支 `explore/coder-flow-graph` 比 `origin` 超前 9 个提交。

## 最近进度

- 本轮（2026-12-03）：test/feature 继续迁移。completion 迁入 6 条（`t.<??>` 后紧跟语句、关键字字段名 `log.in`、嵌套接收者 `x.y.<??>`、`m.f` 方法字段、全局 `io` 字段、形参定义位置只出现外层局部）；hover 迁入 7 条（全局未知字段取 `any`、`@param Class` 形参声明与读取、`@param names string[]`、`<close>` 声明与读取、多返回显式返回行）。`bin\lua-language-server.exe --test feature` 通过，`git diff --check` 干净。
- 本轮未迁入：completion 的 `t .    <??> b`（光标后有 token）实测无候选；hover 的元组注解、可选标记、命名返回、class 名 hover、overload vararg 展开等与旧预期不一致，已记入下方差异与 tasks.md。
- `3c0e54fa6`：completion 新 VM 回归新增 10 条，覆盖未定义接收者无候选、全局字段写入、`do` 块局部可见/遮蔽/不泄漏、自身补全、方括号索引、空实参和空行局部候选。
- `a8bb71a4c`：hover 新 VM 回归新增 10 条，覆盖负数字面量、位移常量、未注解 vararg 签名、nil 返回值、数组类型与索引、显式 `@return`、参数签名、泛型调用返回和函数类型调用返回。
- 两批均由 feature harness 实际加载；最近一次 `bin\lua-language-server.exe --test feature` 全套通过。
- Completion 暂缓项与 hover 新旧表现记录在 [tasks.md](../../openspec/changes/rewrite-ast-vm/tasks.md)。

## 待确认的新旧 hover 差异

- 旧实现展开空表、结构表和数组字段；新 VM 对同类直接初始化值显示 `table`。
- 未初始化局部旧显示 `any`，新显示 `nil`。
- 字符串字面量的 hover 引号样式不同。
- 旧签名展示函数体推导的 `nil`/`any` 返回行，新签名未显示这些返回行。
- 旧 `table<K,V>` 展示为泛型形式，新 VM 展示为映射结构。
- 旧 `---@generic` 函数签名包含 `<T>`，新签名省略。
- 本轮新增差异：`fun(x?: boolean)` 显示为 `x: boolean`（可选标记丢失）；`[ClassA, ClassB]` 元组注解显示 `any`；`---@type A` 中类名 hover 返回 nil；命名返回 `---@return table first, string? second` 不显示返回行；表字段匿名函数类型的方法签名显示 `function t:f(...)`；`@param f fun():void` 的签名带形参名 `function f()`；`x = 1; x = 1.0` 读值显示 `1.0`（旧为 `1`）；overload 配 `local x, y, z = ...` 展开读出 `any`。
- 尚未改实现或把旧预期改成新输出。后续遇到这些差异时先保留证据，不按名称或旧输出擅自添加特判；需要主人确认是否兼容旧显示，或将其作为新旧差异继续记录。

## 继续工作

1. 先检查 `git status --short` 与最新提交；按当前优先事项继续迁移 `test/feature` 中可由新实现支持的旧用例。
2. 简单用例可成批迁移；不要为凑数量重复断言，也不要保留实测失败的迁移用例。
3. 迁移后运行 `bin\lua-language-server.exe --test feature`、`git diff --check`，核对改动文件的问题面板 error、warning、information，再复查。
4. 新旧语义或设计冲突先列出旧行为、新实现和影响，与主人讨论后再定案；不因此擅自改 VM 行为。
5. 四个目录的旧测试迁移完成之前，不推进其他开发或 OpenSpec 任务。

## 后续 VM 设计参考

- `VM.Type.members` 拆为独立 `VM.Union`；成员按整数索引存储并保留显式 `n`，`nil` 和 `false` 都是有效成员。联合对象负责展平、去重和遍历。
- 暂不引入公共基类，不为了多态给数字、字符串、布尔值或 `nil` 装箱，以免增加常驻内存。
- `canCast` 由统一入口决定分派和未判定结果，不恢复旧双向回调。联合对联合时，每个源成员分别找可匹配的目标成员，不要求目标成员相同。
- `view`、`resolveGeneric` 等操作由各自入口管理递归深度和已访问集合；内部钩子不是可独立调用的公开接口。
- 以上已定设计也记录在 [design.md](../../openspec/changes/rewrite-ast-vm/design.md) 的 Decisions 第 9 条；当前优先事项完成前不继续推进这些 VM 工作。
