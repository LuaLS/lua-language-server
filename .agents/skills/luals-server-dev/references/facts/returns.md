# 事实台账：多返回值 / 无界返回（vararg）

格式同 `narrowing.md`：断言 / 证据 / 代码 / 状态。

## 泛型与重载的稀疏表实参

- 断言：将泛型表实参放入返回类的类型实参时，稀疏数字键、负数键、非整数键和布尔键的值可读。筛选重载时，带固定键的普通表不会仅因这些键而留下不匹配的类候选。
- 反例：大下标的嵌套表不展开为长元组。调用前的局部写入可见，后续写入不回溯。捕获或动态改写无法排除时，求值不提供旧值。
- 证据：`test/vm/generic-nested-index.lua`。
- 代码：`script/vm/field.lua`、`script/vm/signature.lua`、`script/vm/signature-overload.lua`。
- 状态：成立。

## 可选链的假值短路保留原值

- 断言：`falsy` 模式下，短路分支保留实际的 `false` 或 `nil`。可选调用在正常分支上保留多返回值，在假值短路分支上只有一项，赋给第二个变量时补 `nil`。
- 反例：`??` 仍然只合并空值。可能短路并不妨碍执行分支检查错误实参。
- 证据：`test/vm/evaluation.lua`、`test/feature/optional-call.lua`。
- 代码：`script/vm/optional-chain.lua`、`script/vm/signature.lua`、`script/vm/signature-overload.lua`。
- 状态：成立。

## 可选调用在执行分支使用已知签名（2026-12-27）

- 断言：可选调用的唯一非空函数用于提示、回调参数推断和实参检查，可能短路时的返回仍含空值。可选调用不把后续可达语句判为不可达。
- 反例：普通未判空调用保持原诊断，括号中断可选链。仅有空值、同时含有非空非函数或有多个不同函数时不据其中一个生成签名。
- 证据：`test/feature/optional-call.lua`、`test/vm/evaluation.lua`、`test/feature/diagnostic-vm.lua`。
- 代码：`script/vm/ast.lua`、`script/vm/signature-overload.lua`、`script/vm/signature-context.lua`、`script/feature/calls.lua`、`script/feature/diagnostic/init.lua`、`script/feature/hover/providers.lua`。
- 状态：成立。

## 只有注解的空声明桩（2026-12-27）

- 断言：元文件里的空函数体增加诊断指令、类型、类、别名、转换或弃用标记后，仍不报告缺少返回。普通函数体只有注解时，报告位置为结束关键字的起点。有其他语句时，显式和隐式返回诊断都定位到最后一条语句末尾。
- 反例：函数体内声明方法、局部函数或执行赋值，外层仍需检查返回契约。带有方法定义的 Luvit 包装函数保留原诊断。
- 证据：`test/feature/diagnostic-vm.lua`。[对照](../../../../docs/v4-meta-audit.md#逻辑非和比较的确定结果)中 6 类仅有注解的元文件空声明不再误报，真实的函数体仍报告。
- 代码：`script/feature/diagnostic/providers/missing-return.lua`。
- 状态：成立。

## 重载参数数量与末位调用（2026-12-26）

- 断言：只有一个和三个形参的重载并存时，末位调用返回两项且没有前置实参，报告缺参。前面另有一个实参时调用合法。
- 证据：`test/feature/diagnostic/signature-pack.lua` 的 `consume` 用例还覆盖末位调用返回零项。一个或三个实参后再传入该调用，均不报告多参。两个实参后传入该调用仍报告缺参。
- 反例：包裹调用或变参的括号使表达式占一个槽位。裸变参可以提供余下的项，不能直接按一个实参检查。
- 代码：`script/feature/diagnostic/signature-info.lua` 和 `script/feature/diagnostic/providers/redundant-parameter.lua`。
- 状态：定向测试及全量测试通过。

## 返回局部对象时保留共同的非空字段（2026-12-25）

- 断言：调用点保留声明的可空返回类型。经过对象判空后，只在所有返回该对象的路径都已排除空值的一级字段上去掉空值，不排除布尔假值。
- 证据：`test/vm/return-fields.lua` 中，两个返回分支都检查了 `stats`，只有一个分支检查了 `active`。前者得到 `Stats`，后者仍可空。跨文件移除检查后，原调用点恢复可空。另一个用例确认 `false` 可以保留。
- 反例：`test/feature/diagnostic-vm.lua` 对其他对象和清空后的字段各报告一次判空警告。通过别名、未知键写入或传给可变参数后不保留证明。可选链保留对象为空产生的空值。
- 代码：`script/vm/flow.lua`、`script/vm/flow-mutation.lua`、`script/vm/return-fields.lua`、`script/vm/semantic.lua`。
- 状态：DM44 服务端原样验证。函数体内来自动态接口的局部值仍是 `any`，调用方读取的属性为 `ServerCharacterAttributes`。

## 单个形参的真假与返回值（2026-12-24）

- 断言：单个稳定形参的真假能区分返回值时，调用点按实参筛选返回路径，保留完整的一组结果。
- 证据：`test/vm/signature-body.lua` 的复制函数在 `21963a0d1` 上传入表仍返回 `Vector | nil`。现在传入表、零、空字符串或 `truly` 得到 `Vector`，传入假值或显式空值得到 `nil`。中间表达式可空时保留兜底值。`test/vm/evaluation.lua` 和 `test/vm/coder.lua` 验证自然结束与两组返回值。`test/feature/diagnostic-vm.lua` 只对可空和空值调用结果报告参数不匹配。
- 反例：实参省略、无法求值、真假不定、形参被改写、捕获写入或显式转换时保留联合。多形参判断不枚举组合。显式返回类型优先。
- 证据：`test/vm/signature-body.lua` 中，未知目标的方法调用使初始坐标求值未完成。仅补目标类型，保护分支中的复制结果和后续方法返回值的复制结果均为非空的 `Point`。
- 代码：`script/vm/flow-comparison.lua` 从现有流事实提取返回条件，`script/vm/signature.lua` 和 `script/vm/signature-body.lua` 在推断签名时保存短路结果，按调用筛选。
- 状态：成立。

## 标准库成功与失败的返回项数（2026-12-24）

- 断言：把加载结果完整传给断言，成功后只转发函数。文件操作首项判空可确定同次调用的消息和错误码。读取不存在的上值返回零项，遍历结束返回一个空值。
- 证据：`test/feature/stdlib.lua` 对照加载断言、进程退出、上值、协程、遍历与 LuaJIT 查询；`test/feature/stdlib-io.lua` 对照文件操作的两个分支。
- 代码：`meta/template/tools-lua.lua`、`meta/template/basic.lua`、`meta/template/package.lua`、`meta/template/io.lua`、`meta/template/os.lua`、`meta/template/debug.lua`、`meta/template/coroutine.lua`、`meta/template/ffi.lua`、`meta/template/jit.util.lua`。
- 状态：本机六个运行时均实测上值缺失时返回零项，空表遍历返回一项，文件打开失败返回三项。Lua 5.1 与默认 LuaJIT 的写入成功返回真值，其他四个版本返回文件对象。

## 旧式变长返回值（2026-12-23）

- 断言：`@return` 最后一项的后置省略号保留固定前缀。前缀后可以没有值，额外各项按同一类型检查。元组按整体重复。
- 证据：`test/parser/cats.lua` 核对节点与源码范围，`test/vm/signature-pack.lua` 核对首项、第三项及元组，`test/feature/hover.lua`、`test/feature/diagnostic-vm.lua` 核对悬浮和返回检查。
- 代码：`script/parser/cats.lua`、`script/vm/signature.lua`。
- 状态：成立。

## 内联函数的多返回值（2026-12-23）

- 断言：映射值类型和工厂返回类型中的内联函数可直接声明多个返回值。读取映射后调用能得到字符串类型的第二个结果，工厂返回的迭代器能得到整数类型的第二个结果。
- 证据：`test/parser/cats.lua`、`test/vm/signature-pack.lua`。显式括号后的匿名实参、回调后的具名与可选形参、参数属性、变参和表字段保留在外层。
- 代码：`script/parser/cats.lua`。
- 状态：成立。

## 已知实参与分支返回（2026-12-22）

- 断言：递归建表函数在深度为零时返回数字，其他深度返回表。传入非零深度后读取结果只得到表，传零仍得到数字。形参被改写、实参未知或已有显式返回注解时不按该比较筛选。
- 证据：`test/vm/signature-body.lua`、`test/feature/hover.lua`、`test/feature/diagnostic/signature-pack.lua`。未知全局读值不能当作已知空值。布尔值 `false` 可以是排除集合的唯一键。无关实参未能求值时仍可按已知参数筛选。
- 代码：`script/vm/flow-comparison.lua`、`script/vm/flow.lua`、`script/vm/signature-body.lua`、`script/vm/signature.lua`。
- 状态：成立。

## 未完成推断中的固定返回位置

- 断言：未注解函数返回两个无法求值的字段时，第二个位置读为 `any`，第三个读为 `nil`。已知只返回一项的函数仍在第二个位置补 `nil`。
- 证据：`test/vm/evaluation.lua`。utility 的 `hex.lua` 第 176、181 行悬浮从 `nil` 变为 `any`。未补充返回注解。
- 代码：`script/vm/signature.lua` 仅在末项不会展开时记录固定返回宽度。
- 状态：成立。

## 多组返回值简写与函数体检查

- 断言：`...[number, number] | nil` 在成功分支提供两个数字，失败分支只返回一个空值。两个显式展开分支与整体括号展开在悬浮、签名帮助和关联收窄中等价。展开分支后的元组别名仍按多值处理，显式嵌套的元组和数组分支各占一个位置。
- 反例：`...[true, table] | ...[false, string]` 的实现直接返回 `true` 与错误字符串时，改前逐项均通过，改后仅在字符串上报告 `type-return-mismatch`。真假都有候选的宽布尔值、未知的第二项和整组转发均不触发新增诊断。
- 证据：`test/parser/cats.lua`、`test/vm/signature-pack.lua`、`test/vm/narrowing.lua`、`test/feature/hover.lua`、`test/feature/diagnostic-vm.lua`。
- 代码：`script/parser/cats.lua`、`script/vm/annotation.lua`、`script/feature/diagnostic/providers/return-type-mismatch.lua`。
- 状态：成立。

## 返回元组展开与重复元素

- 断言：`...[1, 2]` 声明两个返回位置。返回 `1, 2` 不报错，第二项为 `3` 时定位到该项，缺少该项时报缺少返回值。`...: 1` 的第三个值仍要求为 `1`。`...: [1, 2]` 的第二个值是完整元组。
- 证据：`test/parser/cats.lua`、`test/vm/evaluation.lua`、`test/feature/diagnostic-vm.lua`。
- 代码：`script/parser/cats.lua`、`script/vm/signature.lua`、`script/vm/signature-pack.lua`、`script/feature/diagnostic/signature-info.lua`、`script/feature/diagnostic/providers/return-type-mismatch.lua`。
- 状态：成立。

## 唯一泛型签名与部分未知的实参（2026-12-24）

- 断言：其余实参独立绑定的泛型在普通函数、方法和单签名可调用对象上保留字面量，未知的单值实参原位补 `any`。
- 证据：`test/vm/evaluation.lua` 的 `first(1121, options)` 在修复前求值未完成，修复后为 `1121`。`test/feature/partial-signature.lua` 验证调用处悬浮和签名帮助的形参与返回值。`test/vm/type-value.lua` 验证 `rawget` 在提供方发布前、发布后和撤销后依次得到 `any`、`42`、`any`。
- 反例：多候选重载、所有显式实参求值失败和无法确定长度的末尾调用仍不完整。`test/vm/cache.lua` 模拟字段求值递归，解除后同一调用能重新得到 `1121`。
- 代码：`script/vm/signature-overload.lua`、`script/vm/signature.lua` 和 `script/vm/semantic.lua`。
- 状态：成立。

## 唯一非泛型调用签名与未完成的实参（2026-12-19）

- 证据：`test/vm/evaluation.lua` 的 Factory 只有一个非泛型签名时，未能求值的末位调用在改前使整个结果未完成，改后保留 integer。返回值取决于泛型参数或多个重载时仍未完成。
- 证据：`test/feature/constructor.lua` 通过仓库的 Class 库和跨文件的 Button 类复现。构造参数来自未知方法，改前局部实例显示 any，改后显示 Button。可空字段在直接赋值后能读取 integer 成员并注册回调。
- 代码：`script/vm/signature-overload.lua` 在只有一个非泛型候选时复用普通函数签名的返回求值。调用的参数检查仍由原诊断入口执行。

## 实参末尾的空返回（2026-12-18）

- 断言：末尾的裸调用已确定返回零个值时，不向重载匹配追加实参。之前的固定实参保留。
- 反例：显式返回 nil、带括号的调用或非末尾的调用均占一个槽。没有证明零返回时沿用原有返回包。
- 证据：`test/vm/signature-pack.lua` 核对零、一、二元重载。V3 的 param_match 第 55 行在修复前得到 number，修复后得到原断言 boolean。
- 代码：`script/vm/signature-overload.lua` 的实参展开读取签名已有的零返回计数。

## 未注解函数的签名回放（2026-12-16）

- 断言：只保留原形参注解时，仍有 105/252 个样本函数含未知返回槽。条件分支由其他参数控制时，直接采用下游形参契约可把合法输入推窄。
- 证据：[签名盲测、布尔联合计分与条件调用反例](../../../../docs/v4-trial-2026-12-16.md#未注解函数的签名盲测)。正反序查询的形参与返回槽类型名一致。递归函数 `next_byte` 的内部推断完成标志有差异。
- 代码：`script/vm/signature.lua` 的 `inferReturns`、`signatureForDisplay`，`script/vm/signature-context.lua` 的 `contextParameter` 和 `script/vm/signature-overload.lua` 的 `signatureForCall`。
- 状态：独立实验。原注解只作为对照，名称匹配不等价于语义正确。未改变正式推断策略。

## 尾部空返回与旧诊断 ID（2026-12-16）

- 断言：函数末尾空返回不再产生内置 `redundant-return`。声明必需返回值时仍报告 `missing-return-value`。旧配置和下一行抑制注解都不抑制 `redundant-return-value`。旧注解中的名称单独报告 `unknown-diag-code`，文案指出诊断已移除。
- 证据：`test/feature/diagnostic-vm.lua` 覆盖未注解、必需、可选和变参返回值以及旧 ID。旧抑制注解与多余返回值同时存在时，验证两个范围和已移除提示的文案。移除前空返回在字节范围 23 至 29 触发一条 Hint，移除后为零条。`test/feature/completion-vm.lua` 和 `test/tools/configuration.lua` 验证诊断名补全、扩展设置及中英文配置 schema。
- 代码：`script/config/compatibility.lua` 把已移除的 ID 与改名映射分开，`script/feature/diagnostic/providers/unknown-diag-code.lua` 对该历史名称提供已移除提示。
- 状态：成立（2026-12-16）。

## 声明不正常返回（2026-12-13）

- 断言：固定返回槽显式声明 `never` 时，稳定局部调用没有正常后继。常规零返回值函数仍可继续执行。变参尾槽、可选值或仍有可用值的联合不截断路径。重载只在对应签名上保留终止标记。
- 证据：`test/vm/narrowing.lua`、`test/vm/evaluation.lua`、`test/feature/diagnostic-vm.lua`。
- 状态：成立。未覆盖任意表达式求值后的反向收窄。

## 诊断：分支和循环中的返回类型

- 断言：`return-type-mismatch` 检查所属函数内分支、循环及嵌套块的返回语句，不把内层函数的返回归到外层签名；末位调用的联合返回槽仍按原契约检查。
- 证据：`test/feature/diagnostic-vm.lua` 的分支、`do`、`while`、内层函数隔离及联合返回包装用例。修复前分支用例应有两条报告，实际为零；修复后精确位置断言通过。
- 代码：`script/feature/diagnostic/providers/return-type-mismatch.lua` 复用 `script/feature/diagnostic/return-visitor.lua`，与返回数量诊断共享遍历边界。
- 状态：成立。目标扫描新发现 `doctor` 两个泛型助手允许空返回的签名问题；另一个 `lazytable` 动态键守卫报告通过等价的局部变量写法规避，不据此声称动态键字段收窄已补齐。

## 诊断：元文件中的空声明桩

- 断言：生成标准库根下或顶层带 `---@meta` 的文件中，不对空函数体报告 `missing-return`；元文件中有实现的函数和普通文件中的空函数仍按返回契约检查。
- 证据：`test/feature/diagnostic-vm.lua` 的元文件空桩与非空包装函数对照。目标工程 `a58fc7b01` 复扫只移除 Bee 元文件的 47 条 `missing-return`。
- 代码：`script/feature/diagnostic/providers/missing-return.lua`。
- 状态：成立。

## VM：固定返回槽保留基础组合类型

- 断言：直接 `---@return` 的可选、联合、交集及字面量进入固定返回槽；明确的 `nil` 和 `false` 是完整结果，未解析的联合成员使调用结果未完成。
- 证据：`test/vm/evaluation.lua`。改前 `---@return string?` 的调用结果为 `any`，改后为 `string | nil`。
- 代码：`script/vm/signature.lua`。
- 状态：成立；目标工程语义诊断入口尚未恢复，基线不可测。

## VM：可选链精确推导与返回路径

- 断言：接收者确定非 `nil` 时安全字段不额外加 `nil`；可能为 `nil` 时加缺值分支。可选调用的各返回槽、泛型与重载调用的末位开放实参保留正常路径和短路路径。
- 证据：`test/vm/evaluation.lua`。改前 `value?.name` 求值未完成。
- 旧引擎证据（Git `e9e6ab8fc`）：`test/coder/optchain.lua` 和 `test/node/fcall.lua`。
- 代码：`script/vm/field.lua`、`script/vm/signature.lua`、`script/vm/signature-overload.lua` 和 `script/vm/semantic.lua`。
- 状态：成立；类索引字段读取见下。目标工程语义诊断入口未恢复，基线不可测。

## VM：类的数字索引字段读取

- 断言：`---@field [number] string` 的普通和安全数字下标读取为 `string`；安全读取的接收者可为 `nil` 时结果为 `string | nil`。可选索引包含 `nil`；字面量键选择最窄匹配，动态键合并匹配结果。未解析的索引或值保持未完成。
- 证据：`test/vm/evaluation.lua`；改前 `box[1]` 求值未完成。类数字索引阶段后，多个宽索引同时匹配的读值仍未完成。
- 旧引擎证据（Git `e9e6ab8fc`）：`test/coder/optchain.lua`。
- 代码：`script/vm/field.lua`、`script/vm/type.lua`。
- 状态：成立；目标工程语义诊断入口未恢复，基线不可测。

## VM：泛型类约束原型

- 断言：泛型类形参约束按函数原型规则匹配，包括参数从左到右的宽窄比较和动态实参的特殊通道；无原型匹配时保留所有候选，未解析约束保持未完成，继承中的父类同样适用。
- 证据：`test/vm/evaluation.lua`；改前受约束的 `Box<integer>.item` 未完成，改后得到 `integer`。
- 代码：`script/vm/annotation.lua`、`script/vm/signature-overload.lua`。
- 状态：成立；目标工程语义诊断入口未恢复，基线不可测。

## VM：同名泛型别名与普通索引表

- 断言：同名别名按实参数量选择，普通别名与多个泛型别名可共存；匹配结果支持展开、字段读取、调用反推和跨文件换代。普通索引表的字面量键优先精确及最窄匹配，动态键合并可能命中的值，缺失键为 `nil`；未解析或冲突的匹配保持未完成。
- 证据：`test/vm/evaluation.lua`；改前 `---@type { [string]: boolean }` 的字段读取未完成，改后 `value.x` 为 `boolean`。
- 旧引擎证据（Git `e9e6ab8fc`）：`test/node/generic.lua`、`test/node/get.lua`。
- 代码：`script/vm/annotation.lua`、`script/vm/signature-alias.lua`、`script/vm/field.lua`。
- 状态：成立；目标工程语义诊断入口未恢复，基线不可测。

## VM：可选索引记录

- 断言：可选索引记录的命中值包含 `nil`；字面量索引优先、动态键合并各候选，带相同索引但不同具名字段的记录联合不合并。
- 证据：`test/vm/evaluation.lua` 的可选数字、字符串、多索引、动态键和混合记录联合用例；`test/feature/definition/field.lua` 的别名、同型联合和跨快照索引来源用例。
- 代码：`script/vm/annotation.lua`、`script/vm/type.lua`、`script/vm/field.lua`。
- 状态：成立（2026-12-06）；目标工程语义诊断入口尚未恢复，基线不可测。

## VM：固定元组下标读取

- 断言：固定元组按 Lua 数字键读取槽位，`1.0` 与 `1` 等价，零、负数及越界键返回 `nil`；动态数字键合并各槽，不额外补 `nil`，显式 `nil`、别名及可选链正常参与求值。
- 证据：`test/vm/evaluation.lua`；改前 `[string, boolean]` 的 `value[1.0]` 未完成，改后为 `string`。
- 代码：`script/vm/field.lua`。
- 状态：成立；目标工程语义诊断入口未恢复，基线不可测。

## VM：类索引跨继承的具体键优先

- 断言：父类具体字面量索引优先于子类匹配的宽索引，数字、字符串和布尔键均可读取；父类未解析时，子类宽索引不能确定结果。
- 证据：`test/vm/evaluation.lua`；改前父类 `['name']` 被子类 `[string]` 遮盖，改后读取父类具体键。
- 代码：`script/vm/field.lua`、`script/vm/type.lua`。
- 状态：成立；目标工程语义诊断入口未恢复，基线不可测。

## VM：类索引跨继承的宽窄匹配

- 断言：字面量键匹配父子类宽索引时，较窄的 `integer` 优先于 `number`、`string` 优先于 `any`；无法区分宽窄的父子索引保留子类结果，同一声明内重复索引保持未完成。
- 证据：`test/vm/evaluation.lua`；改前父类 `[integer]` 被子类 `[number]` 遮盖，改后读取父类索引。
- 代码：`script/vm/field.lua`、`script/vm/type.lua`。
- 状态：成立；目标工程语义诊断入口未恢复，基线不可测。

## VM：泛型类字段与继承实例

- 断言：泛型类实参代入具名字段、索引字段、嵌套类型和函数签名；泛型子类向父类传参，同一泛型父类以不同实参继承时分别参加索引匹配。泛型类的结构化和别名基类可读取字段，未解析实参保持未完成。
- 证据：`test/vm/evaluation.lua`；改前 `Box<string>.item` 和 `Map<string, number>` 的字段读取未完成，改后分别得到 `string` 和 `number`。
- 旧引擎证据（Git `e9e6ab8fc`）：`test/node/generic.lua`。
- 代码：`script/vm/annotation.lua`、`script/vm/field.lua`、`script/vm/signature.lua`。
- 状态：成立；目标工程语义诊断入口未恢复，基线不可测。

## VM：函数原型的宽窄匹配

- 断言：先按参数个数筛选，再从左到右比较字面量实参对应的形参宽窄；动态实参合并匹配结果，需要逆向相容才能匹配的原型保留为特殊通道。
- 证据：`test/vm/evaluation.lua`；改前 `(number, integer)` 与 `(integer, number)` 接收 `(1, 1)` 时返回两条路径，改后选择第二条。
- 代码：`script/vm/signature-overload.lua`、`script/vm/type.lua`。
- 状态：成立；目标工程语义诊断入口未恢复，基线不可测。

## 宿主：可选链按整链短路并保留开放返回值

- 断言：仅 `nil` 触发短路；短路覆盖同一连续链，括号结束该链，跳过的下标和实参不求值。`?:` 只检查接收者。链末调用正常返回全部值，短路时开放返回恰好一个 `nil`，固定槽赋值按 Lua 补足 `nil`。
- 证据：宿主子模块中的可选链测试，包括 `test_short_circuit_boundary`、`test_false_not_short_circuit`、`test_method_nil_errors`、`test_multi_value_return_count` 和实参、索引短路用例。
- 测试位置：`3rd/bee.lua/test/test_optional_chain.lua`。
- 代码：`3rd/bee.lua/3rd/lua-patch/optchain/README.md`。
- 状态：宿主测试已有断言；VM 的可选链已接入。

## VM：泛型返回保留联合结构

- 断言：显式泛型调用直接返回绑定的联合，保留 `nil` 成员；成员相同的联合绑定到同一泛型时不受成员顺序影响，成员不同仍回退为 `any`。变参展开也不丢失联合结构。
- 证据：`test/vm/evaluation.lua`。改前 `identity(input)` 的显示仍为 `string | nil`，但 `asUnion` 识别失败；改后直接调用、重复绑定和变参展开用例均通过。
- 代码：`script/vm/signature.lua`。
- 状态：成立；目标工程语义诊断入口尚未恢复，基线不可测。

## VM：泛型签名解析非泛型命名槽

- 断言：`fun<T>(value: T): (T, Status)` 中，`T` 按实参绑定，`Status` 按声明文件绑定并保留名字。相容性查询按需展开为 `false`；未绑定的返回名使调用未完成。
- 证据：`test/vm/evaluation.lua`、`test/vm/cache.lua`。普通读取保留别名，调用方同名别名不影响展开；换代后旧引用不能展开。`false | 'ok'` 经真值收窄只剩 `'ok'`，不会沿用原别名。
- 代码：`script/vm/signature.lua`、`script/vm/annotation.lua`。
- 状态：成立；目标工程语义诊断入口尚未恢复，基线不可测。

## VM：泛型绑定代入整个签名

- 断言：`fun<T>(value: T, other: T?): (T?, T | false, T & number, T)` 只从独立形参 `value` 推断 `T`，组合形参不参与反推；实例化不改写原签名。
- 证据：`test/vm/evaluation.lua`。实参 `42` 的首槽改前为 `any`，改后依次返回 `42 | nil`、`42 | false`、`42`、`42`；`false` 和 `nil` 槽位保留。组合类型中的别名按被调签名的声明文件解析，未解析成员使求值未完成。
- 代码：`script/vm/signature.lua`、`script/vm/annotation.lua`。
- 状态：成立；目标工程语义诊断入口尚未恢复，基线不可测。

## VM：泛型候选合并保留原始字面量

- 断言：同类字面量候选合并后仍保留原值，不区分实参注解来源。泛型自身的约束检查原始候选；不相容候选不参与推断，无合格候选时保留约束。
- 证据：`test/vm/evaluation.lua`。`choose(42, 21, 7)` 改前为 `any`，改后为 `42 | 21 | 7`；`T: 42 | 7` 收到 `21, 42` 得到 `42`，不退化为整个约束。
- 代码：`script/vm/signature.lua`。
- 状态：成立；目标工程语义诊断入口尚未恢复，基线不可测。

## VM：联合和交集形参反推

- 断言：联合只从固定分支未覆盖的实参成员反推；交集先验证固定分支，再把原值交给泛型。组合和独立槽复用候选合并。
- 证据：`test/vm/evaluation.lua`。`T | number` 接收 `string | number`，改前得到 `any`，改后得到 `string`；`(T & number, T)` 接收 `(42, 21)` 得到 `42 | 21`。
- 代码：`script/vm/signature.lua`。
- 状态：成立；目标工程语义诊断入口尚未恢复，基线不可测。

## VM：LuaCats 命名返回与签名视图

- 断言：`---@return <type> <name>` 的返回名按条目保留，调用从对应槽位取得注解类型；签名视图输出参数可选标记、泛型 `<T>` 列表、命名返回与函数体推断的返回行，匿名函数签名不注入调用方变量名。
- 证据：`test/parser/cats.lua`（返回名解析结构）、`test/vm/evaluation.lua`（命名返回两个槽位的值）、`test/feature/hover.lua`（可选标记、`<T>`、命名与推断返回行、匿名签名展示）。
- 代码：`script/parser/cats.lua` 解析返回名并挂到 `cat-entry-name`；`script/vm/signature.lua` 的 `declaredSignature` 保留名字、`inferFunctionReturns` 标记推断结果、`viewSignature` 输出各项；`script/feature/hover.lua` 只使用签名自身的名称。
- 状态：成立；目标工程语义诊断入口未恢复，基线不可测。

## F1 无界返回的 List：一个值 = 任意位置都有；多个值 = 只有前 min 个保证有
- 断言（单值无界）：`Node.List` 只有**一个值**且无上界（`max = false`，如 `rt.list({T}, 0, false)`）时，
  `select(i)` 对任意 i 都返回 `T`，**不加 `| NIL`**——即 `Node.List:select` 里的
  「无界单元素 list（vararg 语义）：视所有位置均存在，不加可选 | NIL」
- 断言（多值无界）：有多个值且无上界时，超出 `min` 的位置仍带 `| NIL`（`min` = 保证返回的个数，
  只有 `i == min` 不加）
- 旧引擎证据（Git `e9e6ab8fc`）：test/node/vararg.lua（`list({INTEGER}, 0, false)` → `integer?...`、`select(2)/(100)` = `integer`；
  `list({1,2}, 1, false)` → `select(1)=1`、`select(2)=2 | nil`）；
  test/node/fcall.lua（`return ...` 的函数，调用结果 `select(2)` = `unknown`）
- 代码：`script/node/list.lua`（`select` / `makeViews`）、`script/node/fcall.lua`（`FCall.returns`）
- 踩过的坑：`FCall.returns` 为「不定长返回（spread）」把末位元素**追加**成第二个值时，
  单值无界 list 变成两个值 → `select(2)` 起变成 `T | nil`
  （目标工程 `script/core/command/exportDocument.lua:13` 的 `doc.makeDoc` →
  `local docPath, mdPath = ...` 第二个值报 `any | nil` 就是这个）；现在仅当末位元素
  与已有最后一项不同才追加（`tail:simplify() ~= last:simplify()`）
- 试过（别重走）：把 `Function.returnsPack`（推断路径）的 `min` 从「值个数」改成
  「各 returnList 的 `min` 取最小」（想让 `return ...` 的函数 min = 0）——目标工程
  **+121 处误报**（`return-type-mismatch` 一片，形如 `await.lua:37 return ...`），已还原。
  要动那个 `min` 得先搞清它在 `return-type-mismatch` 里被当成什么用
- 状态：成立（2026-09-22；目标工程 373，本轮移除 4 / 新增 0）


## F2 调用的第 1 个返回值在部分时机解析成 `nil`（已满足，2026-10-08）
- 断言（未满足）：`local child = parseExp()`（**无 `---@return` 注解的递归局部函数**）之后，
  调用结果的第 1 个返回值应当是推断出来的返回类型（`{...} | nil`），
  而不是 `nil`；否则 `if child then` 会把它收窄成 `never`，分支内的读值退化成 nil，
  报一片 `need-check-nil`
- **2026-09-30 补充（面板残留的完整链条 + 两条新实测）**：
  - 插桩 `W:traceVar` / `W:traceRef`（目标工程 `compile.lua` 的 `local child = parseExp()`）：
    **每一次 walk** 里 `child` 的静态值都是 `nil`（`[childVar] local:child@3033 static=nil`），
    于是 `if child then` 把分支判死 ⇒ 分支内读点被写成 **`never`**（`[child3043] write value=never`）。
    **`never` 不含 nil ⇒ `need-check-nil` 不报** —— 这是批量 harness「看起来已修好」的原因。
  - 一旦发生**真实 flush**（长会话里随时发生），那些 `never` 被清掉 ⇒ 读值退回静态兜底
    （`parser.object | nil`）⇒ 报 `need-check-nil`（实测：强制 flush 场景下 `cv=nil value=nil`）。
    ⇒ 面板 `compile.lua:3043/3044` 一族 = **F2（错值 `never` 掩盖）+ flush 把它冲掉后暴露**，两个缺陷叠加，
    只修「重走」不够。
  - 新实测（**均不采用，已回退**）：
    1. `W:restart()` 里顺手 flush「本次 walk 写过的收窄节点」⇒ 强制 flush 场景**精确复现面板那批**：
       156 → 193（移除 3 / 新增 32 = 面板的 `compile.lua:1290/1387/1407/3043/3044/…`）；
       普通过程 154 → **174**（净变差）
    2. walk 内的收窄写入跳过 `setCurrentValue` 的 flush（`skipFlush`）⇒ 普通过程 154 → **174**
       （移除 10 / 新增 25），且**把 #21/#22 修好的族带回来**（`json-edit.lua:249/257/265/322/405`、
       `json.lua:427/435`）⇒ `setCurrentValue` 的 flush 是**承重**的（负责让依赖节点按位置重算），
       不能简单去掉
  - 下一步收窄：`W:traceVar` 里 `getStaticValue()` 对 `local child`（赋值来自调用）拿到的是**真 nil**
    —— 而 `getStaticValue()` 的兜底是 `rt.ANY`，能返回 nil 说明链上某条 getter 直接给了 nil
    （`assignValue` / `getGuessValue` / `select`），应从那里查，而不是只看 `List:select` 的空 list 分支
  - **2026-09-30 下午：钉到「异常实例」这一层，三条修法实测无效**：
    - 插桩 `FCall.returns`（空 list 时打印匹配到的函数）：`matched=1 retCalls=1 retList=1 firstVals=0`
      —— 匹配到的函数实例只收到过**一次 `addReturnList`，而且那条 list 是空的**
      （= coder 只为一条 bare `return` 发过 `addReturnList`），其 `returnsPack.min=0` ⇒ `select(1)` = nil。
    - 但**同一时刻**探针（`--probe-var=var:parseExp@3033`）给的是
      `fun(asAction…):{...} | parser.object | any | nil`（**有**返回值）⇒ 同一调用点的函数值
      **在不同运行阶段不一致**（探针不跑诊断/walk）。这就是 F2 的老症状，新证据指向
      「matched 到的那个实例不是有返回值的那个」或「该值在诊断阶段已退化成空」。
    - 实测无效（**均不采用，已回退**）：
      1. `Function:addReturnList` 里 `flushCache()` ⇒ 目标工程 154（0/0）
      2. 同上改为直接清 `returnsPack` 字段 ⇒ 154（0/0）⇒ **不是「缓存早了」**
      3. `FCall.returns` 空 list 时从 `head:each('function')` 里挑「有返回值」的成员兜底 ⇒
         `retFallback` **一次都没触发**（那个时刻 head 上就是没有带返回值的成员）⇒ **是求值时机问题**
    - 下一步入口：查「诊断阶段（walk 触发的那次求值）为什么该调用点拿到的实例/返回值是空的，
      而探针阶段是对的」—— 重点看 `FCall.matchedFuncs` 的 `head:each('function')` 实际遍历到哪些实例、
      以及 `Node.Variable.value` 的 `currentValue/guess/staticValue` 在那条路径上的来源。
  - **2026-09-30 调试图定位（根因链条已完整，修法仍未落地）**：
    在**运行中的 LS**（attach 11466，服务目标工程）里用调试器 + 落盘探针确认：
    - `local child = parseExp()` 编译成 `rt.select(call, 1)`；`Node.Select.value` 是 **getter 缓存字段**；
      它在「函数的返回集合还没齐时」被算过一次 **`nil`** 并**缓存住**，之后没有任何机制作废它。
      活状态实测：`local:child@3033 => variable | { parent: { [1]: nil } }`、
      `select#1@3033 => select | nil`，而**同一时刻**该函数 `retList=[1,1]`、`returnsPack` 完整 ✓
      ⇒ 就是「早期 nil 被缓存」（不是函数真的没返回值）。
    - 后果链：`child = nil` ⇒ `if child then` 判死 ⇒ 分支内读点被写成 `never`（批量 harness 因此不报）
      ⇒ 一旦有 flush 把 `never` 冲掉，读值退回 `nil` 类型 ⇒ 报 `need-check-nil`（面板那批）。
    - 同一进程两次分析结果不同也印证：LS 缓存里那份 30 条含 `3043/3044`；强制 `calculated=false`
      重算后的 63 条不含（need-check-nil 变成 3411/3417/…）。
    - 本轮修法实测（**均不采用，已回退**）：
      1. `Select.value` 取到 `nil` 类型且被调函数有返回值时「按函数的返回集合重算」——
         批量不回归（154，0/新增 0），但**面板无效**：那个 nil 是**已缓存**的，getter 不会再跑
      2. 同上但让「nil 结果**不缓存**」(`return value, false`) ⇒ 批量 154 → **移除 9 / 新增 34** ✗
         （`postfix.lua` 一片新误报：不缓存改变了取值时机）
      3. 依赖登记 `f:addRef(call)`（函数 → 调用）+ `addReturnList` 里**手术式**清依赖节点的缓存
         （`class.flush` 只清字段、不触发求值）⇒ 批量 **147k 层栈溢出**（`intersection.lua:19`，
         在 `undefined-field` provider 里）✗
      4. 早先的 `addReturnList` 里 `flushCache()`（0/0）与 `f:addRef` + eager flush（栈溢出）✗
    - 结论（下一轮的约束）：**「作废缓存」与「交集求值的终止性」强耦合**——清掉这些缓存会让
      intersection/intersection 派生值重算不收敛。要么解决这个耦合，要么改从
      「让函数返回值在 **Select 首次计算前** 就齐」入手（例如 `addReturnList` 的时机/顺序）。
      另一条低成本路线：目标侧给无注解的递归函数补 `---@return`（`returnsDef` 在编码期就有值，
      Select 首次计算即正确），但要注意别引入新的返回值不匹配诊断。
  - **2026-09-30 重试（在 `eval-context-unify` 落地之后，**仍不采用**）**：
    新前提 = ①求值期不失效（入口锁 + 静默点批量）；②`intersection` 环保护换成**结构签名键**
    （`Node.Intersection.EvalState`）；③只缓存完成态。
    重放 #24 那版（`FCall.matchedFuncs` 登记 `f:addRef(self)` + `Function:addReturnList` → `flushCache()`）：
    **仍 147014 层爆栈**，栈形同上次：`undefined-field provider → … → intersection.buildValues
    → rt.intersection(parts)（新节点）→ onCanCast → …`。
    **结论修正**：这条爆栈不是「签名环」（结构键也拦不住），而是**深度爆炸**——
    `buildValues` 里每层都新建交集节点、签名各不相同 ⇒ 结构键的环保护不触发；
    而 `values` getter 里的 `enterDepth` + `DEPTH_LIMIT = 64` **没有拦住这条路径**
    （`buildValues → rt.intersection(...) → 新节点的 value getter` 这条链上的计数/任务键需要另外查）。
    ⇒ 结论：**F2 的依赖边方案在「深度爆炸」修掉之前都不可能采用**；下一条入口是先查
    「为什么 `DEPTH_LIMIT` 没拦住 `buildValues` 的递归」，或走目标侧 `---@return`（C 方案）。
  - **2026-09-30 调试图定位（根因链条完整；含「谁先读它」与「为什么那时还没齐」的实证）**：
    在**运行中的 LS**（attach 11466，`🍄attach` 配置；服务目标工程）里用调试器 + 落盘探针确认：
    - **谁先读 `Select.value`**：不是 coder 期，而是**诊断 pass 里的 tracer walk**。
      三条由探针 `debug.traceback` 落盘的栈完全同形：
      `undefined-field provider → vfile:getNode → Variable.__getter.value → tracer:trace()
      → traceIf → traceIfChild → traceCondition → traceConditionUnit → traceEqual
      → traceByValue → isMultiValue → finalValue → Select.value`
      （即 `node.lua` 的 `finalValue`/`isMultiValue` 在 walk 期间读到了它。）
    - **为什么那时返回集合还是空**：读发生在**首次分析**期间（工作区索引/推断未完成），
      此刻被调函数的返回集合为空 ⇒ `select(1)` = `nil` 被**缓存**在 `Select.value`（getter 字段）上；
      之后没有任何机制作废它（见下「依赖边」）。
    - 活状态（同一时刻）：`local:child@3033 => variable | { parent: { [1]: nil } }`、
      `select#1@3033 => select | nil`，而被调函数 `retList=[1,1]`、`returnsPack` 视图**完整** ✓
      ⇒ 就是「早期 nil 被缓存」，不是函数真的没返回值。
    - 后果链：`child = nil` ⇒ `if child then` 判死 ⇒ 分支内读点被写成 `never`（批量 harness 因此不报）
      ⇒ 一旦有 flush 把 `never` 冲掉，读值退回 `nil` 类型 ⇒ 报 `need-check-nil`（面板那批）。
      旁证：同一进程两次分析结果不同 —— LS 缓存那份 30 条含 `3043/3044`；强制 `calculated=false`
      重算后（此时索引已就绪）的 63 条**不含**（need-check-nil 变成 3411/3417/…）。
  - **依赖边现状（代码坐标，2026-09-30 核对）**：
    - `script/node/select.lua:53-54`：`head:addRef(self)` / `key:addRef(self)` ⇒ **call → select ✓**
    - `script/node/fcall.lua:125-126`：`head:addRef(self)` / `args:addRef(self)` ⇒ **head 变量 / 实参 → call ✓**
    - **函数节点没有出边**：`FCall.matchedFuncs` 不登记 `f:addRef(call)`；
      `Function:addReturnList`（`function.lua:389`）只 `table.insert`、**不 flush**
      ⇒「函数返回集合补齐」传不到 call/select；函数自己的 `returnsPack`（getter 缓存）
      也不会因 `returnList` 变长而失效。
  - **失效为什么难做（本次实测 + 修正后的机制解释）**：
    - 实测：`addReturnList` 里单独 `flushCache()`（**不登记**函数→调用边）⇒ 批量 **0/0**（不炸，但也没用：
      消费端 `FCall.returns`/`Select.value` 各自的缓存还在）；一旦**登记** `f:addRef(call)`，
      再清（eager `flushCache()` 或只 `class.flush` 字段）⇒ **147k 层栈溢出**（`intersection.lua:19`，
      在 `undefined-field` provider 里）。
    - 机制（**不是**「缺缓存所以不收敛」——首次求值同样无缓存却收敛）：首次求值是**单调建立**、
      节点身份一致，环保护（按节点身份记录"正在算"）能认出环；**事后清缓存**发生在已被彼此引用的图上，
      重算会**新建等价节点**（身份变了）⇒ 环保护不再匹配 ⇒ 环重复展开 ⇒ 发散。
      叠加**范围/时机**：登记那条边后，清一个函数会顺着 `函数 → 调用 → select → 读过它们的并集/交集/表`
      一路清（每条 `return` 都触发、与其它文件的求值交错）⇒ 整片图的身份记忆被反复抹掉 ⇒ 不收敛。
      同现象先例：`classes.md` F25「试过 #2」的「每次新建节点，cast 缓存命中不了，表与类互转的递归不收敛」。
    - 结论：**不要在 flush / 依赖边上继续加力**。
  - **候选修法（本轮决定：都先不动，仅记账）**：
    - **A（窄、安全，用户暂不采用）**：不动缓存语义，只在 `ls.scope.onDidLoad` 那次刷新前把
      `vfile.diagnostic.calculated` 清掉，让「索引就绪后的那一趟」覆盖「首次 pass 的残缺结果」
      （实测依据：`calculated=false` 重算不再出 3043/3044）。
    - **B（正、难）**：让「函数返回集合变化」真正传到 call/select，同时保证失效不破坏交集收敛
      （例如失效只打标记、把重算推到静默期；或让 `addReturnList` 在 `Select` 首次计算之前完成）。
    - **C（目标侧）**：给无注解的递归函数补 `---@return`（`returnsDef` 编码期即有值）——
      要注意别引入新的返回值不匹配诊断。
- 证据（目标工程 `script/parser/compile.lua`，**29 条 need-check-nil** 全是这个形状）：
  - `if child then` 内部 `child.start`（3043/3112/3365/3411/3450 等）
  - 探针（目标工程）：`var:parseExp@3033:19-3033:26` 的 view = `fun(…):{...} | nil` ✓，
    但**同一个调用点**的 `head` 视图 = `fun(…):nil`（`FCall:onView`），
    `selHead=fcall selKey=value:1 headReturns=nil selValue=nil` →
    `List:select(1)` 对**空 list** 返回 `nil`（`script/node/list.lua:128-130` 的
    `values[key] or values[#values] or NIL`）
  - 同一节点在不同时机/顺序下的 view 不一致（探针一次给 `{...}`、一次给 `nil`）⇒ 与
    「编译早期算出来的缓存」有关
- 代码：`script/node/function.lua`（`returnsPack` / `returnList` / `returnsDef`）、
  `script/node/fcall.lua`（`returns`）、`script/node/list.lua`（`select`）；
  以及 `script/node/tracer.lua`（收窄值随 `class.flush` 失效后不重跑）
- 试过（2026-09-24，见 openspec change `tracer-flush-retrace`，**均不采用已回退**）：
  1. Tracer 按「flush 代数」重跑 walk（`Node.Runtime.traceEpoch` + `Walker.epoch/running`）——
     目标工程 276 → 276（0/0）。诊断链说明这条路不完整：walk **内部**的写入会互相 flush
     （`setCurrentValue` 会把自己登记进 flush 列表），早期写入的值在同一趟 walk 里就被清掉，
     代数却已在 walk 结束时对齐 ⇒ 不重跑；要彻底修得让 walk 的写入不受同趟 flush 影响
     （例如先收集 `written` 再统一写入，或写入后按需 `rawset` 回填）
  2. `Function:addReturnDef` / `addReturnList` 里 `flushCache()`（返回值集合变了让 `returnsPack` 重算）——
     目标工程 276 → 276（0/0），说明这个空 list 不是（只是）early-cache 造成的
- 状态：未满足（open）。下一步：先查清「调用点 head 的返回类型为什么是 `nil`」——
  是 `matchedFuncs` 拿到了另一个函数实例（generic resolve / clone），还是 `returnsPack`
  在递归求值中被当成 `PROVISIONAL` 后缓存
- **2026-09-30 前置障碍已解除（护栏装错了层，见 `casts.md` F3）**：147k 爆栈**不是** `intersection`
  的 `DEPTH_LIMIT` 失效，而是**护栏不在失控链上** —— 失控在 `Node:canCast` 的递归
  （`castCache` 身份键对不上：每层新建节点）。实测 `maxNesting=9` / `bailDepth=0` / `states=0` /
  `tasks=0` / `rts=1` 排除了状态/任务/运行时分片。落地 `CAST_DEPTH_LIMIT = 64` 后重放本条的依赖边补丁：
  **不再爆栈**，目标工程 **154 → 149（移除 5 / 新增 0）**（仅护栏则 154 → 154，0/0）
  ⇒ 依赖边方案（`FCall.matchedFuncs` 加 `f:addRef(self)`、`Function:addReturnList` 加 `flushCache()`）
  **从「不可采用」变为「可采用」**；下一步是带**面板**验证的一轮（本轮结论只说明它可跑通、批量不回归）。
- **2026-10-08 依赖边已落地（OpenSpec change `f2-dependency-edge`）**：
  - 改动 = 上面那两行（`script/node/fcall.lua` 的 `f:addRef(self)` + `script/node/function.lua` 的
    `addReturnList → flushCache()`），零其他改动。
  - 数字：目标工程 **154 → 149（移除 5 / 新增 0）**，移除的正是**同一族**：
    `compile.lua:3365(x2) / 3375 / 3411 / 3417`（`child` / `exp` 的 `need-check-nil` / `undefined-field`，
    与面板的 `3043/3044` 同形 —— 都来自「早期空返回集合被缓存」）。全量 `--test` 绿、本仓库面板 0。
  - **踩坑（重要）**：落地前必须在 `canCast` 护栏里去掉「失效点清 `castDepth`」那行 ——
    依赖边让失效在递归中途频繁发生，一清护栏就形同不存在（实测复现 `intersection.lua:151` 栈溢出）；
    详见 `casts.md` F3 的「坑」。
  - 面板侧（目标工程长会话）：`compile.lua:3043/3044` 一族应在用户编辑器里消失（**待用户确认**）；
    两行改动，若出现新问题直接回退本 change。
  - 状态：**已满足（2026-10-08）** —— 用户确认目标工程面板 `compile.lua:3043/3044` 一族**不再报**；
    批量侧同时移除同族 5 条（`compile.lua:3365(x2)/3375/3411/3417`）。

## F3 泛型 for 的循环变量在部分时机退回「列表值」而不是元素（未满足）

- 断言（未满足）：`for _, v in ipairs(list)` 的循环变量 `v` 应当恒为 `list` 的**元素**类型；
  现在在「循环前用形参注解比实参宽的调用过同一个表」（如 `countList(returns)`，形参
  `Obj[] | nil`）+ 循环体内嵌套 if 的读位置上，`v` 会解析成**列表值本身**
  （`Obj[] | nil`）⇒ 元素字段读误报「未定义字段」
- 证据（仓库内最小复现）：`test/project/repro/ipairs-narrow-field.lua`
  （去掉文件里的 `---@diagnostic disable-next-line: undefined-field` 即见
  `ipairs-narrow-field.lua:34 | start = ret.start | Undefined field start`）；
  变量在文件不同读位置上取值不一致：循环体内 `countList(ret)` 处 = `any`、
  嵌套 if 里的读 = 列表值（这种「同一变量不同位置取值不同」与 F2、`narrowing.md` F19 同族）
- 目标工程同族：`script/core/diagnostics/missing-return-value.lua:30/31`（`ret.start`）、
  `script/parser/compile.lua:3451`（`c.finish`，`c = parseExp()`），
  以及 `script/utils/init.lua` 一族的 `undefined-field` 残留
- 代码：`script/vm/coder/block.lua`（`for` 的 `forf`/`fors`/`forvar`/`forcall` + 循环变量
  `rt.select(call, i)`）、`script/node/select.lua`、`script/node/fcall.lua`、
  `script/node/list.lua`（元素/`select` 语义）、`script/node/tracer.lua`（读位置取 flow 值 / 静态兜底）
- 机制线索：编码器把循环变量建成 `select(fcall(iterator, {状态, 控制}), i)`；
  `fors` 取的是 explist 的第 2 个值（迭代器的 state = 原表），元素类型要靠
  「泛型 V 在 ipairs 调用时绑定」；一旦泛型绑定退化（truthy 之类标记做参数），
  V 就丢，部分路径退回 state。
  诱因与「读到未收窄值」（`narrowing.md` F19）重叠，但成因在**循环变量的取值建模**上
- 追加证据（2026-09-29，目标工程 `core/diagnostics/missing-return-value.lua` 探针）：
  **同一个循环变量 `ret` 在不同读位置取值不同** ——
  `var:ret@25`（声明）= `any`、`var:ret@26`（循环体顶层，正好是 `vm.countList(ret)` 的实参读）= `any`、
  `var:ret@30` / `@31`（`local rmin, rmax = vm.countList(ret)` 之后的嵌套 if 里，即报错处）
  = `parser.object[] | nil`、第二个循环的 `var:ret@39` / `@40` = `never`。
  ⇒ 循环变量进循环时是对的（`any`＝未知元素），**调用 + 结果比较之后退回未收窄的「声明类型」**
  （`returns? parser.object[]` 的 `parser.object[] | nil`），更深的读位置甚至是 `never`
- 诊断侧的另一半（现象自相矛盾的原因）：`undefined-field` 的 provider 检查的是**基值**
  （`ret` = `parser.object[] | nil` ⇒ `Array` 不认具名字段 ⇒ `exists = false` ⇒ 报），
  而读值/悬浮走的是**读节点自己的值**（= `any`，tracer 的宽松路径）
- 归因（按注解判）：`returns` 声明是 `parser.object[]?`，其元素 = `parser.object | nil`，
  **`start` 是有的** ⇒ 按注解 `ret.start` 不该报 ⇒ 这条是**我们的**缺口（循环变量/元素解析），
  不是目标工程注解问题。两个观察到的诱因（都可能是真凶，下一步用二分确认）：
  1. `for …, v in ipairs(returns)` 里 `<迭代对象>` 是**未收窄**的 `parser.object[] | nil`
     （守卫的 truthy 收窄只体现在读点，槽位仍是声明类型）⇒ 元素/泛型 V 解析退化，
     `v` 退回「迭代对象的表值」；
  2. `local rmin, rmax = vm.countList(ret)` 之后对结果做比较（`rmax < min` / `rmin == rmax`）
     会走 `W:traceLink` 的「间接窄化」→ `W:traceCallEqual`，按 **形参注解** 反推实参
     ⇒ `ret` 被写成 `parser.object[] | nil`（形参 `list: parser.object[]?`，`vm/function.lua:291`）
- 试过的候选（别再重复）：
  1. 让 walker 按 flush 代数重跑 —— 目标 276 → 276；放宽触发条件会 C 栈溢出（`narrowing.md` F19 记）
  2. 让「参数反推」只写回该次读取、不污染变量后续读取（对齐内联 cast 的既有设计）—— **未测**，
     要量：会不会丢掉 `pcall/load` 一族依赖「实参被形参收窄」的既有行为
- **二分结论（2026-09-29 实测，基线 218）**：
  - 候选 ② **就是这两条的元凶**：把 `W:traceLink` 的间接窄化（`tracer.lua:1053-1062` →
    `W:traceCallEqual`）整段停掉 ⇒ `missing-return-value.lua:30/31` 消失，
    但整体 **移除 6 / 新增 7**（净 +1）⇒ **不可整段停**：它同时修掉
    `compile.lua:2789`、`vm/operator.lua:199/205/223`，并挡住 `cli/doc/export.lua:122`、
    `newline-call.lua:46/49`（是**承重**机制，不是纯误报源）
  - 候选 ①（`ipairs(<未收窄表>)` 的元素解析）**不是**这两条的成因：
    停掉 ② 后复现文件里 `ret` 各位置都回到 `repro.Obj`
- **目标侧候选（实测 218 → 217：移除 2 / 新增 1，未采用）**：
  `vm/function.lua:291` 的 `---@param list parser.object[]?` 太**窄**——
  `countList` 的 7 个调用点里 6 个传的是单个 `parser.object`
  （`source.args` / `return` 节点等，按目标工程自己的约定「节点 = 带编号子项」），
  只有 `vm/function.lua:203` 传真正的 `parser.object[]`。
  把它放宽成 `parser.object | parser.object[] | nil` ⇒ 30/31 消失，但本体里
  `local lastArg = list[#list]` 读值变宽、`lastArg.type == 'call'` 的收窄没生效 ⇒
  `function.lua:319` 新增一条 `Cannot assign <并集> to parameter parser.object`
  ⇒ 要**两处一起**（参数注解 + 本体元素读的收窄/注解），或先修「字段判等收窄没作用在索引读值上」那个缺口
- **目标侧落地（2026-09-29，已采用，218 → 216）**：两处一起改 ——
  1. `vm/function.lua:291`：`---@param list parser.object | parser.object[] | nil`
     （与 7 个调用点里 6 个传单节点的事实对齐）；
  2. `vm/function.lua:300`：`local lastArg = list[#list]--[[@as parser.object?]]`
     （元素读在参数变宽后是并集，出调用点前断言回节点；`if not lastArg` 的判空仍在，`?` 保住 nil）。
  实测 **218 → 216（移除 2 / 新增 0）**：`missing-return-value.lua:30/31` 消失，
  且不再冒出 `function.lua:319`。全量 `--test` 绿（本仓库无改动）、面板 0。
- 余下的**引擎侧**候选（本轮用目标侧 cast 绕过了，仍值得单独量）：
  1. 「字段判等收窄」作用在**索引读出来的值**上不生效（`list[#list]` 后 `lastArg.type == 'call'`
     没能把并集收窄回节点）——注意其中「字段不存在（读值 = `never`）」的成员被判成
     「可能相等」（`NEVER:canCast(任意)` = true）也是原因之一；
  2. 「参数反推写回变量」是否该只作用于该次读取（整段停是净变差，见上）
- 状态：目标工程侧已收敛（218 → 216）；引擎侧两个候选仍 open

## VM：LuaCats 重载选择与多返回槽相关收窄

- 断言：`---@overload` 集合与 `VM.Union` 分离；调用按实参确定匹配并按最接近元数及参数特异性选择。无确定匹配时保留全部候选，平局或互不支配的候选均参与返回值合并。多返回槽逐槽合并，缺少的槽位按 `nil` 补齐；同一调用的兄弟槽位在分支读点可按原始候选包相关收窄。
- 证据：`test/vm/evaluation.lua`（字面量 `false`、可选/缺省参数、变参、无匹配、`any` 实参、基签名、候选并集及槽位 `nil` 补齐）；`test/vm/narrowing.lua`（兄弟槽真假收窄、合流、重赋值、闭包写入、`---@cast` 覆盖及分支读点）。
- 代码：`script/vm/signature-overload.lua` 解析候选、调用选择及返回槽过滤；`script/vm/ast.lua` 为展开尾调用的首个目标保留返回槽，并维护声明级来源；`script/vm/semantic.lua` 从声明级来源解析分支读点；`script/vm/flow.lua` 只记录同一稳定调用源的兄弟槽事实，并在重赋值、捕获写入或 cast 覆盖时保守跳过。
- 边界：调用分派与函数签名结构相容性独立验收；重载集合仍作为 `function` 值识别。
- 状态：成立；`bin\\lua-language-server.exe --test vm` 通过，目标工程语义诊断入口未启用，基线不可测。

## VM：函数签名集合相容性

- 断言：目标集合的每个签名须被源集合中的至少一个签名覆盖；普通源联合仍须全部成员相容。固定签名形参逆变、返回槽协变；可选槽包含 `nil`，缺失固定槽按 `nil` 比较，多余槽可忽略，变参按尾元素比较。保持 `any`、`unknown`、`never` 和基础 `function` 的既有相容规则。
- 证据：`test/vm/type-compatibility.lua`（基签名和重载覆盖、源和目标函数联合、双向不匹配、参数与返回方向、可选槽、缺槽、变参、嵌套回调、命名别名及未实例化泛型）。
- 代码：`script/vm/type.lua` 在联合与基础类型规则之后分派结构化函数比较；`script/vm/signature-overload.lua` 比较参数包和返回包，逐个覆盖目标签名，保留未判定状态。
- 边界：尚未实例化的泛型签名保持未判定，不按 `any` 处理；不新增调用行为或接入语义诊断。
- 状态：成立；`bin\\lua-language-server.exe --test vm` 通过，目标工程语义诊断入口未启用，基线不可测。

## 重载的返回值丢弃检查

- 断言：同一声明的 `@nodiscard` 作用于主签名及其显式重载。同一 `@meta` 中分别声明的重载各自保留标记。局部函数见证及其别名作为函数或类表的调用重载时保留原标记。多条最佳匹配全部带标记才报告 `discard-returns`。
- 反例：读取带标记、写入不带标记时，不能仅因存在读取签名就诊断写入。布尔值或 `any` 无法确定读写时不报。混合标记的重载没有匹配时，提示用的字面量候选不能作为诊断依据。普通单签名及同组标记一致时不需要额外求实参。
- 证据：`test/feature/diagnostic/discard-returns.lua` 的跨文件样例改前命中 15 处，期望 8 处。修复后逐段比对诊断范围，并覆盖可选调用、别名、无匹配和同样匹配的多个读取签名。按 Lua 5.1 至 5.5 和 LuaJIT 生成标准库，区分查询和设置，检查缺参、多参及参数类型诊断。`test/feature/stdlib.lua`、`test/feature/stdlib-io.lua` 核对返回类型和多返回值。
- 状态：上述测试及全量套件通过。独立 stdio 对同名声明、见证、见证别名和可调用类表分别执行读写，均只诊断读取。对调标记时只诊断写入。

## VM：`async` / `nodiscard` 签名标记

- 断言：函数签名携带 `async` 与 `nodiscard` 标记。`---@async`、`---@nodiscard` 出现在函数签名注解分组内（含没有 `@param`/`@return` 的纯标记分组）时生效；`async fun(...)` 类型自身的标记透传到签名。标记随泛型实例化复制，`viewSignature` 在 `async` 时输出 `async function`。函数声明、`local function`、`local f = function()`、括号包裹的局部函数字面量与带前置注解分组的赋值函数字面量均按分组挂接签名注解；表构造字段的前置 `---@async` 绑定到该字段的函数字面量。行尾 `---@async` 也能使局部函数字面量和表构造回调函数字面量的函数体成为异步上下文。`do`/`if`/`repeat` 等非注解语句会断开分组挂接。
- 证据：`test/parser/snapshot.lua`（表构造函数字段前置 `---@async` 记录）；`test/feature/diagnostic-vm.lua`（`discard-returns` 的 `@nodiscard` 分组、`await-in-sync` 的 `---@async`、`async fun()`、异步形参上下文、局部和表构造回调函数字面量体内异步调用、赋值函数字面量，以及循环、嵌套 IIFE 和 `do`/`if`/`repeat` 中括号函数字面量前置注解）。
- 代码：`script/parser/expression.lua` 为表构造字段函数字面量记录前置异步标记；`script/vm/ast.lua` 解包括号函数字面量，并将局部初始化/赋值语句的签名注解分组挂到内部函数节点；`script/vm/signature.lua` 收集分组标记并复制到实例签名。
- 边界：行尾 `---@async` 仍只绑定到解析器能唯一确定的函数边界；表构造字段前置注解只标记函数字面量，不将该标记泄漏到后续字段。
- 状态：成立（2026-12-03）；受限于上述边界。

## VM：声明签名直接读取注解节点

- 断言：带尾注的 `@return` 仍在子链中保留全部返回条目及其顺序；声明签名沿该链读取返回槽，泛型与标记按同一快照的注解分组索引读取，无需为每个函数或返回注解重新遍历整份 AST。
- 证据：`test/parser/snapshot.lua` 验证双返回条目和尾注并存，改前失败；`test/vm/coder.lua` 验证带尾注的声明签名仍能推断各返回槽；`test/feature/diagnostic-vm.lua` 验证原有泛型及 `async`、`nodiscard` 标记行为。
- 代码：`script/parser/cats.lua` 保留返回条目尾节点；`script/vm/signature.lua` 沿子链读取返回槽，按不可变 AST 快照弱缓存注解分组。
- 状态：成立（2026-12-11）；全量启用测试通过。

## 诊断：签名槽位计数与 nil 兼容性

- 断言：最少实参数量取从右往左第一个不可 `nil` 的形参下标；形参未注解按 `any`、基础非空类型名（`boolean`/`string`/`integer`/`float`/`number`/`table`/`function`/`thread`/`userdata`）不可 `nil`，其余按可能 `nil`。最多实参数量为形参数量，变参签名视为无限。`missing-return-value` 的必要数量统计 spread 之前非可选且不可 `nil` 的固定注解槽；函数类型的 variadic/spread 尾槽不计入，普通 LuaDoc 变参签名记录固定前缀长度；纯变参签名最低必需数为 0。函数类型未写返回列表时最少必需数与返回槽上限均为 0；函数声明未注解返回时仍由 `canInferReturns` 表示未知。返回槽上限和调用展开仍把 `...` 总数视为未知。重载返回数量不同时，函数体返回满足任一已知签名的最小必需数量即可。末位实参为调用时，按实参匹配重载后以仍匹配结果的最小保证返回数展开；若任一仍匹配候选的返回数未知，则整体跳过缺参诊断；带固定前缀的 `...` 变参返回也按总数未知处理。函数体推断完成且至少一条可达路径上所有返回均无值时，签名单独记录推断返回数为 0，不改变原 `any` 返回类型视图；末位调用以展开数量替换其实参占位。方法调用按隐式 `self` 平移最少/最多数量。
- 证据：`test/feature/diagnostic-vm.lua`（`missing-parameter` 的 `any`/`boolean` 组合、`pair()` 展开、`source()` 未知返回与固定前缀 `spread()` 变参返回均跳过、空函数体/裸 `return`/泛型实例的零返回展开、`values(true)`/`values(false)` 重载分派、多个布尔重载候选仍匹配时取最小返回数、已知短返回候选与未知变参返回候选仍匹配时跳过及可空返回槽仍计入实参数；`missing-return-value` 的可选返回、调用展开、重载最小必需数量、普通声明和函数类型重载的固定 spread 前缀正例、纯变参负例、嵌套块中的精确位置正例及内层函数边界负例；无返回列表的 `fun(flag: false)` 重载不要求返回值且限制最多返回槽为 0）；`test/vm/evaluation.lua`（空函数签名仍保持 `any` 返回视图）；`redundant-parameter` 的变参/重载/方法；`redundant-return-value` 的返回槽上限。
- 代码：`script/feature/diagnostic/signature-info.lua` 的 `returnSlots`、`requiredReturns`；`script/feature/diagnostic/providers/missing-parameter.lua` 的展开计数；`script/feature/diagnostic/providers/redundant-parameter.lua`、`missing-return-value.lua` 的嵌套块遍历与内层函数隔离、`redundant-return-value.lua`；`script/vm/signature.lua` 的返回包来源签名、零返回元数推断及 `variadicReturnPrefix` 元数据；`script/vm/semantic.lua` 的 `VM.ValuePack`。
- 状态：成立（2026-12-05）；`missing-return-value` 检查固定变参前缀及嵌套块返回，不穿透内层函数；无返回列表的函数类型最少/最多均为 0；调用展开数量仍未知。

## 诊断：嵌套块中的多余返回值

- 断言：`redundant-return-value` 检查当前函数体内嵌套块中的 `return`，但不把内层函数的返回按外层签名计数。
- 证据：`test/feature/diagnostic-vm.lua`（嵌套 `if` 中多余值的精确位置正例；内层函数返回不受外层签名影响的负例）。
- 代码：`script/feature/diagnostic/return-visitor.lua`；`script/feature/diagnostic/providers/redundant-return-value.lua`。
- 状态：成立（2026-12-05）；与 `missing-return-value` 共用遍历器，跳过内层函数。

## 诊断：实参与返回按 VM 求值槽位比较，变参返回计数未知

- 断言：参数类型与返回值类型诊断按 VM 实参槽 / 返回槽逐槽比较：末位调用用 `VM:evaluateReturns` 展开全部返回槽，非末位与括号只取一项，各返回路径长度不一致的槽位不比较，求值未完成的槽位跳过。函数体返回推断完成（`returnsInferred`）后 `returnsCount` 采用推断槽数；`---@return ...` 这类变参返回在签名上标记 `variadicReturns`，返回包标记 `variadic`，函数体返回推断遇到该标记即放弃，缺少参数与返回数量检查保持未知。`mergeReturnPacks` 保留变参标记。
- 证据：`test/feature/diagnostic-vm.lua`（CR-018 推断/注解双返回与括号限制、CR-020 第二实参槽不匹配、CR-019 直接返回调用与非末位调用；带固定返回前缀的 `spread()` 在缺参诊断中按未知数量跳过；原 `spread`/`wait` 链保持无诊断）。
- 代码：`script/vm/semantic.lua` 的 `VM:evaluateReturns`；`script/vm/signature.lua` 的 `declaredSignature`、`instantiateSignature`、`getReturnPack`、`inferFunctionReturns`；`script/vm/signature-overload.lua` 的 `mergeReturnPacks`；`script/feature/diagnostic/signature-info.lua` 的 `returnsCount`、`returnPack`、`packSlot`。
- 边界：变参返回的调用按一个 `any` 槽参与类型检查；展开数量未知的实参不参与缺少参数判断，即使旧版会将无匹配签名的调用按一个实参计数。
- 状态：成立（2026-12-05）。

## 诊断：函数自然落尾区分返回契约与显式退出

- 断言：两条诊断只报告正常可达的自然落尾。显式签名要求必需返回时报告 `missing-return`；可空签名不要求显式返回。未声明返回契约时，任一可达出口带值且另有路径自然落尾，报告 `implicit-return`（2026-12-19 默认等级从 Warning 改为 Hint，可单独配置或关闭）。裸 `return` 与 `return nil` 的出口不报告；裸返回不掩盖其他自然落尾。只有零值或未知返回数量的调用、不可达返回及内层函数的返回不作带值证据。确定不落尾的循环与已知 `noreturn` 不报告。对用于明确无值出口的尾部裸 `return` 不同时报告 `redundant-return`。
- 证据：`test/feature/diagnostic-vm.lua`（两码区分与精确范围、级别、独立关闭、可空返回契约、裸或显式 nil 与自然落尾共存、零值或未知调用、不可达分支、嵌套函数和 `noreturn`）；`test/vm/evaluation.lua`（自然落尾的返回推断仍保留 `nil`）。
- 代码：`script/feature/diagnostic/return-visitor.lua`、`script/feature/diagnostic/providers/missing-return.lua`（当时另有冗余空返回检查，2026-12-16 已移除）；复用 `script/vm/flow.lua` 的 `returnFlows` 和正常出口复核。
- 状态：成立（2026-12-11）；全量启用测试通过。

## 诊断：返回的局部新表保留固定键写入证据

- 断言：函数返回由自身未重绑的局部直接构造的原始表时，外部针对缺失字符串键的存在性与同文件定义查询可以沿同一张表的可达返回读点查找固定键写入。条件赋值或右值尚未解析也可提供存在性证据，不据此假定字段已赋值，也不改变普通值求值。
- 证据：`test/feature/diagnostic-vm.lua` 的返回表用例覆盖提前读取、条件写入、未知右值、动态键、只写 `nil` 及返回前和调用后清空；`test/feature/definition/types.lua` 验证多出口中的定义跳转。
- 代码：`script/vm/flow.lua`、`script/vm/flow-read.lua` 记录选定返回读点的可达写入；`script/vm/signature.lua` 关联表来源；`script/vm/field.lua` 补查存在性和定义。
- 状态：成立；无探针项目报告 352 → 342，`test/ltest.lua` 的 `touch` 已不报未定义，未写入的 `shell` 仍报告。

## 原样返回与唯一使用点（2026-12-15）

- 断言：未标注局部函数原样返回同一形参时，各次调用可以分别保留字面量。只有一次直接使用时，函数与形参可以展示该次传入的表字段。第二处使用使形参回到通用类型，撤回第二处使用恢复表字段。显式回调签名提供入口字段。
- 证据：`test/vm/function-context.lua`、`test/feature/hover.lua` 的 identity 用例。
- 代码：`script/vm/signature-context.lua`、`script/vm/signature.lua`。
- 状态：定向测试通过。

## 字面量重载与参数检查（2026-12-16）

- 断言：字面量重载带有可选尾参时胜过同样合法的普通字符串单参重载。若只有宽签名能接受完整调用，使用宽签名。没有合法重载时，确定的模式名仍能选出旧模式返回值，并将诊断定位到缺参的调用或多余、类型错误的实参。没有字面量命中时保留原有回退。
- 反例：旧版数量检查对所有重载取上下限，导致三个多余实参中只报告最后一个。只改重载排序仍会漏报。单独改参数检查又暴露了正式模板中计数重载漏写变参的问题。末位裸变参可能为空，也可能提供多个值，括号中的变参只传一个值。
- 证据：`test/vm/evaluation.lua`、`test/feature/diagnostic/signature-pack.lua`、`test/feature/completion-vm.lua`、`test/feature/diagnostic/deprecated-meta.lua`。
- 代码：`script/vm/signature-overload.lua`、`script/vm/signature-literal.lua`、`script/feature/diagnostic/signature-info.lua`、`meta/template/basic.lua`。
- 状态：求值、补全、参数诊断和生成标准库的定向测试通过。

## 字符串模式与捕获返回值（2026-12-19）

- 断言：六种运行时中，无捕获的 `gmatch` 迭代元素为字符串，位置捕获为整数，普通捕获为字符串。`match` 和 `find` 对同一调用的首值判空后，稳定的后续读点只保留对应成功分支。纯文本查找的第三值为空。动态纯文本开关在成功后仍保留无捕获的可能。动态模式的起止位置保持可空整数。
- 反例：将查找起止位置分开声明时，判断起点后终点和文本仍然可空。失败分支若只有一位，直接追加未知变长捕获会让第二位多出 `any`。首尾同时锚定的纯空白模式不能覆盖任意输入，越界或动态起点也不能保证成功。
- 断言：联合中唯一确定的函数签名能为内联及唯一使用的命名回调提供参数类型。宽函数、`any` 或两个不同的函数签名不能唯一决定上下文。
- 证据：`test/feature/stdlib.lua`、`test/vm/function-context.lua`、`test/lsp/related.lua`。CLI 悬浮确认逐行迭代为字符串、替换回调的两个参数分别为整数和字符串、查找成功后的终点和文本分别为整数和字符串。
- 代码：`meta/template/string.lua`、`script/vm/signature-context.lua`。
- 状态：定向和全量测试通过。

## 标准库参数包切片与读点写入（2026-12-19）

- 断言：六种运行时的生成声明均按位置截取参数包。固定元组保留空槽，空区间的返回数是零。已知范围的数组按项展开。按分支展开仍保留关联。
- 反例：旧签名忽略起点。迁移到类型表达式后若跳过读点写入，打包后第二项改成 `true`，解包仍会得到修改前的类型。只有显式空位来源的表才能补回中间空槽。
- 证据：`test/feature/stdlib.lua`、`test/feature/hover/stdlib.lua`、`test/vm/signature-pack.lua`。三套测试通过。
- 代码：`meta/template/basic.lua`、`meta/template/table.lua`、`meta/template/tools-lua.lua`、`script/vm/field.lua`、`script/vm/signature.lua`。

## 调试信息的字段和栈帧判空（2026-12-19）

- 断言：`debug.getinfo` 按选项与运行时筛选记录。当前线程的 0、1 层和按函数查询返回非空记录。更深层级、负数、动态整数及显式线程的数字查询都可能为空。判空后仍需独立检查 `name` 与 `activelines`。
- 反例：旧模板对 `S` 返回所有字段。仅筛选记录后，默认结果不能赋给名义类 `Lua.DebugInfo`。改用 `shape` 后默认结果通过，只有 `S` 的结果仍不满足完整类型。
- 证据：`test/feature/stdlib.lua`、`test/feature/diagnostic/deprecated-meta.lua`。同一 VM 将模板从 Lua 5.5 切到 5.1 再切回时，`extraargs` 跟随版本撤回和恢复。
- 代码：`meta/template/debug.lua`。DM44 副本 `y3/tools/doctor.lua` 第 173 行先保存 `type` 的返回值，再判断是否为函数，当前未反向收窄原对象。LuaLS 的同型用法在已验证的函数分支中用局部类型断言明确类型。

## 文件完整返回值与读取分支（2026-12-19）

- 旧 `dofile` 对四个返回值只保留第一项，后续退为变长 `any`。`lua.fileReturns` 按调用方路径取快照，`Lua.FileReturns` 展开返回序列，`Lua.LoadResult` 分开加载成败。仅更新第二项、循环恢复和独立作用域均可见正确结果，首值接口仍为单值。
- 证据：`test/feature/file-path.lua`、`test/feature/stdlib.lua`、`test/feature/meta-editor.lua`。代码：`script/vm/semantic.lua`、`script/vm/annotation.lua`、`meta/template/tools-lua.lua`、`meta/template/basic.lua`。
- 旧整文件读取丢失底层错误，两个数字之间的第二个槽位也可能是错误消息。按成功前缀和底层错误构造元组联合后，首值非空能排除错误。只检查第三个数字不能排除错误码。固定整数类型的长度读出字符串，手动调用迭代器可能结束，循环内排除首值为空的分支。
- 反例：循环入口直接检查函数签名会漏掉别名。只写参数包的元素类型会丢失格式枚举补全，显式泛型约束能保留首项及后续格式。
- 证据：`test/feature/stdlib-io.lua`、`test/feature/stdlib.lua`、`test/feature/completion-vm.lua`。代码：`meta/template/io.lua`、`script/vm/signature-overload.lua`。

## 文本与数字字面量、调试库重载（2026-12-20）

- `test/vm/signature-pack.lua` 中给泛型记录的返回值命名，原先丢失嵌套类型表达式。保留槽位后，传入 42 读回的记录字段也是 42。`test/feature/hover/stdlib.lua` 使用实际生成的标准库核对字符串原始长度、负下标字节、码点和十六进制转换。
- `test/feature/stdlib-text.lua` 按六种运行时生成模板。内嵌零字节不截断，空区间没有返回值，257 个字节或码点退回变长整数。Lua 5.3 接受代理码点，5.4 和 5.5 的严格模式拒绝。宽松标志未知时，同位置失败保留错误位置，结果不同则保留成功与失败两组可能。
- 同一套件核对数字原值、显式进制、非数字、浮点文本、溢出和动态输入。`test/vm/evaluation.lua` 中浮点变量原先同时命中整数和浮点重载，修复后只选浮点。整数与宽数值的现有组合仍保留两个候选。
- `test/feature/stdlib.lua` 核对 `debug.getlocal` 的层级与函数形式、判断名称后读取值、`debug.traceback` 的线程与消息重载。表的字段和布尔假值均保留。Lua 5.1 和 LuaJIT 区分省略消息与传入空值。
- 代码见 `meta/template/tools-lua.lua`、`meta/template/string.lua`、`meta/template/utf8.lua`、`meta/template/basic.lua`、`meta/template/debug.lua`、`meta/template/math.lua`、`script/vm/signature.lua` 和 `script/vm/signature-overload.lua`。

## 非空数字串的捕获与转换（2026-12-20）

- 基线 `dbc20cdc8`。多段十进制捕获在检查首项后，第二项转换仍为可空数字。`test/feature/stdlib-text.lua` 覆盖六种运行时，变更后普通转换得到 `number`，未判断成功、允许空串、包含其他字符或指定二进制时仍可空。
- `test/feature/stdlib.lua` 核对查找、迭代和替换。带字面起始符的迭代和嵌套的外层捕获仍保留普通字符串。`test/feature/hover/stdlib.lua` 对比同一捕获判空前后的悬浮及方法、拼接结果。`test/feature/meta-format.lua` 验证传入字符串参数、赋值和打包，未判空的参数仍报告。
- 实现仅在 `meta/template/string.lua` 与 `meta/template/basic.lua`。DM44 固定副本撤回 `MallMgr.lua` 第 1917、2120 行两条参数警告，未新增诊断。

## 表内回调与独立泛型实参（2026-12-27）

- `test/vm/function-context.lua` 给工厂的独立实参传入 `true`，回调键形参随之为 `true`。删除唯一索引读取、替换键和追加第二处读取均不影响该结果。此时不使用返回字典反推键类型。没有独立输入时仍按原规则处理。
- `test/vm/constructor-callback.lua` 核对多返回位置、声明约束、嵌套返回的函数及同一返回位置存在不同约束的重载。只采用一致的声明签名。

## 唯一索引与回调键类型（2026-12-20）

- 基线 `46fd74553`。`test/vm/function-context.lua` 的自定义工厂在表参数和返回字典中共用键泛型。修复前回调形参为 `any`，修复后形参与读取同为 `number | string`。跨文件改为宽键、移除声明再恢复时，形参依次撤回和恢复。
- 同一套件核对第二次读取、重绑、写入、动态键、`_ENV`、可选形参、同名内层泛型、同表字段也约束键及重载歧义。这些情况均不反推。无关字段不阻止推断，显式 `any` 与 `boolean` 原样保留。
- `test/feature/hover/stdlib.lua` 使用实际生成的标准库核对空表回退。键的悬浮为数字或字符串，判断整数后的另一分支可以传给接收数字或字符串的函数。传入布尔值仍报告参数错误。读取原表现有字段时回调形参保持 `any`。
- 实现见 `meta/template/basic.lua`、`script/vm/ast.lua`、`script/vm/signature-context.lua`、`script/vm/signature-lookup.lua` 和 `script/vm/signature.lua`。

## 原始读写与局部表身份（2026-12-20）

- `test/vm/type-value.lua` 使用标准库签名验证：原表可空整数字段的原始读取为 `integer | nil`，普通读取用后备字符串替换空分支。联合的两个记录分别只在原表提供 `x`、`y`，原始读取分别为 `integer | nil` 和 `nil | boolean`。表构造和后续签名写入中缺少返回值来源时查询都未完成，补入依赖得到 `42`，撤回后再次未完成。随后确定写入同一字段的 `9` 不受较早的未完成写入影响。
- `test/vm/signature-writes.lua` 中，忽略写入返回值后，普通表的后续原始读取由 `nil` 恢复为 `false`。带后备字段的局部对象经别名读取也保留 `false`，清空后恢复后备值。两次工厂调用互不影响。自定义签名声明写入时生效，同名未声明函数无效。
- `test/feature/hover/stdlib.lua` 先请求写入后的补全，再回查写入前，最后再次查询写入后。新字段只在写入后出现，后备字段只显示一次。悬浮区分原表缺失、后备值和写入后的假值。

## 泛型回调的未知返回长度

- 普通调用与带实参转发的包装器中，回调直接返回未知调用会留下可变长度尾部。显式返回一个 `any` 时长度固定为一，无返回语句时长度为零。包装器声明的前置返回值保留。
- 保护调用成功并对后续槽位做表类型守卫后，该槽位能收窄到表。
- 证据：`test/vm/evaluation.lua`、`test/feature/stdlib.lua`。

## 泛型字典实参的类索引

- 断言：类同时继承普通类和单个字典时，两个父类的书写顺序不影响泛型键值。直接或间接声明的公开 `@field` 索引可传递泛型实参，值为字面量 `false` 或包含 `nil` 时保留原类型。
- 反例：两个不同索引、绑定不同的菱形继承、循环继承、数组与索引同时存在、父类未解析及私有索引均不提供候选。同一声明按相同实参重复到达时只算一次。
- 证据：`test/vm/generic-class-index.lua`。改前混合继承用例的键为 `any`，改后为 `string`，值为 `integer`。父类发布、替换和撤回后同一读点的值依次为 `integer`、`boolean`、`any`。
- 状态：成立。

## 嵌套字典和数组的泛型推断

- 断言：直接传入两个单键字典组成的数组时，键和值分别合并。字典内的数组按正整数位置收集元素，保留空洞、布尔假值和显式类型。局部子表及别名在调用前的写入参与推断，调用后覆盖不影响先前结果。
- 反例：动态写入、闭包修改或无法确定的行使该层放弃推断，不能只用另外一行。数组内容不确定不影响独立的字典键。
- 证据：`test/vm/generic-nested-index.lua`。改前两行字典的键为 `any`，改后为 `"x" | "y"`，值为 `1 | 2`。显式数字下标和隐式数组位置一致。
- 状态：成立。

## 返回包中的 never 别名

- 断言：重载结果直接作为末尾实参时，固定槽中可展开为 `never` 的别名与直接声明一致，保留其他可用签名的结果。
- 反例：递归和未解析的别名、仍可返回的联合、变参尾槽、零返回路径均保留。所有路径都不返回时不丢弃整组路径。
- 证据：`test/vm/never-alias.lua`。改前普通别名的结果为 `integer | any`，直接声明为 `integer`。改后普通别名、泛型转发和透明计算别名均为 `integer`。
- 状态：成立。

## 连续数字索引的记录解包

- 断言：从 1 开始、无缺口且各项必填非空的数字索引记录可以按键顺序转换成元组。省略终点解包时，各位置类型和分支关联与直接按键读取一致。
- 反例：仅有 `[1]` 和 `[3]`、可选或可空项、重复索引、未知值和动态索引都不能确定长度。给定起止范围仍可按实际下标读取缺项。显式元组保留空位。
- 证据：`test/vm/custom-node.lua`、`test/feature/stdlib.lua`。
- 代码：`script/vm/custom-node.lua`、`meta/template/tools-lua.lua`。

## 按位或的字面量与泛型形参的数量

- 断言：LuaJIT 的 `bit.bor` 在整数输入都可确定时按有符号 32 位返回，首参数和后续变参包分别参与计算。固定形参引用非空约束的裸泛型时，缺参检查仍计入该形参。
- 反例：参数值无法确定时返回整数类型。可空或未解析的约束、无约束、可选参数及可用的无参重载均不增加必填数量。
- 证据：`test/feature/stdlib.lua`、`test/feature/diagnostic-vm.lua`。回放 #1520 的局部变量得到 17 和 5，最高位与 1 按位或得到 -2147483647。
- 代码：`meta/template/bit.lua`、`script/feature/diagnostic/signature-info.lua`、`script/feature/diagnostic/providers/missing-parameter.lua`。

## 签名里直接声明的非空内置类型

- 断言：直接声明 `unknown` 和经别名引用它的形参均要求实参，接受假值但拒绝空值。`truly` 还拒绝假值。函数类型、具名函数和返回值检查均遵循相同的空值规则。
- 证据：#2637 的非空需求在 `49a99d61a` 用 `unknown` 直接声明时未诊断缺参或传空值，改为别名则两项都有诊断。修复后见 `test/feature/diagnostic/nil-signature.lua`。
- 反例：`any`、`falsy`、可选和未标注的形参允许省略。返回 `never` 表示不会正常返回，不据此要求一个返回值。允许显式传空值但不许省略是另一种契约。
- 代码：`script/feature/diagnostic/signature-info.lua`。
- 自举：模块搜索路径是字符串，直接交给代码片段渲染器，避免把可空令牌传给非空形参。`test/tools/meta-markup.lua` 对照空串、反引号和换行的纯文本与 Markdown 输出。
