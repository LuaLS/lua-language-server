# array-index-cast Specification

## Purpose
定义数组作为整数索引表传递时的类型兼容性，使两种等价注解得到一致的静态诊断，同时保留元素类型不符及不同键域的真实错误，避免用泛化放宽掩盖问题。

## Requirements

### Requirement: 数组拒绝明确的非表值

当目标为数组时，参数、赋值、字段写入和返回值检查 SHALL 拒绝确定为数字、字符串、布尔值或函数的来源。数组与元组、整数索引表之间的已有结构比较规则 SHALL 保持有效。

#### Scenario: 数组形状与元素分别检查

- **WHEN** `string[]` 形参分别接收单个字符串、含数字的数组和含字符串的数组
- **THEN** 前两次调用 SHALL 分别在字符串实参和错误的数组项上报告类型不匹配，最后一次调用 SHALL 通过

### Requirement: 数组需要正整数元素或相容的索引声明

赋值、传参和返回值检查 SHALL 区分单个类实例、非空具名记录与数组。只有字符串索引的字典 SHALL NOT 满足数组要求。空表、宽泛的表和未知来源 SHALL NOT 仅因缺少元素而报警。

#### Scenario: 类与数组双向检查

- **WHEN** 把单个普通类实例传给要求该类数组的函数，或在函数体内把该实例赋给声明为数组的形参
- **THEN** 两处 SHALL 分别报告参数和赋值不匹配。可空数组形参仍允许空值
- **AND** 返回值要求单个普通类实例时，返回该类的数组 SHALL 报告返回值不匹配，即使类没有必填字段

#### Scenario: 元素与具名字段共存

- **WHEN** 数组形参接收空表、仅有具名字段的非空表、同时有正整数元素和具名字段的表
- **THEN** 只有第二种因缺少元素而报告不匹配。第三种 SHALL 逐项检查正整数元素，忽略附加的具名字段
- **AND** 类声明继承的数组元素或覆盖整数的索引 SHALL 在代入泛型实参后进行相同的元素检查

#### Scenario: 读取局部表时比较已经写入的元素

- **WHEN** 在局部表写入固定正整数键的前后分别检查数组相容性
- **THEN** 每个位置 SHALL 只使用该处可达的写入。未执行的分支不产生额外的空元素，已写入的错误类型仍须报告
- **AND** 动态写入或捕获改写使字段无法确定时，检查器 SHALL NOT 仅凭初始的具名字段拒绝该表

### Requirement: 同键字典递归检查值类型

来源和目标各有一条显式索引声明，且展开键别名后键类型相同时，VM SHALL 按既有类型相容性规则递归比较索引值。该规则 SHALL 用于参数、赋值和返回值检查，包括字典位于数组或其他字典内部的情况。不同键类型、多索引和封闭表的额外键检查沿用原有规则。

#### Scenario: 传入显式声明的字典数组

- **WHEN** 形参要求由字符串键和整数值组成的字典数组，实参为同键的字符串值字典数组
- **THEN** 检查器 SHALL 在该实参上报告 `type-param-mismatch`。相同类型、兼容的数值类型和动态值 SHALL 沿用普通值类型的相容性规则
- **AND** 两种字典写法 `table<K, V>` 和 `{ [K]: V }` SHALL 使用同样的比较。联合键的成员顺序 SHALL NOT 影响判断

#### Scenario: 字典同时声明具名字段

- **WHEN** 两边都有具名字段和相同键类型的索引声明
- **THEN** 检查器 SHALL 分别核对具名字段和索引值。任一处明确不相容时 SHALL 报告类型不匹配

### Requirement: 数组可转换为兼容的整数索引表

T[] SHALL 可转换为整数索引值类型与 T 兼容的表；元素类型不兼容 SHALL 报类型不匹配，SHALL NOT 因源数组身份拒绝等价整数索引表。

#### Scenario: any 数组传递给整数索引泛型表

- **WHEN** any[] 传给 table<integer, any> 形参
- **THEN** SHALL NOT 报 param-type-mismatch

#### Scenario: 错误元素不能转换

- **WHEN** number[] 传给 table<integer, string> 形参
- **THEN** SHALL 报 param-type-mismatch

#### Scenario: 非整数键域不当作等价数组

- **WHEN** string[] 传给 table<string, number> 形参
- **THEN** SHALL 报 param-type-mismatch
