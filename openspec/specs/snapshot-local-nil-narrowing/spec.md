# snapshot-local-nil-narrowing Specification

## Purpose

让快照 VM 对同一函数或主块内的局部变量读取应用明确的判空事实，同时保持原声明类型不变，为后续控制流分析提供一个独立可验收的起点。

## Requirements

### Requirement: 真分支内只排除同一局部绑定的 nil 成员

在同一函数或主块内，`if value ~= nil then` 的真分支中，若已知局部绑定 `value` 的类型是包含 `nil` 的联合，且该读取前的判空事实仍成立，VM SHALL 只对该读取排除 `nil`。其他成员 SHALL 保留，声明类型 SHALL NOT 被改写。无法证明事实时 SHALL 保留原有读取行为。

#### Scenario: 分支内外使用同一个声明
- **WHEN** `value` 的原类型为 `string | nil`，分别查询条件之前、`if value ~= nil then` 的真分支内、`else` 内以及 `if` 之后对 `value` 的读取
- **THEN** 真分支内 SHALL 得到 `string`，其他三个读取 SHALL 仍得到 `string | nil`

#### Scenario: 排除 nil 不等于按真假收窄
- **WHEN** 原类型为 `boolean | nil` 的局部变量通过同一判空条件
- **THEN** 真分支的读取 SHALL 保留 `boolean`

#### Scenario: 同名局部和内层函数不继承事实
- **WHEN** 真分支内读取另一个同名局部绑定，或在内层函数中读取外层被判空的变量
- **THEN** 这些读取 SHALL 继续使用它们原有的类型

### Requirement: 局部写入使先前的判空事实失效

若同一绑定的写入可能发生在该判空检查与读取之间，VM SHALL NOT 使用先前的事实；本阶段 SHALL 继续用原有类型求值，不用赋值右侧更新读值。

#### Scenario: 写入前后各读一次
- **WHEN** 类型为 `string | nil` 的局部变量在真分支内先被读取，再被重新赋值，随后再次读取
- **THEN** 第一次读取 SHALL 得到 `string`，第二次 SHALL 保留 `string | nil`

#### Scenario: 内层分支可能写入
- **WHEN** 真分支内的嵌套条件分支可能给同一绑定赋值，之后在外层真分支内读取
- **THEN** 后续读取 SHALL NOT 继续沿用外层判空事实

### Requirement: 局部判空事实在可到达分支出口合流

同一函数或主块内，VM SHALL 在 `x ~= nil` 的真路径和 `x == nil` 的假路径识别同一局部绑定的非空事实。`if` 后的读取 SHALL 只采用所有可到达出口共有且仍有效的非空事实；缺少 `else` 时 SHALL 计入全部条件不成立的路径。明确由同一函数或主块的 `return` 终止的路径 SHALL NOT 参与合流。无法证明时 SHALL 保留原有读取行为。

#### Scenario: 判空后提前返回
- **WHEN** `x` 为 `string | nil`，且 `if x == nil then return end` 后读取 `x`
- **THEN** 该读取 SHALL 得到 `string`，声明仍为 `string | nil`

#### Scenario: 判空分支未终止
- **WHEN** `x` 为 `string | nil`，且 `if x == nil then end` 后读取 `x`
- **THEN** 该读取 SHALL 仍得到 `string | nil`

#### Scenario: 仅终止路径写入
- **WHEN** 已判空的 `x` 在一个分支中被写入且该分支随后明确返回，其他可到达路径没有写入
- **THEN** 后续读点 SHALL 保留非空事实；若写入路径没有返回，则 SHALL 不沿用该事实

#### Scenario: 内层函数返回
- **WHEN** 判空分支中的 `return` 只属于内层函数且外层分支仍可继续
- **THEN** VM SHALL NOT 把该外层分支排除在合流之外
