# LuaCats 基础语义

## Purpose

让 VM 在不依赖 LSP、流分析或目标工程诊断的情况下，消费基本 LuaCats 显式类型，并使用与普通声明共享的语义结果查询局部变量及类字段。

## Requirements

### Requirement: 局部读取优先采用显式类型

附着到单个局部声明的 `---@type` 对基本类型 SHALL 提供声明类型，优先于初始化隐式类型；未标注的局部仍 SHALL 遵守原有的隐式类型和常量折叠规则。读取不会把声明类型当作运行时常量。

#### Scenario: 显式类型与初始化不同
- **WHEN** `---@type string` 附着于 `local value = 1`，随后读取 `value`
- **THEN** 查询 SHALL 得到 `string` 声明类型，而不是 `integer` 或具体值 `1`

#### Scenario: 显式 any 不是未完成
- **WHEN** `---@type any` 附着于局部声明，随后读取该局部
- **THEN** 查询 SHALL 得到完成的 `any` 类型，不回退到初始化类型

### Requirement: 命名类型按当前快照解析

类型查询 SHALL 按[具名类型的可见性与合并规则](../luacats-named-type-merging/spec.md)绑定声明。缺少可见声明时 SHALL 保留同名的不透明名义类型。别名循环没有终点时 SHALL 返回未完成，不回退到初始化值。

#### Scenario: 依赖文件变更
- **WHEN** 使用文件以 `---@type Project.Id` 标注局部，另一个文件依次发布 `---@alias Project.Id integer` 和 `---@alias Project.Id string`，然后移除声明
- **THEN** 在各次发布生效后，查询 SHALL 依次得到 `integer`、`string` 和不透明名义类型 `Project.Id`

#### Scenario: 循环别名
- **WHEN** 两个可见别名互相引用且没有终点
- **THEN** 查询 SHALL 终止并返回未完成

### Requirement: 显式类的直接字段可查询

对已解析为类类型的局部变量，直接在该类声明中的具名 `---@field` SHALL 可提供字段的声明类型。本能力不裁定字段相容性或诊断。

#### Scenario: 读取跨文件声明字段
- **WHEN** 一个文件声明 `---@class Project.Record` 和 `---@field id integer`，另一个文件给局部变量标注 `---@type Project.Record` 后读取 `record.id`
- **THEN** 字段查询 SHALL 得到 `integer`，不依赖初始化表包含 `id`
