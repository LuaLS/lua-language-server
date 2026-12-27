# array-index-cast Specification

## Purpose
定义数组作为整数索引表传递时的类型兼容性，使两种等价注解得到一致的静态诊断，同时保留元素类型不符及不同键域的真实错误，避免用泛化放宽掩盖问题。

## Requirements

### Requirement: 数组拒绝明确的非表值

当目标为数组时，参数、赋值、字段写入和返回值检查 SHALL 拒绝确定为数字、字符串、布尔值或函数的来源。数组与元组、整数索引表之间的已有结构比较规则 SHALL 保持有效。

#### Scenario: 数组形状与元素分别检查

- **WHEN** `string[]` 形参分别接收单个字符串、含数字的数组和含字符串的数组
- **THEN** 前两次调用 SHALL 分别在字符串实参和错误的数组项上报告类型不匹配，最后一次调用 SHALL 通过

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
