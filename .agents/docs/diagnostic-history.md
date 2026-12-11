# 诊断实践纪要

## VM 重写

- 2026-12-11：按当前项目明细分诊，修复 LuaDoc 打断调用链、LuaCats 星号类型和带空格的键枚举、冒号调用参数计数、安全操作判空、原始类表字段查询、布尔重载覆盖和泛型变参。全量测试通过，撤探针后诊断 1405 → 809 条、墙钟 24.289 秒；剩余边界见[工作区诊断交接](workspace-diagnostic-handoff.md)。

- 2026-12-11：修复可选形参显式接收 `nil` 的误报，缩短局部 cast 和签名注解查询路径。当前项目诊断墙钟 28.579 → 23.899 秒，诊断 2025 → 1405 条；仅切换可选形参修复的对照净少 607 条。统一覆盖验收仍未完成，详见[工作区诊断交接](workspace-diagnostic-handoff.md)。

- 2026-12-08：修复隐式词法环境分支、循环、闭包和重绑后的读点来源，以及恢复共享环境后的写入与诊断；修复函数推断把单槽联合值误作返回包。验收范围及剩余边界见收窄事实 S21；目标工程诊断基线不可测。

- 2026-12-08：修复字段读点后必经分析在回边下振荡，改为从完整候选集合收敛；环形流图覆盖及绕行反例、全量测试通过，见收窄事实台账 S17a。目标工程诊断入口未恢复，基线不可测。

- 2026-12-06：按用户确认，宽动态字符串键缺少具名记录必需字段时报告不匹配；`any` 动态键因字段来源未知保留未判定并跳过诊断。补齐 VM 与 feature 正反回归，类型检查事实台账 T17 更新。
- 2026-12-06：按用户确认，`table<number, string>` 不能提供必需具名记录字段时报告不匹配；`table<string, string>` 仍可能包含该字段，保留未判定。共享 `canCast` 按字段名与索引键域比较，VM 与 feature 定向回归通过，T17 更新。
- 2026-12-06：修复弃用字段赋值漏报：字段赋值节点不再计入 deprecated provider 的普通写点排除集合，复用字段定义来源匹配本地类字段和跨快照 meta 字段；定向诊断套件通过。
- 2026-12-03：D3 迁入局部判空守卫与重新赋 `nil` 的点号读取回归，见类型检查事实台账 T7。未改生产逻辑，未跑外部基线。
- 同日：D3 补普通下标与短路守卫四条回归；可空形参在分支内赋默认值后合流仍误报，见 T8。未改生产逻辑，未跑外部基线。
- 同日：D3 修复确定非空的默认值写入后仍报 `need-check-nil` 的问题，见 T9；全量测试通过，改动代码与测试的问题面板为 0，未跑外部基线。
- 同日：D3 迁入判空后同类型 `@cast`、连续提前返回及闭包内判空三条回归，见 T10；不改生产逻辑。
- 同日：D3 迁入动态键删除与同次调用多返回值的判空回归，见 T11；不改生产逻辑。
- 同日：B1 迁移并注册 `undefined-global`，以自定义全局替代标准库依赖；新增 15 条回归，诊断套件由 282 增至 297 例。见绑定诊断事实台账 F5。诊断与全量测试通过，本轮源码和测试的问题面板为 0；全仓面板有 439 项存量，未纳入清理。外部基线不可测，未运行旧引擎扫描。
- 同日：D3 从旧 `need-check-nil` 迁入比较条件循环与泛型迭代器元素两条例子；关闭的探针未迁，闭包写入传播未据此推定。见类型检查事实台账 T12；定向套件通过，未跑外部基线。
- 同日：D3 补迁启用的闭包判空方法调用回归，诊断套件增至 300 例；闭包写入传播仍未验证。`N[]` 数字索引循环的旧“不报告”预期在新 VM 中产生 `need-check-nil`，暂待确认是否属于预期差异。
- 同日：确认 `T[]` 的整数查询返回元素类型，显式 `nil` 元组槽保留可空；修复数值 `for` 循环变量缺值导致的误报，`N[]` 循环回归已迁入并改为不报告，诊断套件增至 301 例。
- 同日：D6 在快照解析前设置 Lua 5.5，迁入 `global x` 后 cast 与命名变参回归；命名变参按注解元素类型求值，`args.n` 为 `integer`。诊断断言可聚焦单个诊断码并忽略其他码，套件增至 306 例。
- 同日：D4 继续对账旧 `await-in-sync`，补迁局部函数字面量与表构造回调函数字面量体内异步调用，诊断套件由 311 增至 313 例；仅增补回归，无生产逻辑变更，定向套件通过。
- 同日：D4 旧文件 26 条活跃用例与新套件逐项对账；D3 `need-check-nil` 旧文件 14 条活跃用例也均有对应，禁用探针未迁，闭包写入传播仍待验证。
- 同日：D3 单独补测 `not` 真值守卫下 `or` 右侧和提前退出后的字段读取，均不报 `need-check-nil`；见类型检查事实台账 T8。套件增至 314 例，不改 VM。
- 同日：D1 将普通表值识别为基础 `table` 类型，VM 现能判定空表与 `string` 不相容；补 VM 相容性与返回类型诊断回归，套件增至 315 例。类字段、泛型表和交集等未判定比较仍未扩展。
- 同日：D1 支持 LuaCats `~` 类型差集，并迁入 `number ~ nil` 返回类型正反回归及函数类型签名测试；诊断套件增至 317 例。类字段、泛型表和类绑定非表值仍未判定。
- 2026-12-04：LuaCats 类型差集统一使用 `-`；更新解析器、meta 签名、测试及设计记录。Lua 表达式中的 `~` 异或不变；解析、VM、诊断和全量测试通过。
- 2026-12-04：D1 补上数组源值到整数索引表的 VM 相容判定，键域与元素类型分别比较；诊断回归覆盖 `number[]` 传给 `table<integer, string>`。其余反向与类相关比较仍未判定。
- 2026-12-05：D1 按历史语义补齐类/记录/数组/元组结构相容；返回诊断在返回读点物化确定表写入并保留调用签名联合值，条件或未知形状继续跳过。迁入两条联合表返回回归，VM 与 feature 定向测试通过，见类型检查事实台账 T18。
- 2026-12-05：确认 `circle-doc-class` 采用类名范围，不包含继承类型表达式；`feature.diagnostic-vm` 精确验证循环类名并排除无环继承的该诊断。
- 2026-12-05：确认末位实参调用返回数量未知时跳过 `missing-parameter`；旧版无匹配签名的调用按一个实参计数。新增 `source()` 未知返回的白名单负向回归。
- 2026-12-05：`missing-parameter` 的末位重载调用改按实参筛选候选，再统计匹配返回包；补充 true/false 两种不同返回数及可选槽回归，旧 spread 链保持通过。
- 2026-12-05：确认可达路径都无值返回的推断函数按零返回处理；空函数体、裸 `return` 与泛型实例的末位调用均补精确缺参回归。零元数单独记录，不改变原 `any` 返回视图；展开数量为 0 时扣除实参占位。
- 2026-12-05：验证固定返回前缀加 `...` 的末位调用总数量仍未知，按已确认策略跳过 `missing-parameter`；新增白名单负向回归，其他未知推断和 `missing-return-value` 的变参边界仍待核对。
- 2026-12-05：验证多个参数匹配的重载中若有一支返回数量未知，即使另一支已知但不足，也跳过 `missing-parameter`；补布尔实参的白名单负向回归。
- 2026-12-05：确认 `missing-return-value` 的函数体返回满足任一已知重载即可；补充重载返回数量不同时的白名单负向回归。
- 2026-12-05：确认 `missing-return-value` 仍须检查变参返回之前的固定必需槽，纯变参签名不要求固定返回值；补普通 LuaDoc 和函数类型重载的精确位置正例及纯变参负例。调用展开数量仍未知。
- 2026-12-05：修复 `missing-return-value` 漏查嵌套块 `return`；迭代遍历当前函数体并跳过内层函数，补 `if` 分支精确正例与内层函数负例。
- 2026-12-05：按确认语义，函数类型未列返回列表时最少/最多返回数均为 0；`returnSlots` 与 `requiredReturns` 不再将空函数类型签名视为未知，补 `fun(flag: false)` 的多余返回精确位置回归。
- 2026-12-05：实现 `missing-return`，以 VM flow 落尾和最低必需返回数报告；循环可能零次执行时按确认语义报告，未注解函数按可达返回的最低保证槽数过滤。新增空函数、分支、循环、可空槽、`noreturn` 与精确位置回归，`feature.diagnostic-vm` 通过；见返回事实台账。
- 2026-12-05：`missing-global-doc` 整体缺文档范围改为覆盖 `function` 关键字至 `end`，与旧例一致；活动回归精确锁定范围并清理已完整迁移的旧测试。
- 2026-12-05：`global-element` 旧例的 `GLOBAL1` 未标记，旧 harness 不约束其诊断；活动回归移除该未指定位置，只精确验证两个明确标记的名称，并清理已迁移旧单例。
- 2026-12-05：`global-element` 同一未声明全局名的两次赋值分别报告；补充两处精确范围回归并确认旧版去重逻辑实际未生效，无生产逻辑改动。见绑定诊断事实台账 F7。
- 2026-12-05：确认 `duplicate-doc-field` 对同名函数字段按签名结构比较，形参名不参与；不同签名保留为重载。迁入重复与不同签名白名单回归，并清理完整迁入的旧单例。
- 2026-12-05：确认已定义泛型类型的实参中出现未定义类型名时应报告 `undefined-doc-name`；补充标记实参名称的精确位置回归。基线跳过该类实参的行为不沿用。
- 2026-12-05：`redundant-return-value` 扩展至当前函数的嵌套块，并跳过内层函数；与 `missing-return-value` 共用返回语句遍历器，新增嵌套 `if` 位置正例和内层函数隔离负例，`feature.diagnostic-vm` 通过。
- 2026-12-05：修复共享 `canCast` 对类值与基础标量比较返回未判定的问题；类到 `string` 等已知标量明确不兼容，类到 `table`/`any`/`unknown` 放行，源联合中的 `any` 保持顶类型语义。补 VM 与 NoAny/Any 返回诊断对照，清理完整迁入的旧返回类型单例；VM 类型相容与 `feature.diagnostic-vm` 通过，见类型检查事实台账 T19。
- 2026-12-05：`deprecated` 补类字段声明的紧邻注解回归与字段方法读取诊断；字段名按读点的字段定义来源匹配，当前字段和独立 `@field` 正反例通过。方法声明与库声明仍未接入。
- 2026-12-05：D1 补嵌套具名记录、固定元组和数组元素的赋值冲突回归，均由共享 `canCast` 精确报告 `assign-type-mismatch`。
- 2026-12-05：元表对象直接与嵌套数字字段赋给 `string` 已补精确 `assign-type-mismatch` 回归；赋值 provider 改用共享 `assignment.split` 切分局部初始化器。显式泛型元表嵌套字段求值与诊断定向测试通过，见 T25。
- 2026-12-05：继续核对赋值类型阻塞；迁入数组内记录字段冲突、缺必需字段与类目标绑定非表值三条精确回归，已有整数索引表到数组参数回归也通过。更新 T16/T17 与 D1 台账；闭包收窄旧例仍保留待迁，`feature.diagnostic-vm` 通过。
- 2026-12-05：复核 D1 记录数组类型冲突、必需字段缺失及数组/具名记录联合返回，精确诊断回归通过；连同索引表到数组和非表值绑定类目标的 VM/feature 覆盖，`vm.type-compatibility`、`feature.diagnostic-vm` 与 `tools.facts` 均通过。返回读点物化结论见 T18。
- 2026-12-05：迁入无 `any` 的类整数索引字段传给 `string` 形参的不相容回归；按确认决定，`number?` 经 `or 0` 可传给 `integer` 联合形参，新增无诊断回归并沿用非严格 `canCast`。
- 2026-12-05：为未知类名字面量、另一类名字面量及字符串传给类形参的三条旧例补精确 `param-type-mismatch` 回归；`feature.diagnostic-vm` 通过，按 T19 共用类目标相容判定。
- 2026-12-05：复核发现 `noreturn` 阻塞项已由新套件覆盖：普通局部函数、`any` 回调和混合普通/`noreturn` 回调均在返回表处报告 `return-type-mismatch`；更新过期阻塞状态，`feature.diagnostic-vm` 通过。
- 2026-12-05：继续 D3 闭包赋值迁移：跨函数读取捕获局部时合并声明初值和所有函数内赋值来源为 union，包括未调用闭包的写入；旧 `if false` 用例不作为基线。VM、feature 与事实台账测试通过，保留闭包写入导致的既有保守收窄规则。
- 2026-12-05：修复泛型迭代器参数诊断：未实例化泛型形参按显式约束比较，不把泛型名本身当成类型；VM 确认迭代元素为 `Item`、可选字段为 `Uri | nil`，feature 精确断言只在字段实参处报告。迁移回归用括号明确迭代器签名的多返回槽；`vm.evaluation` 与 `feature.diagnostic-vm` 通过，见 T20。
- 2026-12-05：按确认语义修复重载联合参数诊断：当无单个签名接受整个联合时，逐成员检查并要求每个成员至少命中一个重载；`1 | 2` 不报、`1 | 3` 仍报，并保留含 `any` 联合的整体放行。`feature.diagnostic-vm` 通过，见 T21。
- 2026-12-05：按确认策略修复受约束泛型的部分联合推导：推导绑定过滤明确不满足约束的成员，参数诊断仍检查原始联合；普通和变参泛型 VM 回归及 `pairs(table | nil)` 参数诊断通过，见 T22。另确认旧 `pairslib` helper 未括号化迭代器多返回，使 `V` 落入外层返回槽；迁移回归改用 `: (K, V)` 后内层误报消失，旧例保留。
- 2026-12-05：按确认的 VM 边界迁移线程数组逆序读取旧例：跨函数表写入不用于推导空表元素类型，因此未标注版本保留参数不匹配反例；正例显式标注 `thread[]`，VM 验证索引值为 `thread`，feature 验证不误报。未扩展跨函数表副作用追踪，见 T23。
- 2026-12-05：修复嵌套全局函数声明未参与共享环境表求值的问题；通过 `--!include` 最小签名夹具验证 `io.open` 与 `package.searchpath`，判空后的可空返回值通过参数检查，未守卫值和错误实参按预期报告。`feature.diagnostic-vm` 通过，见 T24。

- 2026-12-01：绑定阶段恢复 `LOCAL_LIMIT`，VM.Graph 记录首次超出 200 个同时活跃局部绑定的源码节点；覆盖函数参数、块作用域复用、局部函数及 Lua 5.1/5.4 循环变量槽位。AST `errors` 不接收该诊断，后续诊断层可映射节点范围；当前 LSP 诊断未接入，目标工程基线不可测。
- 本轮：对照线上 v3.19 迁移标签、常量写入和 Lua 5.5 显式全局绑定诊断到 `VM.Graph.bindingDiagnostics`；加入标签后续引用判定和全局具名声明/通配声明优先级。回归见绑定诊断事实台账；LSP 消费仍未接入。

- 2026-11-29：短路读点、条件出口与操作数结果，见收窄事实台账 S9。独立求值与收窄套件覆盖调用跳过及可能执行、循环回边、实际操作数和单返回槽位。目标工程语义诊断未启用，基线不可测。

- 2026-11-29：局部和固定字段的真假分支收窄，见收窄事实台账 S8。[独立收窄套件](../../test/vm/narrowing.lua)和当前全量测试通过；本轮问题面板仅有未改动的 `extendLocals` 返回类型警告。目标工程语义诊断未启用，基线不可测。

- 2026-11-29：稳定局部调用的显式类型断言，见收窄事实台账 S7。[独立收窄套件](../../test/vm/narrowing.lua)验收相容、不相交、合流与写入失效；全量测试通过，本轮范围问题面板 0 条。目标工程语义诊断未启用，基线不可测。

- 2026-11-29：稳定局部调用的真值断言收窄，见收窄事实台账 S6。[独立收窄套件](../../test/vm/narrowing.lua)验收形参位置、正常返回、合流和写入失效；全量测试通过，本轮问题面板 0 条。目标工程语义诊断未启用，基线不可测。

- 2026-11-29：稳定局部调用消费 `---@noreturn` 签名属性，见收窄事实台账 S5。[独立收窄套件](../../test/vm/narrowing.lua)验收稳定别名、重绑和可选调用边界；全量测试通过，本轮问题面板 0 条。目标工程语义诊断未启用，基线不可测。

- 2026-11-29：固定字段判空收窄，见收窄事实台账 S4。[独立收窄套件](../../test/vm/narrowing.lua)覆盖字段键等价、写入和调用失效，目标工程语义诊断未启用，基线不可测。

- 2026-11-29：`vm-local-flow-join` 只保留可到达分支出口共有的局部非空事实，显式 `return` 的路径不参与合流。[收窄套件](../../test/vm/narrowing.lua)和当前启用的全量测试（含事实引用）通过；只读检查 VM 目录及收窄套件的问题面板，Information 及以上 0 条。目标工程语义诊断未启用，基线不可测。

- 2026-11-29：`vm-field-lookup` 将已知键的命中状态与求值完成状态分开。当前启用的全量测试和事实引用校验通过，VM 目录问题面板无结果；目标工程语义诊断未启用，基线不可测。
- 2026-11-29：`snapshot-api-style` 按 Scope 的加载方式建立 `ls.vm`，调整类与内部导出表命名，并补齐VM 的函数注解。当前启用的全量测试（含事实引用）通过，目录夹具改前改后均为 2 个文件、0 条语法错误、3/3 个已完成查询；未扫描目标工程。

- 2026-11-29：`snapshot-code-style` 按本仓库既有写法整理快照生产代码和测试，只改空白。当前启用的全量测试、事实引用校验通过；目录夹具改前改后均为 2 个文件、0 条语法错误、3/3 个查询完成。未扫描目标工程。

- 2026-11-29：`snapshot-module-split` 按发布入口、AST 分析、基础语义和流分析拆分，快照及全量测试沿用原断言。目录夹具维持 2 个文件、0 条语法错误、3/3 个查询完成及 `integer` 返回；改动文件面板为 0 条，目标工程语义诊断未启用。

- 2026-11-29：内置类型表示验收，见求值事实台账 S6。全量回归通过，目录夹具维持 2 个文件、0 条语法错误、3/3 个查询完成及 `integer` 返回；目标工程语义诊断未启用，改前、改后、移除和新增均不可测，未运行目标工程扫描。改动文件面板为 0 条；全仓面板仍有 1628 条存量，抽样包括已移除旧 VM/Node 的类型引用，不混入本轮清理。

- 2026-11-29：局部判空收窄验收，[主规格](../../openspec/specs/snapshot-local-nil-narrowing/spec.md)已同步。真分支读点排除 `nil`、写入失效和保守回退由[独立套件](../../test/vm/narrowing.lua)验证，不混入基础求值。全量回归通过，目录夹具维持 2 个文件、0 条语法错误、3/3 个查询完成及 `integer` 返回；目标工程语义诊断未启用，基线不可测。

- 2026-11-29：命名类型合并验收，新增[合并主规格](../../openspec/specs/luacats-named-type-merging/spec.md)，普通签名复用声明文件的命名类型解析。反向发布、类和别名贡献换代及固定返回中的 `nil` 空槽回归通过。目录夹具维持 2 个文件、0 条语法错误、3/3 个查询完成，返回类型 `integer`；目标工程语义诊断改前、改后、移除和新增均不可测。

- 2026-11-29：LuaCats 普通函数签名（`0c9074a6e`）验收并归档，[主规格](../../openspec/specs/luacats-function-signatures/spec.md)已同步。当前启用的全量测试通过；目录夹具维持 2 个文件、0 条语法错误、3/3 个查询完成。语义诊断尚未接入，未运行目标工程基线扫描。

## 这段时间已确认并修掉的问题（本仓库侧）

- `undefined-field` 误报（目标工程 123 → 105）：**开放表的标记要穿过值合并**。
  未注解的字面量表被 `setDynamic()` 标成开放结构后，只要它后面被写过字段
  （`local t = {}; t.a = 1`），值就会被 `rt.mergeTables` 重建成**一张新表**，
  标记丢失 → `t.b` 又被报未定义字段。修法：`mergeTables` 里只要有一张开放表，
  合并结果也标成开放（`rt:mergeTables`，`script/node/runtime.lua`）。
  回归测试：`test/feature/diagnostic/undefined-field.lua`。

- `redundant-return-value` 误报（目标工程 1 → 0）：`Node.List` 展平元素时，
  内层列表（如 `setmetatable` 泛型返回的第一项）取不到值时会把元素整个丢掉（`values[i] = nil`），
  返回值个数随之被算成 0，于是「函数最多返回 0 个值」这种误报。改成取不到就退回 raw 元素
  （`values[i] = value.values[1] or raw`），个数不再凭空丢失。
- `undefined-field` 误报（目标工程 144 → 123）：**未注解的表字面量是开放结构**，任意具名字段都可能存在，
  不该报未定义字段（`local t = {}` / `local t = { foo = 1 }` 读未知字段、`t:m()` 方法调用、
  先写后读未知字段都一样）；只有 `---@type {...}` 与 `---@class` 这类**注解过的**表才是闭合结构。
  修法：`table` 字面量的 coder 里 `{key}:setDynamic()`，`Node.Table:hasDynamicKey()` 认这个标记
  （provider 已有的「开放结构」出口即生效）；视图不变（别加 `[unknownkey]: any` 字段，那会污染
  `{ insert: 1 }` 这类 view 断言）。回归测试：`test/feature/diagnostic/undefined-field.lua`。

- `undefined-doc-name` 误报（目标工程 3 处 → 0）：
  ① `cats/union.lua` 的 `parseCatDescription` 一遇到 `|`/`&` 就结束描述，于是同行描述里的
  `# Event flags (SELECT_READ | SELECT_WRITE)` 被并进 union，`SELECT_WRITE` 被当成类型名报未定义；
  现在只有**跨行续行前缀**（`---|`/`---&`，即 `|` 前有 `---` 的注释符）才把 `|`/`&` 交还给 union，
  其余一律算描述文本，且 `# desc` 取到行尾（顺带修掉描述被 `|` 截断）。
  ② 反引号里的字面名字（`catid` 的 `asCode`，如 `` `fs.copy_options.overwrite_existing` ``）
  是按文档约定写的字面量，不参与类型解析，不再报未定义。
  回归测试：`test/feature/diagnostic-vm.lua`。

- `missing-parameter` 误报（目标工程 4 处 → 0）：
  ① 末位实参是**多返回值调用**时按展开计数（`f(g())` 实际收到 g 的全部返回值），
  原先只数 `#args` → `converter.position(guide.rowColOf(x))` 被报「requires 2 argument(s)」；
  ② `?` 后缀在 `catarray` 上被丢掉（`coder/cat.lua` 的 catarray provider 没并 `nil`），
  于是 `---@param errs typecheck.err[]?` 的形参被当成必填 → `vm.canCastType(uri, def, ref)` 被报
  「requires 4 argument(s)」；现在 `integer[]?` 的类型是 `integer[] | nil`（顺带修掉 1 处
  param-type-mismatch）。回归测试：`test/feature/diagnostic-vm.lua`、
  `test/coder/type-annotation.lua`。

- `redundant-parameter` 误报：内联 `fun(...)` 出现在**列表项的类型位置**时，它的返回值列表会把外层列表的
  `,` 当成自己的返回值分隔符，于是后面那几项「消失」了。典型是
  `---@overload fun(f: integer|async fun(...):..., index: integer)`（`debug.getlocal`）解析成只有 1 个形参
  → 调用 `f(1, 2)` 被报「expects a maximum of 1 argument(s)」。
  修法（`parser/ast/cats/function.lua`，见「内联 fun 的返回值边界」）：
  ① 裸 `...` 返回值是 spread（原先退化成名为 `...` 的普通返回值），而 **spread 只能是最后一项** →
  列表在 spread 处结束，后面的 `,` 归外层（`...`、`:...R` 两种情况都靠这条修好，与上下文无关）；
  ② 逗号后解析不出返回值时把逗号还给外层（恢复 `lexer.ci`），不再静默吞掉分隔符。
  目标工程 `redundant-parameter` 2 处消失（686 → 684，语法错误仍为 0），
  回归测试：`test/parser/ast/cat.lua`、`test/feature/diagnostic-vm.lua`。

- `missing-return-value` 误报：返回值计数把表达式个数当值个数（`...` 展开/不定长要跳过）
- `Table:onCanBeCast` 与 `Union:get` 互相递归导致栈溢出
- 全局变量在 flow 中的自引用读值（典型：`LOGPATH = LOGPATH and ... or ...`）
- 动态键读取（`t[k]`）的收窄泄漏：不同键共用槽位，假分支收窄成 `false | nil` 污染其他键的读取
- `await-in-sync` 两族误报：① `---@async` 写在 function 上一行且处于实参/表构造位置时没绑到字面量
  （`---@diagnostic` 这类注解此前不进注解组，导致"上一行"判定失准）；② 实参传给 `async fun()` 形参的
  函数字面量应视为异步上下文
- Lua 5.5 命名不定长 `...args`：命名表的元素类型原先恒为 `any`，现跟随 `---@param ... T` / `---@vararg T`
  （`n` 仍固定为 `integer`）；有 `---@overload` 时依旧按重载生成精确表
- 表字面量类型里的可选字段被当成必填：`cattablefield` 生成 `rt.field(key, value)` 时丢了 `?` 标记，
  于是 `{ name: string, converter?: fun(...) }[]` 这类注解在「缺失可选字段」时报 `assign-type-mismatch`
  （目标工程 `script/config/env.lua:14` 就是这条，把注解改成 `converter?` 也没用，因为标记本身丢了）。
  现在 `rt.field(key, value, true)` 会把 `nil` 并进字段值，缺失的可选字段不再报错；非可选字段缺失仍报。

- `param-type-mismatch` 一族误报（目标工程 636 → 537，p-t-m 364 → 270，need-check-nil 68 → 63）：
  **字段读取的收窄值要跟基变量的 flow 值走**。`---@type T?`（或返回 `T?` 的调用初值）的局部被
  guard 收窄成非 nil 后，读它的字段仍按注解推导：`(T?):get(field)` 把 nil 成员那份 nil 一起算了进来，
  于是 `state.ast` 被当成 `{} | nil`（`guide.eachSourceType(state.ast, ...)` 就是这一族，约 100 处）。
  修法（`script/node/tracer.lua`）：
  ① 新增 `W:deriveFieldValue(id)`：按 `parentMap` 用**基变量的 flow 值**派生字段值（基变量已被收窄）；
  ② `W:traceRef` 在派生值不含 nil 时改用它（仍带 nil 不采纳，避免把更含糊的值引进来）；
  ③ 调用收窄/向上传播这几处从栈上取字段值的地方改用 `W:getFieldNarrowValue(id)`（栈上没有时派生），
  否则 `assert(x.a)`、`if f(x.a) == 1` 这类收窄会因为栈上没有该字段的值而整个跳过。
  派生值**不写回收窄栈**：字段读取的记忆值会掩盖基变量后续的重赋值。
  回归测试：`test/node/tracer.lua`（`A | B` 注解 + flow 收窄为 `A` → `x.a` 得 `string` 而非 `string | nil`）。
  遗留：目标工程因此多出 1 处 `script/vm/node.lua:351`（`---@cast c -vm.global` 后 `removeObject(c)`）——
  把 `c.cate` 的「联合冗余 nil」去掉后，`c.cate == 'type'` 的向上传播不再排除 `vm.global` 成员。
  值本身更准，问题出在收窄传播链上；根因是**`---@cast` 在这个分支里根本没实现**（见「已知未决」）。

- `param-type-mismatch` 误报（目标工程 537 → 527，p-t-m 270 → 261，need-check-nil 63 → 62）：
  **谓词调用不该把实参收窄成含 nil 的形参变量**。`if not config.get(uri, 'k') then return end` 这类写法，
  被调函数形参可选（`---@param uri uri?`）时，调用收窄会把实参换成「形参注解变量」（view `uri | nil`），
  于是之后的读取都多出一个 nil（目标工程 `provider.lua` 的 `local uri = files.getRealUri(...)` 一族 9 处）。
  修法（`script/node/tracer.lua`）：
  ① `isNilValue` / `isDefinitelyNotNil` 先展开变量包装（新增 `resolveNarrowValue`）——
  原来的判定只看 `type`/`union`，收窄结果包成 `variable` 时根本看不到里面的 nil；
  ② 判定实参是否「确定不是 nil」改用 `argValue:simplify()`：`local uri = f()` 这种实参的值本身是
  调用的返回值（`select`），不展开就判不出非 nil，整条守卫等于没生效。
  回归测试：`test/feature/diagnostic/param-type-mismatch.lua`（形参可选 + 调用取值的局部 + guard）。

- `param-type-mismatch` / `return-type-mismatch` 误报（目标工程 527 → 514，p-t-m 261 → 250，return 23 → 21）：
  **`---@cast` 在这个分支里原本没实现**，现在按位置的收窄补上了。目标工程 75 处 `---@cast`
  （绝大多数是不带 op 的断言，如 `---@cast source parser.object`、`---@cast c vm.global`）之前完全没生效，
  只能靠前后条件的收窄链碰运气。做法：
  ① parser：`parseCatStateCastItem` 里 `local exp = self:parseCatExp()` 是**影子变量**，外层 `exp` 永远是 nil
  （`item.type` 拿不到类型）——去掉 `local`；
  ② coder：`catstatecast` 用 `coder:compileToPrelude(item.type)` 把类型值编译到**文件前导区**
  （cast 常在分支里，落在分支里的赋值可能根本没执行，而 walker 走整条 flow 都会读到它），
  再发一条 flow 指令 `{'cast', varId, op, typeKey, isOptional}`；
  ③ tracer：`W:traceCast` 对**当时的** flow 值应用——不带 op = 断言（直接用注解类型）、
  `+T` = 并入、`-T` = **按同名去掉成员**（不能按 `canCast`，那会把 T 的子类连坐去掉：
  `---@cast p -fs.path` 时 `fs.dummy` 继承 `fs.path`，应当保留）、`?`/`-?` = 并入/去掉 nil。
  形参在函数 flow 里没有 `var`（赋值记在闭包外层），此时只支持不带 op 的断言。
  回归测试：`test/feature/diagnostic/param-type-mismatch.lua`（断言 + `-T` 保留子类两条）。
  else 分支的 cast 归属问题已修（见「已知未决」），`vm/node.lua:351` 现在卡在**值被物化成表**上。

- `undefined-field` 误报（目标工程 514 → 491，undefined-field 105 → 82）：
  两个来源一起修（`script/node/variable.lua`、`script/node/table.lua`）：
  ① `Variable:get` 的循环守卫（`_getVisiting`）把「自引用/循环求值」当成 `exists = false`，
  消费方（undefined-field）于是认定字段**不存在**；改成 `ANY, true`（值不可判定，不代表字段不存在）。
  目标工程 `parser/compile.lua` 里 `local loc = locals[n]` 之后读 `loc.const` 一族（20+ 处）就是它。
  ② `Table:get` 的**字面量键**分支只跳过 `unknownkey` 字段，而 `X[表达式] = v` 这种动态键写入在运行期
  会把键**求值**（`#list + 1` → `value 1`、`op.add<...>`），字面量读取因此命中这些记录 →
  字面量读取只匹配字面量/类型键字段。
  遗留（下轮）：`Table:get` 的 `valueMap` 分支返回的是**字段记录**而不是字段值，definition 等功能
  依赖这一点（去掉就会让 `t.x` 找不到定义），所以这次没动；纯值消费方（tracer 的字段派生等）
  拿到的仍是 field 节点。要把这条理顺，得先让 definition 一侧改走 `fieldMap`/`valueMap`。
  这两个改动没找到能钉住的最小用例（同形状在测试 harness 里不报，目标工程那份依赖上下文），
  回归以目标工程扫描为准（`parser/compile.lua` 一族）。

- `undefined-field` 误报（目标工程 457 → 449，undefined-field 69 → 62、p-t-m 233 → 232）：
  **读取本身创建的子变量不是「字段写记录」**。`local t = {}; local w = t[1]` 这种开放表上的字面量键读取，
  coder 会生成 `r[t]:getChild(1):shadow()`，于是 `t.childs[1]` 出现一个只有 `childs`、没有 `assigns` 的
  子变量；`Variable.childsValue` 原先按 `var.assigns or var.childs` 判定，把它当成写记录，
  `t` 的值里就多出一个「值=该变量自己」的字段记录，读取时又经 `parentFieldValue`/`valueMap`
  绕回同一条记录 → 派生值既是字段记录又是自引用变量 → 下游（`w:match`）读不到字段就报未定义。
  修法（`script/node/variable.lua`）：`childsValue` 改为「该子变量自身或其后代有赋值才算写记录」
  （`hasAssignedField`，带 visited 防自引用环）。嵌套写入的中间层（`t.a.b = 1` 的 `t.a`）因后代有赋值仍然保留；
  读取创建的子变量不再进类表，开放表的任意键读取回落成不可判定值（ANY）。
  回归测试：`test/feature/diagnostic/undefined-field.lua`（读取不报 + 写入/嵌套写入仍是已知值两条防假绿）。

- `param-type-mismatch` 一族误报（目标工程 449 → 429，p-t-m 232 → 217、undefined-field 62 → 59、
  need-check-nil 58 → 57、return 21 → 20）：**泛型 for 的第一个控制变量在循环体内恒非 nil**。
  迭代器返回 `T?`（如目标工程 `files.eachFile` 的 `---@return fun(): uri?`）时，`for uri in files.eachFile(...)`
  的循环体内 `uri` 仍带 nil，于是 `furi.decode(uri)` 一族被报「Cannot assign `uri | nil` to parameter `uri`」。
  做法（新指令，落在新的 tracer 路径上，没动 flow/branch）：
  ① `script/vm/coder/tracer.lua` 新增 `appendNonNil` / `appendNonNilEnd`（发 `{'nonnil', id, alias}` /
     `{'unnonnil', id}`）；
  ② `script/vm/coder/block.lua` 的 `for` provider：`in` 型循环在控制变量赋值之后、循环体之前发 nonnil，
     循环体之后再发 unnonnil（第一个控制变量才收窄，第二个（`for k, v` 的 v）可以是 nil，不收窄）；
  ③ `script/node/tracer.lua` 的 `traceUnit` 处理这两条：nonnil 走 `traceByValue(ref, rt.NIL, revert=true)`
     （只去 nil，**不**按 truthy 去 false——`for x in f()` 里 x 可以是 false），并记下原值；unnonnil 还原。
  用 `rt.NIL` 而不是 `rt.TRUTHY` 是关键：`false` 不会终止循环。
  回归测试：`test/node/tracer.lua`（nonnil/unnonnil 前后两次读取）、
  `test/feature/diagnostic/param-type-mismatch.lua`（第一个变量不收窄后报错、第二个变量仍报错）。

- `need-check-nil` / `undefined-field` 一族误报（目标工程 418 → 400：need-check-nil −7、undefined-field −11，
  文件数 71 → 69）。两处独立成因，都在本仓库侧：
  ① **间接窄化不能写「无信息」的结果**（`script/node/tracer.lua` 的 `W:traceTruthy`）：
     `local t, k, isarray, lastpath = query(...)` 这类**同一次调用的多个返回值**互相 link，
     对其中一个做真值判断时，会把其他返回值也过一遍 `narrowCall{mode='match'}`。
     多个返回值彼此独立时（`---@return table?, string?, boolean?, string?`）该 narrow 会退化成
     「等于原值」甚至 `never`，写回槽位就**覆盖掉已有的守卫收窄**（`if not t then return end` 收窄出的
     `table` 被 `table | nil` 顶掉），字段读的派生值因此掺回 nil（`t.v` → `any | nil`），
     下游 `t.v[k]` 报 need-check-nil（目标工程 `json-edit.lua:628,629,633,662,666,705` 即此族，
     探针 `tmp/probe-guard7`）。
     判据：拿「实际写进 current 的那一侧」与当前值比较，`otherValue:canCast(结果)` 成立（老值已满足新值，
     等于没信息）或结果为 unknown 时不写。**注意**：完全关掉这段 link 传播还会**暴露**另一族
     （`tmp/probe-typeformat`：未知模块返回值的字段读被 `never` 掩盖），所以判据要收窄到「无信息」，
     不能整体禁用。
  ② **`undefined-field` 要按「有效值」判 nil/never**（`script/feature/diagnostic/providers/undefined-field.lua`）：
     原先只看 `node.kind == 'type'`，而 `local a, b = f()` 里第 2 个返回值是 `select` 包裹的 `never`
     （载体 kind 是 `select`）→ 漏判 → 报未定义字段。改成先 `node:simplify()` 再判 nil/never
     （函数没有对应返回值、跨文件未知模块等情形，字段存在性本就不可判定）。
  回归测试：`test/feature/diagnostic/need-check-nil.lua`（多返回值 + 守卫 + 动态键字段读，
  关掉判据会失败）、`test/feature/diagnostic/undefined-field.lua`（多返回值/未知模块 + 真未知字段对照组）。

- **`C stack overflow`（编辑器实测报错，和上面那轮改动无关）**：`log/service.log` 里
  `[error][script\luals.lua:55]<master>: C stack overflow`，出现在**编辑器**启动后约 20 秒的
  **全工作区诊断**（`feature/diagnostic/scope.lua:54`）里，紧跟目标工程 `script/parser/compile.lua`
  的 publishDiagnostics；命令行 `--test project.external-diagnostic` 扫同一个工程**不触发**
  （并发/重入深度不同，命令行侧更浅）。
  栈（`skipping 1996 levels` 那段的端点）：
  `undefined-field.lua:50 getNode` → `variable.lua:943`（`Variable.value` 里 `tracer:trace()`）
  → `tracer.lua:303 traceBlock` → … → `intersection.lua` 的 `values`(47) / `value`(141) / `hasGeneric`
  三者互递归；再往后（param-type-mismatch 那条链）也是同一族。
  **根因**：`buildValues` 里遇到 union raw 就 `rt.intersection(parts)` / `rt.union(newValues)`
  **造新对象**（`script/node/intersection.lua:87-97`），每层对象身份都不同，于是
  `self.value = rt.NEVER`（`Intersection.value` 的在算标记）和 `Field.hasGeneric = false`
  这类「同对象在算」标记都挡不住 —— 类型图无限增长。
  **修法（本轮）**：给 `Intersection` 的 `values` / `hasGeneric` 加**深度护栏**：
  `DEPTH_LIMIT = 64`，计数挂在当前 `Task` 上（`ls.util.weakKTable` 弱键，避免跨请求泄漏/常驻），
  无 Task 时退回模块级计数；超限分别返回 `{ rt.ANY }` / `false`，并节流（5s）`log.error` 一条带栈的信息
  （栈里能看到真实环路，便于后续查根因）。选 64 的理由：实测溢出的环路约 1000 层级别，
  护栏在 64 层就收敛，离 C 调用上限还有几十倍余量；而合法类型嵌套远不到 64。
  **验证方式**：编辑器里 `lua.stopServer` + `lua.startServer` 重启 LS 看 `log/service.log`
  （改前 15:18 / 15:32 / 15:37 三次会话各 `C stack overflow`；改后 15:55 会话 0 次 + 3 条护栏日志）；
  `--test node` / `--test feature` 全绿；目标工程扫描仍 401 且命令行侧不触发护栏（结果无变化）。
  **排除了本轮改动**：把 `traceTruthy` 的 link 传播整块 `if false`（回到改动前行为）重启 LS 仍崩，
  且崩的帧是原始行号 → 与本轮 tracer/provider 改动无关。
  **仍未解（已根治，2026-09-18 第二轮）**：无限增长的真身是 `buildValues` 的 union 分布
  遇循环回边/泛型解析造出的**无限新树**（每层新对象，非同一对象环），深度爬升几乎全在
  `hasGeneric` 帧。根治：`values`/`hasGeneric` 两 getter 各挂结构化签名在算集
  （变量取 key 名、call 取 head/参数数、其余取身份），命中即收敛（values→`{}` 丢弃递归分支
  ≈ 最小不动点，hasGeneric→`false`），深度护栏保留兜底。验证：编辑器 0 次 overflow、
  环在深度 2~6 截断；`--test node`/`--test feature` 全绿；目标扫描 401 不变。
  回归：`test/node/intersection.lua`。更深根因：tracer 求值非只读（`setCurrentValue` 在求值中途
  flush 缓存导致反复重算新对象），属 tracer 层独立任务；结构化签名的已知边界是对
  「同名变量/同形调用在一次求值内合法嵌套」会误判为环（软化不崩溃）。
  `.agents/skills/luals-server-dev/references/known-issues.md` 已于 2026-09-18 清空；
  清空前入库的旧条目（meta 忽略项、类型求值无深度守卫、2026-08-28 truthy/falsy 环）
  见 `git log -p -- .github/skills/luals-server-dev/references/known-issues.md`。
  同轮（2026-09-18）写入该文件的两条护栏/根治条目未入库即被清空，其要点即本文以上内容。

## 2026-09-18（第三轮）：meta 括号类型语法 + 扫描内存爆炸

**背景**：编辑器在目标工程 `meta/template/basic.lua:292` 报 `miss-symbol`（`Missed symbol \`)\`.`）。

- **语法已修（提交 `13f4e624e`）**：`(fun(t):((fun(t,k,v):any,any),any,any))|nil` 现在可解析。
  改法是 `script/parser/ast/cats/exp.lua` 的 `parseCatParen` 在解析内部表达式时清空
  `catInListValue`——括号自成一层，括号内联 `fun` 的无括号返回值独占 `,`，不再让给外层列表。
  结果：外层 `fun(t)` 3 个返回值（首个是内层带 2 个返回值的括号分组）。回归在
  `test/parser/ast/cat.lua`（同时钉住 `table|fun(t,k,v)` 的无返回值写法）。
  「参数不写类型视为 any」原本就成立：`script/vm/coder/cat.lua:496` 对无 `value` 的形参编译 `rt.ANY`。
- **仍缺**：`meta/template/{io,os,debug}.lua` 的 `---|>"r"` / `---|+"n"` 报 `miss-cat-name`（未实现）。
- **内存爆炸定位（未解决，已记入 known-issues）**：命令行扫整个目标工程 `meta/`（968 文件，
  其中 191 个在 `meta/default utf8/`）把机器内存吃光。根因是单文件
  `meta/default utf8/CS.lua`（659KB，Unity+NGUI 绑定）在**加载/索引阶段**无界增长：
  前缀 250 行 82MB → 268 行 126MB → 269 行 651MB → 600 行 >5GB。不是死循环，是跨类传递解析的
  规模效应（删掉该类 7 个 `UIScrollView.*` 自引用字段后 619MB → 225MB；手工合成不复现）。
  注意 `test.lua` 的内存护栏默认上限 10GB，太高；批量扫描要显式 `--mem-limit=2`，
  且**不要并发跑多个扫描**（本次就是并发 + 10GB 上限把机器吃光）。
  测量脚本落在 `tmp/`（`scan-guard.ps1` 看门狗、`prefix-sweep.ps1`、`variant-scan.ps1`、`cs-shrink.ps1`），
  工作流已写进 skill 的 `references/workflow-and-style.md`。
- **旁证**：目标工程正常扫描（456 文件，meta 被其 `.luarc` 忽略）仍是语义诊断 401 处 / 69 文件，
  与上一轮一致。

## 2026-09-20：parser 注释重复解析（内存爆炸真因）+ 内存护栏覆盖 worker

**背景**：上一轮把「扫 meta 目录吃满内存」定位到 `meta/default utf8/CS.lua` 的加载阶段，本轮继续挖根因。

- **真因（已修）**：不是 node/tracer 的类型求值，而是 **parser 里同一位置的注释被反复解析**。
  解析注解时 `parseCatUnion` 等会 `skipSpace` 跨行看到后面的注释 → `skipComment` 重新解析它并再次
  塞进 `curBlock.delayComments`；每条语句后又跑一次 `parseDelayedComments`，队列反复膨胀，
  `ast.comments` 从应有的 ~239 涨到 **545519**（同一条注释被解析 361 次）。
  触发形状需要 `---@source` 这类**未知注解** + 连续 `--` 注释块 + 类/字段注解 + 语句交替。
- **修法**：`script/parser/ast/ast.lua` 的 `skipComment` 按注释起始位置去重（`self.parsedComments`），
  重复遇到时短注释直接 `moveTo(finish + 1)`（与 `parseShortComment` 落点等价）跳过。
- **实测**：该文件解析 0.82s / +17.6MB（修复前 >10GB、269 行前缀 1.87s/651MB）；
  `meta/default utf8` 整目录 191 文件扫描：修复前 9s 内被 3GB 护栏杀掉 → 修复后 98s 完成、峰值 1745MB。
  回归在 `test/parser/ast/cat.lua`（注释数断言）。排除项：目标工程 456 文件扫描仍是 401 处诊断。
- **内存护栏**（`script/tools/mem-guard.lua`，见 skill）：钩子只对设置它的线程生效，所以
  `coroutine.create/wrap` 会被包装以把钩子挂到新协程；`bee.thread` 工作线程是独立 Lua 状态，
  由 `script/async/worker.lua` 在测试模式把 `memLimit` 传进 worker 选项、`worker-init.lua` 各自装一份。
  实测 10 个 worker 全部 `enabled=true`；`--mem-limit=0.5` 扫 600 行前缀时在 master 触发并退出。
  另外 `test.lua` 的 bootstrap 已包 `xpcall`，避免入口早期抛错导致 `eventLoop.stop()` 不执行而挂住进程。
- **新待办**：批量扫描时 worker 编译 `UnityEngine.lua` 会抛 `Source is nil`（单独扫不复现），
  该文件因此没被索引，已记入 known-issues。

## 2026-09-20（第二轮）：残缺下标注解导致整文件不被索引

- **现象**：扫 `meta/default utf8`（191 文件）时 worker 报 `Source is nil`，该文件（`UnityEngine.lua`）
  完全没被索引；master 侧表现为 `attempt to index a nil value (local 'result')`（`coder:makeFromFile`）。
- **机制**：文件里有 C# 生成工具写出的 `---@param results float[*,*]`（7 处）。`parseCatIndex` 里
  `index.index = parseCatExp(true)` 解析 `*` 失败（只记 MISS_CAT_NAME），却仍产出 `index = nil` 的
  `catindex` 节点 → coder 的 `catindex` provider `compile(source.index)` 抛 `Source is nil`
  → 整个 makeCode 请求失败 → 该文件零节点（静默失效）。
- **修法**：`parseCatIndex` 先解析下标、成功后才创建节点；下标解析失败时按**数组**处理
  （产出 `CatArray` = `{[integer]: T}`，`float[*,*]` 等价于 `float[]`），错误照常上报。
  数组语义按约定统一为「默认无 nil 元素」：`T[]` 取值得到 `T`，只有显式 `T?[]` 才需要 nil 检查
  （已写进 skill 的 `architecture.md`「类型语义约定」）。
- **验证**：整目录扫描不再出现 worker 编译失败；新增回归 `test/coder/type-annotation.lua`
  （断言 `X` 为 `fun(results: float)`）与 `test/parser/ast/cat.lua`（断言无 `catindex` 节点），
  两者在还原修复后都会失败（coder 侧正是 `Source is nil`）。
- **另**：目标工程扫描仍为 401 处 / 69 文件；`pub.lua` 那批 `need-check-nil` 属目标工程自身
  `m.publicQueue = {}` / `m.privateQueues = {}` 缺注解（`queue[i]` 于是为可选），不是我们的误报。

## 2026-09-20（第三轮）：`Lua.diagnostics.ignoredFiles` / `libraryFiles` 落地

**问题**：编辑器里 `meta/template/basic.lua` 报 `duplicate-doc-param`——用户问「这个文件怎么没有被默认忽略掉」。

- **原因**：目标工程 `.luarc.json` 其实已经写了 `workspace.ignoreDir = ['/meta']` 和
  `diagnostics.ignoredFiles = 'Disable'`，但本仓库的 `ls.feature.diagnostic` 只读了
  `Lua.diagnostics.enable` / `enableScheme` / `disable`，**没有实现文件级开关**
  （`ignoredFiles` / `libraryFiles` 两个配置项在 `script/config/template.lua` 里有，却没有消费者），
  于是被 ignoreDir 命中的文件照样出诊断。
- **修法**：`ls.feature.diagnostic` 入口按文件过滤——`scope:findRoot(uri).kind == 'library'`
  走 `libraryFiles`，`scope:isIgnored(uri)` 走 `ignoredFiles`；取值 `Enable` 总是诊断、
  `Opened`（默认）仅在 `document.file:isOpenedByClient()` 时诊断、`Disable` 一律不诊断。
  `script/scope/scope.lua` 顺带抽出 `Scope:findRoot(uri)`（`isIgnored` 复用）。
- **验证**：当时的配置用例用 stub root glob 模拟被忽略文件及 `kind='library'`，还原实现后
  该用例报 `expected 0 diagnostics, actual 2`；当前回归在 `test/feature/diagnostic-vm.lua`，
  使用真实 root 与忽略规则；
  `--test feature/node/parser/coder/tools` 全绿；目标工程扫描仍 401 处 / 69 文件。

- **目标工程修正（2026-09-20）**：`script/core/code-lens.lua` 面板 3 条 `param-type-mismatch`
  （62 / 70 / 108）属注解写宽，不是我们误报：`codeLens.resolving.source` 标成可选（但唯一构造点
  `collectReferences` 总是给值）、`codeLens.state` 未声明为必需（`init` 里判空后即认为存在，
  `collectReferences` / `resolveReference` 直接用）。改法：`source` 改必填、`codeLens` 增
  `---@field state parser.state`，`init` 改成先取局部 `state`、判空后再 `self.state = state`。
  复扫目标工程：401 → **398**（该文件 0 条），编辑器面板同步为 0。

## 2026-09-20（第四轮）：显式标注上的「允许逆变」

- **背景**：`script/core/color.lua:10` 报 `assign-type-mismatch`（`parser.object | any` → `string`）。
  类型来源是目标工程自己的注解 `script/parser/guide.lua:80` 的 `---@field [integer] parser.object|any`
  ——即 `source[1]` 本身就是 `parser.object | any`。
- **结论**：按用户口径「手动标注类型时允许逆变」：`X | any` 等价于 `any`，可赋给任何显式标注的类型。
  实现放在 `assign-type-mismatch` provider 内（`hasAnyMember`，含 `actual:simplify()` 后的联合体），
  **不动** `Node.Union:onCanCast`——A/B 实测全局放宽会把目标工程诊断从 398 推到 415
  （+26 处新误报，多为 `any | nil` 之类），因为 `canCast` 还被收窄与表结构兼容复用。
- **验证**：目标工程 398 → **396**（`color.lua:10` 与 `sign.lua:104` 两处消失，新增 0 处）；
  编辑器 `lua.stopServer` + `lua.startServer` 后面板该文件归零；`--test feature/node/parser/coder/tools` 全绿。
  另外给诊断 harness 的断言消息补了实际诊断的 message（`test/feature/diagnostic/init.lua`），
  失败时不再只能看到 code 列表。

## 2026-09-20（第五轮）：未知调用的多返回值不该给 never

- **问题**：`script/cli/doc/init.lua:167` 的 `local ok, outPaths, err = dirty_export.serializeAndExport(...)`
  （`dirty_export` 是 `---@return table`，字段为 any）里 `ok` 是 `any`，但 `outPaths` / `err` 是 `never`。
  期望三个位置都是 `any`。
- **根因**：`matchedFuncs` 为空时 `Node.FCall:returns` 返回单个 `any`；而 `Node.FCall:select` 直接委托给
  `Node:select` 基类，基类只认位置 1（`key == 1` 返回自身），其余返回 `never`。
- **修法**：`Node.FCall:select` 在 `#self.matchedFuncs == 0` 时，任意位置都返回 `returns`（即 any）；
  已知函数仍走 `returns:select(key)`。不动 `Node:select` 基类（`local a, b = 1` 那类单值赋值仍在议，
  现在第二位给的是 `never` 而不是 `nil`，属独立小问题）。
- **验证**：`test/coder/multi-return.lua`（any 调用 + `---@return table` 模块字段调用，两个用例断言
  三位都是 `any`；还原修复后报 `expected: any, actual: never`）；编辑器重启 LS 后 hover 出
  `local outPaths: any` / `local err: any`；目标工程扫描仍 396 处 / 67 文件（分项一致，无副作用）。

## 2026-09-20（第六轮）：右值不足时多余变量应为 nil

- **问题**：`local a, b = 1` 里 `b` 读出来是 `any`（`local x, y, z = f()` 的 any 调用已在上一轮修好，
  这轮是「右值个数不足」的单值赋值）。
- **根因**：`script/vm/coder/state.lua` 的 `localdef` provider 对没有对应右值的变量
  `coder:compileAssign(var, i)`（不给值）→ 该变量没有任何赋值，读取时落到猜测值 `any`。
  而 `assign` provider（`a, b = 1`）那边本来就会 `compileAssign(exp, i, 'rt.NIL', false)`。
- **修法**：`localdef` 在有右值、但变量数多于右值数时，给多余变量赋 `rt.NIL`
  （`local a, b = 1` → `b = nil`；`local a, b = f()` 走解析器造的 `Select`，不受影响）。
  **`local x`（完全没有初始值）保持旧行为**：给它赋 nil 会牵动「nil 变量上的字段写」推断
  （`local mt; mt.__index = mt; function mt:m() end` 的 method 解析会挂，`test/feature/definition/special.lua`
  与 `test/coder/flow.lua` 都依赖旧行为），属另一处待修语义。
- **验证**：`test/coder/multi-return.lua` 新增两个用例（见 Git 提交 `3450753ff`，现迁至 `test/vm/coder.lua`；`local a, b = 1` → `1` / `nil`；
  `local a, b, c = 1, 'x'` → `1` / `'x'` / `nil`）；`--test coder/feature/node/parser/tools` 全绿；
  目标工程扫描仍 396 处 / 67 文件（分项一致，无副作用）。

## 2026-09-21：按返回值相等反推实参类型时不得比实参更宽

- **问题**：`script/provider/diagnostic.lua:257` / `267`（`if not files.isOpen(uri) then`）报
  `Cannot assign `uri | nil` to parameter `uri``——`uri` 是形参且注解为必填 `uri`，读值却被染上了 nil。
  同族的还有 `files.lua:948` / `workspace.lua:196` 等 `scp.uri and furi.decode(scp.uri)`（未修，属另一机制）。
- **定位方法（可复用）**：先用 `--test project.external-diagnostic` 拿到样本，再在 tracer 里临时打点——
  `W:traceRef` 打印 `self:getValue(id)` 的初值、`W:setValue` / `W:setNarrowResult` 打印写入值与 `debug.traceback`
  （按目标变量 id 过滤，如 `uri@245:24`）。打点显示写入者是 `traceCallEqual`：`status == 'Opened'`
  经 `varLinkMap` 反查到 `config.get(uri, 'Lua.diagnostics.libraryFiles')`，再用**形参类型 `uri?`**
  反推实参 `uri`，把 `uri | nil` 写进了收窄栈。
- **修法**（`script/node/tracer.lua` 的 `traceCallEqual`，两道约束）：
  ① 反推结果必须能 cast 到实参自己的类型（`self.map[argAlias]:getExpectValue()`），否则退回实参自己的类型；
  ② 实参已「确定不是 nil」时（`isDefinitelyNotNil`），按同名去掉反推结果里的 nil（`removeMemberByName`），
  与 `traceCallTruthy` 里既有的同款护栏一致。两道约束各自有回归用例。
  **`ownType` 为 `any`/`unknown` 时两道约束都不生效**：`type(x) == 'string'` 一族正是靠这里的反推收窄
  （`test/coder/flow.lua` 的 `--!include type` 用例），不能一刀切掉。
- **试过但放弃的变体（记录以免重走）**：
  - 「实参无类型信息（`finalValue()` 是 any/unknown）就完全不反推」：能多修 3 处
    （`vm/operator.lua:199/205/223`，实参是 `parser.object|any` 字段，属另一问题的另一种表现），
    但会打掉 `type(x) == 'string'` 的收窄（`test/coder/flow.lua:584` `expected: string, actual: any`）→ 放弃。
  - `W:traceIf` 的合并：把「以 return 结尾分支」的 `otherSide` 从「每个 id 一个栈」改成「整体一个栈」、
    或合并时用外层值补缺失项——目标工程扫描**零差异**（396 不变），且第二种会给
    `hover/description.lua:23` 引入一条 need-check-nil → 两者都放弃，只保留 `traceCallEqual` 的改动。
- **验证**：目标工程 396 → **388**（移除 8 处、新增 0 处）：
  `provider/diagnostic.lua:257/267`（本题）、`vm/function.lua:400`（`if not args or not funcs then return end`
  之后仍按 `args?` 判 nil）、`vm/type.lua:797/800/804/813/822`（`uri` 形参被反推成 `vm.infer`）。
  `--test`（全量）全绿；回归 `test/coder/narrow-branch.lua`（两个用例在还原修复后分别报
  `expected: string, actual: string | nil`）；编辑器问题面板（本仓库，`minSeverity=information`）0 条。
  顺带删掉 `test/project/external-diagnostic.lua` 里遗留的 PARAMDEF 调试块。
- 新条目已写进 skill 的 `references/architecture.md`「类型语义约定」。

## 2026-09-21（第二轮）：短路/比较表达式的操作数边界（试过，未落地）

**目标**：修掉 `scp.uri and furi.decode(scp.uri)` 一族（`files.lua:948`、`workspace.lua:196`、`require-path.lua:81`、
`provider.lua:1565`，形参注解可选时 `and` 右侧的读取没被真值收窄后的 `uri | nil` 误报）。

**根因**：`and`/`or`/比较节点的 flow 把**左右操作数各自的条目平铺在同一个节点里**
（`{'and', ref<left>, ref<left.field>, ref<right>, ref<right.field>}`），
walker 只能按位置猜操作数（`traceAnd` 用 exp[2]/exp[3]，比较用 exp[n-1]/exp[n]），
操作数有多条条目（`a.b`、`a.f()`)时两侧就串位；而且**值位置**的 `and`/`or` 在 `traceUnit` 里
只做「遍历条目」，完全不做真值收窄，所以右侧的读取拿不到左侧的收窄值。

**做过的改动（已全部还原）**：
1. coder 在左右操作数之间插 `{'right'}` 标记（`script/vm/coder/exp.lua` binary provider），
   walker 侧 `findRightMarker`/`findOperands`/`traceOperand` 按标记切分操作数；
2. `traceUnit` 的 `and`/`or` 分支改调 `traceAnd`/`traceOr`（新增 `mergeResult=false`：值位置不把收窄合并回外层栈）；
3. 比较分支（`==`/`~=`）同样按标记取左右操作数；
4. 顺手试过两个护栏：`traceCallTruthy` 里「两侧都推成 never 就不写」、
   `seedOpposite` 里「不继承 any/unknown/never/truthy 这类无信息值」。

**实测（目标工程语义诊断总数，基线 388）**：
- 只做 1：381（移除 19 / 新增 12，新增多为 `and` 右侧字段读取被垫成 `truthy`/垃圾值）；
- 1+3：377（移除 19 / 新增 8）；
- 1+3+4（never 护栏）：375（移除 19 / 新增 6）；
- 只做 3 + never 护栏（不做 1）：382（移除 11 / 新增 5）；
- 只做 never 护栏：390（移除 0 / 新增 2）→ **单独也是负收益**；
- `seedOpposite` 里跳过无信息值：447（+72，会把 `if not x or x.f` 一族的空值收窄全丢掉，
  大量 need-check-nil/undefined-field 回归）→ 立刻放弃。

**结论**：方向是对的（左侧收窄确实该垫给短路右侧），但「操作数边界 + 收窄值沿用」会连带改变
大量既有收窄结果：残留的新增误报都属「读取被染成不属于自己声明类型的垃圾值」族
（`vm/compiler.lua:272/1051/1305`、`parser/compile.lua:3697`、`plugins/ffi/c-parser/c99.lua:66`、
`plugins/ffi/cdefRerence.lua:24`），要根治得先给「收窄结果必须与实参/变量自己的类型相容」立一条
统一约束（`never:narrow(X)` 会返回 `X`、`any` 上的真值收窄只得到无成员集的 `truthy` 标记，
都是污染源）。收益（19 处误报）不足以抵掉 6 处新误报与这套改动的回归面，因此本轮**不落地**，
先把结论留在这里，等有精力做统一约束时再一起上。

## 2026-09-22：收窄支持 `goto` / `break` / `continue` 结尾的分支

- **问题**（用户报的面板条目）：`script/core/completion/auto-require.lua:83`
  `local targetSource = m.getTargetSource(targetState)` 报
  `Cannot assign parser.state | nil to parameter parser.state`——前面就是
  `if not targetState then goto INNER_CONTINUE end`，跳走的分支没有落到 if 之后，
  守卫后的 `targetState` 仍被算成 `parser.state | nil`。
- **根因**：parser 只在块尾是 `return` 时记 `block.returns`，coder 也只在 `child.returns` 时给分支打
  `'return'` 标记（tracer 据此把该分支当 `terminated`，合并时只取它的 `otherSide`）。
  `goto` / `break` / `continue` 结尾的分支没这个标记，于是被当成「会顺序落到 if 之后」，
  收窄结果与另一侧一起并成 `T | nil`。
- **修法**（三处，链路很薄）：
  1. `script/parser/ast/block.lua`：块尾是 `goto` / `break` / `continue` 时记 `block.exits = true`
     （`returns` 保持原语义，两者互斥）；
  2. `script/vm/coder/block.lua`：if 分支的 tracer 标记改成
     `child.returns and 'return' or (child.exits and 'exit') or false`；
  3. `script/node/tracer.lua`：`traceIfChild` 把 `'exit'` 与 `'return'` 一视同仁地当 `terminated`。
- **验证**：目标工程 388 → **377**（移除 16 / 新增 5，新增全部是下面记录的那一族：由这次改动暴露、
  待统一约束修）。移除的 16 处集中在 `auto-require.lua:83/114/138`、`param-type-mismatch.lua:161`、
  `provider/diagnostic.lua:106`、`utility.lua:1440`、`vm/compiler.lua:1480`、`vm/node.lua:251`、
  `vm/sign.lua:223/229`、`test/full/self.lua:46/69`、`cpp.lua:247/251/256`、`completion.lua:356`
  ——都是「`goto` / `break` 守护后实参仍带 nil」的误报。
  `--test`（全量）全绿；回归 `test/coder/goto-narrow.lua`（5 个用例，还原修复后第 1 个
  就报 `expected: string, actual: string | nil`）与 `test/feature/diagnostic/param-type-mismatch.lua`
  末尾两个用例（goto 守护 / break + `goto continue` 守护，还原修复后报 unexpected `param-type-mismatch`）。
- **已知新增误报（5 处，待修）**：`auto-require.lua:123`、`duplicate-set-field.lua:68/88/89`、
  `luadoc.lua:1973`。都是「exit 分支的 `otherSide` 反推给出与变量自身声明不相容的值」：
  `def == src` 这种**两个变量比较**的反推会把 `def` 换成另一个变量的表类型（`{ uri: uri }`），
  随后 `def.start` 报未定义字段；字段比较（`a.t ~= 'x'`）的反推会给出 `never`。
  按 `canCast` 做「收窄结果必须与分支前的值相容」的过滤试过三种方向，都会连带丢掉大量正常收窄
  （目标工程 +25 ~ +233 处），所以这次**不带过滤**先落地，把统一约束留作后续任务。

## 2026-09-22（第二轮）：`tonumber` 带 base 的重载 + 内联 cast 的缺口

- **问题**（用户报的面板条目）：目标工程 `script/file-uri.lua:13`
  `string.char(tonumber(n, 16) or 0)` 报 `Cannot assign 0 | number to parameter integer`。
- **结论**：这是 **meta 注解缺一条重载**，不是实现问题（按 Lua 语义，`tonumber(s, base)`
  只解析整数并按 integer 返回，失败返回 nil）。改 `meta/template/basic.lua`：
  `fun(e: string, base?: integer):number?` 拆成 `fun(e: string):number?` +
  `fun(e: string, base: integer):integer?`（**不能把 `base?` 保留成第三条**：两条字符串重载同时匹配
  2 参调用时返回值并成 `number?`，目标工程零差异）。
- **验证**：目标工程 377 → **376**（移除 2：`file-uri.lua:13`、`parser/luadoc.lua:96` 的 `utf8.char(v)`；
  新增 1：见下）；`--test` 全量绿。
- **新增 1 处（已定位，属独立缺口）**：`tools/lua51.lua:378` `osExit(code--[[@as integer]])`
  （`code = tonumber(code) or 0`）现在报 `Cannot assign 0 | truthy | number to parameter boolean|integer|nil`。
  A/B 确认是这次 meta 改动带出来的：改前该处读值是 `0 | truthy`（**含 truthy 标记**，
  因标记能 cast 一切而侥幸通过），改后 1 参重载让 `number` 进入并集，于是真实暴露。
  但它**不是真误报**：作者写了 `--[[@as integer]]` 明确覆盖，而我们**不支持内联 `@as`**。
  已记为台账 `references/facts/casts.md` F1（open），并把 walker/coder 侧的半边补齐：
  `appendCast` 带上所在表达式的 alias、`W:traceCast` 把结果写回读取点（alias 仅在
  `coder.compiled[varSource]` 为真时记，否则 `---@cast x T` 注解会踩 `No such key`）。
- **试过**：三种重载写法（2 条 / 顺序调换 / 3 条含 `base?`）+ 过滤思路都实测过，数据记在
  上面的结论里；`truthy` 标记一族的根因见 `facts/narrowing.md` F5。

## 2026-09-22（第三轮）：内联 `--[[@as T]]` cast

- **背景**：上一轮 `tonumber` 重载把 `tools/lua51.lua:378` 的 `osExit(code--[[@as integer]])` 暴露出来
  （读值 `0 | truthy | number`，靠 truthy 标记侥幸通过），根因是**我们不支持内联 `@as`**
  （`---@cast` 语句式支持，内联式 parser 里没识别）。已记在 `facts/casts.md` F1。
- **实现**（三处）：
  1. `script/parser/ast/exp.lua` `Ast:parseInlineCast`：在 `parseTerm` 的链循环里、`skipSpace`（会吃掉注释）
     **之前**判断 `--[[@as T]]`，类型解析完写进 `exp.catAs`；注释照常登记（去重表/注释列表/待处理注释）。
  2. `script/vm/coder/tracer.lua` `T:appendRef`：见到 `source.catAs` 就在 ref 之后发
     `{'cast', id, nil, typeKey, nil, alias}`（alias = 这次读取点的 uniqueKey）。
  3. `script/node/tracer.lua` `W:traceCast`：带 alias（内联式）时**只写回该读取点、不写回收窄栈**；
     `---@cast x T`（无 alias）保持原来的「变量收窄」语义。
- **语义**：内联 cast 是**一次表达式的类型覆盖**，不是变量收窄——`X = s --[[@as string]]` 后，
  再读 `s` 仍是 `string | nil`（测试里钉住了）。
- **踩过的坑**（都记进 `facts/casts.md`）：`lexer:moveTo(x)` 之后的下一次取词从 `x + 1` 开始
  （注释末尾传多 1 会把后面的 `)` 吃掉 → 目标工程出现 2 处 `miss-symbol`，已修）；
  类型要临时切 `self.status = 'Cats'` 再 `parseCatExp()`；测试片段里写 `--[[@as T]]` 必须用
  `[==[ ... ]==]`（否则 `]]` 提前结束字符串，两个测试文件都踩过）。
- **验证**：目标工程 377 → **375**（移除 2 / 新增 0，语法错误 0）：
  `file-uri.lua:13`（tonumber 重载）、`tools/lua51.lua:378`（本轮）；`--test` 全量绿；
  新增回归 `test/coder/inline-cast.lua`（见 Git 提交 `84529a120`；现迁至 `test/vm/evaluation.lua`）、`test/parser/ast/exp.lua`（2 个 TEST + 2 个 do 块）、
  `test/feature/diagnostic/param-type-mismatch.lua` 末尾 4 例（2 组 cast/对照，都验过 A/B：
  还原修复后对照组报错、cast 组报 unexpected）。
- **未覆盖**：`---@as T` 短注释内联式；`a + b --[[@as T]]` 会挂在 `b` 上（挂点按「注释前紧邻的项」）。
  目标工程那 1 处 `---@as` 写在语句行首（语义不明），暂按不处理。

## 2026-09-22（第四轮）：无界返回的 List 语义（`doc.makeDoc` 第二个返回值）

- **问题**（用户报的面板条目）：`script/core/command/exportDocument.lua:13`
  `local docPath, mdPath = doc.makeDoc(outputPath)` 里 `mdPath` 报
  `Cannot assign any | nil to parameter string`；`doc.makeDoc` 的 hover 显示返回是 `any...`
  （无界返回），用户问「这个 List 应该是无限长的吧」并要求对照 node 测试的设计。
- **对照设计**（`test/node/vararg.lua` + `script/node/list.lua` 的原注释）：
  「一个值 + `max = false`」= 无界单值 list = **任意位置都存在、读值不加 `| NIL`**（vararg 语义）；
  「多个值 + `min`」= 只有前 `min` 个保证有，更后面的位置带 `| NIL`。设计本身没问题。
- **真实原因**：`doc.makeDoc` 结尾是 `return table.unpack(outPaths)`（`outPaths` 为 any），
  它的 returnsPack = 「一个值 any + 无上界」；而 `FCall.returns` 为「不定长返回」把**末位元素又追加**
  成了第二个值 → 单值无界 list 变成两个值 → `select(2)` 走不到「单值无界」那条规则 → `any | nil`。
- **修法**：`script/node/fcall.lua` 的 `FCall.returns` 里，仅当末位元素与已有最后一项**不同**
  才追加（`tail:simplify() ~= last:simplify()`）。
- **试过并放弃**：把 `Function.returnsPack`（推断路径）的 `min` 从「值个数」改成「各 returnList 的
  min 取最小」（想让 `return ...` 的函数 min = 0）——目标工程 **+121 处误报**
  （`return-type-mismatch` 一片，如 `await.lua:37 return ...`），已还原；数据记进 `facts/returns.md`。
- **验证**：目标工程 377 → **373**（本轮相对该基线移除 4 / 新增 0：`exportDocument.lua:13:47` 与 `:13:69`
  两处 + 上两轮的 `file-uri.lua:13`、`luadoc.lua:96`）；`--test` 全量绿；
  新增回归 `test/node/fcall.lua`（`return ...` 的调用 `select(2)` = `unknown`，还原修复即报 `unknown | nil`）、
  `test/node/vararg.lua`（把「单值无界 = 任意位置不掺 nil」「多值无界 = 超出 min 才掺 nil」这两条
  设计规则钉住——原来只测了视图没测 `select`）。
- 顺带：`test/project/probe.lua` 的文件名过滤现在把 `\` 与 `/` 视为等价（`--probe-file=cli/doc/init.lua` 才命中）。

## 2026-09-22（第五轮）：字段反推不要把基值算成 `never`（`targetSource` 被收窄成 never）

- **问题**（用户报的面板条目 + hover 观察）：`script/core/completion/auto-require.lua:88`
  `vm.getDeprecated(targetSource.node)` 的实参报 `parser.object | nil`；用户 hover 发现
  `targetSource` 在 `if targetSource.type == 'getlocal' and ...` 的 `and` 右侧变成了 **`never`**，
  并判断「通过 `type == 'getlocal'` 收窄类型应该不变」——判断正确。
- **定位**（探针）：`PARAM` 处的临时打点显示
  `PROP2 targetSource@83:23 key=type pvalue=parser.object narrowed=never`；
  根因是 `Node:narrowByField`（`script/node/node.lua`）对**类/实例**基值只判一个方向
  `myValue:canCast(value)`：`parser.object` 的 `type` 字段声明是宽的 `string`，
  `string:canCast('getlocal')` 为假 → 直接返回 `(NEVER, self)` → 基变量被写成 `never`。
  而且这时传进来的 `value` 本身已经是 `never`（上一级就已判成不可能），属于「拿不可能当收窄值继续推」。
- **决策（用户确认「先按这个落地并记录决策」）**：**不加宽整体判据**。
  试过放宽成「两个方向任一能 cast 就算可能」：目标工程 377 → 371（移除 12 / 新增 6），
  但会打破全局变量的真值收窄——`test/feature/hover/manually.lua:56`
  （`if GB then print(GB) end` 里 GB 从 `string` 退回 `string | nil`，因为 `_ENV` 那一级被写成 `_G` 而不是 `never`），
  全量测试会挂。改为加一条**前置守卫**：`value` 已是 `never` 时不做任何收窄，直接返回 `(self, NEVER)`。
- **验证**：目标工程 377 → **376**（移除 7 / 新增 6）；`--test` 全量绿（含 `test/node/narrow.lua` 新增的语义钉）；
  用户报的那条（`auto-require.lua:88` 与 `:115`）消失。
- **新增 6 处（待分诊）**：都是先前靠 `never` 侥幸压住的老问题被暴露——
  `vm/operator.lua:157/158/163`（`c.node`/`c.signs`，那里 `c` 只推成 `vm.global` 一个类）、
  `hover/description.lua:263/264`（`enum.default`），以及 `plugins/ffi/c-parser/c99.lua:66`、
  `vm/compiler.lua:2320`、`vm/function.lua:444`、`vm/node.lua:272/307-309`、`vm/type.lua:886`。
  下一步逐条判断「我们推得太窄」还是「目标工程注解该补」（后者按项目约定属正当修复）。

## 2026-09-23：判等收窄只在单值比较上成立（`X == any` 不再污染成 `never`）

- **问题**（用户报的面板条目）：`script/core/completion/auto-require.lua:106`
  `doc.enum[1]:match("...")` 报 `Undefined field 'match'`；用户定位到「`X == any or X` 时把另一侧收窄成了 `never`」，
  期望「两边都该是 any」。
- **定位**（探针）：`var:doc@106:44-106:46 view=never` / `field@106:44-106:54 view=never`。
  链路是：`word` 参数为 `any`，`doc.enum[1]` 的值是 `parser.object | any`；
  `union:narrowEqual(any)` 逐成员判等时，成员 `any` 先命中 `type.lua` 的身份短路
  `if self == other then return self, NEVER end`（`any == any` 被当成“同值 ⇒ 另一侧不可能”）→
  成员全部落空 → `(NEVER, self)` → tracer 父级反推把 `doc` 写成 `never`。
- **参照其他语言**（`tmp/ts-narrow.ts`、`tmp/ts-narrow2.ts`，用本机 `tsc` 实测）：
  与 `any` / `unknown` 比较时 TS 两个分支都不收窄（`string === any` 仍是 `string`）；
  与**非单值类型**比较也不收窄（`'x' === (string)`、`{a} === {a}` 都保持原类型）；
  只有**单值**比较才收窄（`'x' === 'y'` → true 支 `never`、else 支 `"x"`）。
  → 结论：判等收窄的前提是「比较值是单值」，`never` 只能由单值比较产生。
- **决策（用户确认）**：按 TS 语义修，范围取「非单值类型参与判等」，即
  `any` / `unknown` / 同类型变量 / 类等**多值**比较一律不收窄，两侧都保持原类型。
- **落地**：
  - `Node:isMultiValue`（`script/node/node.lua`）：非「字面量 / `nil` / `never`」即为多值；
  - `script/node/{type,value,union}.lua` 的 `narrowEqual`：TRUTHY/FALSY 与 `any`/`unknown` 反推分支之后
    加多值守卫；`type.lua` 的身份短路**移到守卫之后**（否则 `any == any` 先命中短路）；
  - `script/node/tracer.lua` `W:traceByValue` 入口守卫：比较值是多值（TRUTHY/FALSY 除外）时直接返回，
    连向上反推都不做（否则基变量仍会被 `narrowByField` 写成 `never`）；
  - `narrowByField` 本身**不动**（F3 的 `never` 守卫保留）——验证过在 `narrowByField` 加同样的守卫
    会把 `if x.a then x is A else x is B` 的字段筛选打断（`test/coder/flow.lua:234` 挂）。
- **验证**：目标工程基线 376 → **372**（移除 7 / 新增 3），用户报的 `auto-require.lua:106` 消失；
  `--test` 全量绿（新增 `test/node/narrow.lua` 3 例、`test/coder/flow.lua` 2 例语义钉）。
- **新增 3 处（待分诊，先前靠 `never` 压住）**：
  `core/diagnostics/missing-return-value.lua:30/31`（`ret` 被推成 `parser.object[] | nil`，是循环变量元素类型的精度问题，
  与本次改动无关，改动只是让原本被 `never` 屏蔽的报点换个分支露出来）、
  `vm/node.lua:309`（`c.name` 为 `'' | parser.object | string | nil`，传 `vm.isSubType` 的
  `vm.node | string | vm.node.object` 不成立）。

### 2026-09-23（第二轮）：字段判等不再把基值算成 `never`（`narrowByField` 的判据细分）

- **背景**：F7 落地后 `auto-require.lua:106` 已经消失，但探针显示该函数里 `doc` 在条件区间内仍是 `never`；
  用临时打点定位到唯一的写入点：`narrowByField('type', 'doc.enum')` 返回 `(NEVER, self)`
  —— 即 `doc.type ~= 'doc.enum'`（字段声明是宽的 `string`）把「字段相等」那一支的基值算成了不可能。
- **根因**：`narrowByField` 只用 `myValue:canCast(value)`（「字段域 ⊆ 比较值域」）判「必然相等」，
  否则一律「必然不等」。字面量比较里这两个方向都不成立（宽字段只是**可能**相等），却被算成不可能。
- **落地**（`script/node/node.lua` 与 `script/node/union.lua` 的 `narrowByField`）：
  - 比较值是单值（字面量 / `nil`）且 `value:canCast(myValue)`（落在字段域内）→ 两侧都保持原样；
  - 字段声明是 `any`/`unknown`（值不可知）→ 两侧也保持原样；
  - 只有「字段域被该值覆盖」（`字段: 'x'` 对 `'x'`）与「字段域与该值不相交」才继续二选一；
  - 联合体成员级同样处理（能容纳该字面量的成员进入 narrowed，但**不**从其它侧排除）。
  - `Node.Key` 允许直接传字面量，入口先规范化成节点（否则新判据会在 `rt.value` 上炸）。
- **验证**：目标工程 372 → **367**（移除 7 / 新增 2）；`--test` 全量绿；
  语义钉见 `test/node/narrow.lua`（宽字段 / `any` 字段 / 同值 / 不相交 / 联合体五组）。
- **新增 2 处（待分诊）**：`core/hover/label.lua:36`（`doc.extends` 注解是 `parser.object[] | parser.object`）、
  `vm/function.lua:444`（F3 已记的同一条）。
- **对最初基线**：376 → **367**（移除 13 / 新增 4）——两轮合计净减 9。
- **试过但未采用**：
  1. 把单值比较也收窄到字面量（`string == 'x'` → 真值支 `'x'`，对齐 TS）。
     372 → 370（移除 8 / 新增 6），新增的 4 条是「宽字段成员进入 narrowed 后的 `Undefined field`」
     （`vm/node.lua:190/228`、`vm/function.lua:37`、`vm/tracer.lua:103`），净收益更小，先记进台账不落地。
  2. 联合体里让「字段可能相等」的成员**同时**留在其它侧（语义更保守）。
     367 → 372，新增 5 条（`core/semantic-tokens.lua:195/212/222`），故联合体只把成员放进 narrowed。

### 2026-09-23（第三轮）：动态键读取（`t[expr]`）按基值求值

- **问题**（用户报的面板条目）：`core/completion/completion.lua:270`
  `text:sub(lines[firstRow], lastOffset)` 的实参报 `Cannot assign 'integer | nil' to parameter 'integer'`。
  用户判断「`T[]` 的取键结果应当是 `T`，可空应由 `T?[]` 显式表示」。
- **核实**：`Node.Array` 的字面量索引读本来就是 `T`（`T?[]` 才是 `T | nil`），
  本例是**非字面量键读取**：中间码为 `r["field@270:41-270:55"] = r["var:lines@270:41-270:45"]:getChild(rt.UNKNOWNKEY):shadow()`
  —— 所有动态键共用同一个 `t[unknown]` 槽位（`tracer.lua:1037` 已记该共享），
  该槽位读值走静态兜底链，拿到的是注解链上的 `integer[] | nil`（`state: parser.state?`），
  于是元素读带上 `nil`；本地同形状复现里槽位污染更明显（`truthy` / `any | integer` / `any`）。
- **决策（用户确认）**：动态键读取按**基值**求值，UNKNOWNKEY 槽位只留作动态键写与基值含糊时的兜底。
- **落地**（`script/node/variable.lua`）：新增 `Node.Variable:getDynamicKeyValue`：
  - 仅对 `key == rt.UNKNOWNKEY` 的变量生效，且槽位上有本文件的动态键写入（`assignValue` / `childsValue` / `fields`）时**不接管**（否则 `test/coder/common.lua` 的 `A[XXX].C = 1` 会变脸）；
  - 基值取 `parent:getCurrentValue() or parent:getStaticValue()`：List → rest 元素（不补可选 `?`）、
    其它 → `get(rt.UNKNOWNKEY)`（Array → 元素、类/表 → 未知键字段）；
  - 接入 `getStaticValue` 与 `value` getter 的取值链首位；带重入保护。
- **验证**：`arr[i]` → `integer`（原 `any`）、`optArr[i]` → `integer | nil`、类字段链 `lines[i]` → `integer`；
  目标工程 376 → **359**（移除 29 / 新增 12），`parser/compile.lua` 的
  `getPosition(Tokens[Index], 'left'/'right')` 一族共 16 条误报消失；`--test` 全量绿；
  语义钉见 `test/coder/flow.lua`。
- **仍未决（open）**：用户报的 `completion.lua:270` 那一条仍在 `integer | nil`——
  该链的 parent 落在 **master 变量**上（拿到的是注解链 `state: parser.state?` → `integer[] | nil`），
  收窄后的值只在 read-site shadow 上；下一步查 `getChild`/`childs` 解析到 master 的原因，
  或让读值优先取 read-site 值。新增 12 处待分诊（主要是 `parser/luadoc.lua:753-757` 的
  `content:sub` 一族 `Need check nil`）。

### 2026-09-23（第四轮）：动态键写入只标记结构，不做值传播

- **问题**（用户提的）：`T[XXX] = 1` 之后 `T[YYY]` 会读到 `1`（动态键之间互相污染），
  用户建议干脆去掉 unknownkey、或加一个「开放结构」标记代替。
- **评估了三档**（目标工程基线 376，`--test` 全绿）：
  | 方案 | 总数 | 移除/新增 |
  |---|---|---|
  | 上一轮收尾（F9 状态） | 359 | 29 / 12 |
  | 写入端不记录（`compileAssign` 键解析不出就 return） | 355 | 38 / 17 |
  | 写入端记 `[unknownkey] = ANY` | 358 | 36 / 18 |
  后两档都丢掉了 `hasDynamicKey`（开放结构判定）→ 回来 8 条 `Undefined field` 误报
  （`await.lua:60`、`completion.lua:1065/1068`、`provider.lua:1663/1664`、`pub.lua:149`、
  `string-merger.lua:67-72`、`doctor.lua:572`）。
  另外试过 coder 端给基值打标记（`Variable:setTableLike` + `{base}:setTableLike()`）：
  写入目标的基值 key 不在 `coder.map` 里（`No such key: var:self@...`），显式 compile 又 `Source already compiled`。
- **落地（读侧一条）**：`script/node/table.lua` 的 `M:get` 里，`unknownkey` 读取返回 `any`、不做值推断；
  写入记录保留（`hasDynamicKey` 继续压住未定义字段）。用户举的例子因此成立：`T[XXX] = 1; T[YYY]` → `any`。
- **验证**：目标工程 376 → **342**（移除 44 / 新增 10）；`--test` 全量绿；
  语义钉见 `test/coder/flow.lua`（`T[x] = 1; T[y]` → `any`）、`test/node/get.lua`（结构视图不变）。
- **新增 4 处（待分诊）**：`parser/luadoc.lua:2223`（`old = docs[param1]` 动态读 → `old.virtual` 报
  Need check nil / Undefined field）、`utility.lua:857`、`vm/global.lua:74`（返回类型与注解不符）。

### 2026-09-23（第五轮）：自助迭代——动态键读取在 tracer 里也按基值求 + 分诊两族

- **F12**（落地）：`tracer.lua` 的 `W:traceRef` 在 `isDynamicKeyRef` 分支上改用
  `Node.Variable:getDynamicKeyValue()`，即动态键读取在 tracer 里的取值与读侧（F9）一致，
  不再采用共用槽位上被其它动态键污染过的流值。收益：`if arr[i] then X = arr[i] end` 里
  `X` 从 `integer | truthy` 变成 `integer`（local 复现，已钉测试）；目标工程总数 342 不变。
- **分诊 `return-type-mismatch`（18 条 / 10 文件）**：主要三类，都不是「收窄丢失」：
  1. 目标工程注解本身不准：`parser/compile.lua:24` 的 `---@return table<integer, boolean>`——
     `map[schar(byte)] = true`、`schar = string.char`，键是字符串，注解应为 `table<string, boolean>`；
     `utility.lua:756` 的 `---@param mode? '"left"'|'"right"'` 同理（引号套引号 → 值里含引号，
     调用方传 `'left'` 自然不匹配，应为 `'left'|'right'`）。这两处是本仓库诊断**正确**、目标注解该改。
  2. `vm/value.lua:176/200/223` 一族：`result` 的读值里带 `false | parser.object | any | nil` ——
     `any.falsy`（F5 已知项）+ `n[1]` 的目标注解宽（`parser.object`），不是本轮能顺手收的。
  3. `op.*` 未折叠运算结果的 view 出现在注解比对里（`json-edit.lua:405`、`vm/global.lua:74` 等），
     已实测 `op.*` 都能 cast 到 integer/number（钉了测试），问题在目标表的动态字段被并进类型。
- **`undefined-field` 47 条里的大簇（约 35 条）**：`parser/compile.lua` 的 `Chunk[i]` 一族
  （`chunk.locals` / `chunk.globals` / `chunk.type`）。探针结论：读取节点已是 `any` ✓，
  但局部变量的 tracer 值仍取到「表达式键写入记录」的字段值（`Chunk[#Chunk+1] = {...}` 那张表）→
  缺注解字段。记进台账 **F13**（含下一步：查 `local chunk = Chunk[i]` 的值来源），本轮未动。
- **结论**：这一轮没有「一条修一片」的银弹；`compile.lua` 那簇是下一个高价值目标，
  但修点在「表达式键写入记录 → 局部变量取值」这条链上，需要先定位值来源。

### 2026-09-23（第六轮）：目标工程注解修复 4 处（用户确认「确定是注解问题就直接改」）

- **判定依据**：本仓库的诊断正确、目标工程注解写错。逐处核对了取值域与调用方：
  1. `script/parser/compile.lua:24` `---@return table<integer, boolean>` → `table<string, boolean>`：
     `stringToCharMap` 里是 `map[schar(byte)] = true`（`schar = string.char`），
     全部读取点也是 `CharMapXxx[ssub(...)]` / `[nextToken]`（字符串键）→ 键不是 integer。
  2. `script/utility.lua:756` `---@param mode? '"left"'|'"right"'` → `'left'|'right'`：
     引号套引号让字面量的值里含引号，而调用方传的是 `'left'`/`'right'`
     （`folding.lua:98`、`highlight.lua:158/182/200` 4 条参数不匹配即由此而来）。
  3. `script/encoder/init.lua:16` `m.len` **缺 `---@return`** → 补 `---@return integer`：
     函数体各分支返回 `#us // 2` / `j - i + 1`（整数），只有 `utf8.len(...)` 那一支推断出 `nil`，
     于是 `converter.lua:42/64/215` 三处被带成 `integer | nil`。
- **验证**：目标工程 342 → **334**（移除 52 / 新增 10，新增项与上轮完全相同，说明是干净收益）；
  两仓库都不涉及行为改动（注解/文档级），本仓库 `--test` 不受影响仍全绿。
- **顺带记录**：
  - `script/parser/compile.lua` 一个文件占了剩余诊断的 ~30%（`assign-type-mismatch` 65/74 +
    `undefined-field` ~35），根因是 F13 那条 `Chunk[i]` 链，不是重复上报 ——
    试过在 `assign-type-mismatch` provider 里按「位置 + 消息」去重：总数不变（那些条目消息各不相同，
    是同一变量不同赋值的独立诊断），已回退，别重走。
  - 剩余 `return-type-mismatch` 里，`vm/global.lua:74`（`cache` 的表达式键字段并进类型）、
    `json-edit.lua:405`（同一形状）、`vm/value.lua:176/200/223`（`any.falsy` 带出 `false`，F5）都不是注解问题。

### 2026-09-23（第七轮）：F13 定位（动态键槽位守卫）+ 两条路的实测取舍

- **定位**：`compile.lua` 那簇（约 48 条）的根因是 `Node.Variable:getDynamicKeyValue` 的前置守卫
  「槽位上有本文件的动态键写入（`assignValue`/`childsValue`/`fields`）时以写入为准」——
  于是 `local chunk = Chunk[i]` 取到的是「写入记录里的那张表」（缺 `locals`/`globals` 等注解字段），
  而不是 F9/F10 的派生值。去掉守卫后 `Chunk[i]` → `any`，该簇 48 条消失。
- **实测两条路**（都配 `--test` 全绿的前提；改动只在 `script/node/variable.lua`）：
  | 路 | 目标工程 | 备注 |
  |---|---|---|
  | A 保留守卫（当前） | 334（移除 52 / 新增 10） | `t[k] = v` 后读 `t[k]` 可见（`files.lua` 那类写法受益） |
  | B 去掉守卫（+ 字段链基值补 `parent.value`） | **307**（移除 93 / 新增 24） | 与 F10 一致，但新增 11 条 `files.lua:232-244`（`file` 被推成 `false | nil`，真值收窄的 falsy 标记泄漏 = F5） |
- **未落地原因**：B 的收益更大（−27）但代价里有 11 条是**不健全**的推值（`false` 不该出现在 `m.fileMap[uri]` 的结果里），
  且要改 `test/coder/common.lua:42-44` 的旧钉；这属于「动态键槽位」的设计取舍，
  建议 B + 同期修 F5（truthy/falsy 标记不作为读值）一起走，净收益会更大。
- 已回退到 A（334、测试绿），决策与数字都记进台账 F13。

### 2026-09-23（第八轮）：选 B 落地 + `and`/`or` 操作数边界（F13/F14）

- **B 落地**（`script/node/variable.lua`）：去掉 `getDynamicKeyValue` 的「槽位有写入就以写入为准」守卫，
  字段链基值补 `parent.value` 兜底，并让 `Variable:get` 也走派生值（表的视图与字段读一致）。
  目标工程 334 → **307**（移除 93 / 新增 24）。
- **F14：`and`/`or` 操作数边界**（本轮新增的根因）：`traceAnd`/`traceOr` 原来读 `exp[2]/exp[3]` 当左右操作数，
  但字段读取的左操作数前面还平铺着**基值的路径 ref**（`{'and', ref(file), ref(file.trusted), {not …}}`），
  于是基值被当成条件做真值收窄 → `files.lua:232-244` 的 `file` 被收成 `false | nil`（11 条误报）。
  - 试过在 tracer 里猜边界（「前两个都是 ref 就跳过第一个」）：334→295 但新增 26 条，不如标记法；
  - **落地**：coder 编译完 `and`/`or` 的左操作数后插一个 `'|'` 标记（`T:markOperand`，
    `script/vm/coder/{tracer,exp}.lua`），tracer 的 `splitLogicOperands` 按标记切分：
    每组最后一个子节点是操作数（当条件 ✓），前面的路径 ref 按 ref 追踪（`script/node/tracer.lua`）。
  - 效果：目标工程 307 → **286**（移除 107 / 新增 17），`files.lua` 那批消失。
- **新增 17 条待分诊**：4 条在 `cli/doc/export.lua:75/79`（`if a.name and b.name and a.name ~= b.name`：
  `a.name` 被收成 `truthy` 后 `truthy:get('name')` / `truthy ~= …` 报未定义字段 / Need check nil）——
  这正是台账 **F5**（真假标记不能作为读值暴露给消费方）的剩余范围；试过在 tracer 里跳过 `any` 的真值收窄，
  会挂 `test/coder/narrow-branch.lua:47`（该标记是「确定非 nil」的证据，F2 的边界），故 F5 的修点在消费侧。
  其余为 c99.lua:66、cdefRerence.lua:24、vm/compiler.lua:272、tools/lua51.lua:201-203 等同类/已记条目。
- **当前基线**：376 → **286**（移除 107 / 新增 17）。

### 2026-09-23（第九轮）：比较运算也打操作数标记（F14 收尾）

- **继续追 F5 那 4 条**（`cli/doc/export.lua:75/79`）：打点抓到写入栈——
  `setNarrowResult ← traceByValue(:1084) ← traceEqual ← traceConditionUnit('==' 分支) ← traceAnd …`，
  即 `a.name ~= b.name` 的 `~=` 节点也用「最后两个子节点 = 左右操作数」的旧读法，
  而它的子节点是 `[ref(a), ref(a.name), ref(b), ref(b.name)]`（路径 ref 平铺）→
  **`b`（基值）被当成比较值**，于是 `b` 被写成 `false | nil` → `b.name` 报未定义字段。
- **落地**：把 F14 的操作数标记从 `and`/`or` 扩展到 `==`/`~=`（coder 侧 `markOperand`），
  `traceConditionUnit` 的 `==`/`~=` 分支改用 `splitLogicOperands` 精确切分；
  无标记的旧格式 flow 回退到「最后两个子节点 + 其余为副作用 ref」的原读法
  （`test/node/tracer.lua` 手工构造的 flow 靠这个回退保持原语义）。
- **验证**：目标工程 286 → **282**（移除 107 / 新增 13），`export.lua` 那 4 条消失；`--test` 全量绿。
- **当前基线**：376 → **282**。
- **剩余 13 条待分诊**（都是此前已记的同类/条目）：`missing-return-value.lua:30/31`、`hover/label.lua:36`、
  `c-parser/c99.lua:66`、`cdefRerence.lua:24`、`utility.lua:857`、`vm/compiler.lua:272`、
  `vm/function.lua:444`、`vm/global.lua:74`、`vm/sign.lua:274`、`tools/lua51.lua:201-203`。

### 2026-09-23（第十轮）：反推过滤补基准（F2 补充）

- **背景**：上一轮把「目标注解」那一类核了一遍，结论是**这一类实际是空的**——
  `cdefRerence.lua:24` 加注解无效（探针显示迭代函数返回本来就是 `uri | nil`、循环变量也对，
  是**读取**被放宽了）、`hover/label.lua:36` 的诊断按注解判定是对的（要改只能放宽目标注解，属维护者判断）。
- **落地**（`script/node/tracer.lua` `W:traceCallEqual`）：F2 的过滤器原本只以
  `getExpectValue()` 为基准，实参没有声明类型时（for-in 循环变量、未注解局部）整段失效 →
  现在 `expect` 缺失/为 any/unknown 时退回用**实参自己的当前读值**当基准。
  效果：目标工程 282 → **281**（移除 `utility.lua:667` 的 `text:sub(offset, nl)`，新增 0），`--test` 全绿。

### 2026-09-23（第十一轮）：反推过滤补到 `traceCallTruthy`（F2 补充 2）

- **定位**：instrument `W:setNarrowResult`（只打印 id 为 `uri@22:9`/`uri@24:40` 的写入 + 调用栈）后一眼看到顺序——
  `uri@22:9` 先被写成 `uri`（正确），随后被 **`W:traceCallTruthy`** 覆写成 `string | number`（`if find(uri, …) and …` 的谓词反推）。
- **落地**：F2 那条「反推不得比实参自己的类型更宽」的过滤原来只有 `W:traceCallEqual` 有，
  `W:traceCallTruthy` 只有 nil 处理 → 抽成 `limitByOwnValue(rt, ownNode, argValue, narrowed, otherSide)`
  （`expectValue` 缺失/为 any/unknown 时以实参自己的当前读值为基准）并接到两条路径。
- **验证**：目标工程 281 → **278**（移除 110 / 新增 12），`cdefRerence.lua:24`（`getState(uri)` 那里
  `uri` 被放宽成 `string | number`）消失；`--test` 全量绿。
- **当前基线**：376 → **278**。
- **剩余 12 条**：`missing-return-value.lua:30/31`、`hover/label.lua:36`（目标注解判断，未动）、
  `c-parser/c99.lua:66`、`utility.lua:857`、`vm/compiler.lua:272`、`vm/function.lua:444`、
  `vm/global.lua:74`、`vm/sign.lua:274`、`tools/lua51.lua:201-203`（`mod._M = mod` 一族：
  赋值而非调用实参，走的不是这条过滤，下一轮单独看）。

### 2026-09-23（第十二轮）：`tools/lua51.lua` 的 `Need check nil` 一族

- **现象**：`tools/lua51.lua:201-203` 三条 `Need check nil`（`mod._M = mod` 等），`mod` 被推成含 nil。
- **定位**：
  - `findTable`（`tools/lua51.lua:63`）**完全没有注解** → 返回值靠推断，原本是 `... | nil` ✗。
    已按函数体补 `---@param name string` + `---@return table?` + `---@return string?` →
    `mod` 从 `... | nil` 变成 **`table | nil`**（精度提升，条目数不变）。
  - 剩下的 `nil` 来自 `if not mod then error('name conflict …') end`：**`error` 在我们的 meta 与目标的
    meta 里都没有 `never` 返回标注**（`meta/.../basic.lua` 里就是 `function error(message, level) end`），
    于是这一支不算终止、`mod` 合并后仍是 `table | nil` → `mod._M` 报 `Need check nil`。
- **决策点**（未落地）：要让这一族消失，需要给 `error` 补 `---@return never`
  （改 meta = 数据层，影响所有 `error(...)` 守卫的收窄，量级大，得单独跑一轮基线）
  或在引擎里维护一份「永不返回」的内建清单（更 hack）。两条都属于新的取舍，先记录不动。
- **当前基线**：376 → **278**（本轮净变化 0：`findTable` 注解只提精度）。

### 2026-09-24：`error` 的 never 返回语义（受控测量后不采用，OpenSpec 第 1 个 change）

- **背景**：`tools/lua51.lua:201-203` 的 `Need check nil`（台账 F15）——`if not mod then error(…) end` 之后
  `mod` 仍是 `table | nil`，因为 `error` 没有 `never` 返回语义。
- **实测**（基线 278）：
  | 做法 | 目标工程 | 结论 |
  |---|---|---|
  | A：`meta/template/basic.lua` + `meta/whimsical/basic.lua` 给 `error` 加 `---@return never` | 278 → 278（0/0） | **惰性**：终止判定只看 `block.exits` 这类语法信息 |
  | A + B′：`script/node/tracer.lua` 增 `traceCallStatement`（语句级调用返回 `never` ⇒ 分支不落地） | 278 → **281**（移除 1 / 新增 4） | **不采用**：净变差；目标工程 meta 的 `error` 覆盖我们的注解，三条原目标未修掉 |
- **处理**：全部实验改动已回退（目标工程回到 278）；结论写进台账 F15；本 change 以
  `skip_specs: true` 归档（不产生 spec 增量）。
- **副产品**：这一轮把 OpenSpec 流程跑通了一遍（proposal → design → 受控测量 → 判据 → 回退 → 归档）。

### 2026-09-24（第二轮）：`truthy` 标记的字段读取按 `any`（OpenSpec change #2）

- **问题**：台账 F5——`truthy` 是收窄标记（无成员集），作为读值暴露时读它的字段必然报「未定义字段」。
  目标工程 `plugins/ffi/c-parser/c99.lua:66`（`if not (decl.ids and decl.ids[1] and decl.ids[1].decl) then`）即此。
- **落地**（`script/node/type.lua` 的 `M:get`，1 行）：`truthy` 并入 `any` / `unknown` 那一支 → 字段读取恒 `any`。
  不动 tracer（标记必须留在 flow 里：F2 的反推靠它当「确定非 nil」的证据，见
  `test/coder/narrow-branch.lua:47`）。
- **实测**：目标工程 278 → 278（移除 0 / 新增 0）；`--test` 全绿（新增钉
  `test/node/truthy.lua`「`truthy` 读字段 → `any`」）。
- **探针复核**：`decl.ids[1].decl` 已从「未定义」变成 `any` ✓，但那条 FP 仍在——
  外层成因是 `decl.ids[1]` 被写成 `false | nil`（真值收窄的 **falsy 降解**：
  `if A and B and C` 链里后面的操作数继承了前面的 falsy）。**下一轮**：修 falsy 污染。
- 结论已写台账 F5；change 归档（增量并入 `openspec/specs/narrowing/`，第一个真 spec）。

### 2026-09-24（第三轮）：`and` 的「另一侧事实」漏键（OpenSpec change #3 `falsy-degradation-leak`）

- **定位**（探针 + flow dump，`c-parser/c99.lua:66`）：`if not (decl.ids and decl.ids[1] and decl.ids[1].decl)`
  的中间码是嵌套写法 `ternary(d, ids, ternary(d.ids, d.ids[1], …))`。追踪「`not` 为真」方向即
  `and` 为假方向（`revert = true`），第三个操作数求值时 `decl.ids[1]`（`field@66:46-66:56`）
  的读值是 `false | nil`——`any.falsy` 的假值降解，而不是应有的 `truthy`。
- **根因**：`W:traceAnd` 末尾合并 `otherSide`（另一分支的事实）时只并「两侧都有的键」。
  左侧是**嵌套的** `and` 时（`(A and B) and C`），`B` 的真值事实只出现在内层 `stack2.otherSide`，
  于是被丢掉 → 外层 seed 里没有 `B` → 右操作数 `C` 读 `B` 时穿透到 `stack1.current` 的假值降解。
- **落地**（`script/node/tracer.lua` 的 `W:traceAnd`，末尾合并一处）：区分方向 ——
  另一侧是**合取**时（种子取自 `stack1.otherSide`，即「`and` 为假」方向，另一侧 = 「A 且 B 为真」）
  把两侧贡献的键并集都带上；另一侧是**析取**时（「`and` 为真」方向）保持原来的「共有键 `|` 并集」。
- **实测**：目标工程 278 → **277**（移除 1 / 新增 0），移除的正是 `c99.lua:66:58` 的
  `Undefined field 'decl'`；`--test` 全绿。
- **中途试过（未采用）**：一律并集取键（不分合取/析取）→ 挂 `test/node/tracer.lua:442`：
  `if x and y then … else x end` 的 else 里 `x` 从 `string | nil` 变成 `nil`（析取方向单侧键在另一分支
  未必成立）。该测试语义正确，据此把改动收窄到合取方向。
- **钉**：`test/node/tracer.lua` 新增 `(A and B) and C` 一例（`x.a.b3` 必须 `truthy`）；
  把 `conjunctive` 强制为 false 时它立刻退回 `false | nil`，确认该钉盯着本缺陷。
- 结论写台账 **F16**（F5 的遗留也一并标注：`W:traceOr` 的 `current` 合并同类漏键，暂无实例，未动）。

### 2026-09-24（第四轮）：终止分支的 guard 事实盖掉存活分支赋值（OpenSpec change #4，受控测量后不采用）

- **目标**：`vm/value.lua:176/200/223` 的 `return-type-mismatch`，读值是
  `false | parser.object | any | nil`——`false` 是标记（`any.falsy`）被当成读值。
- **定位**（探针 + flow dump）：`if result then return nil else result = n[1] end` 里，
  `W:traceIf` 把**终止分支**的 `otherSide`（「该分支不成立」的假值事实 = `false | nil`）
  与存活分支的赋值并成一条流。而那条 `otherSide` 是在**分支体跑完之后**读的，
  所以带着分支体内嵌套收窄写入的 `result` —— 正是 F1 guard 机制（`if not x then return end`）
  的副作用面。
- **做法**：先收集存活分支（含 `changed`），再把终止分支的 `otherSide` 按「未被存活分支赋值的键」补进来。
- **实测**：目标工程 278 → **279**（移除 1 / 新增 2）——
  那 1 条移除是上一轮的 `c99.lua:66`，即**本轮净 +2、零移除**。
  - 收益：`vm/value.lua:176/200/223` 的读值里 `false` 消失（但诊断没消失：`parser.object` 仍不可 cast 到 `string`）
  - 代价：`vm/type.lua:529/562` 新增 `Cannot assign 'table | nil' to parameter 'table'`；
    探针显示 `mark = mark or {}` 的收窄丢失（读值退回注解 `table?`），并且
    `var:uri@396`、`var:errs@394/397/398/399`、`var:n@493`、`var:child@498`、`field@399`、
    `unary@397/398/399` 一簇变成 **`never`**（读值污染）。机制未查清
    （`W:traceIf` 末尾 `union[#union+1] = stack.current[id]` 值为 nil 时留数组空洞，
    `rt.union` 见此走 `#nodes == 0 ⇒ NEVER`）。
- **处理**：回退（目标工程回到 277），结论写台账 **F17**，change 以 `skip_specs: true` 归档。
- **下一步方向**：从**标记的生产侧**入手（`narrowEqual` / `narrowByField` 写出 `false | nil` / `never` 的地方），
  别再在合并处打补丁；同族线索：`parser/compile.lua:2263` 一族的 `type: never` / `args: { [1]: never }`、
  `vm/compiler.lua:346`、`vm/function.lua:444`、`vm/global.lua:74`、`utility.lua:857`。
- **副产品**：探针加了「flow dump 也受 `--probe-file` 约束」的过滤（原来同段 key 文本会在别的文件先命中，
  吃满 3 次机会），省了反复试过滤词。

### 2026-09-24（第五轮）：多值类型与单值比较的判等（OpenSpec change #5 `narrow-multi-value-equality`）

- **定位**（承上一轮的「从标记的生产侧入手」）：`script/node/type.lua` 的 `M:narrowEqual` 尾部
  对「多值类型 vs 单值比较」一律 `return rt.NEVER, self` —— `string == 'doc.field'` 的相等侧
  被判成不可能，`never` 随即作为读值写进流并向上反推：
  - `vm/compiler.lua:346` 的返回表里 `type: never`
  - `if field.type ~= 'doc.field' … return nil end` 之后读 `field.type` 得到 `never`
  - `vm/tracer.lua:102` 的 `variable.base.type ~= 'local'` 把 `variable` 收成没有 `base` 的成员
- **落地**（3 处）：
  1. `script/node/type.lua` `M:narrowEqual`：多值类型与单值比较、且 `other:canCast(self)` 时，
     相等侧取那个单值（不相容才是 `never`）
  2. `script/node/union.lua` `M:narrowEqual`：相等侧收集**各成员自己的收窄结果**
     （多值成员收窄成那个单值，不留整个 `string`）；不等侧改成「成员还能取到别的值就保留」
  3. `script/node/tracer.lua` `W:traceByValue`：「不等于」方向的字段反推加 `isFieldReadable` 前提
     （成员缺该字段时按字段分类不是可靠证据，不写回基值）
- **实测**：目标工程 278 → **276**（移除 2 / 新增 0）——移除 `vm/vm.lua:75:41`（`parser.object | nil`
  的实参误报），**本轮净 −1、新增 0**；诊断消息里的 `type: never` 9 处 → 8 处；`--test` 全绿。
- **钉**：`test/node/narrow.lua`（多值类型与单值比较 3 组）、`test/node/tracer.lua`
  （成员缺字段时 `~=` 反推不写回——去掉判断立刻退回 `never`）。
- **试过未采用**（都记进 proposal）：
  - 只改联合体成员分类 → `never` 仍在，治不了根
  - 相等侧整块留下多值成员 → `node.type == 'global'` 失去精度，新增 `compiler.lua:945/956`、`type.lua:886`
  - `isFieldReadable` 对两个方向都生效 → 275（多移除 4 条：`hover/label.lua:36`、`tools/lua51.lua:204-206`）
    但新增 3 条值质量回归 → 收窄到只挡「不等于」方向
- 结论写台账 **F18**；change 归档（增量并入 `openspec/specs/narrowing/`）。
- **下一步线索**：`parser/compile.lua:2263` 一族的 `assign-type-mismatch` 里仍有
  `args: { [1]: never }`、`finish: … | truthy | …`——这些站点本身是「目标工程注解偏松」
  （表字面量缺 `parser.object` 的必填字段），修标记也清不掉；要清它们得先确认注解该不该补。

### 2026-09-24（第六轮）：本仓库自扫清账（OpenSpec change #6 `self-scan-cleanup-1`）

- **触发**：用户反馈「当前项目有很多警告」，并要求**把「自主迭代收尾时清理本仓库警告」写进规则**
  （已写入 `AGENTS.md` 第 0 节第 6 条 + 第 8 节「清理诊断」）。
- **自扫基线**（`--test project.external-diagnostic --test-project=d:\github\vscode-lua-4\server`，
  报告存 `tmp/self-scan1.txt`，基线文件 `tmp/self-scan-baseline.txt`）：**514 条 / 129 文件**，
  语法错误 0。分类：
  | code | 处 / 文件 | 主要成因 |
  |---|---|---|
  | `param-type-mismatch` | 214 / 73 | 大半是「实参可能是 `nil`」与注解不符（本仓库自己的注解偏紧/写法偏松） |
  | `undefined-doc-name` | 101 / 11 | `@enum` 名字（`lsp/spec.lua` 67 处）在我们分支里**没有实现**；`bee.fspath` 一族 19 处（`3rd/bee.lua/meta` 未进本工程） |
  | `undefined-field` | 98 / 38 | 主要是 `createNode` / `parseID` 的**字面量名字泛型**没解析成类（见下） |
  | `return-type-mismatch` | 59 / 40 | 未逐类 |
  | `need-check-nil` | 22 / 13 | 未逐类 |
  | `assign-type-mismatch` | 11 / 10 | `providers()` 的泛型赋值 5 处同因 |
  | `redundant-parameter` | 6 / 4 | `converter:range(start, finish)` 一族：`---@overload` 的**方法调用参数计数**把 self 算多了一个 |
  | `lowercase-global` | 3 / 3 | 一个真 bug（见下）+ `ls` / `test` 两个刻意全局 |
- **本轮清掉的**（514 → **508**）：
  - `script/node/tracer.lua:381` 的 `branch = 'pdata3'`——**遗留的调试全局赋值**（真 bug，删）
  - `Node.Tracer` 补 `@field scope/map/parentMap/flow/parent/parentStack/walker`（4 处）
  - `runtime/make-args.lua` 补探针开关 `PROBE_FILE/FILTER/FLOW/VAR/CODE` 的声明（6 处）
  - `test/project/probe.lua` 的 `show`/`showP` 补 `fun(): any`（辅助工具自身注解）
  - `lowercase-global` 3 → 2
- **本轮发现但没动的引擎 bug（下一轮入口）**：`local attrName = self:parseID('LuaParser.Node.AttrName', true)`
  读出来是 **`true`**（第二个实参！），`self:createNode('LuaParser.Node.X', {...})` 读出来也不是那个类——
  探针复核 `parser/ast/state/local.lua` 的 `attrName` 全为 `view=true`；`createNode` 的注解现在是
  `---@generic T: string` + `---@param kind \`T\`` + `---@return T`（**返回字面量字符串**），
  而 `parseID` 是 `---@generic T: LuaParser.Node.ID` + `---@return T?`。
  上游靠「反引号字面量 → 同名类」的推断拿到类，我们这边要么该改注解、要么该补这条推断——
  这就是 `undefined-field` 一大簇（`label.lua` / `local.lua` / `cats/*`）的根因。
- **下一批候选**（按性价比）：`@enum` 名字支持（一处能清 69）、上面那条字面量泛型、
  `redundant-parameter` 的 `@overload` + 方法调用计数、`converter:range` 一族。
- 备注：`ActivePool` 那种 `---@class X` + `local M = {}`（非 `Class()` 注册）的表，加 `@field` **不生效**，
  清账时不要在这类站点上白费；要修得先让类字段模型支持未注册的表（记在这里备用）。
- **补记（同轮，change #7 `self-scan-cleanup-2`）**：上面这份 508 条是**自举扫描**的存量，
  不是用户看到的东西——按约定应当**以问题面板为准**。改为用 `readProblems` 读面板后，
  本仓库（`server/**`，`minSeverity=information`）实际只有 **15 条 warning**，
  逐条清完 → **面板 0 条**（自扫对照：508 → 502）。
  面板与自扫的差距说明两套规则集不同（面板来自扩展自带的 LS），**面板才是判据**。
  这 15 条的成因与本轮的清法见 change #7 的 proposal（都是我们自己的注解/用例问题：
  `rt.value` 实参 cast、`Node.Tracer.map` 的诚实类型 + 使用点 cast、`catAs` 声明、
  刻意覆盖 `coroutine.create` 的 `---@diagnostic`、`ls.args` 补 `SAVE`/`BASELINE`、
  假 root 补 `uriSet`、测试里把字段塞进 `extends` 的误用等）。

### 2026-09-24（第八轮）：目标工程 `need-check-nil` 29 条一族的深挖（OpenSpec change #8，两处候选均不采用）

- **起点**：目标工程剩 **276** 条（`param-type-mismatch` 144 / `assign-type-mismatch` 74 /
  `need-check-nil` 36 / `return-type-mismatch` 12 / `undefined-field` 10）。
  其中 `need-check-nil` 的 **29 条全在 `script/parser/compile.lua`**，形状统一：
  `local child = parseExp()` + `if child then … child.start …`（`parseExp` 是无 `---@return` 注解的递归局部函数）。
- **诊断链**（探针 + 中间码 + 临时打印，均已回退）：
  1. then 分支里 `child` 的 flow 值 = **`never`**（`W:traceRef` 打印 `value=type:never`）⇒ 分支内读值退化成 nil
  2. `child` 的静态值 = `select:nil`：`selHead=fcall selKey=value:1 headReturns=nil selValue=nil`
     ⇒ `List:select(1)` 踩到「空 list ⇒ `NIL`」（`list.lua:128-130`）
  3. 同一个调用点在**不同时机**视图不一致（变量视图 `fun(…):{...} | nil`，调用点 head 视图 `fun(…):nil`）⇒ 与编译早期的缓存有关
  4. 叠加第二层：`Variable.currentValue` 由 Tracer 写入、随 `class.flush` 失效，而 `Walker.started`
     让 `trace()` 直接返回 ⇒ 被清掉的收窄值不会重算，诊断侧读到退化的 `guess`（nil）
- **两处候选**（都按「先量后改」做过，`--test` 全绿，**均 0/0 已回退**）：
  1. Tracer 按 flush 代数重跑 walk（`runtime.traceEpoch` + `Walker.epoch/running` + `getUpvalue` 走 `parent:trace()`）
  2. `Function:addReturnDef/addReturnList` 加 `flushCache()`（返回值集合变了让 `returnsPack` 重算）
- **不闭合点**（写进 change 的 design）：`setCurrentValue` 会把自己登记进 flush 列表，
  于是**同一趟 walk 内**后一次写入触发的 flush 会清掉先前的值，而代数只在 walk 结束时对齐 ⇒
  「被同趟 flush 清掉」与「没被清」不可区分 ⇒ 不会重跑；去掉 `Walker.started` 早退还会暴露
  两处边界（`getUpvalue` 直接 `start` → `stacks` 为空；闭包递归 → C 栈溢出）。
- 结论写台账 **`facts/returns.md` F2**（含下一步：先做个**最小 repro** 钉死
  「调用点 head 的返回类型为什么是 `nil`」——是 `matchedFuncs` 换了实例，还是 `returnsPack`
  在递归求值里被当成 `PROVISIONAL` 后缓存）。

### 2026-09-24（第九轮）：`need-check-nil` 一族的**最小复现**落库（OpenSpec change #9）

- **成果**：把上一轮只能在目标工程 4000 行文件里观察的现象，压成仓库内 30 行的复现：
  - 复现：`test/project/repro/guard-loop-reassign.lua` —— 守卫（`if not exp then return nil end`）
    + `while true do … exp = bin end`（**循环内重赋值**）+ 循环体内读 `exp.start`
  - 对照（都不报）：`guard-loop-noreassign.lua`（循环内不重赋值）、`guard-noloop.lua`（无循环）
    ⇒ 诱因锁定在「循环内重赋值 + 循环体内的读」
  - 复现文件里的误报位置用 `---@diagnostic disable-next-line: need-check-nil` 标注并写明来龙去脉，
    面板保持干净；排查时去掉那行即恢复信号（同形状的对照文件在 `tmp/repro1/annotated.lua` 里留了一份）
- **机制补充**（本轮新查到的两条）：诊断侧读到的是未收窄的 `guess`（union 含 nil），而
  **probe 方式**（不跑诊断 provider）读到的是已收窄值 ⇒ 与 walk 跑过的时机有关；
  另外 `Node.Tracer.Walker` 是 `__getter.walker` 缓存字段，一次 flush 就整个丢掉、下次读时新建
  ⇒ 「flush 后不重算」只在没新建 walker 的路径上成立，解释了两种时机结果不同。
- **顺手清面板**：上一轮清理时新引入的 `script/parser/ast/exp.lua` 的
  `---@cast exp LuaParser.Node.Base` 被面板判成 `cast-type-mismatch` ⇒ 改成
  `---@diagnostic disable-next-line: inject-field`（字段已声明在 `Node.Base`，别名挂不了字段）；
  加上复现文件缺 `@return` 的 7 条 `incomplete-signature-doc` ⇒ 面板 8 → **0**。
- 台账新增 **F19**（含三次实测候选与「下一步」）；目标工程本轮无改动（276 → 276）。

### 2026-09-24（第十轮）：**不要自扫**（规则修正）

- 用户明确：**不要用本仓库 LS 自举扫描**（`--test project.external-diagnostic --test-project=<本仓库>`），
  纯浪费时间——面板（`vscodeOperator_readProblems`）才是判据：规则集不同、结果对不上
  （同一时刻面板 15 条 vs 自举 514 条）。
- 规则已改：`AGENTS.md` 第 0 节第 6 条去掉「自扫作为批量对照」那一条，明确写「**不要自扫**」；
  第 8 节的「清理诊断」同步。
- 本仓库诊断一律读面板；面板存量的**分类结论**记在本节下面的「本仓库问题面板」里，
  下面的历史自扫数字**只作沿革保留**，不再更新、也不再作为判据。

### 2026-09-24（第十一轮）：动态键标记 `unknownkey` 的字段读取（OpenSpec change #11）

- **入口**：目标工程 276 条里逐条看 `undefined-field`（10 条），发现 `service/service.lua:104` 的形状是
  `for cache in pairs(vm.cacheTracker) do if cache.dead then` —— 探针显示循环变量 `cache` 的读值 = `unknownkey` ✗。
- **成因**：`unknownkey`（动态键 `t[expr] = v` 写出来的「结构未知」成员）与 `provisional` 是一对
  「行为像 any、身份独立」的标记（两者的 `onCanCast` / `onCanBeCast` 完全一样），但只有 `provisional`
  挂了「任意字段 → any」的类（`anykv`）⇒ `unknownkey` 的字段读取走空继承表返回 `never`，
  于是「遍历被动态键写过的表」的代码一片 `undefined field`。
- **落地**（1 行）：`script/node/runtime.lua` 给 `UNKNOWNKEY` 也挂 `anykv`
  （与 `ANY` / `UNKNOWN` / `PROVISIONAL` / `TRUTHY` 一致；**不在** `Type:get` 里加特判——那是重复机制）。
- **实测**：目标工程 276 → **274**（移除 2 / 新增 0）：`service.lua:104`（`cache.dead`）与
  `test/parser_test/perform/init.lua:42`（`path:string()`）；`--test` 全绿；面板 0。
- 钉：`test/node/get.lua`（`rt.UNKNOWNKEY:get('anyField')` = `any`；去掉修复立刻退回 `never`）；
  台账新增 **F20**。

### 2026-09-28（第十二轮）：类字段的「读取可见性」与「赋值要求」分开（OpenSpec change #12 `class-field-visibility`）

- **入口**：目标工程 274 条里最后 8 条 `undefined-field`，其中 `plugins/ffi/init.lua:88/348`
  （`self.globalAsts` / `b.globalAsts`）经探针（`--probe-file=plugins/ffi/init.lua`）确认基值是**类**
  `ffi.builder`，而类的字段集里没有 `globalAsts`。
- **成因（两条，同源）**：
  1. `---@class ffi.builder` 在同文件声明两次，第二次绑定的值经 `setmetatable({...})`（**调用返回**）；
     而 `Variable.fields`（类字段的第二条来源）只认「赋值值本身就是表字面量」⇒ 字面量字段进不了类。
  2. 赋值检查把「由绑定值推断出来的字段」当成必填 ⇒ 两次绑定各自绑了一半字段，互相报
     `assign-type-mismatch`（`ffi:85` 早于本轮就存在，`ffi:340` 是被第 1 条修好后**新暴露**的）。
- **语义依据（本仓库自己的语义）**：`---@class X` + `local x = <值>` 的字段来源有两类
  —— `---@field`（声明）与绑定值的字面量（推断）。**读取**要求可见（补上「经调用返回」这条缺口）；
  **赋值**只该按声明 + 继承要求（推断字段是可见性，不是注解要求）。
  目标工程 `assign-type-mismatch` 里对 `hasMarkClass` 的额外宽松也正是这个意思。
- **落地**：
  - `script/node/variable.lua` `Variable.fields`：赋值值是 `call` / `fcall` / `select` 时
    `value:each('table', ...)` 并入其返回的表。
  - `script/feature/diagnostic/providers/assign-type-mismatch.lua`：`variable.classes` 非空
    （`tryBindCat` 的 `addClass` 结果，`---@param` / `---@type` 不填）时，要求表改成
    「各绑定类的 `---@field` + 继承字段」。
- **实测**：目标工程 274 → **270**（移除 4 / 新增 0）：`ffi` 的 2 条 `undefined-field`（88/348）+
  3 条 `assign-type-mismatch`（85 / 340 / `parser/compile.lua:5084` 的 `local state = {...}` →
  `parser.state`）；`--test` 全绿；面板 0。
- **试过未采用**（详见 OpenSpec proposal）：
  1. `Variable.fields` 不限调用、沿 value 链找表 —— 数字一样但 `test/node/variable.lua:234` 挂；
  2. 改 `Type:onCanBeCast` 的类分支（改 cast 语义本体）—— 会波及 144 条 `param-type-mismatch`；
  3. `hasAnyMember` 扩到 `intersection`（放行 `T & (any|nil)`）—— 只压 1 条且语义上 `T & any` = `T`。
- **钉 / 复现**：`test/feature/diagnostic/undefined-field.lua` 末条、
  `test/feature/diagnostic/assign-type-mismatch.lua` 末两条；
  `test/project/repro/{class-table-fields,class-setmetatable,setmetatable-fields}.lua`（0 诊断的控制组）；
  台账新增 `facts/classes.md`（F1 成立、F2 未满足）。
- **本轮新记的未决**：
  - `facts/returns.md` F3：泛型 for 的循环变量在「循环前用宽形参调用过同一个表 + 循环内嵌套 if」
    的读位置上退回**列表值** ⇒ `ret.start` 一族误报（复现 `test/project/repro/ipairs-narrow-field.lua`，
    同族 = `missing-return-value.lua:30/31`、`parser/compile.lua:3451`）。
  - `facts/classes.md` F2：`setmetatable(t, { __index = X })` 的 `MT['__index']` 泛型没绑定
    （值恒为 `T & (any|nil)`）⇒ 目标工程测试里「`---@class B` + 无继承的 `__index` 类」那条
    期望报错的用法，在**默认配置**下不报（仓库配置的面板里仍报）。

### 2026-09-28（第十三轮）：`if` 分支赋值未合并「条件不成立」那条路（受控测量后不采用，OpenSpec change #13）

- **入口**：目标工程剩余 8 条 `undefined-field` 里的 `script/vm/operator.lua:157`：
  `if c.type == 'string' or c.type == 'doc.type.string' then c = vm.declareGlobal(...) end`
  之后 `if c.type == 'doc.type.sign' and c.node ...` 报 `node` 未定义。诊断期打印（已回退）
  显示基值是**类 `vm.global`** —— 分支里那次赋值把循环变量的值（`parser.object`，有 `node`）顶掉了。
- **最小复现**：`test/project/repro/branch-assign-merge.lua`（`if c.a then c = G end` 之后读 `c.a`）。
  成因在 `W:traceIf` 的合并：只并「各分支栈」的值，没有「不走本分支」那条路的值
  ⇒ `if cond then v = X end` 之后 `v` 只剩 `X`。语义上应是 `旧值 | X`。
- **受控测量（基线 270，均不采用已回退）**：
  | 做法 | 目标工程 | 结论 |
  |---|---|---|
  | 合并时补上该路的值，取条件反面收窄（`otherSide`），无则取变量在外层的值 | 270 → **291**（移除 0 / 新增 21） | 目标那条没修掉（该路 `otherSide` 里 `c` 是 `never`），却把 F15 一族解开 |
  | 同上，但该路值优先取外层旧值 | 270 → **309**（移除 1 / 新增 40） | 目标那条修掉了，但把 `has_seen` 一族（`if not has_seen then has_seen = {} end`）放宽回去 |
  | 同上，且只放宽「分支里真正被赋值」的 id（`Stack.assigned`） | 270 → **289**（移除 0 / 新增 19） | 仍净变差 |
- **结论**：这条语义改动本身是对的，但会把 F15（`error` 没有 `never` 返回语义 ⇒ guard 之后
  真的可能走到）一族一起解开；两件事要一起做（F15 的收敛方向当年单独做也是净变差）。
  台账新增 **F21**（含两条下次的入口：`otherSide` 里的 `never` 不健全、节点 `view` 崩过一次）。
- 本轮**没有代码改动**：只落复现文件 + 台账 + 本轮纪要（OpenSpec change #13 以
  `skip_specs: true` 归档）。

### 2026-09-28（第十四轮）：动态键读取的元素推导不掺「恒假」成员（OpenSpec change #14）

- **入口**（用户点出）：`script/core/completion/completion.lua:270` 的
  `text:sub(lines[firstRow], lastOffset)` 报 `Cannot assign integer | nil to parameter integer`
  —— 之前只把它归进「`X | nil → X` 的 50 条」桶里，没逐条诊。
- **成因**：`lines[firstRow]` 的键不可静态解析（`firstRow` 是变量）⇒ 走**动态键**路径
  （`getDynamicKeyValue`）。那条路的基值取的是**槽位**值：
  `parent:getCurrentValue()`（会被 flush 清掉）→ 退回 `parent:getStaticValue()`
  = 未收窄的旧值 `integer[] | nil`（`state` 的守卫收窄没体现在槽位上），
  于是 `Union:get(unknownkey)` 把「基值为 nil」那层 nil 计进了元素类型。
- **落地**（`script/node/variable.lua` `Variable:getDynamicKeyValue` 循环里 1 行 + 小助手）：
  对 `base:simplify()` 的结果先过滤**恒假**成员（`v.truthy == NEVER`，即 `nil`/`false`，
  运行期不可索引）；全滤掉/没滤掉都原样返回。元素类型自身含 nil（`(integer|nil)[]`）不受影响。
- **实测**：目标工程 270 → **260**（移除 10 / 新增 0）：`completion.lua:270`、
  `parser/guide.lua:817`、`vm/compiler.lua:758 / 873 / 1345 / 1378 / 1447 / 1485`、
  `vm/global.lua:74`、`vm/sign.lua:274`。`--test` 全绿；面板 0。
- **试过未采用**：在 `traceRef` 的动态键分支里改用「基值的 flow 值」（给
  `getDynamicKeyValue` 加 `baseOverride` + 用 `nodeID[baseNode]` 找基值 id）——
  动态键子变量是在 `getChild` 里**转发到值链上的变量**，`parent` 不在 flow 里，
  查不到 ⇒ 0/0，回退（详见台账 F22）。
- **台账**：新增 **F22**（含一条要点：这条**没有 harness 回归钉** ——
  `TEST_DIAGNOSTIC` 与节点级构造都不复现同一形状，回归以复现文件 + 目标基线比对为准）。

### 2026-09-28（第十五轮）：字段判等收窄的「另一侧」不按补集排除（OpenSpec change #15）

- **入口**（用户点出）：`script/core/completion/completion.lua:1365` 的
  `vm.getDefs(src.node)` 报 `Cannot assign parser.object | nil to parameter parser.object`，
  且「`src` 被收窄成 `never` 了」。
- **成因**：`insertEnum` 里是一串 `elseif src.type == '...'`。`src : vm.node.object`
  （`= vm.object | vm.global | vm.variable`，其中 `vm.object = parser.object | vm.generic`）。
  **字段判等收窄的「另一侧」**（`src.type ≠ 值`）用了 `narrowed` 的**补集**：
  `type` 是多值 `string` 的成员（`parser.object` / `vm.generic`）被判成「能取到该值」⇒
  从另一侧整块排除 ⇒ 每个 `elseif` 都再丢一批 ⇒ 第 4 个分支里 `src` = `never`
  （`never` 的字段读退回注解并集 ⇒ 带 nil ⇒ 形参误报）。这与 F18（`narrowEqual` 的不等侧）
  是同一条语义，只是没落到**字段**判等上。
- **落地**（`script/node/union.lua` `Union:narrowByField`）：另一侧的成员判定不再整块取补集 ——
  ①「没有该字段」的成员保留（F18 已定）；②「字段是多值（`string`/`any`）」的成员也保留；
  只有「字段恰是该值」（单值且互相可转）的成员才排除。真值测试 `if x.field then` 传进来的
  「比较值」是**字段自己的类型** ⇒ 那种情况仍按 `canEqual` 互补（行为不变）。
- **实测**：目标工程 260 → **259**（移除 1 / 新增 0：`vm/compiler.lua:269`）；
  `--test` 全绿（同步更新 `test/node/narrow.lua` 里两条**记录旧补集行为**的断言）；
  面板 0。
- **试过未采用**：先把真值测试按 `TRUTHY`/`FALSY` 标记 gate —— 探针显示那种情况传进来的是
  `key=uri value=uri kind=union`（字段自己的类型，不是标记）⇒ gate 不生效，260 → 260
  （移除 1 / 新增 1：多出 `parser.guide.lua:488`）。
- **残留（未满足，F24）**：`completion.lua:1365` 的 `never` 修掉了，剩下的误报来自
  **`vm.generic` 没声明 `---@field node`** ⇒ `src.node` = `parser.object | nil`；
  复现 `test/project/repro/union-missing-field.lua`。方向：目标工程补注解
  （目标工程里**没有** `---@class doc.type.array` 这类具体类，`doc.type.array` 只是
  `parser/guide.lua` 表里的运行期 tag ⇒ 「收窄到子类」那条路不适用，已核对）；
  引擎侧则属 **F3**（`Node:narrowByField` 的类/实例版：字段声明比比较值宽时把基值算成
  `never`；当时只落了「传入 value 已是 never 就不收窄」的守卫，完整约束未立）——
  两条 fact 都已互相引用。
- **台账**：新增 **F23**（成立）与 **F24**（未满足）。

### 2026-09-28（第十六轮）：「表值 → 类」的缺字段不算不匹配（OpenSpec change #16）

- **入口**（用户问题）：`completion.lua:1683` 的 `param-type-mismatch`，而上面一行是
  `---@diagnostic disable-next-line: missing-fields`；用户问「上游怎么处理两个诊断报同一位置的优先级」。
- **上游机制（查证）**：
  - **没有**跨诊断的同位置优先级：按位置去重只在单个诊断内部（`script/core/diagnostics/init.lua:117-129`
    的 `mark[result.start]`）；结果汇总（`provider/diagnostic.lua` 的 `mergeDiags`）只拼接；
    禁用按**代码名**匹配（同文件 120 行 `vm.isDiagDisabledAt(uri, start, name)`），所以
    `missing-fields` 的 disable 挡不住 `param-type-mismatch`。
  - 上游这里只出 `missing-fields`，是因为 `Lua.type.checkTableShape` 默认 **false**
    （目标工程 `script/config/template.lua:432`）+ `vm.isSubType` 的门控
    （`script/vm/type.lua:572-581`：child 是 table、parent 非基础类型时直接 `return true`）
    ⇒ param/assign 那两条**不做**表形状检查，形状问题由专门的 `missing-fields` 报。
- **落地**（`script/node/type.lua` `M:onCanBeCast` 的类分支）：表值与该类**有同名交集**、
  又**缺**其它必填字段时判为相容（交集中的字段类型照旧比）；字段齐全的、与该类毫无交集的表
  （`{[1] = ...}` 这类索引构造）走原判据。就地比较不新建节点，并加 `_classCastDepth` 兜底
  （自引用字段否则爆栈）。
- **实测**：目标工程 259 → **220**（移除 23 / 新增 0），包括用户报的 `completion.lua:1683` 与
  `1365`（F24 的目标实例，连带修掉）；`vm/operator.lua` 8 处、`vm/compiler.lua` 3 处的移除行
  **与目标工程自己写的 `disable-next-line: missing-fields` 逐行对上** ⇒ 宽限与目标工程意图一致。
  `--test` 全绿（更新 `test/node/cast_type.lua:81-83`、新增 `test/node/cast_table.lua` 1 组断言）；
  面板 0；复现目录 0 诊断。
- **试过未采用**：① 无限制宽限（259 → 194，但把联合/数组值也放了 ⇒ 丢真检查）；
  ② 临时拼「已出现字段」表再 canCast ⇒ 爆栈（新节点让 cast 缓存失效）；
  ③ 只要求「有缺失」不要求「有交集」⇒ `{ [1] = ... }` 也放行，破 return-type-mismatch 的钉子。
- **台账**：新增 **F25**（成立）；F24 补记「目标实例已被 F25 连带移除」。

### 2026-09-28（第十七轮）：目标工程 `completion.lua` 的 `name` 加内联 cast（目标侧注解）

- **入口**（用户）：`completion.lua:1861` 报 `Cannot assign parser.object | truthy to parameter string`，
  问「是不是得加一下 as 注解」。
- **判断**：是目标工程侧的正解 —— 那两处 `matchKey(source[1], name)` 的 `name` 来自
  `doc.class[1]` 这类 luadoc 构造节点的 `[1]`，注解是 `[integer] parser.object|any`
  （`guide.lua:80`，对所有 parser 对象都太宽），而运行期 `[1]` 是**名字字符串**；
  目标工程自己在 1166 行就有同一写法的先例：`source[1]--[[@as string]]`。
- **排查教训**：诊断的 **range（列）** 才指出出问题的实参 —— 我先按「第一个实参」改，
  结果 220 → 220（移除 2 / 新增 2，只是位置平移）；探针（`--probe-file=… --probe-filter=@1861`）
  显示 `call(...)(string, parser.object | truthy)` ⇒ 真正报的是**第 2 个实参 `name`**
  （用户给的区间 1861:41–45 也是 `name`）。改成 `name--[[@as string]]` 后
  220 → **218**（移除 2 / 新增 0）。
- **落地**：目标工程 `script/core/completion/completion.lua` 1861 / 1884 两处
  `matchKey(source[1], name--[[@as string]])`（该处 `name` 已被 `if name and …` 守卫为真，
  所以断言 `string` 是健全的）。引擎**零改动**。
- **附带**：落 `test/project/repro/inline-cast-index.lua`（内联 cast 挂在索引读取上、
  含条件位置，都是干净的对照组）；台账 `facts/casts.md` 新增 **F2**（含那条「先看列」的教训）。
- 全量 `--test` 绿；面板 0；复现目录 0 诊断；本轮 OpenSpec change 以 `skip_specs: true` 归档。

### 2026-09-29（第十八轮）：`ret.start` 为什么会报 —— 循环变量读值退化的定位（OpenSpec change #18）

- **入口**（用户）：目标工程 `missing-return-value.lua:30` 报 `Undefined field start`，
  问「`any` 取字段为什么会报」。
- **先纠正前提**：provider 检查的是**基值**（不是 `any`）——诊断期打印给出
  `base=parser.object[] | nil exists=false`：基值是 `parser.object[]`（`Array` 不认具名字段
  ⇒ `exists = false` ⇒ 报），而悬浮看到的 `any` 是**读节点自己的值**（tracer 的宽松路径）
  ⇒ 两处用不同路径取值，才有「值是 any 却报未定义」的观感。
- **逐位置探针**（`--probe-file=core/diagnostics/missing-return-value.lua --probe-filter=ret@`）：
  `@25`（声明）= `any`、`@26`（正好是 `vm.countList(ret)` 的实参读）= `any`、
  `@30/@31`（`local rmin, rmax = vm.countList(ret)` 之后的嵌套 if，报错处）= `parser.object[] | nil`、
  第二个循环 `@39/@40` = `never` ⇒ **同一个循环变量在不同读位置取值不同**，
  且是在「调用 + 结果比较」之后退回未收窄的声明类型。
- **归因**：`returns` 声明 `parser.object[]?`，元素是 `parser.object | nil`，`start` 本来就有
  ⇒ 按注解不该报 ⇒ **我们的**缺口（循环变量/元素解析），不是目标工程注解问题。
  两个候选诱因（下一步二分确认）：① `ipairs(<未收窄的 parser.object[] | nil>)` 的元素/泛型 V 退化；
  ② `W:traceLink` 的「间接窄化」→ `W:traceCallEqual` 按形参注解反推实参，把 `ret` 写成
  `parser.object[] | nil`（形参 `list: parser.object[]?`）。
- **本轮无代码改动**：只做定位 + 台账（`facts/returns.md` F3 追加证据与归因）+ 纪要；
  OpenSpec change 以 `skip_specs: true` 归档。全量 `--test` 绿、面板 0。

### 2026-09-29（第十九轮）：二分 `ret.start` 的元凶（OpenSpec change #19，无代码改动）

- **入口**：接第十八轮的两个候选，做受控二分（基线 218）。
- **候选 ②**（`W:traceLink` 的间接窄化 → `W:traceCallEqual`：对结果做比较时按**形参注解**反推实参）
  **就是元凶** ✓：把那段整块停掉 ⇒ `missing-return-value.lua:30/31` 消失；
  但整体 **移除 6 / 新增 7**（净 +1）⇒ **不可整段停**：它同时修掉 `compile.lua:2789`、
  `vm/operator.lua:199/205/223`，并挡住 `cli/doc/export.lua:122`、`newline-call.lua:46/49`
  —— 是**承重**机制。
- **候选 ①**（`ipairs(<未收窄表>)` 的元素解析）**不是**成因：停掉 ② 后复现文件里
  `ret` 各位置都回到 `repro.Obj`。
- **目标侧候选**（实测 218 → 217：移除 2 / 新增 1 ⇒ 未采用，已回退）：
  `vm/function.lua:291` 的 `---@param list parser.object[]?` 太窄 —— 7 个调用点里 6 个传单节点
  （`source.args`、`return` 节点；按目标工程自己的约定「节点 = 带编号子项」），
  只有 `function.lua:203` 传真数组。放宽成 `parser.object | parser.object[] | nil` 后
  30/31 消失，但本体 `local lastArg = list[#list]` 读值变宽、`lastArg.type == 'call'` 的收窄没生效
  ⇒ `function.lua:319` 新增一条。**要两处一起改**（参数注解 + 本体元素读），
  否则先把「字段判等收窄没作用在索引读值上」那个缺口修掉。
- **归因更新**：F3 不再是「循环变量的元素解析」单一成因，而是**目标工程形参注解太窄 +
  参数反推按形参注解写回变量**两者叠加（反推本身是承重机制）。
- 本轮无代码改动：二分补丁与目标工程改动均已回退，目标基线 218（0/0）；`--test` 全绿、面板 0。

### 2026-09-29（第二十轮）：目标工程 `countList` 注解 + 元素读两处一起改（OpenSpec change #20）

- **接第十九轮**（用户选了「目标侧两处一起改」）：
  1. `script/vm/function.lua:291`：`---@param list parser.object[]?` →
     `parser.object | parser.object[] | nil`（7 个调用点里 6 个传单节点：`source.args`、`return` 节点）；
  2. `script/vm/function.lua:300`：`local lastArg = list[#list]` →
     `local lastArg = list[#list]--[[@as parser.object?]]`
     （参数放宽后元素读是并集；断言回节点，`?` 保住原来的 `if not lastArg` 判空）。
- **实测**：目标工程 **218 → 216（移除 2 / 新增 0）**：
  `core/diagnostics/missing-return-value.lua:30/31` 消失，且不再冒出上一轮试出的
  `function.lua:319`；本轮两条一起改 218 → 216 ✓（只改注解那步是 -2/+1）。
- 全量 `--test` 绿（本仓库零改动）、面板 0；新基线存 `tmp/20-base-final.txt`（216）。
- **余下的引擎侧候选**（本轮用目标侧 cast 绕过，仍记台账）：
  ① 「字段判等收窄」作用在索引读出来的值上不生效（`list[#list]` 后 `lastArg.type == 'call'`
  没能收窄并集；其中「字段不存在 ⇒ 读值 never」被判成「可能相等」也是原因之一）；
  ② 「参数反推写回变量」是否该只作用于该次读取（整段停是净变差）。

### 2026-09-29（第二十一轮）：`---@noreturn` 落地（OpenSpec change #21 `noreturn-narrowing`）

- **入口**：用户报 `script/json-edit.lua:405` 的 `return-type-mismatch` 问「是不是判太严」。
  先做语义判断 → **注解没错，是我们漏了「永不正常返回的调用终止分支」这条语义**：
  守卫 `if not i then decode_error(...) end` 之后 `statusPos` 仍带 `nil`（`decode_error` 是
  `error(...)` 的包装），写进表字段后与 `---@return {… f: integer …}` 冲突。
  插桩 `Node.Table:onCanBeCast` 打出的失败键是 **`f`**（`act` 带 nil、`exp=integer`）；
  合并没丢字段（`addChilds` 打出的键集 `{d,s,v,f}` 齐全）。
- **落地**（三处）：
  1. `---@noreturn`：**不注册 cat parser**（未注册 subtype 的 cat 就是普通 `Cat`，
     与 `---@async` 同路），coder 在 `getCatGroup` 里按 `subtype` 认 → `setNoReturn()`；
  2. 推断：`Node.Function:isNoReturn()` 看**自身 flow 末位 unit** 是否是对 noreturn 的调用
     （`ls.node.tailCallNoReturn`，walker 与推断共用同一份判定；记忆 + 环保护）；
     flow 由 `finishTracer(funcKey)` 发射 `setFlowTracer` 挂到函数节点上；
  3. 收窄：`W:traceIfChild` 里 `traceBlock` 之后，末位 unit 是 noreturn 调用 → `terminated`；
     判据收严（未知被调用者、多目标里有任一能返回 → 不终止）。
- **实测**：目标工程 **216 → 199（移除 17 / 新增 0）**（`tmp/cmp-01.txt`），
  含 `json-edit.lua:405`、`json.lua`/`jsonc.lua` 各 4 条 `param-type-mismatch`、
  `tools/lua51.lua:170/204/205/206`（= F15 的老证据，那个 open 条目本轮关闭）。
  比 proposal 预估的 12 条多 5 条（`parser/lines.lua`、`proto/converter.lua`、`text-merger.lua`、
  `parser/compile.lua:3368`）。
- **试过未采用**：`Node.FCall` 值位置给 `never`（216 → 199 不变、耗时 9.74s → 10.12s，+3.9%，回退）；
  复用 meta 里既有的 `---@throw`（DSL 形式带条件语义，会把 `assert(v)` 之后误判为不可达）。
- 全量 `--test` 绿、`tools.facts` 绿、本仓库面板 0（面板里 2 条 `doc-field-no-class` 是
  `---@field` 位置写错，已移进类注释块）。台账：`narrowing.md` F26 新增、F15 关闭，
  另记 `view.md` V1（诊断消息里因 `checkSkip` 判环把字段藏成 `...`，本轮不动实现）。
- **顺带确认**：`[Intersection] values cycle detected` 那条日志改动前后都出现 1 次（既存噪声）。

### 2026-09-29（第二十二轮）：`compile.lua:459` 的 `nestOffset` —— 收窄值被 flush 清掉后按需重算（OpenSpec change #22 `narrow-flush-rewalk`）

- **入口**：用户报 `script/parser/compile.lua:459`「Cannot assign `integer | nil` to parameter `integer`」，
  说 `nestOffset` 上面判过空。**语义判断：代码本身没问题**（`if nestOffset and nestOffset < finishOffset then`
  的守卫成立），是我们的读值问题。
- **定位**（探针 + 两处插桩）：
  - 探针 `--probe-file=parser/compile.lua --probe-filter=var:nestOffset`：该读点 view = **integer**；
  - 插桩 `param-type-mismatch`：`rawKind=variable tracer=true cv=nil value=select view=integer | nil`
    —— 有 tracer，但 `getCurrentValue()` 为 nil，`.value` 退化成静态值（`sfind` 那句被编译成 `rt.select(call,1)`）；
  - 插桩 `W:traceRef`：walker 确实算出过 `integer` 并写回过 ⇒ **收窄值后来被清掉了**。
- **根因**：`Node.Variable.currentValue` 是 getter 字段，`class.flush` 会清它；而 `W:start` 的 `started`
  让 walker 只走一次 ⇒ flush 之后不重算。台账 `narrowing.md` F27（与 F19 同根因）。
- **规模**：同插桩统计 —— 199 条里 `param-type-mismatch` 有 **15 条**属于这一类。
- **四次候选实测**（前三次 + 在 `value` getter 里按需重走均 `C stack overflow`，细节在 F27；
  关键教训：在 getter 里重走会把**求值环**重新喂活，`skipping 1981 levels`）。
- **落地**：触发点移到**诊断 pass 边界**（`ls.feature.diagnostic(uri)` 拿到 vfile 后遍历 `coder.map`
  的 tracer 逐个 `Node.Tracer:restart()`，每个 tracer 每 pass 至多一次）+ `W:start` 的 `walking` 护栏
  + `xpcall` 异常清理 + `hasWalker` 标记（不为没用过的 tracer 建对象）。
  回归测试：`test/node/tracer.lua` 两组（flush 后 `restart` 恢复收窄 / 不 `restart` 退化成 `integer | nil`）。
- **数字**：目标工程 **199 → 156（移除 36 / 新增 1）**，比预估的 15 条多 21 条 ——
  **F19 的 `child.*` 一族（29 条 need-check-nil）也一并消失**，F19 关闭；
  新增的那 1 条是 `compile.lua:3375:42` 的 `undefined-field`
  （`child and child.finish` —— 值位置 `and` 右操作数拿不到左侧收窄，F4 残留；净 −35）。
  **说明**：本轮当时的记账写成「新增 0」，是统计比对输出时正则漏了缩进行的 `+` 行；
  2026-09-30 复核 `tmp/cmp-final3.txt` 更正为「新增 1」（`cmp-01`（#21）与 `cmp-not-unit2`（#23）复核无误）。
  扫描耗时 10.3s → 10.56s（无回归）；全量 `--test` 绿、`tools.facts` 绿、面板 0。
- 余下的同形家族（`op.add<...>`/模板串味的 66 条）另论，未在本轮范围。

### 2026-09-30（第二十三轮）：值位置 `not` 的子树从没被走（OpenSpec change #23 `tracer-not-unit`）

- **入口**：用户报 `script/plugins/astHelper.lua:72`「Cannot assign `parser.object | nil` to parameter `parser.object`」，
  同样是「上面判过 arg 了还有 nil」。**语义判断：代码没问题**。
- **定位**（探针 + 插桩）：
  - 探针细查两个读点：返回值读 `var:arg@72:61-72:63` 的 `currentValue = parser.object` ✓，
    实参读 `var:arg@72:44-72:46` 的 `currentValue = nil`、`staticValue = parser.object | nil` ✗；
  - 插桩 `W:traceRef`：整轮**一次都没**以该别名进入 ⇒ 该 ref 压根没被走；
  - `--probe-flow` 看到 flow 形状：`{'if', {'return', {'condition', ref arg@71}, {'not', {'not', {refs...}, {call...}}}}}` ——
    实参 ref 嵌在 `'not'` 里，而 `W:traceUnit` **没有 `'not'` 分支**（只有 `and`/`or`）。
- **修法**：把 `W:traceUnit` 的 `and`/`or` 分支扩成 `and`/`or`/`not`（只遍历子树让内部 ref 拿到
  `currentValue`，不做真值收窄）。与上一轮 F27 区分：那是「算过被 flush 清掉」，这是「压根没算」。
- **数字**：目标工程 **156 → 154（移除 2 / 新增 0）**：`plugins/astHelper.lua:72` 与
  `core/diagnostics/undefined-doc-name.lua:26`；扫描耗时 10.41s（无回归）。
  回归测试 `test/node/tracer.lua`（撤掉修法立刻红：`expected: integer, actual: integer | nil`）。
- 全量 `--test` 绿、`tools.facts` 绿、面板 0；台账 `narrowing.md` F4 更新（值位置 `not` 子树已走）。

### 2026-09-30（第二十四轮）：面板残留 `compile.lua:3043` 的定位与**复现手段**（OpenSpec 未开轮，无代码改动）

- **入口**：用户刷新面板后 `compile.lua:3043` 仍在（问「是不是我粘贴错了」）。
  **不是粘贴问题**：面板 LS 确实在跑 HEAD 代码（面板里有 #22 新增的 `compile.lua:3375:undefined-field`、
  没有 #23 修掉的 `astHelper.lua:72`），而它仍报 `compile.lua:3043/3044`（`if child then … child.start`）。
- **两侧对比**：
  - 批量 harness（全新一次性分析）**不复现**：默认配置、载入目标工程 `.luarc.json`（`Lua 5.5`）、
    甚至「`flushCacheNow` + 第二趟」都是 154 条、没有 3043/3044。
  - 面板与批量 harness 的其它差异：面板忽略 `/meta`、`/3rd`、`/libs`（harness 仍载 456 个文件），
    且面板是**增量逐文件**分析、会话里有大量 flush。
- **复现手段（本轮主要产出，实测）**：在 pass 边界除 `tracer:restart()` 外，
  **把「本次 walk 写过的收窄节点」也 flush 掉**（`W:markNarrowed` 记录 + `rt:lockCache/unlockCache`
  一次 flush 批次）⇒ 批量 harness 立刻精确复现面板那批：**156 → 193（移除 3 / 新增 32）**，
  新增的 32 条正是面板的 `compile.lua:1290/1387/1407/3043/3044/…`。
- **定位结论（2026-09-30 续）**：不是「重走写不回」单点问题，而是 **F2（错值掩盖）+ flush（暴露）**：
  1. 插桩 `W:traceVar`/`W:traceRef`：每次 walk 里 `local child` 的静态值都是 **`nil`**（F2，
     `parseExp()` 是无注解递归局部函数）⇒ `if child then` 分支判死 ⇒ 分支内读点被写成 **`never`**；
     `never` 不含 nil ⇒ `need-check-nil` 不报 ⇒ 批量 harness「看起来已修好」；
  2. 插桩 `need-check-nil`：真实 flush 把 `never` 冲掉 ⇒ 读值退回 `parser.object | nil` ⇒ 报错
     （强制 flush 场景实测 `cv=nil value=nil`）。
- **两条改法实测后否决**（都已回退）：`restart` 里顺手 flush 收窄节点（强制 flush 场景 156→193
  = 精确复现面板那批；普通过程 154→174）；walk 内写入 `skipFlush`（154→174，移除 10 / 新增 25，
  且把 #21/#22 修好的族带回来 ⇒ `setCurrentValue` 的 flush 是承重的）。
- 本轮**无代码改动**（回退后工作区干净）；台账 `returns.md` F2 追加完整链条 + 两条实测 + 下一步入口、
  `narrowing.md` F27 追加「面板残留 + 复现手段」；change `narrow-rewalk-restore` 归档（`skip_specs`）。
  下一步：修 F2 —— 从「`getStaticValue()` 为什么给出真 nil」入手，验收指标 =
  强制 flush 场景 193 → 154、面板重启 LS 后 `compile.lua:3043/3044` 消失。

### 2026-09-30（第二十四轮·续）：用调试器在活 LS 里定位 `Select.value` 的 stale nil

- **手段**：attach `🍄attach`（`127.0.0.1:11466`，sourceMaps 把 `script/*` 映射到本仓库）。
  对面确实是**本仓库的 4.0 构建**（`ls.env.ROOT_PATH = d:\github\vscode-lua-4\server`），
  服务的正是目标工程（`file:///d%3A/github/vscode-lua/server`，name=server）⇒ 面板那批就是它产的。
  主线程断点有效（先在 `event-loop.lua:30` 验证）。**关键坑**：`vfile.diagnostic` 按
  `calculated && version == vfile.version` 命中缓存 ⇒ 不 `calculated = false` 就根本不会跑 provider
  （第一次「断点不命中」就是这么来的）。
- **活进程实测**：
  - LS 缓存里那份 `compile.lua` 结果 **30 条含 `3043/3044`**；强制 `calculated=false` 重算后 **63 条不含**
    （need-check-nil 变成 3411/3417/…）⇒ 「首趟分析的残缺结果被缓存」。
  - 落盘探针（`Select.value` 取到 nil 时写栈）给出三条同形栈：
    `undefined-field provider → vfile:getNode → Variable.value → tracer:trace()
     → traceIf/traceIfChild/traceCondition/traceConditionUnit/traceEqual/traceByValue
     → isMultiValue/finalValue → Select.value`
    ⇒ **第一次读它的是诊断 pass 里的 tracer walk**（不是 coder 期），此刻返回集合还空 ⇒ `nil` 被缓存。
  - 活状态：`local:child@3033 => { parent: { [1]: nil } }`、`select#1@3033 => nil`，
    同一时刻函数 `retList=[1,1]`、`returnsPack` 视图完整 ⇒ 是「早期 nil 被缓存」，不是函数没返回值。
- **依赖边现状**（代码坐标）：`select.lua:53-54` 有 `head:addRef(self)`（call→select ✓）、
  `fcall.lua:125-126` 有 `head/args:addRef(self)`（head 变量/实参→call ✓），
  但**函数节点没有出边**：`matchedFuncs` 不登记 `f:addRef(call)`、`addReturnList` 只 insert 不 flush
  ⇒「返回集合补齐」传不到 call/select。
- **失效为什么难做**（本续实测）：单独 `addReturnList → flushCache()` = 批量 **0/0**（不炸也没用）；
  一旦登记 `f:addRef(call)` 再清（eager 或只 `class.flush`）⇒ **147k 层爆栈**（`intersection.lua:19`，
  在 `undefined-field` provider 里）。机制修正：**不是「缺缓存所以不收敛」**（首次求值同样无缓存却收敛），
  而是**事后清缓存会新建等价节点、身份型环保护失效**，叠加「每条 `return` 都触发、与别的文件求值交错」
  ⇒ 整片图的记忆被反复抹掉 ⇒ 发散（先例：`classes.md` F25「试过 #2」）。
- **候选与决定**：
  - **A（窄、安全，用户暂不采用，仅记账）**：`ls.scope.onDidLoad` 那次刷新前清 `calculated`，
    让索引就绪后的重算覆盖首趟残缺结果（实测重算不再出 3043/3044）。
  - **B（正、难）**：让函数→call/select 的失效不破坏交集收敛（打标记 + 静默期重算；或提前 `addReturnList`）。
  - **C（目标侧）**：给无注解递归函数补 `---@return`（注意别引入新诊断）。
- 本轮**无代码改动**：调试探针（`select.lua` 的落盘 traceback、`need-check-nil.lua` 的 f2 日志）
  均已 `git checkout` 撤掉；探针产物（`log/f2-*.txt` 1838 个、`log/select-stale-*.txt` 3 个）**已于第二十八轮清理**，
  结论全部留在台账 `returns.md` F2，不再需要原始落盘。
  台账 `returns.md` F2 已补「调试图定位 + 依赖边现状 + 失效难做的机制 + A/B/C 候选」；`tools.facts` 绿。

### 2026-09-30（第二十五轮）：统一求值上下文与失效时机（OpenSpec change #25 `eval-context-unify`，分 4 步落地）

- **动因**：定位 F2 / F27 时反复撞在「**求值期发生失效** ⇒ 节点换身份 ⇒ 基于身份的环保护失效」
  （实测 147k 层爆栈，`classes.md` F25 是同一现象的前例）。所以先把地基（求值上下文 + 失效时机）统一。
- **第 1 步（ctx + 入口锁，零行为变化）**：`runtime` 新增按**协程隔离**的求值上下文栈
  `enterEval/exitEval/evalContext/withEval`（以 `coroutine.running()` 为键的弱键表 —— LS 的 task 会交错，
  单一栈会弹错协程的 ctx）；最外层 `enterEval` 同时 `lockCache()`、`exitEval` 同时 `unlockCache()`
  ⇒「求值期不失效 + 静默点批量 flush」一步到位。`Node.ResolveContext` 扩 `inProgress`。
  诊断按文件入口接 `withEval`（注意 `withEval` 与闭包都要标 `---@async`）。
- **第 2 步（状态入 ctx）**：**2a 不做** —— `union/table/variable` 的 `visited` 是**每次遍历**的环保护，
  接 ambient 会让同一次求值里第二个独立遍历吞掉合法的重复访问（`union:each/every` 的 `visited` 还是公开 API 参数）
  ⇒ per-traversal 去重由各自内部维护。**2b 已做** —— `intersection` 的 `buildingValues`/`buildingHasGeneric`
  /`taskDepths`/`depth`（**结构签名键**）从模块全局搬进 `ctx.intersection`（`Node.Intersection.EvalState`），
  无 ctx 退回模块级；顺带消掉「异常中途逃逸 ⇒ 模块级残留 `true` ⇒ 同签名求值永远返回 `{}`」的坏状态。
  **结构键不能换成身份键**（身份随节点重建失效）。
- **第 3 步（占位入 ctx）**：`Node.Variable.__getter.value`（全仓库唯一把占位写进缓存字段的地方）
  改为 `ctx.inProgress[self]`，重入时 `return placeholder, false`（**占位不缓存**）；
  无 ctx 退回旧写法。`rt.PROVISIONAL` 作为类型/识别标记全保留。
- **第 4 步（防回归）**：`flushCacheNow` 加 test 断言「`cacheLocked > 0` 不得旁路失效」——
  全量测试与目标工程扫描**零命中**（说明不变量在当前代码里成立）；
  新增 `test/node/eval-context.lua`（ctx 嵌套可见 / 异常出栈 / 失效推迟到出栈后生效）。
- **数字**：每步后目标工程 **154（removed 2 / added 0，与改前一致）**、全量 `--test` 绿、面板 0；
  `[Intersection] values cycle detected` 日志 2 → 2；耗时 A/B 基线 10.26s → 第 1 步 9.88s（无回归）。
  **F2/F27 族未顺带消失**（符合预期：那两条的 stale 值是 `Select.value`/`FCall.returns`，不在 `Variable.value`）。
- 台账：新增 `facts/eval-context.md`（E1 求值期不失效 / E2 per-eval 与 per-traversal 分开 + 结构键 /
  E3 占位只放 ctx / E4 面板缓存的跨文件陷阱），与 `returns.md` F2、`classes.md` F25 交叉引用。

### 2026-09-30（第二十六轮）：F2 依赖边方案在新地基上重试 —— 仍爆栈，归因修正为「深度爆炸」（OpenSpec change #26，无代码改动）

- **动机**：`eval-context-unify`（#25）把「求值期不失效」与 `intersection` 的**结构签名键环保护**落地后，
  值得重放 #24 炸掉的那版 F2 修法（`FCall.matchedFuncs` 登记 `f:addRef(self)` +
  `Function:addReturnList → flushCache()`），验证「清缓存 ⇒ 节点重建 ⇒ 身份键失效」这个旧归因。
- **结果**：**仍 147014 层爆栈**（`script\class.lua:593 → intersection.lua:154 buildValues →
  intersection.lua:254/270 → intersection.lua:382 onCanCast → node.canCast`，起点 `undefined-field provider`）。
- **归因修正**（已写进 `facts/returns.md` F2）：这不是签名环 —— **结构键也拦不住**，因为
  `buildValues` 每层都经 `rt.intersection(parts)` **新建交集节点**、签名各不相同 ⇒ 没有"同签名再次进入"；
  而 `values` getter 里的 `enterDepth` + `DEPTH_LIMIT = 64` **没有拦住这条路径**
  ⇒ 待查：这条链是否都在计数内、`taskDepths` 的 task 键在递归里是否稳定。
- **结论**：**F2 的依赖边方案在「深度爆炸」修掉之前都不可能采用**；下一条入口二选一：
  ① 查 `DEPTH_LIMIT` 为何没生效；② 目标侧 C 方案（给无注解递归函数补 `---@return`）。
- 实验已回退；目标工程仍 **154**（0/0）、全量 `--test` 绿、面板 0（本轮无代码改动）。

### 2026-09-30（第二十七轮）：`visited` 传递的审计与同形样板收敛（OpenSpec change #27 `simplify-dedup`）

- **动机**：引入求值上下文（#25）后，回头审计 30 处 `visited` 站点，看哪些「自己传 visited」可以去掉。
- **审计结论（逐处看过）**：
  - **per-eval（跨节点互递归）**：`resolveGeneric` 家族（`param_of:41`、`select:102`、`spread:137`、
    `table:578`、`tuple:197`、`union:372`）**已经是 `ctx.visited`** ✓ 无需再改；
  - **per-traversal（每次遍历）**：`simplify` ×6、`isTableLike` ×3、`each/every/findValue` ×3 ⇒
    **不能去掉**（共用会吞掉同一次求值里第二个独立遍历的合法重复访问，`facts/eval-context.md` E2）；
  - **各自的局部图去重**：`runtime-helper:9`、`variable:1103/1269/1320`、`union:124` ⇒ 作用域自足；
  - **渲染/调试专用**：`table:706-734`（viewer）、`view.lua`、`tools/inspect.lua` ⇒ 另一套机制。
  ⇒ 「以前独立的 visited 传递」绝大部分**是必要的**；唯一可整理的是 6 处**完全同形**的 `simplify` 覆盖体。
- **落地**：`script/utility.lua` 新增 `ls.util.simplify(node, visited)`（「沿 `.value` 链委派 + visited 防环」
  的唯一实现，与既有 `ls.util.visited` 配对；注释里标明是 **per-traversal** 语义、不要换成 ctx）；
  **共 11 处**完全同形的 `simplify` 覆盖体各收敛成一行：`param_of` / `select` / `spread` / `subtract` /
  `ternary` / `variable`（第一轮）+ `call` / `fcall` / `field` / `index` / `list`（第二轮，第一轮漏了这 5 处）；
  另把 2 处「线程式手写守卫」换成 `ls.util.visited`（`union:isTableLike`、`variable:hasAssignedField`，
  与同族实现保持一致）。**不动基类** `Node:simplify`（默认 `return self`，改成"沿 value 委派"会改变
  `Node.Field` 等依赖默认的类）。
  其余手写 `visited`（`class.lua` 的按名去重、`completion/string.lua` 的别名链、`node.lua` 的链式循环、
  `runtime-helper.lua` 的队列遍历、`variable.lua:1103/1261` 的局部递归、`union.lua:124` 的集合去重）
  **形态不同、作用域自足，不收编**（收编只会加间接层）。
- **数字**：两轮合计 `14 files changed, 31 insertions(+), 106 deletions(-)`（净 **-75 行**）；
  目标工程 **154（removed 2 / added 0）**、全量 `--test` 绿、面板 0（零行为变化）。

### 2026-09-30（第二十八轮）：求值入口收口 —— 跳转类入口接 `withEval`（OpenSpec change `eval-context-entries`）

- **动机**：#25 只把求值期包在三处（按文件诊断的 task body、hover、completion），跳转类入口
  （definition / references / implementation）**未包** —— 它们的 provider 会读 `vm:getNode` /
  `variable:getEquivalentLocations` / `node.value`（即一定触发求值），求值中途登记的失效会让节点换身份，
  身份型环保护随之失效（先例：F2 的 147k 层递归）。不补齐时「求值期不失效」这条在跳转请求上不成立。
- **落地**：三个 capability 文件在**调用点**各包一层 `scope.rt:withEval(...)`
  （`---@async` 贴调用、闭包不换行、结果经闭包外 `local results` 带出），共 15 insertions / 3 deletions。
  包装位置定在 capability 调用点，**不下沉到 `ls.feature.*`**：下沉会让测试与内部调用路径也隐含
  「求值期」语义，且与已落地三处写法不一致。
- **让出安全性（单独核对）**：入口内 `ls.scope.waitReady` 会经 `ls.await.yield` 让出，
  而 `resume` 用 `presume(co)` 回到**同一协程**（`script/tools/await.lua:58`）⇒ `exitEval` 能拿到同一把栈，
  锁不会因让出而泄漏（这是「包在调用点」成立的前提）。
- **数字**：目标工程 **154 → 154（移除 0 / 新增 0）**（批量扫描走诊断 provider、不经过这三个入口，
  故期望与实测均为 0/0）；全量 `--test` 绿（`[Intersection] values cycle detected: 2` 与基线一致）；面板 0。
- **收尾清理（无代码改动）**：删掉 `log/f2-*.txt` + `log/select-stale-*.txt`（1841 个探针落盘）与
  `tmp/scan-*.txt` 中 44 个旧基线，**只保留当前基线 `tmp/scan-154.txt`**（后续轮次比对仍要用）。

### 2026-09-30（第二十九轮）：F2 爆栈的真正归属 —— 护栏装错了层，落地 `canCast` 深度上限（OpenSpec change `f2-depth-limit`）

- **动机**：F2 的依赖边修法两次实测都在 **147014 层**爆栈，归因是「深度爆炸」；但 `intersection` 明明有
  `enterDepth` + `DEPTH_LIMIT = 64`。要查的是「它为什么没拦住」。
- **取证（三轮临时插桩，事后全部 `git checkout` 撤掉）**：先重放 change #24 的依赖边补丁复现爆栈
  （`class.lua:593 stack overflow`），再读数：`values` getter 的**嵌套**最大值 `maxNesting=9`、
  `intersection` 构造嵌套 `maxInitNesting=1`、守卫计数 `maxD=19`、`bailDepth=0`、
  `states=0 / tasks=0 / rts=1`。
  - 三个候选中**排除**「状态分片（跨 runtime/ctx）」（`states=0`、`rts=1`）与「任务键分片」（`tasks=0`），
    **坐实 M3：加深的链根本不走那两个 getter** —— 失控在 `Node:canCast` 的递归
    （`canCast ↔ onCanCast/onCanBeCast`；`logOverflow` 落盘的 traceback 里
    `node.lua:261 ↔ union.lua:55 ↔ table.lua:405 ↔ node.lua:267`，`skipping 8833 / 9989 / 11982 levels`）。
  - 为什么剪不掉：`castCache` 的环保护键是**身份路径** `{self, other}`，而这条链**每层都新建节点**
    （`buildValues → rt.intersection(parts)`）⇒ 身份永不重复。
- **落地**：`script/node/node.lua` 加 `CAST_DEPTH_LIMIT = 64`（`M:canCast` 改深度包装、
  原实现挪到模块级 `castImpl`；超限按 unknown 宽松 `true` 放行，复用 `castCache` 命中 `'unknown'` 的既有语义）；
  `runtime.lua` 加 `Runtime.castDepth`，并在 `flushCacheNow` / `reset` 一并清掉（异常穿出不留「永久宽松」）。
- **数字**：**仅护栏** 目标工程 154 → 154（移除 0 / 新增 0，零行为变化）；
  **护栏 + 重放 F2 依赖边补丁（仅实验，不落地）** 154 → **149**（移除 5 / 新增 0）且**不再爆栈**
  ⇒ F2 的依赖边方案从「不可采用」变为**可采用**（另开一轮带面板验证）。全量 `--test` 绿、面板 0。
- **台账**：`casts.md` 新增 F3（机制 + 数字 + 试过未采用）；`returns.md` F2 补「前置障碍已解除」。

### 2026-10-08（第三十轮）：F2 依赖边落地（OpenSpec change `f2-dependency-edge`）

- **背景**：上一轮查明 147k 爆栈是 `canCast` 护栏缺失（已修），F2 的依赖边方案从「不可采用」变「可采用」。
  本轮把那条边补上：`script/node/fcall.lua` 的 `matchedFuncs` 里 `f:addRef(self)`（函数 → 调用反向依赖）
  + `script/node/function.lua` 的 `addReturnList → flushCache()`（返回集合变化 ⇒ 重算）。
- **踩坑（重要，已写进台账）**：第一次落地时我在 `Runtime:flushCacheNow` 里顺手清了 `castDepth`（想兜异常泄漏），
  结果**护栏形同不存在** —— 依赖边让失效在递归**中途**频繁发生，一清计数就归零，
  立刻复现 `intersection.lua:151` 栈溢出。去掉该行即恢复。
  ⇒ 计数只在 **pass 边界**复位（`ls.feature.diagnostic` 入口 + `Runtime:reset`），绝不在失效点清。
- **数字**：目标工程 **154 → 149（移除 5 / 新增 0）**；移除的正是**同族**：
  `compile.lua:3365(x2) / 3375 / 3411 / 3417`（`child` / `exp` 的 `need-check-nil` / `undefined-field`，
  与面板的 `3043/3044` 同形 —— 同源于「早期空返回集合被缓存」）。
  全量 `--test` 绿、`tools.facts` 绿、本仓库面板 0。
- **面板侧已确认（2026-10-08 用户确认）**：目标工程面板里的 `compile.lua:3043/3044` 一族**不再报**
  ⇒ F2 **已满足**（批量 + 面板两侧都成立）；`narrowing.md` F27 记「该残留由 F2 解释，
  不需要再改『重走』」。
- **台账**：`returns.md` F2 记「依赖边已落地 + 数字 + 面板待确认」；`casts.md` F3 补「失效点不得清计数」的坑。

### 2026-10-08（第三十一轮）：`param-type-mismatch` 分诊 + 落地「`X | any` 等价于 any」（OpenSpec change `any-member-relaxation`）

- **动机**：分诊参数类型不匹配 88 条（先按文件/消息形状分组：`vm/compiler.lua` 13、
  `vm/sign.lua` 12、`provider/provider.lua` 9、`vm/type.lua` 7 …，再取代表点做最小复现）。
- **发现（引擎内部不一致）**：同一声明 `---@field [integer] Node|any` 的两种用法结果不同 ——
  **赋给** `string` 不报、**传给** `string` 参数却报。原因是**赋值**检查早就有 `hasAnyMember`
  规则（`assign-type-mismatch.lua` 注释写明「`X | any` 等价于 any」），而**参数/返回值**检查没有。
- **排除的诱因**：把 `Runtime` 的 `ANY.truthy` preset 从 `TRUTHY` 改成 `ANY`，只把消息文字从
  `parser.object | truthy` 变成 `parser.object | any`，**误报仍在**（拦路成员是具体类，不是 `truthy`）
  ⇒ 该实验已回退。
- **落地**：`script/feature/diagnostic/define.lua` 新增共享判定 `hasAnyMember`；
  `assign-type-mismatch.lua` 改用它（行为不变）、`param-type-mismatch.lua` 的 `canAssign`
  与 `return-type-mismatch.lua` 的返回值循环各补一处放宽；两处测试各加「带 any 不报 + 不带 any 必报」成对两例。
- **数字**：仅 param 放宽 **154 → 133（移除 21）**；param + return **154 → 130（移除 24 / 新增 0）**
  （24 里含上一轮 F2 依赖边的 5 条）。全量 `--test` 绿、`tools.facts` 绿、本仓库面板 0。
  剩余 130：`param-type-mismatch` 72 / `assign-type-mismatch` 48 / `return-type-mismatch` 5 /
  `undefined-field` 3 / `need-check-nil` 2。
- **分诊其余家族的判定**（新台账 `facts/type-check.md` T2）：`set.extends` 一族约 20 条属
  **目标侧注解不一致**（字段 `parser.object[]|parser.object` 被传给只收单节点的参数，批量清可一次消掉）；
  其余以目标侧注解偏松为主（`parser.object` 的「一把抓」字段），按目标自己的注解判定成立，
  **不硬改引擎迎合**。

### 2026-10-08（第三十二轮，目标侧）：清 `extends` 一族（21 条）——声明改单节点 + 三处内联 cast

- **族**：`parser.object` 的 `extends` 字段被声明成 `parser.object[]|parser.object`（目标工程 `guide.lua`），
  于是所有「把 `X.extends` 当单个节点用」的调用点都按联合判 ⇒ 21 条
  （`vm.compileNode(X.extends)` ×13、`containsGenericName(field/arg.extends)` ×3、
  `vm.getGeneric(set.extends)` ×2、`operator.extends` ×2、`guide.eachSourceType(field.extends)` ×1）。
- **语义核查**：目标自己只在 `doc.class` 里把 `extends` 当名单
  （`luadoc.lua` 的 `result.extends[#result.extends+1] = extend`），其余（`doc.alias` / `doc.type.field` /
  函数 arg / `@operator`）都是单个类型节点（`vm/operator.lua` 里也有同义注释）；名单消费方用
  `ipairs(set.extends)`，而 `parser.object` 自带 `---@field [integer] parser.object|any`，不受影响。
- **实验（一行声明）**：改 `parser.object`（单节点）⇒ 移除 21 / **新增 1**（`compiler.lua:346` 的返回表：
  `extends = vm.cloneObject(...)` 产出 `vm.object`（含 `vm.generic`），装不进 `parser.object` 字段）；
  改 `vm.object` ⇒ **移除 18 / 新增 0** ⇒ 采用。
- **落地（目标工程 3 文件 6 行）**：`guide.lua` 的字段声明 → `vm.object`；
  `compiler.lua`（2 处）与 `sign.lua`（1 处）加 `X.extends--[[@as parser.object]]`（内联 cast 是注释，
  零运行时影响，目标工程自己也在用这个惯用法）。
- **数字**：目标工程 **130 → 109（移除 21 / 新增 0）**，基线存 `tmp/scan-109.txt`。
- **过程教训（记下避免重犯）**：用 PowerShell 改目标工程文件时，`Get-Content -Raw` 在中文 Windows 上
  按 GBK 解码无 BOM 的 UTF-8 文件 ⇒ **整文件中文注释变乱码**（已 `git checkout` 回退重做）；
  目标侧改文件一律用编辑工具，不要用 PowerShell 读写（另：`Set-Content -Encoding UTF8` 会加 BOM）。

### 2026-10-08（第三十三轮，目标侧）：清 `uri | nil` 一族（9 条）——folder 作用域用子类给必有 uri

- **族**：`scope.lua` 的 `---@field uri? uri` 是给 override / fallback 作用域用的（它们确实没有 uri），
  但 `scope.folders` / `workspace.folders` 里全是 folder 作用域（只有 `createFolder` 会建、且必然设 uri）
  ⇒ `for _, scp in ipairs(folders)` 里 `scp.uri` 一律带 nil，报 9 条
  （`furi.decode(scp.uri)` / `ws.isReady(scp.uri)` 一族）。
- **落地**（目标工程 2 文件 12 行）：新增 `---@class scope.folder: scope` + `---@field uri uri`；
  `m.folders`（含 `workspace.m.folders`）改 `scope.folder[]`；`createFolder` 返回 `scope.folder`
  （函数尾 `return scope--[[@as scope.folder]]`，内联 cast 对 **return** 检查有效）。
  顺带修正两处被暴露的注解不符：`scope._links` 声明 `table<uri, boolean>` → `table<uri, true>`
  （实际只写 `true`/nil）；`mt:eachLink` 的返回 `fun(): uri` → `next` 的真实形状
  `fun(t: table<uri, true>, i?: uri): uri?`（该方法在目标里无调用方）。
- **数字**（逐步）：只加子类 ⇒ 109 → 106（移除 6 / **新增 3**：`createScope 'folder'` 赋值 + 两处注解不符）；
  补掉那 3 条 ⇒ **109 → 103（移除 6 / 新增 0）**，基线 `tmp/scan-104.txt`（内容为 103 条）。
- **残留 5 条属引擎侧**：全是 F4「值位置 `and`/`or` 右操作数拿不到左侧收窄」
  （`libUri and furi.decode(libUri)`、`uri and ('%08x'):format(...)` 等），下一轮做引擎修法。

### 2026-10-10（第三十四轮，引擎侧）：F4 值位置 `and`/`or` 收窄的第一次尝试 —— 净变差，回退

- **目标**：`narrowing.md` F4 的最后一块 —— 值位置 `and`/`or` 的**右操作数拿不到左侧收窄**
  （目标工程残留 5 条：`libUri and furi.decode(libUri)`、`uri and ('%08x'):format(...)` 等）。
- **做法（尝试 A）**：值位置 `and`/`or` 不再平铺走子树，而是**套一层临时栈**后复用条件位置的
  `traceAnd`/`traceOr`（左侧收窄垫给右操作数继承），出栈即丢、不外传。
- **实测**：目标工程 **103 → 99（移除 8 / 新增 4）** ⇒ 净变差。
  新增的 4 条揭示**收窄不只落在栈里**：
  `completion.lua:1365`（`src.node or {}` ⇒ `src.node` 报 `undefined-field`）、
  `compile.lua:3697`（`lastValue and lastValue.finish or lastVar.finish` ⇒ `need-check-nil`）、
  `compiler.lua:1651`（`doc.extends.types or {}` ⇒ `undefined-field`）、
  `sign.lua:110`（`object.pattern and ... or n[1]` ⇒ `string | number` 传给 `string`）。
  共同点：操作数是**字段读取** ⇒ 假值侧收窄沿 `parentMap` 上行（基变量被收窄）、
  或被 `traceRef` 的 `setCurrentValue` 按收窄后的值写回读点。
- **处置**：按纪律回退（**无代码改动**，目标工程回到 103），把上面这组数字与四个实例写进
  `facts/narrowing.md` F4 —— 避免下次重走同一条「复用条件位置走法」的路。
- **下一步入口**（写进 F4）：只给「右操作数的读点」垫环境（左侧仍按旧法平铺追踪）；
  或先定位那两个持久副作用的入口再定收窄范围。

### 2026-10-10（第三十五轮，引擎侧）：F4 变体 B —— 安全但无效，回退（收窄按 read-site id 键）

- **做法（变体 B）**：值位置 `and`/`or` 仍平铺追踪（左侧与其余部分不变），只在走**右操作数**前
  把左侧收窄按**值**算好垫进一层临时栈；不调用条件位置的 `traceConditionUnit`（避开上一轮那批持久副作用），
  且只采纳**可靠事实**（`and` 为真 ⇒ 两侧为真；`or` 为假 ⇒ 两侧为假；反向不出事实 —— 否则
  `(A and B) or (C …)` 会把 `C` 里的基值凭空收成 nil，实测新增 5 条）。
- **实测**：目标工程 **103 → 103（移除 0 / 新增 0）**，即**安全但无效**；最小用例
  `---@param x string?  …  return x and f(x)` 仍报 `param-type-mismatch`。
- **根因（临时日志实测）**：垫值确实写进了栈（`[F4seed] id=x@7:18 narrowed=string`），
  但**右操作数的读点是另一个 read-site id**（`id` 按「名字@行:列」编码）⇒ 按 id 键的收窄到不了右侧读点。
  要做这条修法得另加一套**按变量（节点）键**的临时收窄通道（右操作数的读点在 `traceRef` 里先查它、
  再回退 `getStaticValue`）。
- **处置**：回退（**无代码改动**），两条尝试（A：移除 8 / 新增 4；B：0/0 但 0 移除）与根因写进
  `facts/narrowing.md` F4 —— 下一次直接按「按变量键的通道」设计，不再在按 id 键的收窄栈上打转。

### 2026-10-10（第三十六轮，引擎侧）：F4 基础值短路收窄落地（OpenSpec change `short-circuit-variable-narrowing`）

- 用户选定 `workspace/require-path.lua:81` 的 `libUri and furi.decode(libUri)`，确认是误报后要求修引擎。
- 机制：右侧临时环境按变量身份（masterVariable 或本身）键，左侧只按旧法遍历，复用当次 ref 返回值；不调用条件收窄、不向基变量反推、不写共享收窄栈。
- 完整方案实测 **103 → 99（移除 5 / 新增 1）**，新增仍是 `parser/compile.lua:3697`；去掉普通临时栈、避免重复 traceRef、跳过无变化结果、同步临时 id 均无效，未采用。
- 采用基础值范围（string/number/boolean/nil 及别名）：**103 → 100（移除 3 / 新增 0）**，本例及 `workspace.lua:196`、`provider.lua:1565` 消失；类/表与动态键留待独立排查。
- 回归：`test/feature/diagnostic/param-type-mismatch.lua` 新增 8 个短路用例，`test/node/tracer.lua` 新增不同 read-site id 的 and/or 与退出恢复两例；全量 `--test` 绿，既有 Intersection 环日志仍在、求值溢出 0。
- 基线：`tmp/short-circuit-before.txt`（103），`tmp/short-circuit-after.txt`（100）；事实记录在 `facts/narrowing.md` F4。

### 2026-10-10：短路类/表完整落地，联合体成员快照

- 对 compile.lua:3697 的 collect/apply 取证确认当次收窄没有 nil；联合体 rawNodes 携带可变包装，后续重新展开回染。节点回归以人工构造包装成员验证修复前 `string | truthy` → `truthy | nil`，复制已解析成员则稳定。
- `collectLogicValues` 对 union 结果按 narrowed.values 副本重建，取消基础值限定，恢复类/表右侧收窄；不改 Union 全局行为。**100 → 98（移除 2 / 新增 0）**，相对原始 **103 → 98（移除 5 / 新增 0）**。
- 新增节点快照回归与循环/类字段诊断用例；全量 --test 绿，既有 Intersection 环日志不变、求值溢出 0；调试会话已停止，临时取证只在 tmp/。

### 2026-10-10：下一批数组到整数索引泛型表转换

- 上轮已归档提交 0c4f37c50；本轮 change array-index-table-cast。
- utility.lua:713 的 any[] → table<integer, any> 符合数组整数键语义，确认误报。裸结构节点测试已绿，泛型参数诊断最小例失败；根因为 Node.Call 无目标侧 onCanBeCast。
- 在 Node.Call 增加复杂实例目标转换委托 other:canCast(self.value)，不改 Array/Table，不改目标注解。
- **98 → 97（移除 1 / 新增 0）**；新增 3 个诊断正负向用例、裸结构与泛型别名节点回归，全量 --test 绿，求值溢出 0。事实见 type-check.md T5。

### 2026-10-10：批扫求值边界与真实诊断对齐（在飞）

- 数组转换上轮已归档提交 6b30a516c。当前 change assignment-key-guard-narrowing。
- main.lua:41 的 if key 内方法调用：面板 0、独立 probe string、批扫报 nil；取证批扫读时 currentValue 已清，restart 后 string。coder 没漏编译，真实诊断 task 已 withEval，批扫直接调用缺失边界。
- 用户确认仅在批扫调用点补齐 withEval。**97 → 127 条，差分打印移除 3 / 新增 17**；总数与差分不对应仍待核查。main.lua、luadoc.lua、library.lua 三处旧误报消失；新增有真实问题（global.lua:276 缺 name 判空），也有守卫已成立却仍报的候选误报，分诊未完成，不能宣称收尾。
- 新增赋值键方法链正负向测试绿，全量 --test 绿，求值溢出 0。取证日志仅在 tmp/，临时 provider 插桩已撤。下一步查新基线重复 key 与求值期内 guard 事实丢失。见 facts/eval-context.md E5。

### 2026-10-10：求值锁内当前值写入与基线计数收口

- 核实重复明细：97 条/65 处 → 127 条/79 处，8 个 assign 坐标各重复 5 → 7 条；差分之前是原始条数与唯一键混用。批扫现显示唯一位置 + 原始条数，基线明细不删。
- 节点最小例确认锁内 setCurrentValue 写 string 后仍读旧 string | nil。只清本变量 value 缓存，普通失效级联仍延迟；两次写 string/nil 与既有延迟测试绿。
- 锁定基线 **127 → 117（移除 10 / 新增 0）**；相对原始无锁按位置 **65 → 69（移除 4 / 新增 8，原始 117 条）**。剩余 8 个 parser 字段候选误报留下一批，不回退正确调用边界。
- global.lua:276 的真实 nil 风险仍漏报，最小未初始化局部的分支赋值例也漏报；属于已知无初值 local 未发 NIL，不能把它消失记成修复。已列 eval-context E5 反例，用户同意本轮收口不扩大。

## 本仓库问题面板（2026-09）

### 2026-10-10：短路完整方案重新分诊

- 用户明确：合理副作用允许；诊断数量只筛查，不能凭新增数回退。已写入本文件「遇到诊断时的处理顺序」。
- 重放完整方案 **100 → 99（移除 2 / 新增 1）**。两个移除点有短路守卫，语义合理；新增 `parser/compile.lua:3697:34` 是受保护的 lastValue 读点，确属误报，不是 lastVar 的真实 nil 风险。
- 探针确认左右 lastValue 均为 `parser.object | truthy | nil`，flow 使用同一逻辑 id。最小循环抽取与类短路成对测试在完整方案绿，尚未复现工程层误报；先 simplify 再收窄无效，不能据此断言缓存根因。
- 本轮完整方案保持为实验，恢复基础值实现，保留无守卫类字段访问诊断断言。证据与下一步记录在 facts/narrowing.md F4；既有 OpenSpec 变更追加分诊任务，未归档。



**「处理本仓库诊断」= 用 MCP 工具读本仓库的问题面板内容**：`vscodeOperator_readProblems`
（`workspacePath` 传本仓库路径；`minSeverity=information`，只看 error / warning / information，
**hint 一概不管**），以面板里实际显示的条目为准，
注意工作区里同时开着目标工程，面板里会混进目标工程的条目 —— 用
`pathGlob = 'd:/github/vscode-lua-4/server/**'` 过滤出本仓库的。
逐条判断「代码/注解写错」还是「LS 误报」。

注意：本仓库的问题面板由**扩展自带的 LS**（可能与当前工作区源码版本不同）产生，
其规则集未必等于本仓库 `script/feature/diagnostic/` 里的那套，
所以面板里可能出现本仓库 LS 现在不报、或反之的条目。**以面板为准**（用户就是这么定义的），
判断某条该不该报时按本仓库自己的语义来定，不要拿别的实现当判据。

**不要自扫**（2026-09-24 用户明确）：下面的 `--test project.external-diagnostic --test-project=<本仓库>`
一律不跑，规则集不同、结果对不上，纯浪费时间。
- 面板存量（2026-09-28 复查，清完 #6/#7/#9/#12 四轮后）：**0 条**（`information` 及以上）
- 历史沿革（均已弃用，仅备查）：自举扫描首次可用时 3847 → 1340 → 508 → 502 条
- 关键修复（都是本仓库自身缺能力或缺注解，不是代码写错）：
  - `Variable:onView` 缺失：诊断消息里 view 到变量节点会抛 `Cannot view node of kind variable`
    （整轮扫描中断，典型是 `return s` 的 return-type-mismatch）。
  - `undefined-doc-name` 判定只按 `type` 节点处理，遇到 `falsy` / `truly`（运行时是 union）直接抛错。
  - `Union:onCanBeCast` 会把 `type` 节点经过 `.value` 退化成「继承链合并表」，表与类之间不可转，
    于是「子类实例传给可选参数（`Node?`）」误报（`Node.Value` / `Node.Variable` 那两族，约 460 处）。
  - `test.lua` 的 `---@class Test` 缺 `---@field scope Scope`：`test.scope.rt` 于是落成一坨裸字段表，
    `rt.value` / `rt.field` / `rt:reset()` 等全部按 undefined-field 报（约 2500 处）。
- 剩余大头：`Class 'X'` / `New 'X'` 的实参字面量被解析成类 X（本应是字面量 `'X'`），
  cast 到形参时误报 param-type-mismatch（384 处，占 param-type-mismatch 一半以上）。

### 问题面板已清条目

- `script/node/tracer.lua` seed 分支：`self.map`（`table<string, Node.Variable>`）取出的值
  直接 `---@cast ... Node.Tracer` 是非法转换（Variable 与 Tracer 无继承关系）。
  改为先经 `---@type table<string, Node>` 的视图取一次，再 cast 到 `Node.Tracer`。
- `script/node/variable.lua`：`setCurrentValue` 的形参放宽为 `Node?`
  （tracer 在查不到值时写入 nil 表示「清除收窄值」，同时触发 flushCache）。
- 2026-12-05：裸表绑定类实例的直接读取已补 `@field` 字段定义跳转回归并通过；继承覆盖、方法及泛型记录来源仍按各自待处理条目核对。
- 2026-12-05：补全修复直接表字面量、嵌套字段写入表及空白点号后带后续 token 的候选；接收者查找尝试对象末端附近偏移，字段名兜底枚举局部初始化器和静态字段写入表。
- 2026-12-05：补全补齐函数字面量、局部函数内局部表及独立字段写入候选；可见局部收集扩展到 return function 与 local-function block，静态字段兜底只枚举 assign 目标并按声明身份隔离 do 块。
- 2026-12-05：核对嵌套 do 同名局部遮蔽，内层候选只保留内层声明，不重复外层同名候选；现有 completion 回归通过。
- 2026-12-05：completion 增加基础关键字前缀和 `showWord=Enable` 的 Text 上下文词 provider；关键字仅在非空前缀提供，Text 按当前文档词过滤并保留 textEdit。
- 2026-12-05：字段补全按接收者字段签名区分 Function/Method；点号字段函数和冒号方法分别返回 `name()` 标签及对应 kind，普通字段仍保持 Field。
- 2026-12-05：hover 核对字符串拼接和连续 return：拼接读值为 `string`，连续 return 的局部读取为 `1`；旧 `"12"` 与 `1 | nil` 展示保留为差异，不改 VM 求值。
- 2026-12-05：一次迁入 10 条 include hover 回归：table.remove/move、math.max 两例、pcall 三槽、xpcall 一槽、coroutine.wrap 首槽及 os.date("*t") 均按现行值通过。旧标准库预期保留夹具，不据旧引擎输出改 VM。
- 2026-12-05：批量核对 10 条重载与联合 hover：多行 union 按现行字符串字面量展示，truly 重载保留 `truly`/`truly | never`，assert 多返回三槽实测均为 `any`。
- 2026-12-05：批量核对10条低成本 hover：nil、{}、单字段表、0xff、字符串字面量、unknown、类、别名和 string|integer 均按现行展示通过；保留三字段记录等复杂旧差异。
- 2026-12-05：一次迁入50条基础 hover 回归并逐项对账；除法、比较、长度保留宽类型，字符串拼接保留string，函数声明修正局部/全局身份；定向与全量通过。
- 2026-12-05：继续批量迁入 hover 注解、继承类、函数签名、返回槽、泛型与重载回归；一行注解未附着的用例改为标准多行格式，定向套件通过。
- 2026-12-05：再批量迁入50条基础 hover 回归，覆盖基础类型、表、记录、元组、类继承、别名、签名、泛型、重载和多返回；标准多行注解和现行宽类型通过定向与全量测试。
- 2026-12-05：修复 D5 方法声明与跨快照库字段的 deprecated 读点；声明目标不再重复报告，字段来源按非当前快照且分组精确匹配。
- 2026-12-05：解除 B2：诊断文件与工作区调度脱离旧 vfile，改按 Document URI、快照版本、scope URIs/documents 刷新并推送；push 回归接入 feature 主入口。
- 2026-12-05：D5 完成跨快照库字段与全限定方法声明弃用：include 字段和 `DeprecatedMeta.init` 均精确报告，声明位置不重复；剩余字段赋值和真实 meta 壳待验。
- 2026-12-05：修复多索引表赋给目标时未判定冲突的问题；整数键对 string 值、字符串键对 integer 值的明确不相容由共享 canCast 报告。
- 2026-12-06：继承字段独立表达式补齐跳转回归，子类实例读父类字段可定位父类声明；覆盖与多继承差异仍另列。
- 2026-12-06：修复简单表成员别名引用与实现：alias=t 后 alias.x 与 t.x 共同归并到原字段声明/写入位置；嵌套与跨文件别名仍待。
- 2026-12-06：按用户确认，动态字符串键的表构造值未静态提供必需记录字段时由共享 canCast 判为不相容；可选字段、混合已知字段和未知 table 形状仍保守处理。
- 2026-12-06：行尾 `---@type` 绑定到上一行局部并补 hover 回归；下一行局部现行被绑定效果影响为 boolean，旧 y any 差异保留。
- 2026-12-06：Lua 5.5 重载 named varargs 修复为由重载形参合成元素联合；named args 包现为 number|string，三槽重载值按候选合并。
- 2026-12-06：下一批 hover 已迁入动态数字键、多字段表、私有字段继承、具名 vararg、三字段结构和行尾注解现行展示回归。
- 2026-12-06：修复类悬浮私有字段泄漏，getClassFieldViews 按 cat-visibility 过滤 private；protected/public 保留。
- 2026-12-06：修复类悬浮泄漏 private 字段：getClassFieldViews 按 cat-visibility 过滤 private，protected/public 保留。
- 2026-12-06：hover 接入 cat-see-name 类声明视图；类名可复用 getClassFieldViews，别名和跨文件 see 另列。
- 2026-12-06：递归类字段与嵌套具名方法跳转回归通过，新入口可定位递归 next 字段和方法声明。
- 2026-12-06：迁入 coder/common 基础批次到 vm/evaluation：全局嵌套字段、可选别名、记录、数组、元组、索引表及异步函数形状通过新 VM。
- 2026-12-06：函数式 `__index` 的误报和表式 `__index` 的漏报经通用重载筛选及记录索引交集修复；分层 VM、悬浮与诊断回归通过。
