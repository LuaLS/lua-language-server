# 局部判空流分析增量

## ADDED Requirements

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
