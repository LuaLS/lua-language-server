# 诊断配置

## Purpose

同一项目的多个目录可以共用诊断规则，拆分为多个工作区后仍可继承项目根目录的设置。子目录可以单独启用本模块的检查或调整某条诊断的等级，无需重复列出父目录已经配置的其他规则。

## Requirements

### Requirement: 类型检查严格度只影响诊断

在源码、可见声明和其他配置相同的条件下，调整类型检查严格度 SHALL 只影响相关诊断的报告。该设置 SHALL NOT 改变类型相容性、子类型关系、重载选择、泛型实参推断、返回类型或流分析结果。

#### Scenario: 调整数字传给整数形参时的检查严格度
- **GIVEN** 实参的静态类型为 `number`，具体值未知，形参要求 `integer`
- **WHEN** 切换该转换的诊断严格度并重新检查调用
- **THEN** 检查器 SHALL 按当前严格度决定是否报告该转换
- **AND** 同一调用的实参类型、签名选择和返回类型 SHALL 保持不变

#### Scenario: 不同严格度下复用同一声明
- **GIVEN** 两处调用使用相同的重载声明和泛型声明，实参类型相同，只有诊断严格度不同
- **WHEN** 分别先检查其中一处，再查询另一处的悬浮和补全
- **THEN** 两处的重载选择、泛型实例化结果和成员类型 SHALL 一致
- **AND** 各处诊断 SHALL 遵守自身的有效设置，不受查询顺序影响

### Requirement: 目录间的诊断映射按诊断 ID 继承

`Lua.diagnostics.neededFileStatus` 和 `Lua.diagnostics.severity` SHALL 分别按诊断 ID 从被检查文件所在目录沿配置继承关系向上查找。对同一配置项中的同一 ID，最近目录的显式设置 SHALL 优先。子目录配置其他 ID 时 SHALL NOT 遮蔽父目录对该 ID 的设置。

#### Scenario: 父子目录分别启用不同的诊断
- **GIVEN** `check-api` 和 `check-sql` 默认均关闭，根目录将 `check-api` 设为 `Any`，`server/` 只将 `check-sql` 设为 `Any`，没有其他设置干预
- **WHEN** 检查同一工作区内的 `server/main.lua`、`server/db/query.lua` 和 `client/main.lua`
- **THEN** 两个服务端文件 SHALL 同时启用 `check-api` 和 `check-sql`，客户端文件 SHALL 启用 `check-api` 并保持 `check-sql` 关闭

#### Scenario: 子目录只覆盖一条诊断的等级
- **GIVEN** 根目录将 `check-api` 和 `check-sql` 的等级设为 `Warning`，`server/` 仅将 `check-api` 改为 `Error`，没有其他设置干预
- **WHEN** 查询 `server/` 中文件的诊断等级
- **THEN** `check-api` SHALL 为 `Error`，`check-sql` SHALL 保持 `Warning`
- **AND** 删除子目录对 `check-api` 的设置后，下一次读取生效配置时该项 SHALL 恢复为父目录的 `Warning`

#### Scenario: 子工作区只覆盖一条诊断的等级
- **GIVEN** 项目拆分为 `server/` 和 `client/`，项目根目录将 `check-api` 和 `check-sql` 的等级设为 `Warning`
- **WHEN** `server/` 仅将 `check-api` 改为 `Error`
- **THEN** `server/` 中 `check-api` SHALL 为 `Error`，`check-sql` SHALL 仍为 `Warning`
- **AND** `client/` 中两条诊断 SHALL 仍为 `Warning`

#### Scenario: 子目录撤销所有上层对单条诊断的等级设置
- **GIVEN** 一条诊断的默认等级为 `Warning`，客户端设为 `Hint`，根目录设为 `Error`，没有分组或其他设置干预
- **WHEN** 子目录在 `diagnostics.severity` 中将该诊断 ID 的值设为 `null`
- **THEN** 该诊断 SHALL 使用 `Warning`，其他诊断 ID 的等级 SHALL 保持原有继承结果

### Requirement: 目录间的诊断禁用列表默认继承

子目录的 `Lua.diagnostics.disable` SHALL 默认保留上层的有效禁用项并加入本层列出的诊断 ID。子目录 SHALL 能显式屏蔽继承的禁用项。

#### Scenario: 子目录追加一项禁用规则
- **GIVEN** 根目录禁用 `unused-local`，`server/` 只列出 `unused-function`，没有其他设置干预
- **WHEN** 读取 `server/db/query.lua` 和 `client/main.lua` 的有效禁用列表
- **THEN** 服务端文件的列表 SHALL 包含两项，客户端文件的列表 SHALL 只包含 `unused-local`

#### Scenario: 显式屏蔽后再恢复继承
- **GIVEN** 根目录禁用 `unused-local`，`server/` 将 `Lua.diagnostics.disable` 设为 `["- ...", "unused-function"]`
- **WHEN** 读取 `server/main.lua` 的有效禁用列表
- **THEN** 该列表 SHALL 只包含 `unused-function`，根目录和兄弟目录的配置 SHALL 保持不变
- **AND** 撤销屏蔽并保留本层条目后，该列表 SHALL 再次包含两项

### Requirement: 诊断 ID 与语法错误码改名后保留兼容映射

每次调整诊断 ID 或语法错误码时，语言服务 SHALL 维护历史名称到当前名称的映射。原本接受这些名称的配置与源码抑制入口 SHALL 长期兼容旧名。补全、快速修复生成的内容、当前用法文档和 LSP 诊断输出 SHALL 统一使用当前名称。

#### Scenario: 使用旧 ID 配置和抑制诊断
- **GIVEN** 用户通过 `no-unknown` 配置诊断等级，并在其中一个位置用旧 ID 抑制该诊断
- **WHEN** 两处代码均触发 `cannot-infer-type`
- **THEN** 被抑制的位置 SHALL 不报告该诊断，另一处 SHALL 按配置的等级报告 `cannot-infer-type`
- **AND** 旧 ID SHALL NOT 被报告为未知诊断，补全 SHALL 只提供当前 ID

#### Scenario: 已改名的语法错误码
- **WHEN** 客户端收到已改名的语法错误
- **THEN** LSP 诊断 SHALL 使用当前错误码，SHALL NOT 为兼容旧码重复上报同一错误
- **AND** 原本支持按该错误码配置或抑制的入口 SHALL 继续接受旧码

### Requirement: 淡化未使用的局部函数和变参

语言服务 SHALL 为 `unused-function` 和 `unused-vararg` 诊断附加 `DiagnosticTag.Unnecessary`，范围覆盖各自未使用的声明。

#### Scenario: 局部函数和变参均未使用
- **WHEN** 客户端收到同一个局部函数的 `unused-function` 和 `unused-vararg` 诊断
- **THEN** 前者 SHALL 从 `local` 开始，覆盖函数体直到配对的 `end` 结束
- **AND** 后者 SHALL 只覆盖变参声明，两条诊断 SHALL 各自保留淡化标签

#### Scenario: 已使用的函数有未使用的命名变参
- **WHEN** Lua 5.5 函数已被调用，但命名变参未被读取
- **THEN** `unused-vararg` 的范围 SHALL 包含省略号和变参名，SHALL NOT 扩展到函数体
