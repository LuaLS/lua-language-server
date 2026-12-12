# LuaLS 4.0 迁移交接

> 旧测试迁移已收尾。本文保留各轮交接时的现场、验证与决定，不作为当前待办；现行入口见[文档地图](../README.md)。

## 当时状态（2026-12-11）

- 常规 LSP 已启动，部分补全、悬浮、跳转和诊断 feature 已接入；当前协议回归见 `test/lsp`。该套件尚未覆盖完整诊断发布流程。
- `Feature.Diagnostic` 已有诊断 provider 与 `textDocument/publishDiagnostics` 通道；`VM.Graph.bindingDiagnostics` 尚未接入 feature 诊断消费。
- 迁移进度以[重构任务清单](../../../openspec/changes/rewrite-ast-vm/tasks.md)及[迁移阻碍台账](migration-blockers.md)为准。下方带日期的交接描述保留其记录时点，不作为当前状态。

## 最后一轮交接

- 当前分支 `rewrite-ast-vm` 的 LuaDoc 补全旧例已完成对账。连续调用中的普通和限定类型名已由现行套件精确验证唯一 `id` Property；顶层隐式变参候选的差异也已按确认方案迁移。含内层引号的重载已验证枚举插入保留原值，普通字段、冒号和显式 `self` 调用分别只提供匹配的回调候选。
- 下方的暂停点与旧计数仅供历史对照，不再作为继续迁移的入口。字符串补全的四条带内层引号旧例和三个 `@enum(key)` 旧例已迁入活动套件；后者复用普通联合别名，精确验证枚举成员及参数位置，按主人确认保留现行普通候选。

## 此前交接（历史对照）

### 恢复入口

- 主人要求尽可能完成 `test/parser`、`test/coder`、`test/node`、`test/feature` 的旧测试迁移；只在实质设计、语义冲突或成本明显超预期时询问，其余持续迁移、验证并分阶段提交。不推进其他 OpenSpec 任务，不把当前进度称为全部迁完。
- 当前分支 `explore/coder-flow-graph`；编写交接前最新功能提交为 `07ec9abdb`，工作区干净。提交是否推送未核实。
- 当时正在逐例对账旧 LuaDoc 补全测试（可在 `f4e732ad7` 查阅 `test/feature/completion/luadoc.lua`）与[新补全测试](../../../test/feature/completion-vm.lua)。前者仍有 20 个未标记迁移的活跃 `TEST_COMPLETION` 调用；这不是全部目录或全部迁移工作的剩余数量。
- 旧测试的普通期望列表是精确匹配；`include = true` 是包含，`care` 先按指定条件过滤，`(nil)` 是无候选，`(EXISTS)` 只要求存在。不要把过滤后的存在性断言扩大成未被旧例要求的行为。

### 恢复时先讨论：连续调用的旧候选

以下两个旧例未迁移，也没有得到主人对处理方式的决定；上一次提问后主人要求整理交接文件，不代表选择任何方案：

```lua
---@class A
---@overload fun(x: {id: string})
---@generic T
---@param t `T`
---@return T
local function new(t) end
new 'A' { <??> }
```

- 旧例要求表内精确出现 `id` Property，另一例使用限定类型名 `namespace.A`。当前首例实测只有局部变量 `new` 候选，没有 `id`；失败的临时断言已移除，旧例保留。
- 解析器将末行构造为连续两次调用：表是第一次调用返回值的实参，而 `id` 来自第一次调用的重载参数。是否保留当前语义并记录旧差异，或讨论恢复旧候选的通用机制，需主人决定；不要把前一次调用的重载直接套给后一次调用，也不要按函数名特判。
- 另一个独立差异：类型化数组的嵌套表中，旧例过滤后要求 `...` Variable 候选，当前实测没有。失败的临时断言已移除，原例保留；不要在连续调用的问题中同时向主人提问。
- 旧 LuaDoc 的部分重载例在字符串字面量中包含内层引号；主人此前确认这些引号属于实际值，不能按旧行为剥除或将其当成普通字符串旧例已迁移。

### 本轮已完成

| 提交 | 内容 |
| --- | --- |
| `539e3a20b` | 恢复子类绑定表上的继承方法补全，覆盖子类重写、重载、局部绑定、声明冲突及跨文件更新。 |
| `6b8c6080d` | 按主人确认恢复两个表实参位置的旧无候选行为，并保留合法位置候选。 |
| `a14ee5188` | 迁移别名重载回调首、第二分支。 |
| `222bc852f` | 按主人确认基础类型及字面量读取同名可见类声明和继承链，不改变基础类型身份；普通表实际字段优先、缺失字段采用声明。覆盖可见性、定义来源及快照失效。 |
| `f68046452`、`ac7e0f8b6` | 迁移限定类名、数字索引及嵌套回调内局部变量旧例。 |
| `e272e1aef` | 按主人确认，类声明绑定上的纯函数字段注解在冒号补全时恢复单个 Field 候选；普通实例与实际方法写入保持原行为。 |
| `a01eb166b`、`bd1692371`、`599b20312`、`09cf35c8a` | 迁移表实参数量、公开字段、`@see`、局部及全局重载、字符串成员、类表构造与数字别名注释旧例。公开字段旧例不验证私有字段是否隐藏。 |
| `07ec9abdb` | 按主人确认，类型化具名表字段值仅提供类型化回调骨架；覆盖空值、值前缀、字符串键与调用实参表。普通回调实参保留通用片段；为此前精确表构造测试隔离共享全局环境。 |

设计决定及逐项进度记录在[重构设计](../../../openspec/changes/rewrite-ast-vm/design.md)和[任务清单](../../../openspec/changes/rewrite-ast-vm/tasks.md)。用户确认决策后须主动写入 Git 管理的相关文档。

### 验证与边界

- `bin\lua-language-server.exe --test feature` 在 `07ec9abdb` 提交前通过；本轮各批 `feature.completion-vm` 定向测试通过。旧例未由旧入口运行，须逐项对账到活动套件。
- 完整 feature 套件曾因先前测试留下共享全局 `M`，使空表精确候选比隔离运行多一项；已在相关裸环境测试中重绑 `_ENV`，复跑完整 feature 通过。不要只根据单套通过就断言精确候选在完整套件中稳定。
- 本轮涉及的 `script/feature/completion.lua`、新旧补全测试在 VS Code 问题面板的 error、warning、information 复查为 0；全工作区还有既有问题，包括 `script/feature/helper.lua` 的既有警告，未扩大范围处理。
- 标准库单测用 `test/include.lua` 的 `--!include` 声明夹具；测试进程不并发，纯 Lua 改动不重编译。目标工程新语义诊断入口未接通，基线不可测，不拿旧引擎输出代替。
- 只操作当前工作区，不删除含未迁例或探针的旧文件；源码和文档保持 UTF-8 无 BOM、CRLF，非空文件结尾恰好一个 CRLF。已验证阶段自行提交，标题 `【AI】<type>(<scope>): <中文说明>`，提交尾部加 `Co-authored-by: Copilot <223556219+Copilot@users.noreply.github.com>`。
- 对主人称“主人”、句尾加“喵”；提问一次一个，提供最小 `lua` 围栏示例、操作和各选项的范围、复杂度与风险。

## 上一轮交接（2026-12-10）

- 多路径别名条件重绑已按主人确认的精度修复；读回归结果为 `string | 1`，并验证普通字段写入、同一对象重新引入和多目标赋值顺序。范围见[重构设计](../../../openspec/changes/rewrite-ast-vm/design.md)及 [casts 事实 F7](../../skills/luals-server-dev/references/facts/casts.md)。
- 继续按[迁移阻碍台账](migration-blockers.md)和[重构任务清单](../../../openspec/changes/rewrite-ast-vm/tasks.md)逐例对账。回调骨架特殊签名、cast 目标、枚举、LuaDoc、definition 和 diagnostic 剩余旧例不因本项完成而视为迁完。
- 字符串枚举补全新增字面量联合索引键在点号/方括号赋值中的回归，`feature.completion-vm` 通过；测试夹具拆分为独立快照后原 provider 即通过，无生产逻辑改动。枚举其余上下文仍待逐例核对。
- 多行字面量别名的类方法重载枚举已由 `feature.completion-vm` 覆盖，替代旧 `luadoc.lua` 中已过时的跳过项。
- LuaDoc 补全新增 `@type` 类名与别名名前缀回归，`feature.completion-vm` 通过；LuaDoc 字段名及其他上下文仍未逐例迁完。
- 又补点号限定 `@type` 类名候选和替换范围回归，`feature.completion-vm` 通过。
- 再补 `@type` 联合注解末段的前缀与替换范围回归，`feature.completion-vm` 通过。
- `@cast` 局部变量空前缀/前缀与 `iolib` 表构造字段旧项已由现行回归覆盖；`test/include.lua` 提供最小 `iolib` 声明，不依赖真实标准库快照。
- 主人确认 `table<string, V>` 中从初始化器得出的已知键继续作为 `Field` 候选，不恢复旧 `Enum` 分类；`completion-vm.lua` 已补候选及 kind 回归。
- 主人确认全局函数签名补全通用生成；`xpcall` 真实 meta 签名、用户函数重载及 `callSnippet=Disable` 回归已加入，`feature.completion-vm` 通过；VM 按读点查询全局签名，不按函数名特判。
- completion 字段与全局候选已补 VM 类型 `detail` 和源注释原文 `documentation`；真实 `utf8.charpattern` meta、用户字段和全局注释回归已加入。按主人确认，当前原样显示源文件注释，不在 feature 层解析或改写 meta 指令；待标准库 meta 预处理提供实际说明正文后再展示生成结果。
- LuaDoc 带引号的字面量字符串字段先前未进入 VM 具名字段枚举；现已只放行可求值为字符串常量的索引键，动态/非字符串索引仍不枚举。普通字段与带引号字段的 detail、源注释及 `.` 转 `[]` 编辑均由 `completion-vm` 覆盖；旧字段/global skip 已迁移，旧字段 description 代码块按确认保留为展示差异。
- 主人确认跨行 LuaDoc 字符串联合成员可带行尾说明；参数签名保留其来源类型 AST，枚举候选按对应字面量显示说明。parser、VM evaluation、completion-vm 与 completion 测试均通过，旧枚举注释和标准库枚举 skip 已迁移。
- 局部变量候选现通过来源 provider 合并变量声明与 VM 类型（类/别名）声明的原始 LuaDoc；`completion-vm` 验证 `detail=C` 与两类 documentation 均出现，旧变量 description skip 已迁移。
- typed callback Function 候选现以 Markdown Lua 代码块展示无占位符的函数骨架，参数及变参名称与插入片段一致；精确 documentation 回归已通过，旧回调 description skip 已迁移。
- 主人确认 `require` 模块名补全不要求复刻旧 `count=9`。旧 `completion/custom.lua` 实际未加载；已用真实 meta 中的 `ModName` 自定义段在 `feature.completion-vm` 验证前缀、空前缀、无匹配及编辑范围。测试过滤器现在会拒绝只加载了父入口的请求，详见[迁移阻碍台账](migration-blockers.md)。
- Lua 5.5 解析和绑定补齐前置属性范围、显式全局前后的局部绑定与同名全局函数声明；`_ENV` 重绑下的见证类型由 VM 回归验收。补全 postfix 和诊断拉取旧例现由 `feature.completion-postfix`、`feature.diagnostic.pull` 实际加载。
- 普通行注释折叠标记已迁入 `feature.completion-vm`；带声明类型的表构造键跳转已迁入 `feature.definition.types`，复用补全的赋值目标查询。旧 LuaDoc 的五条泛型迭代器成员例已由同一跳转套件覆盖。
- 主人确认 `then .. end` 保留旧缩进体验，仅影响补全；已迁入关键字与函数骨架片段回归，并修复裸 `function` 在文件末尾时的快照恢复，具名函数值仍按名称位置跳转。
- 空 LuaDoc 注释的函数文档骨架已迁入 `feature.completion-vm`；主人确认返回默认值使用 VM 合并类型，不复刻旧第一条返回语句的结果。
- 按主人确认恢复普通回调 `fun` 前缀下的 `function ()` 通用 snippet；`feature.completion-vm` 覆盖类型化骨架、关键字、通用片段及联合签名去重，并确认类字段重载仍只给匹配的类型化候选，不额外给通用片段或关键字。其他特殊签名仍待逐例核对。

## 上一轮交接（2026-12-08，仅供对照）

### 恢复入口

- 分支 `explore/coder-flow-graph`；交接前最新功能和测试提交 `4a0e93cfa`。交接前 `git status --short` 为空；本地提交是否已推送未核实。
- 主人要求“把阻碍全部解决，不懂的问我”，当前明确暂停到今天结束。恢复后继续迁移 `test/parser`、`test/coder`、`test/node`、`test/feature`，不推进其他 OpenSpec 工作；实质设计冲突或成本超预期先询问。具体状态以 [迁移阻碍台账](migration-blockers.md)、[重构任务清单](../../../openspec/changes/rewrite-ast-vm/tasks.md) 和活动测试为准，不能宣称全部迁完或阻碍全解决。
- 先读 [协作指南](../../../AGENTS.md)、[诊断工作流程](../diagnostic-workflow.md)和 [luals-server-dev](../../skills/luals-server-dev/SKILL.md)；改收窄或诊断前读相应事实台账。常规 LSP 启动尚未接入新引擎，目标工程语义诊断基线不可测，不用旧引擎结果替代。

### 恢复时先处理：多路径别名条件重绑

主人尚未决定该处的精度方案；提问后主人要求交接并结束今天工作，不代表批准任何选项。示例：

```lua
local first = { value = 1 }
local second = { value = 2 }
local alias = first
if condition then alias = second end
---@cast alias.value string
if other then alias = first end
return alias.value
```

- `test/vm/narrowing.lua` 已记录实测：当前返回 `string | 1 | 2`；按路径关联，`2` 不可达，精确结果应为 `string | 1`。回归当前锁定实测值，不把它当作用户认可的最终语义。
- 待主人选择：精确追踪路径与对象身份关联（涉及 VM 流分析，范围大、复杂度高，性能和回归风险较高），或保留保守联合（范围小、风险低，但类型过宽），或指定其他范围。用户问问题时正文先给最小 `lua` 示例，再用选择控件问一个问题并说明各选项成本。
- `script/vm/field.lua` 的相关写入匹配、`script/vm/flow-read.lua` 的可达来源是排查入口；不要把已实现的相同来源必经转换误当成跨重绑路径关联。见 [casts 事实 F7](../../skills/luals-server-dev/references/facts/casts.md) 和 [迁移阻碍台账](migration-blockers.md)。

### 本轮完成

- `3e1da2711`、`67bdb4af9`、`477684481`、`69b3edb4f`、`41fab1f00`：真实标准库枚举、变参类型及重载方法枚举回归；主人确认字符串值内的引号保留。
- `7e8593117`、`c883a7a6e`、`75c156998`：多路径表别名字段写入、同来源必经转换与可空转换回归；条件重绑差异另由 `4a0e93cfa` 记录，尚未定案。
- `4bc1e9ffb`、`5d3c9d742`、`1878e5d2b`：转换目标混合索引和普通索引接收者字段补全，含嵌套接收者回归。
- `df29c70d7`、`8ea03f706`：特殊字段点号补全转方括号；主人确认冒号触发隐藏无法直接调用的字段，覆盖关键字、Lua 版本及 Unicode 配置。
- `625deeb09`、`a6ae9ff5f`、`49e7db6ab`、`759f8dcf1`：共享全局词、空前缀、字段/关键字编辑范围及环境隔离回归。没有有效读点且存在隐式环境重绑时，保守跳过共享全局候选。
- `53da80454`：局部环境多分支重绑保留赋值注解，逐条检查来源的 `undefined-env-child`；见 [绑定诊断事实 F13](../../skills/luals-server-dev/references/facts/binding-diagnostics.md)。

### 剩余范围与验证

- `7.4c-CALLBACK-SNIPPET`、`7.4c-CAST-TARGET`、`7.4c-ENUM`、`7.4c-LUADOC`、definition 与 diagnostic 旧例仍未逐项对账；隐式环境多路径、跨文件边界亦待核对。台账部分旧叙述有历史状态，以后续补充条目和活动回归为准。
- 已运行完整 `bin\lua-language-server.exe --test` 通过（含事实台账）；其后条件重绑只新增实测回归，`--test vm.narrowing` 通过。相关改动文件的问题面板 error、warning、information 已检查为 0；最后一次测试文件检查返回无匹配文件，应在下次代码改动收尾时复查。
- 不并发运行测试；只改 Lua 脚本不重编译。每个完成并验证的阶段自行提交，禁止纳入无关改动；未完整迁移的旧文件与探针保留。源码 UTF-8 无 BOM、CRLF，非空文件末尾恰好一个 CRLF。

## 上一轮交接（2026-12-07，仅供对照）

### 恢复入口

- 当前分支 `explore/coder-flow-graph`；交接前最新功能提交 `5c6f605cb`。本地提交未确认推送，换机前需确保新机器能取得它们。
- 主人要求“把阻碍全搞完，有问题问我”：持续推进 `test/parser`、`test/coder`、`test/node`、`test/feature` 旧测试迁移和阻碍项，不推进其他 OpenSpec 工作；遇到实质设计冲突或成本超预期再询问。具体进度以 [迁移阻碍台账](migration-blockers.md)、[重构任务清单](../../../openspec/changes/rewrite-ast-vm/tasks.md) 和活动测试为准，未逐条对账完成，不能宣称全部迁完。
- 先读 [协作指南](../../../AGENTS.md)、[诊断工作流程](../diagnostic-workflow.md)和 [luals-server-dev](../../skills/luals-server-dev/SKILL.md)；修改收窄或诊断前读相应事实台账。当前常规 LSP 启动尚未接入新引擎，目标工程语义诊断基线不可测，不用旧引擎结果替代。

### 当前现场：类字段重载的回调补全

- 类同名函数类型字段现组成重载集合，按调用实参筛选；局部类绑定读点没有可调用签名时，仅补全回退到绑定类声明，不改变 VM 读值。已有可调用签名优先，详见重构设计。
- `test/feature/completion-vm.lua` 的原 `EventSink` 失败用例已通过；回归覆盖直接/方法调用、不同重载、相邻字段、局部遮蔽、重绑和跨快照更新。`test/vm/evaluation.lua` 覆盖返回值、继承覆盖、泛型及局部重绑读值。
- 回调骨架的多返回、变参及特殊签名仍待逐例核对；继续依台账迁移，遇到实质设计冲突再询问主人。

### 本轮已完成

| 提交 | 内容 |
| --- | --- |
| `7204cda78` | 泛型类迭代器与匿名表类型定义来源；显式交集保留整个表达式来源，不改共享操作数。 |
| `9d97c1715` | 类绑定表一层、两层嵌套函数跳转；同一绑定重绑前后目标均保留，根变量重绑后仍贡献，含隔离与更新回归。 |
| `68cbad3d7` | 按主人确认规则判定重载虚函数：无参数/返回注解且声明形参覆盖所有重载才省略基础签名；变参和可选槽边界见设计文档。 |
| `0a43bbc6a`、`ff7b0fa68`、`5cafa1528`、`7a8a6000a` | 字符串枚举补全分批迁入直接实参、赋值、比较、表构造、泛型约束；旧标准库等其他上下文仍待逐条对账。 |
| `ce84bb7ce`、`017c75c7f` | 恢复反引号代码枚举补全及点号前缀；泛型占位符不作代码候选。 |
| `41b199762`、`bda5a77ff`、`3ec71015a`、`83dd99e01` | LuaDoc 标签、类型名、注解参数名和函数参数声明位置补全；其他 LuaDoc 旧例未全部迁移。 |
| `61c9574d8`、`f19744485`、`020f41ad0`、`d77871bf2` | 类绑定字段、调用实参表字段、关键字前缀、数字索引字段补全。 |
| `5c6f605cb` | 首批函数类型回调骨架补全；类字段重载回调是当前未解决项。 |

此外 `70a18af3e` 按主人确认统一悬浮表结构格式：空表和单字段单行、两个及以上多行，显式 `table<K, V>` 保留拼写。`1d008c681` 与 `5cafa1528` 保留缺失初值的声明或表字段快照节点并继续报告语法错误。

### 协作与验证边界

- 语义值运算不得将输入对象原地改成结果；允许为同一身份补充惰性求值信息。相关决策见 [重构设计](../../../openspec/changes/rewrite-ast-vm/design.md)。共享字段与局部表字段不跨路径合并的既有成本取舍仍有效。
- 向主人提问一次只问一个问题；先在聊天正文展示最小 `lua` 围栏示例，再提问，不能只在提问控件里声称“上例”：主人此前多次反馈看不到示例。说明操作、预期、各选项的改动范围、复杂度和风险。
- 已确认阶段完整验证后自行提交，不纳入无关改动；未经讨论不删除含未迁用例或探针的旧文件。文本 UTF-8 无 BOM、CRLF，非空文件末尾一个 CRLF。
- 2026-12-08 已依次通过 `feature.completion-vm`、`vm.evaluation`、`feature`、`tools.facts` 和完整 `--test`。相关源码和测试的问题面板在 error、warning、information 范围为 0；只改 Lua 脚本不重编译。
- 此前 `script/vm/signature.lua` 的两条 `redundant-parameter` 于本轮复查已不在问题面板中。

### 验证入口

在仓库根目录依次运行，不并发执行：

```cmd
bin\lua-language-server.exe --test feature.completion-vm
bin\lua-language-server.exe --test vm.evaluation
bin\lua-language-server.exe --test feature
bin\lua-language-server.exe --test tools.facts
bin\lua-language-server.exe --test
```

只改 Lua 脚本不用重编译；新机器按 [make.bat](../../../make.bat) 构建本仓库宿主，不用上游发行版替代。

## 历史交接（2026-12-03，仅供对照）

以下保留当时记录，不代表当前状态、未决事项或测试命令；遇到冲突以上方当前交接、最新台账和源码为准。

## 恢复工作

- 分支：`explore/coder-flow-graph`。交接时所有工作区改动纳入本地提交；本次只提交，不推送。换机前需让新机器能取得这些提交，仅拉取尚未同步的远端分支不会包含本次工作。
- 当前优先级：完成 `test/parser`、`test/coder`、`test/node`、`test/feature` 的旧测试迁移，不推进其他开发。活跃 OpenSpec 变更见 [rewrite-ast-vm](../../../openspec/changes/rewrite-ast-vm/tasks.md)，最近核对为 142/151，`7.4g` 仍未完成。
- 先读 [协作指南](../../../AGENTS.md)、[诊断工作流程](../diagnostic-workflow.md)与[诊断事实台账](../../skills/luals-server-dev/references/facts/type-check.md)。[旧阻塞报告](migration-blockers.md)部分段落已过时，以本页、最新源码与 OpenSpec 中已确认的决策为准；任务清单的历史描述也不是当前注册状态。
- 子代理按难度分工：高难语义由主代理负责；确需委派，先给方案、范围、反例和验收命令。低难且可独立验收的工作可委派，必要时给操作步骤。单次不超过 20 步，按交接点续跑。

## 本阶段已落地

| 提交 | 内容 |
| --- | --- |
| `449767945` | D2：普通表具名点号读取仅在 VM 确认字段缺失时报告；未扩大到普通表的方法或动态键，不改 VM。 |
| `a5ead79e5` | D4：保留紧跟函数参数列表和匹配 `end` 的两种行尾 `---@async`；归属不唯一不绑定。独立前置注解不在本轮范围内。 |
| `aeeff5c0d`、`d06646cde` | D3：迁入提前返回、重赋 `nil`、普通下标及 `and` / `or` 短路对照。普通下标与点号共用字段节点，provider 已覆盖。 |
| `96c32beec` | D3：普通赋值的右值可从语法证明非 `nil`，且其余可达路径也证明非 `nil` 时，合流读取不再误报；可空右值仍报，声明类型不变。 |
| `bf084e565`、`b96a2bece` | D3：迁入同类型 `@cast`、连续提前返回、闭包内守卫、动态键删除与多返回值正反对照。 |
| `6a83eac10` | B1：迁移并注册 `undefined-global`，自定义全局验证已定义/未定义读取；新增 15 条回归，诊断套件共 297 例。裸环境旧用例用夹具声明的 `Consume` 代替 `print`，不加载标准库。 |
| 本轮 | D3：迁入比较条件循环、泛型迭代器元素、闭包内方法接收者判空与 `N[]` 数字索引循环；修复整数数值循环变量误求值为 `nil`，诊断套件增至 301 例。关闭探针未迁，闭包写入传播仍单独核对。 |
| 本轮 | D6：`TEST_FRAME` 支持在快照解析前设置临时配置；迁入 Lua 5.5 `global x` cast 与命名变参回归，命名包按注解元素类型求值且 `args.n` 为 `integer`，套件增至 306 例。 |
| 本轮 | D4：表构造字段与赋值函数字面量的前置 `---@async` 注解绑定已迁移；诊断套件增至 308 例，原有行尾归属规则不变。 |
| 本轮 | D4：迁入循环、嵌套 IIFE 与 `do`/`if`/`repeat` 中括号函数字面量的前置 `---@async` 回归；再补局部函数字面量和表构造回调函数字面量体内异步调用，诊断套件增至 313 例；旧文件 26 条活跃用例均已逐项对账。 |
| 本轮 | D3：旧 `need-check-nil.lua` 的 14 条活跃用例均已在新套件找到对应；`if false` 中的探针保持未迁，闭包写入传播仍未验证。 |

[审阅台账](../code-review-log.md)与[审阅任务](../code-review-tasks.md)另记 `CR-018` 至 `CR-020` 定向回归通过，并未推进审阅基线或扩大审阅覆盖。

## 7.4g 剩余工作

已迁并注册 45 个诊断 provider，B1 已完成。旧用例还没有逐条对账，剩余数量未知，不能把旧文件行数当作待迁用例数。

| 项目 | 接手建议 |
| --- | --- |
| D3 `need-check-nil` | 旧文件 14 条活跃用例均已对账并有新套件对应；比较条件循环、泛型迭代器元素、闭包内方法接收者判空及 `N[]` 数字索引循环已迁。`T[]` 整数查询返回元素类型，整数控制的数值循环变量为 `integer`；元组整数查询合并槽位并保留显式 `nil`。另补一条最小回归，验证 `not` 守卫让 `or` 右侧和提前退出后的字段读取不报，套件增至 314 例。旧探针不启用，闭包写入传播仍未验证。 |
| D6 Lua 5.5 | 已在 `TEST_FRAME` 首次快照前设置 Lua 5.5；迁入 `global x` 后 `---@cast x integer` 不报，以及命名变参索引元素与 `n` 字段的类型回归。命名变参用例只断言 `assign-type-mismatch`，其它诊断码不纳入该用例断言。 |
| D4 `await-in-sync` | 旧文件 26 条活跃用例均已逐项对账并有新套件覆盖；行尾归属规则不变。 |
| D1 / D5 | D1 已迁入普通表与基础类型不相容，以及 `number - nil` 返回槽回归；类字段、泛型表及类绑定非表值等未判定比较仍待处理。D5 字段/方法 `deprecated` 需可靠的声明来源，不能靠 B1 自动解决。 |

B2 是旧 `vfile` 的 LSP 诊断调度，独立处理，不阻塞 feature 迁移验收。D7 是已记录差异，不默认全是必修。不要因此勾选整个 `7.4g`。OpenSpec 变更严格校验曾报已有重复任务号 `6.3c`，本阶段未顺手修复。

B1 的边界：只检查默认共享环境的自由名读取，重绑环境中的缺名与标准库/meta 的真实集成仍待独立验收；局部同名候选不会冒充共享全局，声明撤销与诊断白名单/禁用已有回归。相关实测见[绑定事实台账 F5](../../skills/luals-server-dev/references/facts/binding-diagnostics.md)。

## 新机器验证

按 [make.bat](../../../make.bat) 构建本仓库宿主，不用上游发行版替代。之后从 `server` 根目录运行：

```cmd
bin\lua-language-server.exe main.lua --test feature.diagnostic-vm
bin\lua-language-server.exe main.lua --test tools.facts
bin\lua-language-server.exe main.lua --test
```

`test/feature/init.lua` 的 `TEST_FRAME` 等快照后调用 feature，无需真实 LSP；默认不加载标准库。本轮诊断与全量测试通过，相关源码和测试的 VS Code 问题面板为 0；全仓面板有 439 项存量，未纳入清理。未跑外部诊断基线；若后续需要对比，先核对实际外部入口及诊断组，勿用旧引擎结果替代。
