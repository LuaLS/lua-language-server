# dynamic-key-read Specification

## Purpose

规定索引键无法静态确定时如何从可索引的基值推导元素类型，避免把基值中的假值误算为元素，同时保留元素类型自身允许的空值。

## Requirements

### Requirement: 动态键读取的元素推导不掺基值的「恒假」成员

键不可静态解析的索引读取（`t[expr]`）SHALL 按基值求元素类型；
基值联合体里**恒假**的成员（`nil` / `false`，运行期不能被索引）SHALL NOT 参与推导。
元素类型自身含 nil（`(integer|nil)[]`）SHALL 不受影响；基值恒假时 SHALL 保持原行为
（取不到元素）。

#### Scenario: 可选字段读出来的数组

- **WHEN** `local lines = state.lines`（`state` 已被 `if not state then ... end` 守卫，
  但槽位上的值仍是 `integer[] | nil`），随后 `lines[row]`（`row` 是变量）
- **THEN** 该读取的元素类型 SHALL 是 `integer`（不带那层 nil）
- **AND** 传给 `---@param v integer` 的形参 SHALL NOT 报 `param-type-mismatch`

#### Scenario: 元素类型自身含 nil

- **WHEN** 基值是 `(integer|nil)[]` 或 `(integer|nil)[]?`
- **THEN** 元素类型 SHALL 仍是 `integer | nil`

#### Scenario: 基值恒假

- **WHEN** 基值联合体全是恒假成员（如只有 `nil`）
- **THEN** SHALL 保持原行为（元素取不到，不额外补 nil 也不报错）

### Requirement: 闭包通过形参读取外层空表的晚写元素

对于未注解、未重绑的局部空表，若局部闭包用形参作动态下标，外层在该读取的源码位置之后、唯一直接调用之前有一次可到达调用点的写入，且写入键和对应实参来自同一稳定局部绑定，VM SHALL 合并写入值与推测空值。此推断 SHALL NOT 消除写入值原有的显式空值。

#### Scenario: 外层按需初始化分组

- **WHEN** 外层仅在首次遇到某个键时写入一张表，再把这个键传给局部函数，函数以对应形参查表
- **THEN** 读取结果 SHALL 保留写入的表和推测空值，使用该表时不因推测空值报告判空
- **AND** 写入类型本身可空时 SHALL 保留普通空值和判空要求

#### Scenario: 调用与写入不能对应

- **WHEN** 调用早于写入、写入不可达、键被重绑、实参使用不同绑定、函数有多个调用点或只作为回调传递
- **THEN** VM SHALL 沿用原有读点分析，不从该写入补充元素类型

#### Scenario: 容器另有写入

- **WHEN** 外层有多个写入点，或在调用前有通过直接别名清空元素的可达写入
- **THEN** VM SHALL NOT 单独采用其中一次写入推断闭包读取结果
