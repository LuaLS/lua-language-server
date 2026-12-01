# Spec Delta

## Purpose

定义可跨线程传输的文件语法快照，使主线程能够直接从文件级语法结构重建语义，并独立获取与同一源码版本一致的节点位置。

## ADDED Requirements

### Requirement: 文件语法快照可序列化

解析产物 SHALL 是可序列化的文件快照，以快照内节点 ID 表达节点信息和结构。字节位置 SHALL 与结构分存并对应同一快照；主线程 SHALL 能在不重建整棵对象树的情况下读取结构和位置。

#### Scenario: 序列化往返保留语法和位置
- **WHEN** 包含局部声明和读取的文件 AST 跨线程传输
- **THEN** 主线程 SHALL 能通过节点 ID 遍历两者，并读取各自对应的字节范围

### Requirement: 只发布当前文件状态的快照

主线程 SHALL 拒绝文件版本或解析配置已经过时的解析结果，且快照与声明索引贡献 SHALL 一起对查询可见。

#### Scenario: 较早请求的结果迟到
- **WHEN** 较新的文件快照已发布后，较早的 worker 结果才返回
- **THEN** 迟到结果 SHALL NOT 覆盖当前快照或其声明索引，也 SHALL NOT 触发换代

### Requirement: AST 可独立驱动 VM 求值测试

VM SHALL 支持从文件快照和节点身份查询语义，无需 LSP 请求或 worker 调度。

#### Scenario: 局部读取保留当前字面量
- **WHEN** 读取 `local x = 42` 后的 `x`，或读取明确执行 `x = 7` 后的 `x`
- **THEN** VM SHALL 分别得到字面量 `42` 或 `7`，不因初始化或赋值宽化为 `integer`

#### Scenario: 合流只保留可达路径上的值
- **WHEN** `x` 初始化为 `42`，且仅一条可达分支将它改为 `7`
- **THEN** 合流后的读点 SHALL 得到 `42 | 7`

#### Scenario: 数值常量折叠使用读点值
- **WHEN** 在 `local x = 1; x = 2; return x + 1` 中查询返回表达式
- **THEN** VM SHALL 折叠为 `3`，不得使用旧的初始化值

#### Scenario: 泛型绑定不宽化实参
- **WHEN** 将 `42` 或读点值已知为 `42` 的局部变量传给 `fun<T>(value: T): T`
- **THEN** VM SHALL 绑定并返回字面量 `42`

#### Scenario: 泛型绑定代入整个签名
- **WHEN** 使用 `42` 调用 `fun<T>(value: T, other: T?): (T?, T | false, T & number)`
- **THEN** VM SHALL 由 `value` 推断 `T = 42`，将形参实例化为 `42` 和 `42 | nil`，再从实例化后的签名依次读取 `42 | nil`、`42 | false` 和 `42`
- **AND** VM SHALL NOT 修改原签名、读取函数体或根据 `other` 的组合类型反推 `T`

#### Scenario: 数值幂折叠保留浮点类型
- **WHEN** VM 折叠内建数值幂运算 `^`
- **THEN** 结果 SHALL 是浮点数，即使操作数和结果的数值恰好都是整数；例如 `1 ^ 2` 折叠为 `1.0`，`-1 ^ 2` 折叠为 `-1.0`
