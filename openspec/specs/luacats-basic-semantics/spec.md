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

### Requirement: 行内记录省略字段类型

行内记录的具名键和索引键可以省略值类型。完整的键后直接遇到字段分隔符或记录结束时，LuaLS SHALL 按显式 `unknown` 求值，保留键、可选性和定义位置。

#### Scenario: 省略类型不影响相邻字段
- **WHEN** 声明 `{ id: integer, extra, note?, [integer], [false]? }`，读取相应字段或把该记录用作函数参数和返回值
- **THEN** `id` SHALL 保留整数类型。`extra` 和整数索引的值 SHALL 为 `unknown`，`note` 和键 `false` 的值 SHALL 为 `unknown | nil`
- **AND** 省略类型 SHALL NOT 使必填字段变为可选，也不得使其他字段、所在签名或同组重载失效。修改声明后 SHALL 使用新的字段类型

#### Scenario: 记录键不表示数组元素类型
- **WHEN** 类型写成 `{number}`
- **THEN** LuaLS SHALL 保留名为 `number` 的字段，SHALL NOT 把它解释为 `number[]`

#### Scenario: 冒号后未写类型
- **WHEN** 行内记录字段已有冒号但缺少值类型
- **THEN** 解析器 SHALL 继续报告 `expected-cat-type`，SHALL NOT 补入省略类型的默认值

### Requirement: 命名类型按当前快照解析

类型查询 SHALL 按[具名类型的可见性与合并规则](../luacats-named-type-merging/spec.md)绑定声明。缺少可见声明时 SHALL 保留同名的不透明名义类型。别名循环没有终点时 SHALL 返回未完成，不回退到初始化值。

#### Scenario: 依赖文件变更
- **WHEN** 使用文件以 `---@type Project.Id` 标注局部，另一个文件依次发布 `---@alias Project.Id integer` 和 `---@alias Project.Id string`，然后移除声明
- **THEN** 在各次发布生效后，查询 SHALL 依次得到 `integer`、`string` 和不透明名义类型 `Project.Id`

#### Scenario: 缺少泛型声明时保留签名和重载
- **GIVEN** 注解中的普通名称带有类型实参，当前没有可见的类或别名声明，实参本身可求值
- **WHEN** 读取变量、函数参数或返回值，或匹配包含该类型的重载
- **THEN** VM SHALL 保留名称与按顺序代入的实参，同一组的其他签名仍可参与调用。未定义名称 SHALL 继续报告，不能从不存在的声明取得字段或定义
- **AND** 没有声明提供参数约束时 SHALL 只按名义名称比较，不根据实参差异推断冲突或反推出声明形参。发布、替换或移除声明后 SHALL 重新按可见声明求值
- **AND** 声明尚未就绪、已声明类型的参数数量错误、内置类型的非法应用或类型实参未完成时 SHALL NOT 退回上述处理

#### Scenario: 循环别名
- **WHEN** 两个可见别名互相引用且没有终点
- **THEN** 查询 SHALL 终止并返回未完成

### Requirement: 显式类的直接字段可查询

对已解析为类类型的局部变量，直接在该类声明中的具名 `---@field` SHALL 可提供字段的声明类型。本能力不裁定字段相容性或诊断。

#### Scenario: 读取跨文件声明字段
- **WHEN** 一个文件声明 `---@class Project.Record` 和 `---@field id integer`，另一个文件给局部变量标注 `---@type Project.Record` 后读取 `record.id`
- **THEN** 字段查询 SHALL 得到 `integer`，不依赖初始化表包含 `id`
