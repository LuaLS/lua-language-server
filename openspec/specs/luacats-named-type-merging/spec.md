# luacats-named-type-merging Specification

## Purpose

让快照 VM 从当前查询可见的非泛型声明中解析命名类型，即使声明分布在多个文件中，也能以稳定顺序查询类字段或取得别名的联合结果。

## Requirements

### Requirement: 同名声明按类与别名分别合并

对于当前查询可见且受支持的非泛型声明，若有同名 class，解析 SHALL 只选 class，并合并其声明字段和继承关系；否则 SHALL 将各同名 alias 结果取联合。局部类型声明 SHALL NOT 泄漏到其他文件。

#### Scenario: 类合并不同字段与基类
- **WHEN** 两个可见的同名 class 分别声明不同字段并继承不同的具名基类
- **THEN** 查询 SHALL 能读取两个类声明的字段以及两个基类提供的字段；重复继承或继承环 SHALL NOT 导致查询无限重复

#### Scenario: 同名别名取联合
- **WHEN** 两个可见的同名 alias 分别指向 `integer` 和 `string`
- **THEN** 该名称 SHALL 解析为 `integer | string`

#### Scenario: 类优先于同名别名
- **WHEN** 同一个名称同时有可见的 alias 和 class
- **THEN** 该名称 SHALL 只解析为合并后的类，不把 alias 值并入结果

#### Scenario: 局部声明不跨文件合并
- **WHEN** 一个文件声明局部类，另一文件以同名查询且没有可见的全局声明
- **THEN** 另一文件的查询 SHALL 保持未完成

### Requirement: 同键字段和换代有稳定结果

普通同键字段发生冲突时，类自身的声明字段 SHALL 优先于继承字段。不同文件的同名类声明 SHALL 按文件名排序，普通同键冲突取排序在前的项，不取联合。相同文件集合的发布顺序 SHALL NOT 改变合并结果。

#### Scenario: 反转发布顺序不改变同键读值
- **WHEN** `a.lua` 和 `b.lua` 分别在同名 class 里声明 `x: integer` 与 `x: string`，两份快照以相反顺序分别发布到两个 VM
- **THEN** 两个 VM 对该类字段 `x` 的查询 SHALL 均得到 `integer`

#### Scenario: 文件撤回使合并结果换代
- **WHEN** 两份同名 class 已完成合并，提供优先字段的快照随后被撤回
- **THEN** 重新查询 SHALL 使用仍可见的声明，不返回被撤回的字段结果

#### Scenario: 别名结果未完成时不缓存部分联合
- **WHEN** 已选 alias 的一项尚未解析完成，例如存在别名循环
- **THEN** 查询 SHALL 保持未完成，不把部分联合缓存为完整结果
