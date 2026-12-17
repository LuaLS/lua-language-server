# Spec Delta

## MODIFIED Requirements

### Requirement: 同名声明按类与别名分别合并

对于当前查询可见且受支持的非泛型声明，若有同名 class，解析 SHALL 只选 class，并合并其声明字段和继承关系；否则 SHALL 将各同名 alias 结果取联合。局部类型声明 SHALL NOT 泄漏到其他文件。无可见声明时，普通类型名 SHALL 仍作为同名的不透明名义类型求值，不得绑定不可见声明、替换为 `any` 或 `nil`；未定义名称由独立诊断报告。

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
- **THEN** 另一文件 SHALL 得到同名的不透明名义类型，不得读取局部类的字段或使用其定义位置
- **AND** 该类型名 SHALL 由独立诊断报告为未定义

#### Scenario: 移除全部别名后保留名称类型
- **WHEN** 一个函数返回由多个文件贡献的同名 alias，随后移除所有贡献
- **THEN** 新查询 SHALL 返回该名称的不透明名义类型，而非旧别名联合或未完成结果
- **AND** 再次发布该名称的声明后，新查询 SHALL 解析到当前声明
