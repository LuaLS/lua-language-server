# 快照 VM 开发交接（2026-11-29）

## 当前进度

- 分支：`explore/coder-flow-graph`；活跃变更：`rewrite-ast-vm`。正在迁移 6.2 类型系统与基础求值，整个阶段尚未完成，不归档该 OpenSpec 变更。
- `8eaccce59`：新增独立基础相容查询 `ls.vm.canCast`，尚未接入调用筛选或收窄。
- `7a3df8044`：`unknown = any ~ nil`，源联合不跳过 `unknown`，`false` 仍与 `unknown` 双向相容。
- `b4edaa1f7`：基础注解交集；`nil & 1` 得 `never`，`nil & nil` 仍是已完成的 `nil`。交集对联合分配，只丢弃 `never` 分支，不把未完成当空交集。
- 基础交集提交前，专项、全量回归、OpenSpec 严格校验和改动范围内的问题面板检查均已通过。目标工程的新 VM 语义诊断入口仍未恢复。

## 已定设计

- 将 `VM.Type.members` 拆成独立的 `VM.Union`。成员直接按整数索引存储，保留显式 `n`；`nil` 和 `false` 都是有效成员。联合对象负责展平、去重和遍历。
- 暂不引入公共基类，不为了多态给数字、字符串、布尔值或 `nil` 装箱，以免增加常驻内存。
- `canCast` 由统一入口决定分派和未判定结果，不恢复旧双向回调。联合对联合时，每个源成员分别找可匹配的目标成员，不要求目标成员相同。
- `view`、`resolveGeneric` 等操作由各自入口管理递归深度和已访问集合；内部钩子不是可独立调用的公开接口。
- 上述定案也已写入 `openspec/changes/rewrite-ast-vm/design.md` 的 Decisions 第 9 条。

## 恢复时从这里开始

1. 收到开工指示后，先独立落地 `VM.Union`，迁移 `type.lua`、`semantic.lua`、`flow.lua`、`field.lua` 和 feature 展示的识别路径。特别防止新 Union 被当成普通 Lua 表。保持已有相容、收窄、字段状态和显示结果。
2. 表示拆分验证完后，再按职责拆 `semantic.lua` 的表达式、注解、函数签名和表求值。保留统一求值入口的缓存与递归保护；本轮没有定下 `VM.Table` 或残余交集的对象契约。
3. 先跑 `bin\lua-language-server.exe --test vm.snapshot`，再跑 `bin\lua-language-server.exe --test --mem-limit=2`、`openspec validate rewrite-ast-vm --strict` 和 `git diff --check`。不运行构建任务，不用旧引擎输出代替新语义诊断。
4. 开始前先看 `git status --short`。交接提交纳入当时所有已跟踪改动；`test/parser/cats.lua` 与 `openspec/changes/vm-local-flow-join/` 仍未跟踪。已提交的 `test/parser/snapshot.lua` 引用了 `test/parser/cats.lua`，干净检出中需要先补齐这个文件才能运行对应套件。
