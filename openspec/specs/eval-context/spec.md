# eval-context Specification

## Purpose

保证一次求值中的语法快照、声明索引和缓存保持一致。嵌套查询共享递归保护，编辑产生的新快照在求值退出后发布，避免复用未完成或过期的结果。

## Requirements

### Requirement: 求值期间不做缓存失效

一次求值 SHALL 使用同一代 AST、声明索引和语义缓存。文件快照发生变化或撤销时，主线程 SHALL 在求值静默点一起发布快照与声明索引，只更新受影响文件的绑定图。能证明安全时可保留未受影响的求值结果，否则 SHALL 清除整代求值缓存。

#### Scenario: 求值中登记的失效不打断本次求值
- **WHEN** 求值过程中登记了要发布的 AST 变更
- **THEN** 该求值 SHALL NOT 混用两代数据；新快照 SHALL 在该求值完成或取消退出后生效

#### Scenario: 更新一个文件的共享声明
- **WHEN** 文件 A 引用 B 的类型声明，B 更新该声明，A 的源码未变
- **THEN** A 的 AST 和词法绑定图可以复用，但新查询 SHALL 使用 B 当前的声明和求值结果

#### Scenario: 不影响先前结果的末尾编辑
- **WHEN** 文件末尾新增简单局部读取，VM 能证明旧读点的依赖不变
- **THEN** 保留的求值结果 SHALL 与基于新快照的全新分析一致

#### Scenario: 嵌套求值共享同一次求值期
- **WHEN** 求值 A 导致求值 B
- **THEN** B SHALL 属于同一次求值期，A 的环保护状态对 B 可见

#### Scenario: 求值异常退出不留下"永久锁"
- **WHEN** 求值过程中抛出异常
- **THEN** 求值期 SHALL 正确退出，之后仍可发布待生效的变更

### Requirement: 环保护用身份键集合表达

求值期的环保护 SHALL 按节点身份识别递归路径和重入。同一次求值的嵌套查询 SHALL 共享该上下文，互相独立的请求不得复用递归中的临时状态。

#### Scenario: 自引用节点返回占位而不是再次求值

- **WHEN** 节点 A 的求值过程中又请求 A 的值
- **THEN** SHALL 返回未完成态占位（不得再起一次求值），且该占位 SHALL NOT 被缓存为 A 的结果

#### Scenario: 跨节点互递归能收敛

- **WHEN** `union` / `intersection` / `table` 之间形成引用环（每个都请求对方的值）
- **THEN** 求值 SHALL 终止，结果 SHALL 是全部可达成员的一个稳定近似

### Requirement: 只缓存完成态

求值结果只有在**完成态**时才 SHALL 写入节点缓存；未完成态占位（`provisional` 一类）
SHALL NOT 进入缓存、SHALL NOT 作为最终值向外暴露（对外要么等算完、要么给出占位并由调用方识别）。

#### Scenario: 占位不得变成"早算就定终身"

- **WHEN** 某节点在依赖尚未就绪时被求值并返回占位
- **THEN** 之后依赖就绪、再次求值时 SHALL 得到真实结果（不得沿用占位或早期残缺结果）

### Requirement: 求值入口整段包在一次求值期内

悬浮、补全、文件诊断、定义、引用和实现查询在同一次语义求值中 SHALL 使用一致的快照。期间登记的失效 SHALL 推迟到求值结束后的静默点生效。

#### Scenario: 跳转请求期间的失效不打断本次求值

- **WHEN** `textDocument/definition` / `references` / `implementation` 的 provider 在求值中途
  登记了缓存失效
- **THEN** 该请求 SHALL 用同一批节点对象完成本次求值；失效 SHALL 在该请求的求值期结束后才生效

#### Scenario: 请求求值异常退出不留下永久锁

- **WHEN** 跳转入口的求值过程中抛出异常
- **THEN** 求值期 SHALL 被正确退出，后续请求仍能使用新快照
