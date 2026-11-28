# Spec Delta

## MODIFIED Requirements

### Requirement: 求值期间不做缓存失效

一次仍在执行的求值 SHALL 使用同一代 AST、声明索引和语义缓存。任一文件 AST 的有效状态变化（含移除）SHALL 在求值静默点随快照与索引更新一次发布；发布 SHALL 让整个所属 VM 的语义图缓存和求值结果缓存同时失效，不使用反向依赖图选取失效范围。

#### Scenario: 求值中登记的失效不打断本次求值
- **WHEN** 求值过程中登记了要发布的 AST 变更
- **THEN** 该求值 SHALL NOT 混用两代数据；新快照 SHALL 在该求值完成或取消退出后生效

#### Scenario: 修改一个文件使所有旧语义缓存不可复用
- **WHEN** 文件 A 和 B 都有语义图及求值缓存，且只更新 B 的 AST
- **THEN** 更新生效后的查询 SHALL NOT 复用 A 或 B 的旧语义图及旧求值结果；A 的未变 AST SHALL 可继续使用

#### Scenario: 嵌套求值共享同一次求值期
- **WHEN** 求值 A 导致求值 B
- **THEN** B SHALL 属于同一次求值期，A 的环保护状态对 B 可见

#### Scenario: 求值异常退出不留下"永久锁"
- **WHEN** 求值过程中抛出异常
- **THEN** 求值期 SHALL 正确退出，之后仍可发布待生效的变更
