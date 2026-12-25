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

### Requirement: 实例表的固定下标读取考虑跨方法动态写入

读取未注解的实例空表字段时，若当前读点没有对应写入，VM SHALL 考虑同一文件中其他方法对同一容器的动态下标写入。候选写入必须有相同的实例字段绑定或已确认的相同表来源，且键与读取的固定下标可能匹配。

#### Scenario: 其他方法使用变量作下标

- **WHEN** 一个方法在循环中按整数下标写入表，另一个方法读取该实例字段的第一个元素
- **THEN** VM SHALL 保留可能写入的元素类型和推测空值，允许继续读取元素的已知字段
- **AND** 多个可能的写入 SHALL 合并，显式可空值 SHALL 保留判空要求，无法确定写入类型时 SHALL 退回宽泛类型
- **AND** 表构造式中只有部分字段无法求值时，VM SHALL 保留已知字段，并将无法求值的具名字段视为宽泛类型

#### Scenario: 写入不适用于当前读取

- **WHEN** 动态键类型与固定下标不相交，或写入仅属于另一实例的同名字段
- **THEN** VM SHALL NOT 引入该写入的元素类型

#### Scenario: 在读取前清空容器或覆盖元素

- **WHEN** 当前方法已用空表替换容器，或明确写入了该元素
- **THEN** VM SHALL 按当前读点的写入求值，明确清空的元素仍为空值
