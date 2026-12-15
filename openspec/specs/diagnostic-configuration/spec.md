# 诊断配置

## Purpose

同一项目的多个目录可以共用诊断规则，拆分为多个工作区后仍可继承项目根目录的设置。子目录可以单独启用本模块的检查或调整某条诊断的等级，无需重复列出父目录已经配置的其他规则。

## Requirements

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
