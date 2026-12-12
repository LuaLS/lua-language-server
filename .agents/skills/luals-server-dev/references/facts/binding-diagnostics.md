# 事实台账：绑定阶段诊断

## F14 绑定错误与语义诊断独立输出（2026-12-12）

- 断言：六类绑定错误保持编译错误级别和同文件关联位置；只接受显式点名禁用。语义报告按码与起点保留首条，不覆盖同范围的绑定错误。
- 证据：`test/feature/diagnostic-vm.lua`、`test/feature/diagnostic/pull.lua`、`test/feature/diagnostic/push.lua` 覆盖绑定规则、禁用、UTF-8/16、冷热缓存及同范围三条报告。跳转找不到标签时标记标签名，不包含跳转关键字。
- 代码：`script/feature/diagnostic/providers/binding.lua` 消费当前图，`script/feature/diagnostic/init.lua` 先过滤后去重。下方未接入说明为历史状态。
- 状态：成立。换代时挂起的工作区和文件任务取消，未发布贡献和定时器清空；触发换代的任务自身也不再继续。无报告的块扫描同样可以让出和取消。

## F13 局部环境重绑的多路径注解

- 断言：局部环境各可达赋值来源均有类型注解、且声明及实际环境均明确缺少裸名时，报告 `undefined-env-child`；任一路径无注解或实际有字段时保守跳过。
- 证据：`test/feature/diagnostic-vm.lua` 的局部环境双分支、初始声明与分支重绑、无注解路径和已有字段反例；修复前双分支未报告。
- 代码：`script/vm/ast.lua` 保留赋值目标的注解来源；`script/feature/diagnostic/providers/undefined-global.lua` 按可达来源检查声明，再查询实际环境字段。
- 状态：成立（2026-12-08）；全部启用测试通过，目标工程语义诊断基线不可测。

## F12 cast 目标按环境字段声明而非值判断

- 断言：`unknown-cast-variable` 对局部重绑环境的裸名及字段链根名，存在可见声明时不报告，即使构造键或写入的值为 `nil`；完全缺失时精确报告根名，不能借用共享环境的同名全局。未知环境保守跳过。
- 证据：`test/feature/diagnostic-vm.lua` 覆盖构造键、裸名与显式环境写入、局部别名、类型字段、动态键、条件写入、重绑和快照替换；修复前值为 `nil` 的已声明字段误报。
- 代码：`script/vm/field.lua` 结合 VM 类型声明、表字段来源和可达写入查询声明状态；`script/feature/diagnostic/providers/unknown-cast-variable.lua` 按环境身份消费状态。
- 状态：成立（2026-12-08）；目标工程语义诊断入口未恢复，基线不可测。

2026-12-11 补充：局部绑定和 `_ENV` 无需查询全局环境即可跳过 `unknown-cast-variable`。原有回归通过；当前项目中该 provider 的 0.802 秒慢项不再超过 0.1 秒日志阈值。

## F11 重绑环境字段读写及未定义诊断

- 断言：绑定 `@type` 或 `@class` 的局部重绑环境中，声明和实际读点均明确缺少裸名字段时报告 `undefined-env-child`；已写入、条件写入、元表可能提供字段、宽索引、无注解及禁用该诊断时不报告。读点早于写入仍报告；重绑后旧环境写入不进入新环境。
- 证据：`test/feature/diagnostic-vm.lua` 覆盖注解记录、类、字段写入顺序、元表、索引、分支、共享环境别名重绑与诊断禁用；`test/vm/evaluation.lua` 覆盖裸字段写入、环境重绑、别名隔离和分支合流。
- 代码：`script/vm/ast.lua` 记录环境绑定与裸字段写入，`script/vm/flow.lua` 和 `script/vm/flow-read.lua` 记录读点来源；`script/vm/semantic.lua` 与 `script/vm/field.lua` 求值字段；`script/feature/diagnostic/providers/undefined-global.lua` 消费共享环境身份和字段缺失状态。
- 边界：隐式全局 `_ENV` 的重绑及更复杂的对象身份与元表仍需逐项验收；目标工程语义诊断入口尚未恢复，基线不可测。
- 状态：部分成立（2026-12-08）；本轮覆盖局部环境绑定。

## F10 真实标准库声明参与未定义全局检查

- 断言：从真实 scope meta 根读取并发布生成的 `basic.lua` 后，标准库 `print` 不报告 `undefined-global`；未声明的全局调用仍报告该诊断。
- 证据：`test/feature/diagnostic/deprecated-meta.lua`；不以手写标准库声明代替生成文件。
- 代码：`script/scope/load.lua` 构建 meta 根，`script/feature/diagnostic/providers/undefined-global.lua` 查询 VM 全局声明索引。
- 状态：成立（2026-12-08）；目标工程语义诊断入口尚未恢复，基线不可测。

## F1 `LOCAL_LIMIT` 在绑定阶段按活跃局部槽位检查

- 断言：一个函数中同时活跃的局部绑定超过 200 个时，VM.Graph 记录首次超限的绑定节点；参数、局部声明、局部函数和循环变量槽位均计入，同一词法函数的子块退出后释放局部槽位。Lua 5.4 及更新版本的泛型循环比 Lua 5.1 多一个隐藏槽位。
- 证据：`test/vm/binding-diagnostics.lua`（200/201 边界、参数、块作用域复用、局部函数、数值循环及 Lua 5.1/5.4 泛型循环）；用例同时断言 AST `errors` 为空。
- 代码：`script/parser/init.lua` 将解析版本保存在快照；`script/vm/ast.lua` 在构建绑定图时填充 `bindingDiagnostics`，错误码为 `LOCAL_LIMIT`，`node` 指向触发超限的名字节点。
- 状态：成立（2026-12-01）。绑定阶段诊断尚未接入 `Feature.Diagnostic`；源码范围转换及旧标签/跳转/显式全局/常量写入诊断归属仍待后续验收。

## F2 标签、常量写入与 Lua 5.5 全局声明在绑定阶段记录

- 断言：标签仅在跳转目标不可见时报告错误；跨过局部声明的跳转只在该局部于标签之后仍被读取或写入时报告 `JUMP_LOCAL_SCOPE`，闭包中的后续引用也计入。局部常量、Lua 5.5 数值循环控制变量及泛型循环的第一个变量不可重赋值；泛型循环的后续变量可写。Lua 5.5 显式全局常量的后续写入记录 `SET_CONST`，初始化不算重赋值。显式名字优先于通配声明；显式 `global *` 在内层具名全局声明中仍可见，而隐式通配全局在所在词法作用域出现全局声明后失效。
- 证据：`test/vm/binding-diagnostics.lua`（标签可见性、局部后续读写及闭包引用、常量写入、全局遮蔽/通配/词法作用域、Lua 5.5 编译器对照）；用例同时断言 AST `errors` 与 VM.Graph 诊断。
- 代码：`script/vm/binding-diagnostics.lua` 收集绑定诊断及局部引用；`script/vm/ast.lua` 在绑定图构建完成后挂接诊断；`script/vm/init.lua` 加载收集模块。
- 状态：成立（本轮验证）。绑定阶段诊断尚未接入 `Feature.Diagnostic`，VM.Graph 节点范围之外的端到端诊断行为未验收。

## F3 快照块结构与显式全局声明按词法块链解析

- 断言：直接持有语句的容器只有快照根（`chunk`）、`block` 与 `do` 节点；`if`/循环/函数体各自带独立 `block`。函数体块与根是标签解析的边界，`goto` 只能解析到同一词法函数内、自身块链上的同名标签，内层块同名标签优先。块链跨越函数边界继续向外，因此外层 `global`/`global function` 声明对闭包内引用可见；声明仅在其后可见，通配 `global *` 不把具体名字视为已声明。
- 证据：`test/feature/diagnostic-vm.lua`（`unused-label` 未用标签/被引用标签、`redefined-local` 的 do 块与嵌套块、`unknown-cast-variable` 的未定义与已声明对照，以及 Lua 5.5 `global x` 声明后的 cast）。
- 代码：`script/feature/diagnostic/block-scope.lua` 提供块列表、外层块与边界；`unused-label`、`unknown-cast-variable` 消费。
- 状态：成立（2026-12-03）。

## F4 声明与赋值的值序列按目标数比较，`<close>` 属性挂在名字节点首位

- 断言：`local`/`global`/`assign` 的目标节点从首个子节点起按数量链式排列，值节点随后继续链式排列；值序列末尾是调用或 `...` 时可展开，目标多于值时不报告缺值。`local x <close>` 的属性节点是名字节点的第一个子节点，kind 为 `attribute`，`data` 为属性名（`close`/`const`），因此判断 `<close>` 不能看名字的 `next`。
- 证据：`test/feature/diagnostic-vm.lua`（`unbalanced-assignments` 的调用展开与多目标、`redundant-value`、`close-non-object` 与 `unused-local` 的 `<close>` 跳过）。
- 代码：`script/feature/diagnostic/assignment.lua` 拆分目标与值并判断可展开；`close-non-object`、`unused-local` 读取 `attribute` 子节点。
- 状态：成立（2026-12-03）。

## F5 未定义全局读取使用快照绑定和共享环境写入

- 断言：默认共享环境中，未定义全局名的读取报告 `undefined-global`；有无类型注解的全局赋值、全局函数与跨文件声明的自定义全局函数均不报告，赋值为 `nil` 仍算已定义。局部同名赋值和局部 `_ENV` 中的写入即使进入同名索引候选，也不能替默认环境定义该名字。前一用例的声明撤销后，不再抑制下一用例的告警。
- 证据：`test/feature/diagnostic-vm.lua`（新增 15 条回归，含旧 `undefined-global` 五条用例的自定义全局等价对照；所有原 `print` 调用改用单独夹具文件声明的 `Consume`）。
- 代码：`script/feature/diagnostic/providers/undefined-global.lua` 复用 `global-scope.lua`，用绑定图的 `globalWrites` / `globalFieldWritesByNode` 验证索引候选；跳过写点、局部绑定、`_ENV` 以及由 `unknown-cast-variable` 负责的注解目标。支持 `globals` / `globalsRegex` 白名单与通用诊断禁用。
- 边界：本轮只检查 `graph.environments[node] == true` 的默认共享环境读取；重绑环境值中的缺名不在本轮验收内。标准库/meta 声明识别与真实 LSP 调度仍待独立集成验证，不要求裸 feature harness 加载标准库。
- 状态：成立（2026-12-03）。新增首条回归在注册前失败，迁移后诊断套件与全量测试通过；外部语义诊断入口未恢复，基线不可测。

2026-12-10 补充：跨快照读取能识别另一文件共享环境中的声明；另一文件局部 `_ENV` 中的同名赋值不抑制该诊断。证据：`test/feature/diagnostic-vm.lua` 的跨快照环境隔离回归。

## F6 共享环境的直接别名写入提供值与定义来源

- 断言：经默认环境的普通全局引用及两级局部别名写入，其他快照的裸全局名和显式字段读取均取得该值并跳回同一处写入；撤销环境引用的声明快照后不保留旧结果。局部遮蔽、环境重绑和读点存在不同对象的分支不归入共享环境。普通类的 `@class` 绑定字段赋值提供值和来源，`@type` 绑定字段写入不贡献给其他实例。
- 证据：`test/vm/evaluation.lua`、`test/feature/definition/special.lua`。
- 状态：成立（2026-12-04）。有限的直接别名链，不包含调用副作用、`__index` 来源与 `inject-field`；标准库声明用显式快照夹具验证，未验收 LSP 真实工作区标准库装载。

## F7 `global-element` 对同名未声明全局的每次赋值分别报告

- 断言：同一未声明全局名在两条独立赋值中分别产生 `global-element`，诊断范围各精确覆盖目标名称。
- 证据：`test/feature/diagnostic-vm.lua`（`REPEATED` 两次赋值及两个精确标记位置）。
- 代码：`script/feature/diagnostic/providers/global-element.lua` 遍历每条赋值并逐个检查目标；历史实现的去重条件检查 `reported[name] == true`，但实际只将该值设为 `false`，不会抑制后续同名报告。
- 状态：成立（2026-12-05）。新回归通过；无需改生产逻辑。

## F8 `duplicate-doc-field` 只报告相同函数类型签名

- 断言：同一注解组、同名的 LuaDoc 函数字段，仅在函数类型结构相同时报告 `duplicate-doc-field`；形参名不参与比较，任何签名结构不同的函数作为重载不报告。非函数字段仍按同名重复规则报告。
- 证据：`test/feature/diagnostic-vm.lua`（参数或返回类型不同的签名排除、形参名不同的相同签名精确正例，以及普通字段和索引字段重复）。
- 代码：`script/feature/diagnostic/providers/duplicate-doc-field.lua` 对函数类型 AST 结构比较节点 kind/data，并忽略形参名；其它字段仍复用原有重复判定。
- 状态：成立（2026-12-05）。新回归和诊断套件通过；旧单例完整迁入后清理。

## F9 类字段与字段方法可标记弃用

- 断言：紧邻类字段声明的 `---@deprecated` 只标记该字段，后续字段不继承弃用；读取或写入该字段或其函数类型字段方法时报告 `deprecated`，范围覆盖字段名；独立 `---@field` 不属于类时不提供弃用声明来源。
- 证据：`test/feature/diagnostic-vm.lua` 的弃用字段正反例及字段方法正例；`test/feature/diagnostic/deprecated-meta.lua` 验证真实 scope meta root 中只对弃用字段报告。
- 代码：`script/feature/diagnostic/providers/deprecated.lua` 收集 `cat-field` 键节点并通过 `VM:getFieldDefinitions` 与读写点字段来源匹配；跨快照声明复用 `collectDeprecated`，保持字段级弃用范围；字段赋值目标不计入普通写点排除集合。
- 状态：成立（2026-12-06）；`feature.diagnostic-vm` 与 `feature.diagnostic.deprecated-meta` 定向测试通过，真实 scope meta root 的字段范围已验收。
