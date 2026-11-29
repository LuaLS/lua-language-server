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

#### Scenario: 读取局部变量
- **WHEN** 对 `local x = 1; return x` 快照中 `return` 的 `x` 读取节点求值
- **THEN** VM SHALL 得到隐式声明类型 `integer`，而不是字面量 `1`

#### Scenario: 数值常量折叠不跨变量读取
- **WHEN** 分别查询 `local x = 1 + 1` 的右侧和 `local x = 1; local y = x + 1` 中 `y` 的右侧
- **THEN** VM SHALL 将前者折叠为 `2`，并仅推导后者的类型 `integer`

#### Scenario: 数值幂折叠保留浮点类型
- **WHEN** VM 折叠内建数值幂运算 `^`
- **THEN** 结果 SHALL 是浮点数，即使操作数和结果的数值恰好都是整数；例如 `1 ^ 2` 折叠为 `1.0`，`-1 ^ 2` 折叠为 `-1.0`
