# 提交者审查意见与 Tasklist

目标：`0fc03ebaf106ce246240b72a1550e75186dd3b14`。阶段审查；全部已启用测试通过。以下标为实测的行为通过独立 VM 查询复核，未改产品代码或测试夹具。未覆盖范围见 [审阅台账](./code-review-log.md)。

2026-12-02 修复轮：`CR-001`、`CR-002`、`CR-003`、`CR-004` 已按各自验收标准实施，`--test --mem-limit=2` 全绿。修复点与回归见每条的「已实施」。静态审查未覆盖范围仍不代表通过。

## 阻塞

已检查范围内未确认阻塞级缺陷。

## 应修

### CR-001 同一调用实参规则由泛型签名和重载各实现一次

- [x] 已实施，待复核：`script/vm/signature.lua`、`script/vm/signature-overload.lua`。
- 触发：声明 `fun<T>(arg: T): T['item']`，先执行 `local t = {}; t.item = 8`，再求值 `lookup(t)`；分别用 `---@type` 和 `---@overload` 声明同一签名。
- 预期：签名分派不改变实参或它在读点上的形状，两者都返回 `8`。
- 实测：修复前普通泛型返回 `8`，重载返回 `nil`。
- 已实施：实参形成收敛为 `ls.vm.evaluateCallArguments`，返回 `VM.CallArguments`（实参、表字面量标记、表值来源节点）；`signature.lua` 的泛型路径与 `signature-overload.lua` 的重载路径都消费同一结果，`evaluateSignatureCall` 改为接收该结构，删除重复的实参构造与 `recordTableValue`。无泛型且未提供实参时仍不构造实参，保留惰性路径。
- 验收：`test/vm/snapshot/evaluation.lua` 中 `T['item']` 的 `---@type`、`---@overload` 两个用例均返回 `8`；`box?:identity()` 等可选调用保持原值。

### CR-003 自引用类型可以求值，但展示时栈溢出

- [x] 已实施，待复核：`script/vm/value.lua`。
- 触发：对 `fun<T>(arg: T): T['item']` 传入 `local t = {}; t.item = t`，求值后调用 `ls.vm.viewValue`。
- 预期：已有自引用支持不应使展示失败；递归字段应有限展示。
- 实测：修复前展示报 `stack overflow`。
- 已实施：展示改为内部递归函数，按当前路径记录已展示的表，重入时展示该值的类型名；同一子值在无环结构中重复出现仍正常展开。
- 验收：`test/vm/snapshot/evaluation.lua` 新增自引用用例，展示为 `{ item: table }`，非循环字段展示不变。

### CR-004 字段写入可跨互斥分支影响读取

- [x] 已实施，待复核：`script/vm/flow.lua`、`script/vm/flow-read.lua`、`script/vm/field.lua`、`script/vm/ast.lua`。
- 触发：`t.item` 初始为 `1`，`if flag then t.item = 8 else return t.item end`。
- 预期：`else` 读点不可能经过写入，结果只有 `1`。
- 实测：修复前返回 `8 | 1`；另一个精度损失是函数中只要有 `goto`，标签后确定执行的顺序写入也被降级为条件写入。
- 已实施：字段写入记录按目标节点索引后挂到流点事件上；`analyzeBlock` 按前驱可达性收集每个字段读点的可见写入，并用「所有路径都已执行」的必定写入分析区分确定写入与条件写入；`field.lua` 对进入流图的读点使用该结果，闭包外层写入仍按作用域与源码位置保守取舍。
- 验收：`test/vm/snapshot/narrowing.lua` 新增互斥分支与 `goto` 用例，分别得到 `1` 和 `8`；`test/vm/snapshot/evaluation.lua` 中循环体提前返回的写入不再影响循环后的读取（`100 | 300` → `100`），该期望同步更新。

## 建议

### CR-002 流图构建与读点记录依赖调用方维护两套状态约定

- [x] 已实施，待复核：`script/vm/flow.lua`、`script/vm/flow-read.lua`。
- 触发：增加一种表达式求值路径，或处理同一表达式中调用前后的固定字段读取。
- 预期：读点是否可用字段事实由该读点与副作用的相对顺序决定；普通链和安全链共享读点与调用事件的记录规则。
- 实测：修复前 `box.uri == mutate()` 和 `mutate() == box.uri` 的字段读都得到 `string | nil`。
- 已实施：流点只保留按求值顺序登记的事件流（读取、调用、局部写入、字段写入、清空字段），删除 `reads`、`calls`、`outerCall` 三套并列状态；读点事实、比较限制和赋值来源统一按事件序号判断，跨边失效看整点事件。构建期共享状态（AST、图、字段与比较表、类型表）收敛为 `VM.FlowBuild`，递归函数不再逐个转发，安全链只保留当前流点与跳过出口。
- 验收：`test/vm/snapshot/narrowing.lua` 新增读写顺序用例（前者 `string`、后者 `string | nil`）与 `f?()` 跳过调用用例（两者均为 `string`）。

## 待确认

无。
