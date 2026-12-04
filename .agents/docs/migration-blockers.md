# 迁移阻碍报告（2026-12-03）

目标：`test/feature` 旧用例迁移到新快照 AST + `ls.vm` 引擎（tasks.md 7.4）。本文件汇总当前全部阻碍、影响范围与解除条件，供后续排期与讨论。

## 一、阻塞项（无法在本轮迁移中解除）

### B1 `undefined-global`（已解除）

- 现状：已迁移并注册快照版 provider，诊断 provider 共 45 个。以自定义全局验证已定义/未定义读取，不依赖标准库或 LSP；诊断套件共 306 例。
- 实现：复用 `global-scope.lua` 和共享环境写入验证索引候选；旧用例借用的 `print` 改为独立夹具文件声明的 `Consume`，迭代器和条件由用例自己准备。
- 边界：当前只检查默认共享环境读取；重绑环境中的缺名、真实工作区的标准库/meta 声明识别与 LSP 调度另行验收，不再作为 B1 的前置条件。

### B2 `file.lua` / `scope.lua` 诊断调度仍绑定旧 vfile

- 现状：`feature.diagnostic.file` 与 `feature.diagnostic.scope` 依赖 `param.vfile` 与 `scope.rt`；新入口只提供快照与 `ls.vm`。
- 影响：诊断只能通过 `ls.feature.diagnostic(uri)` 直接调用，LSP 侧按文件/工作区推送与增量调度尚未接通。
- 解除条件：LSP 诊断接线时改为按 `awaitSnapshot` + 快照版本调度。

## 二、诊断能力差异（provider 已迁，行为保守或简化）

### D1 类型比较族对"未判定"保守跳过

- 现状：`assign-type-mismatch`、`param-type-mismatch`、`return-type-mismatch` 基于 `ls.vm.canCast`，返回 `nil`（未判定）时不报告。已修复普通 Lua 表值对基础类型的判定，并迁入空表返回 `string` 槽的回归。
- 实测仍无法复现的旧用例：
  - 类字段值（`NoAnyMemberNode`）对 `string` 不匹配；
  - `table<integer, string>` 实参对 `number[]` 形参不匹配；
  - `---@class` 绑定非表值（`local d = 1`）对类不匹配。
- 真因：剩余比较在 VM 中返回未判定而非 `false`；需要补类型相容规则或来源信息，不是 provider 特判能解决。
- 进度：已迁入普通表值与基础类型不相容、`A - B` 差集返回槽的回归；本轮补上数组源值到 `table<integer, V>` 的相容性比较，键域与元素类型都兼容才通过，明确冲突返回 `false`，未判定继续返回 `nil`。类字段、`table<K, V>` 源值到数组等方向及类绑定非表值仍待逐条确认并实现。

### D2 `undefined-field` 把普通表按开放结构处理

- 现状：仅接收者为类（`abstract.classes`）或注解记录（`abstract.fields`）时报告缺失字段；表字面量、`---@param t table`、动态键写入一律跳过。
- 影响：`local t = { foo = 1 }; t.bar`、`t.a.b = 1` 后的读取等旧用例保持"不报告"；与 VM `getFieldStatus` 的 `missing` 语义不完全一致（VM 认为字面量表是封闭记录）。
- 待决：是否改用 VM 的封闭判定（会新增报告，需用户确认是否接受）。

### D3 `need-check-nil` 部分用例仍待迁移

- 已验证：局部可空形参经过提前返回守卫后，第一次点号读取不报；重新赋 `nil` 后再次点号读取报告一次。回归已并入 `test/feature/diagnostic-vm.lua`，不需要改 VM。
- 现有边界：只在读点值显式包含 `nil` 时报告；`any` 不算；无类型且无初始化的局部仍保守跳过。普通方括号下标与点号共用字段节点，已验证无守卫时报、提前返回守卫后不报。简单 `and` 与判空 `or` 守卫也已补回归。
- 已修复默认值误报：可空形参在判空分支赋表字面量后，合流处的下标读取不报；右值仍可能为 `nil` 时保留告警。其余旧用例仍待逐条核对。
- 本轮新增迁移：比较条件循环、泛型迭代器返回的数组元素、闭包内方法接收者判空，以及 `N[]` 数字索引循环。旧文件中 `if false then` 下的探针不属于当前启用覆盖；闭包赋值传播需单独验证，不能由闭包内部守卫用例代替。
- 已确认并修复：`N[]` 的 `get('integer')` 返回元素类型 `N`；旧例误报源于数值 `for` 循环变量没有 VM 值，导致索引被按 `nil` 求值。现按数值循环控制表达式推断循环变量类型，整数控制得到 `integer`；元组整数索引按槽位合并并保留显式 `nil`。`for i = 1, #list` 的 `list[i]` 不再误报。

### D4 `await-in-sync` 覆盖不全

- 未覆盖：行尾 `---@async`（trailing annotation）、表构造内的函数注解（`ast.tableAnnotations`）、赋值语句上的函数字面量（`F = function()` 与 `t.m = function()` 未挂签名分组）。
- 影响：旧测试约 8 例暂不迁移（行尾异步、表内 `---@async`、`pub.awaitTask = function` 等）。
- 解除条件：VM 绑定阶段为 assign 分支与表构造注解挂接签名组，或补 trailing 注解挂接机制。

### D5 `deprecated` 范围有限

- 现状：只标记本地名、全局名与直接函数声明；字段/方法声明与库（meta）声明的 `@deprecated` 不参与。
- 解除条件：字段解析暴露声明注解；库声明依赖 B1。

### D6 Lua 5.5 专属用例无法在 feature harness 复现

- 现状：feature harness 固定 Lua 5.4；`global x` 的 `unknown-cast-variable` 用例、Lua 5.5 命名不定长 `...args` 的部分 assign 用例未迁。
- 解除条件：harness 支持按用例设置 `Lua.runtime.version`（`TEST_FRAME` 已传 `scope`，但共享 scope 的版本切换需统一入口）。

### D7 已记录的实现近似

- `undefined-doc-name`：泛型名按块从声明处向后可见，未按具体类型表达式收窄；`Map<Undefined>` 一类泛型实参会检查（旧版跳过）。
- `circle-doc-class`：报告范围为类名而非整条注解（快照 `class` 节点范围只含类名）。
- `global-element`：按每次赋值报告（旧版去重逻辑实际未生效）。
- `duplicate-doc-field`：同签名 `fun` 重载一律跳过，不做签名比较。
- `missing-parameter` / `missing-return-value`：无法确定的推断返回、重载集合与 `...` 展开保守跳过。

## 三、definition 迁移边界（7.4d）

- `--!include setmetatable` 的旧签名已通过同组泛型在重载中解析的修复；独立夹具文件参与的显式元表 `__index` 对象方法跳转已验收，不简化夹具签名。
- `_G.x` 用例：旧基线依赖 runtime `VAR_G` 与 sandbox 环境共享字段树；新 VM 没有通用环境对象别名，不按 `_G` 名称特判。
- `__index` 来源跳转：已通过通用记录来源迁入，包装函数返回对象后的方法跳转也已验收；不恢复旧等价变量图或推断调用对原表的副作用。
- class 成员字段/方法的源码位置：已覆盖带 `@type` 的类实例、数组与索引表元素，以及泛型键和值返回后的跳转。类声明绑定裸表后，直接读取仅由 `@field` 声明的字段仍无跳转结果，本轮未改动该行为。
- 继承字段的独立表达式语句：旧 `luadoc.lua` 在 `y.a` 语句内查询时期望跳到父类字段；新入口实测无目标。同一字段改在返回表达式中读取可跳转；保留旧例，不将两种语法形态当作等价覆盖。
- 旧 `luadoc.lua` 的泛型记录别名字段查询期望字段声明和字段类型的匿名表基类两个目标；新入口实测只返回一个，旧例保留。类声明绑定的表构造键值为 `nil` 时，从实例读取该字段实测无目标；类成员路径 `@see A.f` 也未找到目标，均保留旧例待核对。
- `table.lua` 的未定义接收者：旧例从 `y.insert` 跳到另一个局部表的同名字段；已迁入的独立空表反例期望无目标，不能视为相同用例，旧例保留待确认。
- 未声明类型名：已在 7.4d-U 修复。普通注解和签名统一保留同名不透明名义类型，不添加签名专用状态；无声明时不臆造字段或定义位置，名称存在性由独立诊断报告。相容性按名义类型比较；再次发布声明后重新求值并绑定当前声明。局部变量、普通形参与两种变参注解的定义跳转旧例已迁入 `types.lua`。`void` 仍非内置类型，且未改变签名槽位的求值时机。
- `require-return.lua`、`custom.lua`：依赖 `ls.custom.playground` 与 custom alias 回调，新入口无对应扩展机制。

## 四、references / implementation 暂缓项（7.4e / 7.4f）

- 跨文件引用：现实现只扫描当前文件；旧实现依赖已移除的 `Node.Variable` 等价链。
- 表构造键在非局部所有者上的归属按 `nil` 处理。
- 旧 `if false then` 守卫用例（接口继承等）需先确认语义再迁。

## 五、completion 迁移边界（7.4c）

- 函数内独立字段语句、光标紧随点号且其后还有字段名时，旧例实测无候选。两种由泛型签名返回的元表对象在独立字段语句中也无候选。
- 全局表字面量在实参位置可补全；字段名前缀与后续点号之间的旧例已迁入。嵌套别名旧例已在修复接收者混淆后迁入，不再包含其他对象的字段写入。
- 嵌套 `do` 用例预期一个候选、实测返回两个。
- `t .    <??> b`（光标后有 token）仍无候选。

## 六、hover 展示差异（待确认是否兼容）

- 字符串字面量引号由 `'a'` 变为 `"a"`（表内同理）。
- 未初始化局部旧为 `any`、新为 `nil`；`x = 1; x = 1.0` 读值新显示 `1.0`（旧为 `1`）。
- 显式 `table<K,V>` 显示为映射结构；未定义类型名时元组与类名 hover 退化为 `any`/nil（旧保留名字）。
- `---@class Class` 后 `local x = class()` 读出 `any`（旧为 `Class`）。
- overload 配 `local x, y, z = ...` 展开未支持（读出 `any`）。
- 类条目不含绑定值上的方法/函数写入字段；`---@see` 引用悬浮未实现。
- 别名展开按声明顺序且沿用 `"..."` 引号（旧为 `'...'` 且字面量成员在前）。
- 方法内 `self:test()` 的标签用源码接收者，旧实现用声明路径。

## 七、基础设施阻碍

- 旧用例规模：`test/feature` 其余旧用例约 9300 行（definition 1939、completion 3855、diagnostic 3489），需按能力重写后再分批迁移。
- 旧 `test/parser/catch.lua` 已确认无调用方，由 `test/catch.lua` 取代并清理。
- `test.tools.filewatch` 依赖操作系统事件，默认不注册。

## 八、解除顺序建议

1. B1 已解除；B2 的 LSP 诊断接线与标准库/meta 集成独立处理，不阻塞旧 feature 用例迁移。
2. D4 + D2 决策：assign/表构造注解挂接、封闭结构判定是否采用 VM 语义。
3. D1：补 VM 类型相容规则（类/记录与基础类型、索引表与数组），再回收类型族旧用例。
4. D3：流分析收窄接入读点求值。
5. definition/references 的通用来源查询与环境别名机制（需单独设计讨论）。
