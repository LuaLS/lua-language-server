# 基线审阅台账

当前基线：`7683450186ad354fb77bca30bbc755a3b563be0f`

## 2026-12-02 首轮试跑（阶段结果）

- 旧基线：`7683450186ad354fb77bca30bbc755a3b563be0f`
- 固定目标：`df972fae4e0c8df50a98b8a009cba313bfa31700`
- 范围：确认旧基线是目标祖先，初始工作区干净。`git diff --name-status -M` 与 `git diff --stat` 圈定 40 个文件，新增 10,293 行、删除 1,093 行。未逐提交读取历史，审核文件不算入目标。
- 提交者记录：[审查意见与 Tasklist](./code-review-tasks.md)，`CR-001`、`CR-002` 待修；未覆盖范围不代表通过。

### 覆盖与续审

| 模块 | 已看 | 续审入口 |
| --- | --- | --- |
| 调用与签名 | 比较普通泛型、重载、可选调用的实参形成和分派，确认两份实现 | `script/vm/signature.lua` 的签名实例化与类型参数绑定；再审 `signature-inference`、`signature-index`、`signature-alias`、重载排序和返回包收窄，对照 `test/vm/evaluation.lua` |
| 流分析 | 追普通与安全链的读点、调用记录与字段事实读取；对照短路任务及已有 narrowing 用例 | `script/vm/flow.lua` 的合流与失效、cast 和条件断言；`script/vm/flow-comparison.lua` 解算、分支回归 |
| 绑定与发布 | 静态核对 `script/vm/vm.lua` 发布批次同时失效图和值、声明索引按文件替换；阅读 VM 绑定诊断遍历、部分主绑定路径和绑定诊断夹具 | `script/parser/init.lua` 的版本元数据、绑定两条路径的一致性、错误恢复；`test/vm/cache.lua`、`worker.lua` 与集成测试的时序验证 |
| 表达式、注解、字段与类型 | 阅读 `script/vm/expression.lua`，抽查 `semantic` 求值入口、`annotation` 声明查找、`field` 成员求值和 `type`、`value` 中的数据形状 | 完成这些模块及 `table`、`union` 的对照审查，重点看状态分支、类型兼容与对外契约 |
| 项目集成、测试与文档 | 确认测试入口和绑定诊断、短路契约；识别其余变更 | 补审项目快照、hover 夹具、VM 模块注册、剩余测试与文档；核对 LSP 尚未启用的明确边界 |

### 验证与决定

- 首次尝试 `bin\lua-language-server.exe --test vm` 因宿主缺失未启动。使用 `3rd\luamake\luamake.exe -lto off all` 恢复宿主后，`vm` 单独运行通过。
- 确认 `HEAD` 仍是固定目标且无受控源码改动后，运行 `bin\lua-language-server.exe --test --mem-limit=2`：全部已启用套件通过，含 `tools.facts`、parser 快照、`vm`、`project.snapshot` 和 `lsp.hover`。项目夹具 2 个 Lua 文件，求值完成 3/3。未运行外部项目扫描。
- 不推进：验证阻塞已解除，但静态审查仍为阶段结果。下一次优先续审同一目标 SHA；目标变化时，检查两次目标之间的净差异是否使既有证据失效。
- 回填 Skill：开轮先查测试宿主，区分启动受阻与测试失败；大批量改动记录分组覆盖和可续审入口。

## 2026-12-02 续审最新目标（阶段结果）

- 基线：`7683450186ad354fb77bca30bbc755a3b563be0f`。最新固定目标：`0fc03ebaf106ce246240b72a1550e75186dd3b14`，基线是其祖先，开轮无受控文件改动。两次目标之间净变化为 17 个文件；从基线到最新有 42 个变更文件。未逐提交翻历史。
- 验证：`bin\lua-language-server.exe --test --mem-limit=2` 退出状态 0；所有已启用的套件通过，含事实台账、parser、VM 快照、项目夹具和进程内 hover。没有运行外部项目扫描。
- 本轮覆盖：对照最新实现核查类型索引、实参形成与实例化、普通表写入与读点、自引用从值构造到展示、阵列及签名相容性的模式分派、OR 链新增用例；抽查签名推断辅助模块、比较流、表构造、联合及快照发布。旧证据中 `CR-001` 已按最新实现重验，`CR-002` 的相关实现未改且已实测。
- 独立 VM 实测：普通签名得到 `8`，同签名走重载得到 `nil`（`CR-001`）；调用前后字段读均为 `string | nil`（`CR-002`）；自引用类型求值完成但展示栈溢出（`CR-003`）；互斥分支与确定跳转后的字段读取错误合并旧值（`CR-004`）。反例不改仓库测试文件。
- 不推进：最新目标的测试通过，但 42 个文件的静态审查仍未全覆盖。续审优先检查泛型别名递归与联合、流图合流及 cast、绑定错误恢复和所有新增契约与用例。已有接口和结论见 [提交者意见与 Tasklist](./code-review-tasks.md)。

## 2026-12-02 修复轮（CR-001 至 CR-004）

- 范围：只实施既有审查意见，不推进基线与固定目标。逐条依据、修复点和验收见 [提交者意见与 Tasklist](./code-review-tasks.md)。
- 改动：调用实参形成收敛到统一入口；视图展示按当前路径判环；字段写入改由流图按可达前驱收集并用必定写入分析标记条件写入；流点的读取、调用与写入合并为按求值顺序登记的事件流，构建期共享状态收敛为 `VM.FlowBuild`。
- 验证：`bin\lua-language-server.exe --test --mem-limit=2` 退出状态 0，全部已启用套件通过，含事实台账、parser、VM 快照、项目夹具与进程内 hover。新增回归写在 `test/vm/evaluation.lua` 与 `test/vm/narrowing.lua`。
- 下一步：以修复轮之后的提交为新的固定目标续审；先复核这四条的实测行为，再按上表续审入口检查未覆盖模块。

## 2026-12-02 修复后续审（阶段结果）

- 旧基线：`7683450186ad354fb77bca30bbc755a3b563be0f`；固定目标：`096931631f75a4a16240a817a5112f8cc14f9783`。开轮工作区干净，已验证祖先关系。基线到目标净变更 56 个文件（含审查工件）；上次目标 `0fc03ebaf106ce246240b72a1550e75186dd3b14` 到本次目标净变更 29 个文件。只审快照差异，未逐提交翻历史。
- 验证：仓库自带 Windows 宿主可用。`bin\lua-language-server.exe --test --mem-limit=2` 全部已启用套件通过，包含新启用的 parser 语法、VM coder、file、config 与 LSP capability；`--test vm.evaluation` 和 `--test vm.narrowing` 分别通过。未运行外部项目扫描。
- 审查意见：`CR-001` 至 `CR-004` 原验收已验证关闭。固定目标另实测 1 项阻塞和 4 项应修（`CR-005` 至 `CR-009`）；函数体返回推断边界待确认（`CR-010`）。触发条件、证据与验收见 [提交者意见与 Tasklist](./code-review-tasks.md)。独立查询使用仓库宿主的 `-e` 入口，未改实现及测试夹具。

| 模块 | 本轮覆盖与证据 | 续审入口 |
| --- | --- | --- |
| 签名、别名、显示 | 复核普通／重载取字段及自引用展示；追泛型别名递归与对照、函数体返回推断、调用使用签名的设计口径 | `script/vm/signature-inference.lua`、`script/vm/signature-index.lua`、重载排序与返回包收窄；补泛型联合及回调约束 |
| 流分析与字段 | 复核同表达式调用顺序、互斥分支和 `goto`；追事件登记、前驱写入求交、逆向收集与字段覆盖，独立复现 `CR-006` 至 `CR-008` | 补循环回边、合流成本、局部读点、cast 状态与 `script/vm/flow-comparison.lua` |
| 绑定、发布与类型 | 核对字段写入记录和函数签名求值入口；相关已启用套件通过，未完成静态复核 | `script/parser/init.lua` 版本元数据，`script/vm/ast.lua` 绑定路径及错误恢复，`script/vm/annotation.lua`、`script/vm/type.lua`、`script/vm/union.lua`、`script/vm/table.lua` 及缓存、worker 时序断言 |
| 测试迁移、项目与文档 | 核对最新套件启用清单，抽查语法错误 harness、coder 断言、配置及 capability 用例，定位任务清单的返回推断冲突 | 逐类对照旧 parser、coder 用例与移除断言的覆盖归属，补审项目、hover、文件集成和其余文档、测试契约 |

- 不推进：全套测试通过，但静态覆盖未完成。下轮先比对固定目标是否变化，再从表内入口续审；未覆盖不代表通过。

## 2026-12-02 修复轮（CR-005 至 CR-009，CR-010 定案）

- 口径：用户确认返回值需要推断；原「不读取函数体」的目的是阻止反推形参与返回的类型参数关系（`local function f(x, y) return y, x end` 不得推断为 `fun<A, B>(x: A, y: B): (B, A)`）。已同步 [design.md](../../openspec/changes/rewrite-ast-vm/design.md) 原则 5 与签名段、[tasks.md](../../openspec/changes/rewrite-ast-vm/tasks.md) 3.2b 与 7.2k。
- 改动：别名展开按路径判环；字段读点按写入结束位置选出末次确定写入，不再依赖收集顺序；动态键写入保留字段写入记录；安全字段在检查成功的路径登记读点；函数体返回推断按 Lua 值包聚合显式 `nil`、末尾调用与可退出路径。
- 验证：`bin\lua-language-server.exe --test --mem-limit=2` 退出状态 0，全部已启用套件通过；本轮改动文件在问题面板中无 error、warning、information。新增回归写在 `test/vm/evaluation.lua`、`test/vm/narrowing.lua` 与 `test/vm/coder.lua`。
- 下一步：以修复轮之后的提交为新的固定目标续审；先复核这五条实测行为，再按上表续审入口检查未覆盖模块。

## 2026-12-02 最新目标续审（阶段结果）

- 旧基线：`7683450186ad354fb77bca30bbc755a3b563be0f`；固定目标：`a3fc0afb1c235f0c6c331cf5d27423c77387ab20`。开轮工作区干净，基线是目标祖先。基线到目标净变更 61 个文件（含审查工件），上轮固定目标到本轮净变更 29 个文件；未逐提交翻历史。
- 验证：仓库宿主 `bin\lua-language-server.exe --test --mem-limit=2` 通过全部已启用套件，含新增 VM flow、type-value 和 feature snapshot hover；未运行外部项目扫描。使用宿主 `-e` 独立查询并对照 Lua 实际执行，确认 `CR-011` 至 `CR-014`，详见 [提交者意见与 Tasklist](./code-review-tasks.md)。

| 模块 | 本轮覆盖与证据 | 续审入口 |
| --- | --- | --- |
| 全局与局部字段 | 追全局字段记录到表值构建，核查读点的确定覆盖。独立复核 `CR-006` 分支、`CR-007` 动态键、`CR-008` 安全读原反例均通过；另确认全局字段的假值、初始化字段及逆向跳转反例 | 补全局写入的跨文件来源、分支可达性、重绑生命周期；补局部循环、合流成本及 cast/比较流 |
| 签名与返回 | 独立复核 `CR-005` 直接环返回未完成；`CR-009` 末槽和末尾调用均取到 `9`、真实 fallthrough 的结果含 `8` 和 `nil`；`CR-010` 未标注形参不反推泛型。另确认不可达返回与误判 fallthrough | 补 `signature-inference`、`signature-index`、重载排序与返回包收窄，追泛型联合及回调约束 |
| 绑定、发布、类型及测试迁移 | 固定目标对应套件通过；除全局字段记录链及两组回归外，本轮未完成静态复核 | 补 `parser/init.lua` 版本、绑定错误恢复、`annotation.lua`、`type.lua`、`union.lua`、`table.lua`、快照缓存与 worker，及旧用例迁移覆盖归属 |

- 不推进：静态覆盖未完成；未覆盖不代表通过。下一轮如目标改变，先核对两次目标净差异，再续审上表条目。

## 2026-12-02 修复轮（CR-011 至 CR-014）

- 范围：只实施既有审查意见，不推进基线与固定目标。逐条依据、修复点和验收见 [提交者意见与 Tasklist](./code-review-tasks.md)。
- 改动：全局字段写入树显式区分叶与内部节点并保留假值，先并入读取点可见的绑定初值再应用后续写入；读点写入记录补充到读点的流点距离，确定写入按执行顺序选出末次；块构建补正常退出汇合点，按函数入口可达的返回点与退出边推断返回值，删除 `exitsBlock`。
- 验证：`bin\lua-language-server.exe --test --mem-limit=2` 退出状态 0，全部已启用套件通过；本轮改动文件在问题面板中无 error、warning、information。新增回归写在 `test/vm/narrowing.lua` 与 `test/vm/coder.lua`，四条反例的宿主独立查询与 Lua 实际执行一致。
- 下一步：以修复轮之后的提交为新的固定目标续审；先复核这四条的实测行为，再按上表续审入口检查未覆盖模块。

## 2026-12-03 最新目标续审（阶段结果）

- 旧基线：`7683450186ad354fb77bca30bbc755a3b563be0f`；固定目标：`181d39580839186ebe610a4fba3a04ac4eeae960`。开轮工作区干净，确认基线是祖先。用 `git diff --name-status -M` 圈定两端净差异：基线到目标 120 个文件（含审查工件）；另对照上次固定目标 `a3fc0afb1c235f0c6c331cf5d27423c77387ab20`，未逐提交翻历史。
- 验证：`bin\lua-language-server.exe --test --mem-limit=2` 退出状态 0，所有已启用套件通过，含新 feature hover、definition、completion-vm。用仓库宿主 `-e` 在固定目标上复核 `CR-011` 至 `CR-014` 原反例，全部通过；独立复现 `CR-015` 至 `CR-017`，详见 [提交者意见与 Tasklist](./code-review-tasks.md)。未改产品代码或测试夹具，未运行外部项目扫描。

| 模块 | 覆盖与证据 | 续审入口 |
| --- | --- | --- |
| 流分析、字段、返回 | 核查全局写入树回归、读点逆向收集、确定与条件写入排序、可达返回；独立复核 `CR-011` 至 `CR-014`，确认 `CR-015` | 查循环回边、合流成本、cast 与比较流，以及全局写入跨文件与重绑 |
| Feature 与迁移 | 阅读补全入口、扫描器、VM 字段候选、provider 公共入口及新补全夹具；确认 `CR-016`、`CR-017`。抽查 definition 的两类 provider、嵌套字段定位和 hover 选点 | 查定义目标去重与跨文件来源、hover 展示、扩展接口及旧回归覆盖；任务清单已记录的补全缺口不重复立项 |
| 解析、绑定、发布、签名、类型及项目集成 | 套件通过；未对本目标做完静态复核 | 按上几轮续审入口核对 parser 版本元数据、错误恢复、缓存与 worker、重载与别名约束、项目及 LSP 回归 |

- 不推进：静态覆盖未完成。下轮先核对固定目标是否变化，再按上表续审；未覆盖不代表通过。

## 2026-12-03 修复轮（CR-015 至 CR-017）

- 范围：只实施既有审查意见，不推进基线与固定目标。逐条依据、修复点和验收见 [提交者意见与 Tasklist](./code-review-tasks.md)。
- 改动：字段读点收集补充每次写入所在流点与事件序号，求解各流点到读点的后必经点，条件写入只在被确定写入后必经时视为已覆盖，源码位置只用于没有流点信息的闭包写入；字段补全的写入方与接收者改按声明节点或环境身份匹配，解析失败的尾随字段接收者按位置可见局部解析；默认代码补全 provider 在注释上下文直接返回。
- 验证：`bin\lua-language-server.exe --test --mem-limit=2` 退出状态 0，全部已启用套件通过。新增回归写在 `test/vm/narrowing.lua` 与 `test/feature/completion-vm.lua`；本轮改动文件在问题面板中只有既有的 `LuaParser.Ast` 与 `LuaParser.AstSnapshot` 注解不匹配 warning。
- 下一步：以修复轮之后的提交为新的固定目标续审；先复核这三条的实测行为，再按上表续审入口检查未覆盖模块。

## 2026-12-03 诊断迁移续审（阶段结果）

- 旧基线：`7683450186ad354fb77bca30bbc755a3b563be0f`；固定目标：`e899842d7dab46eae1b1d36a0c425f1544297305`。开轮工作区干净，基线是目标祖先。`git diff --name-status -M` 圈定基线到目标 182 个文件（含审查工件）；对照上轮固定目标 `181d39580839186ebe610a4fba3a04ac4eeae960` 的净变化为 86 个文件。未逐提交翻历史。
- 验证：仓库宿主 `bin\lua-language-server.exe --test --mem-limit=2` 退出状态 0，全部已启用套件通过，含迁移后的 references、implementation 和 diagnostic-vm。用宿主 `-e` 独立复现 `CR-018` 至 `CR-020`，复核 `CR-015` 至 `CR-017` 原反例均通过。未运行外部项目扫描，未改实现和测试夹具。

| 模块 | 覆盖与证据 | 续审入口 |
| --- | --- | --- |
| 诊断入口、实参和返回槽 | 核对快照入口、provider 注册、用例配置及断言方式；追参数数量、参数类型、返回类型到 `signature-info.lua` 与 VM 槽位求值，对照基线及迁移任务，确认 `CR-018` 至 `CR-020` | 继续核对缺少/多余返回槽、重载与方法调用，以及其余 provider 和旧诊断回归覆盖；不重复立项已记录的迁移缺口 |
| 补全、字段流 | 独立复核逆向跳转的条件写入、同名局部不串字段及普通注释无代码补全；同绑定的局部与全局补全仍返回字段 | 补字段补全的跨文件与词法环境边界、流图循环与合流成本、cast 与比较流 |
| 导航、悬浮、解析、绑定、快照发布及类型 | 已启用套件通过；本轮未完成静态复核 | 先审新 references、implementation 与 hover 的跨文件来源、范围和接口，再按前轮入口续审 parser 元数据、绑定错误恢复、缓存与 worker、签名及类型约束 |

- 不推进：静态覆盖未完成。续审先检查两次固定目标的净差异；未覆盖不代表通过。触发条件与验收见 [提交者意见与 Tasklist](./code-review-tasks.md)。

## 2026-12-03 修复轮（CR-018 至 CR-020）

- 范围：只实施既有审查意见，不推进基线与固定目标。逐条依据、修复点和验收见 [提交者意见与 Tasklist](./code-review-tasks.md)。
- 改动：`returnsCount` 在函数体返回推断完成后采用推断结果；`---@return ...` 变参返回标记 `variadicReturns`，返回包标记 `variadic`，函数体返回推断遇到该标记放弃；新增 `VM:evaluateReturns` 读取调用展开后的返回包。缺少参数、参数类型、返回值类型三个 provider 改按 VM 求值槽位检查：末位调用逐槽展开，非末位与括号只取一项，数量或槽位无法确定时跳过。
- 验证：`bin\lua-language-server.exe --test --mem-limit=2` 退出状态 0，全部已启用套件通过。新增回归写在 `test/feature/diagnostic-vm.lua`；本轮改动文件在问题面板中无 error、warning、information。
- 下一步：以修复轮之后的提交为新的固定目标续审；先复核这三条的实测行为，再按上表续审入口检查未覆盖模块。
