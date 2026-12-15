# return-invalidation Specification

## Purpose

保证函数返回集合补齐或变化后，调用方可以取得当前的返回值。即使第一次查询早于依赖就绪，也不会把残缺的返回集合长期保存在缓存中。

## Requirements

### Requirement: 返回集合变化必须让调用重算

未补齐的返回集合 SHALL NOT 产生可复用的完成态调用结果。新快照导致返回集合变化时，依赖旧返回集合的调用结果 SHALL 失效。失效时机和可复用范围遵守[求值上下文](../eval-context/spec.md)的约定。

#### Scenario: 早期求值留下的空返回集合不得定终身
- **WHEN** 调用曾在被调函数的返回集合尚未补齐时求值，随后返回集合就绪
- **THEN** 再次求值 SHALL 得到补齐后的返回类型，不沿用残缺结果

#### Scenario: 求值期内登记的失效不打断本次求值
- **WHEN** 产生变动的新 AST 在一次求值期间等待发布
- **THEN** 新 AST 与缓存换代 SHALL 在求值静默点一起生效
