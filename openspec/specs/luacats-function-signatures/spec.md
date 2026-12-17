# luacats-function-signatures Specification

## Purpose

使普通函数声明上的参数与返回注解可由快照 VM 转换为共享签名，供独立语义查询和调用求值使用，不要求读取函数体或启动语言服务器。

## Requirements

### Requirement: 参数注解按名称补充普通函数签名

对简单名称的局部和全局函数声明，已附着、无冲突的基本类型及受支持的非泛型命名类型 `---@param` SHALL 按形参名称补充签名。命名类型 SHALL 在函数声明所在文件按共享类型解析规则解析。形参顺序 SHALL 取自函数声明，未标注的形参 SHALL 为 `any`。只有参数注解时，返回项 SHALL 保留原来的默认 `any`。

#### Scenario: 参数注解顺序不同且只标注部分形参
- **WHEN** `local function example(first, middle, last) end` 的注解先写 `---@param last string`，再写 `---@param first integer`，且没有返回注解
- **THEN** 签名 SHALL 依次包含 `first: integer`、`middle: any` 和 `last: string`，返回类型为 `any`

#### Scenario: 形参使用声明文件可见的命名类型
- **WHEN** 普通函数的参数注解引用声明文件的局部命名类型，另一文件读取该函数签名
- **THEN** 该参数的类型 SHALL 按声明文件求得，不受调用方同名局部类型影响

### Requirement: 调用使用普通函数的显式返回签名

受支持的基本类型及非泛型命名类型 `---@return` 项 SHALL 按源码声明顺序成为固定返回项。命名类型 SHALL 在函数声明所在文件按共享类型解析规则解析。调用 SHALL 只消费签名，不执行函数体，也不以实参或函数体内容替换声明的返回类型。受支持的命名类型解析尚未完成时，签名查询 SHALL 保持未完成，而不是写入 `any` 代替该注解。

#### Scenario: 跨注解顺序与 nil 返回位置
- **WHEN** 普通函数依次声明 `---@return integer, nil` 与 `---@return string`，调用方读取三个返回位置
- **THEN** 调用方 SHALL 依次得到 `integer`、`nil`、`string`，即使函数体没有对应的返回表达式

#### Scenario: 跨文件签名换代
- **WHEN** 调用方引用另一文件中带 `---@return integer` 的全局函数，该声明文件随后将返回注解改为 `string`，再被移除
- **THEN** 查询 SHALL 在各次发布生效后分别得到 `integer`、`string` 和未完成

#### Scenario: 保留已有签名来源
- **WHEN** 函数使用既有 `---@type fun(...)` 声明完整签名，或完全未标注
- **THEN** 签名和调用 SHALL 保持原有行为，不依赖新注解入口

#### Scenario: 返回别名随贡献文件变化
- **WHEN** 普通函数的返回注解引用由多个文件贡献的同名 alias，随后替换其中一个贡献并移除全部贡献
- **THEN** 调用结果 SHALL 先反映更新后的联合，全部贡献移除后查询未完成，不返回旧联合或默认 `any`
