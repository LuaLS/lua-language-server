# LuaLS 4.0 迁移交接

## 当前交接（2026-12-06）

### 恢复入口

- 当前分支 `explore/coder-flow-graph`；交接前工作区干净，最新已有提交 `99874f05f`。本地提交未确认推送；换机前需确保新机器能够取得这些提交。
- 优先迁移 `test/parser`、`test/coder`、`test/node`、`test/feature` 的旧测试，不推进其他开发或 OpenSpec 任务。当前继续核对 [迁移阻碍](migration-blockers.md)，具体状态以该台账、[重构任务清单](../../openspec/changes/rewrite-ast-vm/tasks.md)和现行测试入口为准；旧例未逐条对账完成，不能认定所有阻碍已解决。
- 恢复时先读 [协作指南](../../AGENTS.md)、[诊断工作流程](diagnostic-workflow.md)和 [luals-server-dev](../skills/luals-server-dev/SKILL.md)；收窄或诊断改动先读对应事实台账。功能变更按现有 OpenSpec 规划和验收。
- 当前引擎由子线程生成可序列化 AST 快照，主线程通过 `ls.vm` 按需绑定和求值。常规 LSP 启动尚未接入新引擎，目标工程语义诊断基线不可测，不用旧引擎结果替代。

### 最近完成

| 提交 | 内容 |
| --- | --- |
| `f91120bc6` | 含点号的字符串字段补全：方括号文本编辑、转义、前缀及 UTF-16 LSP 范围。 |
| `fd21e6792` | 类索引定义跳转：选中索引键的声明来源，覆盖继承覆盖和跨文件更新，不额外返回值类型来源。 |
| `8602e9b7c` | 可选索引记录和空记录：可选索引值包含 `nil`，定义保留索引键来源；空表注解是无已声明字段的记录，而非宽泛 `table`。同型索引来源合并、混合记录联合和跨快照更新已有回归；类宽索引自然命中时也返回来源。 |
| `99874f05f` | 记录泛型类迭代器的匿名类型定义来源阻碍，尚未决定是否投入处理。 |

`8602e9b7c` 验证通过：`vm.evaluation`、`vm.type-compatibility`、`vm.type-value`、完整 `feature` 和 `tools.facts`；本轮改动文件的问题面板 error、warning、information 复查为零。后来核对迭代器旧例时临时加入的失败用例已移除，恢复后的 `feature.definition` 通过。此前完整 `vm` 套件曾在 `test/vm/integration.lua:80` 的 hover 单双引号预期差异处失败，不能将上述定向结果表述为完整 `vm` 通过。

### 首要待确认：泛型类迭代器定义来源

旧 [luadoc.lua](../../test/feature/definition/luadoc.lua) 的单泛型和双泛型索引基类两例分别按旧预期在活动测试入口验证，预期两个定义目标，实测均只有一个，缺少匿名表类型来源；旧例保留。简化形式：

```lua
---@class Indexed<V>: { [number]: V }
---@type Indexed<{}>
local values

---@generic T
---@param values T
---@return fun<V>(values: { [number]: V }): V
---@return T
local function iterator(values) end

for value in iterator(values) do
    print(value)
end
```

操作是对循环体读取的 `value` 执行定义跳转；旧预期为循环变量声明和 `Indexed` 泛型实参中的匿名表类型两个目标。索引形参的反推目前直接识别索引表、数组或元组，类基类型展开与类型来源传播还需进一步核对，不能把这个初步观察当作完整根因。

继续恢复预计中高成本：涉及类结构反推、匿名类型跨调用和迭代传播，以及覆盖、误合并和快照更新风险；暂缓成本低，保留旧例继续处理其他阻碍。此前提问被中断，**主人尚未作出选择**；恢复时先按 [协作指南](../../AGENTS.md) 单独询问这个问题，写明示例、操作、预期及两个方案的改动范围、复杂度和风险。若实施成本超出预期，再请主人确认。

### 已确认的暂缓与协作边界

- 类绑定表的嵌套函数跳转因中高成本暂缓：一层旧例无目标，两层尚未实测；不要将其当成已解决。共享字段与局部表字段不跨路径合并，属于已确认的成本取舍。
- 若其他功能自然覆盖因成本暂缓的能力，应启用并验证，不为维持暂缓状态特意过滤；出现语义或设计冲突仍先讨论。
- 每次只问一个问题，代码问题给最小 Lua 示例，明确操作、期望和按改动范围、复杂度、风险估计的成本，不换算工时；主人确认的设计写入仓库文档，不把提案当作授权。
- 已确认阶段完整验证后自行提交，保持无关改动隔离；未经讨论不删除含未迁用例或探针的旧文件。

### 验证入口

在仓库根目录依次运行所需套件，不并发执行：

```cmd
bin\lua-language-server.exe --test vm.evaluation
bin\lua-language-server.exe --test vm.type-compatibility
bin\lua-language-server.exe --test vm.type-value
bin\lua-language-server.exe --test feature
bin\lua-language-server.exe --test tools.facts
```

按改动选择最小相关套件；代码改动收尾前检查 VS Code 问题面板的 error、warning、information 并复查。只改 Lua 脚本不用重编译；新机器按 [make.bat](../../make.bat) 构建本仓库宿主，不用上游发行版替代。

## 历史交接（2026-12-03，仅供对照）

以下保留当时记录，不代表当前状态、未决事项或测试命令；遇到冲突以上方当前交接、最新台账和源码为准。

## 恢复工作

- 分支：`explore/coder-flow-graph`。交接时所有工作区改动纳入本地提交；本次只提交，不推送。换机前需让新机器能取得这些提交，仅拉取尚未同步的远端分支不会包含本次工作。
- 当前优先级：完成 `test/parser`、`test/coder`、`test/node`、`test/feature` 的旧测试迁移，不推进其他开发。活跃 OpenSpec 变更见 [rewrite-ast-vm](../../openspec/changes/rewrite-ast-vm/tasks.md)，最近核对为 142/151，`7.4g` 仍未完成。
- 先读 [协作指南](../../AGENTS.md)、[诊断工作流程](diagnostic-workflow.md)与[诊断事实台账](../skills/luals-server-dev/references/facts/type-check.md)。[旧阻塞报告](migration-blockers.md)部分段落已过时，以本页、最新源码与 OpenSpec 中已确认的决策为准；任务清单的历史描述也不是当前注册状态。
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

[审阅台账](code-review-log.md)与[审阅任务](code-review-tasks.md)另记 `CR-018` 至 `CR-020` 定向回归通过，并未推进审阅基线或扩大审阅覆盖。

## 7.4g 剩余工作

已迁并注册 45 个诊断 provider，B1 已完成。旧用例还没有逐条对账，剩余数量未知，不能把旧文件行数当作待迁用例数。

| 项目 | 接手建议 |
| --- | --- |
| D3 `need-check-nil` | 旧文件 14 条活跃用例均已对账并有新套件对应；比较条件循环、泛型迭代器元素、闭包内方法接收者判空及 `N[]` 数字索引循环已迁。`T[]` 整数查询返回元素类型，整数控制的数值循环变量为 `integer`；元组整数查询合并槽位并保留显式 `nil`。另补一条最小回归，验证 `not` 守卫让 `or` 右侧和提前退出后的字段读取不报，套件增至 314 例。旧探针不启用，闭包写入传播仍未验证。 |
| D6 Lua 5.5 | 已在 `TEST_FRAME` 首次快照前设置 Lua 5.5；迁入 `global x` 后 `---@cast x integer` 不报，以及命名变参索引元素与 `n` 字段的类型回归。命名变参用例只断言 `assign-type-mismatch`，其它诊断码不纳入该用例断言。 |
| D4 `await-in-sync` | 旧文件 26 条活跃用例均已逐项对账并有新套件覆盖；行尾归属规则不变。 |
| D1 / D5 | D1 已迁入普通表与基础类型不相容，以及 `number - nil` 返回槽回归；类字段、泛型表及类绑定非表值等未判定比较仍待处理。D5 字段/方法 `deprecated` 需可靠的声明来源，不能靠 B1 自动解决。 |

B2 是旧 `vfile` 的 LSP 诊断调度，独立处理，不阻塞 feature 迁移验收。D7 是已记录差异，不默认全是必修。不要因此勾选整个 `7.4g`。OpenSpec 变更严格校验曾报已有重复任务号 `6.3c`，本阶段未顺手修复。

B1 的边界：只检查默认共享环境的自由名读取，重绑环境中的缺名与标准库/meta 的真实集成仍待独立验收；局部同名候选不会冒充共享全局，声明撤销与诊断白名单/禁用已有回归。相关实测见[绑定事实台账 F5](../skills/luals-server-dev/references/facts/binding-diagnostics.md)。

## 新机器验证

按 [make.bat](../../make.bat) 构建本仓库宿主，不用上游发行版替代。之后从 `server` 根目录运行：

```cmd
bin\lua-language-server.exe main.lua --test feature.diagnostic-vm
bin\lua-language-server.exe main.lua --test tools.facts
bin\lua-language-server.exe main.lua --test
```

`test/feature/init.lua` 的 `TEST_FRAME` 等快照后调用 feature，无需真实 LSP；默认不加载标准库。本轮诊断与全量测试通过，相关源码和测试的 VS Code 问题面板为 0；全仓面板有 439 项存量，未纳入清理。未跑外部诊断基线；若后续需要对比，先核对实际外部入口及诊断组，勿用旧引擎结果替代。
