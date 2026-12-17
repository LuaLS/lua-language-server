# Spec Delta

## MODIFIED Requirements

### Requirement: 返回集合变化必须让调用重算

未补齐的返回集合 SHALL NOT 产生可复用的完成态调用结果。新 AST 导致返回集合变化时，调用 SHALL 随 VM 整代失效；不要求登记到匹配函数的反向依赖。

#### Scenario: 早期求值留下的空返回集合不得定终身
- **WHEN** 调用曾在被调函数的返回集合尚未补齐时求值，随后返回集合就绪
- **THEN** 再次求值 SHALL 得到补齐后的返回类型，不沿用残缺结果

#### Scenario: 求值期内登记的失效不打断本次求值
- **WHEN** 产生变动的新 AST 在一次求值期间等待发布
- **THEN** 新 AST 与缓存换代 SHALL 在求值静默点一起生效
