# LuaLS 4.0 迁移交接（2026-12-03）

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
| D3 `need-check-nil` | 旧文件 14 条活跃用例均已对账并有新套件对应；比较条件循环、泛型迭代器元素、闭包内方法接收者判空及 `N[]` 数字索引循环已迁。`T[]` 整数查询返回元素类型，整数控制的数值循环变量为 `integer`；元组整数查询合并槽位并保留显式 `nil`。`if false` 探针未迁，闭包写入传播仍未验证。 |
| D6 Lua 5.5 | 已在 `TEST_FRAME` 首次快照前设置 Lua 5.5；迁入 `global x` 后 `---@cast x integer` 不报，以及命名变参索引元素与 `n` 字段的类型回归。命名变参用例只断言 `assign-type-mismatch`，其它诊断码不纳入该用例断言。 |
| D4 `await-in-sync` | 旧文件 26 条活跃用例均已逐项对账并有新套件覆盖；行尾归属规则不变。 |
| D1 / D5 | 高难：类型比较需 VM 相容性规则；字段/方法 `deprecated` 需可靠的声明来源，不能靠 B1 自动解决。 |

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
