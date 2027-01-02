# 事实台账：flow 收窄（script/node/tracer.lua）

格式：断言（可判定的一句话）/ 证据（测试或目标工程坐标）/ 代码 / 状态。
状态取值：成立 / 未满足(open) / 已废弃。

## 重载输入与多返回值的类型守卫（#2342）

- 断言：主签名加重载、仅重载、展开的形参元组联合、函数类型及 `@return` 的两组结果都可从首项的表类型判断确定第二项为空，提前返回后第二项为数字。反向判空也可确定首项。多个候选同时生效时保留它们的联合。
- 反例：守卫覆盖不全、仅同名的普通函数、独立联合形参、局部遮蔽、改写标签、已重绑、捕获改写、循环回写和 `@cast` 不提供原有关联。读点后才改写的形参仍可在此前收窄。
- 证据：`test/vm/pack-guard.lua`、`test/feature/type-guard.lua`。原帖方法的 LSP 回放中第 16 行 `y` 从 `number | nil` 收窄为 `number`，减法的 `type-invalid-operator` 消失，独立可空参数的减法仍报警。
- 代码：`script/vm/flow-facts.lua`、`script/vm/signature-function.lua`、`script/vm/signature-pack.lua`、`script/vm/semantic-narrow.lua`。

## 已有类表作为可空形参默认值（2027-01-01）

- 断言：已有表绑定的类满足目标声明时，短路兜底赋回和判空分支赋值都能在后续读取排除空值。原值可直接匹配时保留原值。
- 反例：可空替代值、不相容的其他类仍需判空。
- 证据：`test/feature/diagnostic/nil-signature.lua` 的四个读取点从四条警告变为两条。DM44 服务端 `y3/tools/proxy.lua` 第 134 行无需改动，默认配置赋回后的判空警告消失。
- 代码：`script/vm/semantic-local.lua` 收窄时复用 `script/vm/constructor-check.lua` 的 `assignmentClass`。
- 状态：成立（2027-01-01）。

## 运算前的局部非空证据（2027-01-01）

- 断言：已判真的条件可以确认相应的条件构造表存在。稳定的两层字段和用固定字段作键的重复读取可以复用判空。确定返回整数的长度初始化和正向数值循环到同一数组长度分别排除初值为空和数组来自空表的情况。
- 反例：可能为真的兜底、改写条件、判断后换键或换表、跨调用、可空的自定义长度、零起点、错用其他数组的长度、偏移下标和可空元素都不能沿用相同结论。把可空表与假值做逻辑或再赋回时，不得仅根据右值没有空值就当作表。
- 证据：`test/feature/diagnostic/operations.lua`、`test/vm/narrowing.lua`。
- 代码：`script/vm/flow-build.lua`、`script/vm/flow-index.lua`、`script/vm/flow-linked.lua`、`script/vm/flow-facts.lua`、`script/vm/flow-array.lua`、`script/vm/field.lua`、`script/vm/semantic-local.lua`。
- 状态：成立。

## 重赋值前的关联返回值（2027-01-01）

- 断言：同次调用返回词和位置，或同时返回两个空值。词判真后，位置可参与加法。随后将两项清空不影响此前已经成立的关联。
- 反例：判真前只替换词、循环内能重新写入位置、闭包可能改写词时，都不能排除位置为空。
- 证据：`test/feature/diagnostic/operations.lua`。`test/parser/snapshot.lua` 另覆盖表键的右方括号是文件最后一个词时，取当前位置后再前移，避免对下一个词的空位置做加法。
- 代码：`script/vm/flow-facts.lua`、`script/vm/signature-pack.lua`、`script/parser/expression.lua`。
- 状态：成立。

## 可选记录字段的空值分支（2026-12-31）

- 断言：可选字符串键和必填且值可空的字符串键在判空分支中都可读出 `nil`。与必填且值非空的字符串键组成联合时，只有允许空值的记录保留。以点号判空和固定字符串下标判假得到相同结果。可选键声明为字符串字面量时，不等分支仍可能缺少该键。
- 反例：直接按字段保存的类型筛选时，可选键的缺省被遗漏，接收者收窄为 `never`，该分支内的读取求值不完整。只有可选键一侧有此问题。
- 证据：`test/vm/narrowing.lua`、`test/feature/diagnostic/speculative.lua`。固定 758 份报告单独应用可选字段修复后多出 15 条诊断，单独改回调没有变化，两项合用与单独修复可选字段一致。
- 代码：`script/vm/field-type.lua` 的 `recordFieldValue` 供普通读取、交集运算和 `script/vm/flow-comparison.lua` 的接收者筛选共用。
- 状态：成立。

## 内联回调的推测空值（2026-12-31）

- 断言：直接传入普通回调前判空，回调内读取可选字符串字段得到 `string?~`。固定字符串下标与点号一致。传给字符串形参和返回字符串均可，传给整数形参仍报告。回调内判空后恢复 `string`，同一条件下捕获的稳定局部变量仍为 `string`。
- 断言：全局表可空字段先写入非空字符串，回调内读取为 `string?~`，在回调内再次写入后为 `string`。判真的可选布尔字段为 `boolean?~`，没有空值的必填联合不增加空值。
- 反例：显式延迟形参、缺少外层检查和已知清空不使用这条推测。跨文件为形参加上再撤销 `(deferred)`，按读点查询和完整分析后清空值缓存重查均为 `string?~`、`string | nil`、`string?~`。
- 证据：DM44 服务端 `ClientManager.lua:121` 的 `character` 在普通回调里由 `CSBaseCharacter~` 变为 `(CSBaseCharacter?)~`，类成员预览逐字相同。`test/feature/hover/package.lua` 校验推测空值不会让另一文件的包内字段或方法出现在预览中。
- 证据：`test/feature/diagnostic/speculative.lua`、`test/feature/hover/flow.lua`、`test/feature/diagnostic/nil-field.lua`、`test/vm/flow-lazy.lua`。
- 代码：`script/vm/semantic-narrow.lua`、`script/vm/speculative.lua`、`script/vm/argument-effects.lua`。
- 状态：成立。

## 大函数中的比较与可达写入（2026-12-30）

- 断言：外层分支已经确定局部变量等于字面量，短路条件再次判断不等时，不可达的赋值不参与合流。其他分支仍可取各自的字面量。
- 反例：若仅在短路条件出现的位置记录真假，忽略较早的同一比较，原本固定为 0 的读取会多出 1。
- 断言：循环内先读后追加，回边保留可达元素。重新绑定空表后只保留新追加。动态写入无关表保留别名的字段收窄，写入原表撤回收窄。两个局部表分别传参，读取处可见的调用位置依次为 0、1、1、0 和 65 个。
- 证据：`test/vm/flow.lua`、`test/vm/flow-sources.lua`、`test/vm/field-narrow.lua`、`test/vm/nonempty-array.lua`。
- 代码：`script/vm/flow.lua`、`script/vm/flow-append.lua`、`script/vm/flow-read.lua`。
- 状态：成立。


## 排除签名写入候选后的字段真值（2026-12-30）

- 断言：存在动态键写入声明时，同形状的普通调用不撤销先前对固定字段的真值判断。循环内本次调用之前和之后的读取都受保护。
- 反例：只排除空值仍保留假值，真正的动态键写入仍可引入空值，条件分支写入假值后不得沿用原守卫。
- 证据：`test/vm/field-narrow.lua` 的 `guard-loop` 在修改前两处均得到 `Tab~ | false`，修改后均为 `Tab~`。DM44 客户端 `EnterSceneFormUI.lua` 创建页签的父控件读取从 `false | UI~` 恢复到 `UI~`。
- 代码：`script/vm/flow.lua`、`script/vm/flow-sources.lua`、`script/vm/semantic.lua`。
- 状态：成立。

## 局部循环总值的推测（2026-12-31）

- 断言：非字面量整数步长、数字累加、累乘及字符串拼接可在闭合回边上给出带标记的提示。经返回值及后续运算仍保留标记。原本能证明的固定整数计数器不降为推测。
- 反例：缺少初值、混入不相容的重置、可空或未知操作数、显式类运算符、动态键缺少证据、捕获改写以及递归依赖均不能只凭初值确定结果。条件明确限定为空串或零时仍保留常量。
- 证据：`test/vm/integer-counter.lua`、`test/feature/integer-counter.lua`。DM44 的 `GetAttrPackDesc` 返回点得到 `string~`，`BattlePassSystem.lua` 中带零兜底的累计需求得到 `number~`。悬浮前后保留独立的错误赋值诊断。
- 成本：DM44 服务端角色文件的 44 次冷悬浮中，未限制旁支时，战力评分读取耗时 625 ms 且仍为 `any`。只限制节点数后，后续技能查询仍耗时 619 ms。增加多实参方法接收者检查后，评分读取为 24 ms，整批用时 490 ms。另对照 632 个循环位置，悬浮结果一致。时间为本机单轮记录。
- 代码：`script/vm/local-cycle.lua`、`script/vm/integer-counter.lua`、`script/vm/speculative-accumulator.lua`、`script/vm/expression.lua`、`script/vm/semantic.lua`。
- 状态：成立。

## 整数计数器与局部空表兜底（2026-12-30）

- 断言：局部递增、递减和整数重置只在可达写入闭合时保留整数类型。比较限制了当前下标时，连续数组与空表的联合可以排除空表。其他表的写入不改变原数组。
- 反例：阴影绑定、负起点、未经证明的偏移、循环中重绑、不同数组、捕获改写、明确可空的元素、可写形参及别名写入均不得引入无依据的非空判断。无回边的分支仍可得到字面量联合。
- 证据：`test/vm/integer-counter.lua`、`test/vm/nonempty-array.lua`、`test/feature/integer-counter.lua`、`test/feature/diagnostic/nil-field.lua`。DM44 客户端 `TalentContainerUI.lua` 中零起点循环内的元素由 `any` 恢复为 `UI~`。
- 代码：`script/vm/integer-counter.lua`、`script/vm/semantic.lua`、`script/vm/flow-array.lua`、`script/vm/flow-mutation.lua`、`script/vm/field.lua`。
- 状态：成立。

## 先存长度比较再读返回数组的首项（2026-12-30）

- 断言：函数返回空表或连续数组，直接判断长度或通过稳定布尔标记判断非空后，首项读取保留数组元素类型。可写调用后的新判断可以重新建立证明。
- 反例：仅计算比较而未验证、检查反方向、在标记和读取之间改写、经别名传给可写形参、不确定的合流均不能排除空值。第二项及声明可空的元素不受保护。写入首项的其他类型不能因排除空表而丢失。
- 证据：`test/vm/nonempty-array.lua`、`test/feature/diagnostic/nil-field.lua`。DM44 客户端 `MonsterManualFormUI.lua` 的两个首项字段均恢复为 `number`。
- 代码：`script/vm/flow-array.lua`、`script/vm/flow.lua`、`script/vm/flow-mutation.lua`、`script/vm/field.lua`。
- 状态：成立。

## 与字段值未决的接收者保持独立（2026-12-30）

- 断言：固定字段能找到但暂时求不出值时，字段比较和真值筛选仍保留接收者，其他字段的声明与判空生效。
- 反例：已知不符合条件的成员仍被排除。替换判断字段的写入后，真假两侧的候选需重新计算。可空字段的首次未保护访问仍须报告判空诊断。
- 证据：`test/vm/field-narrow.lua`、`test/feature/diagnostic/nil-field.lua`。DM44 与 ZL1 四份事件管理器的队列读取在检查前保留 `LinkedTable | nil`，检查后为 `LinkedTable`。ZL1 客户端的 `getSize`、`getHead` 和 `pop` 均可跳到方法声明。
- 代码：`script/vm/flow-comparison.lua`。
- 状态：成立。

## 宽泛的推测结果在判假时保留来源（2026-12-30）

- 断言：仅由推测得到的 `any` 在判假分支中收窄为 `(false?)~`。推测的返回序列逐项保留来源。计算别名用推测实参展开的变长 `any` 同样保留来源，明确声明的可空布尔值仍有类型检查。
- 证据：`test/feature/diagnostic/speculative.lua`、`test/vm/speculative-class.lua`。DM44 服务端 `HeroManager.lua:267` 的返回检查在上述修正前因解包后判假而多出一条不匹配，修正后恢复原结果。
- 代码：`script/vm/speculative.lua`、`script/vm/signature-pack.lua`、`script/vm/value.lua`。
- 状态：定向测试通过。

## 缓存命中的未确认类型（2026-12-30）

- 断言：下条记录中的缺失字段报告依赖缓存分支的类型。只有显式声明缓存分支也返回同类时，合流结果才能据此确认相应字段缺失。
- 反例：缓存写入由其他方法登记且没有显式读取契约时，只改登记值为另一种记录或移除有效登记，旧版的缺失字段报告就消失。三种情况下诊断都应保留未知路径，编辑器仍可显示推测。
- 证据：`test/feature/class-index.lua` 的登记和显式缓存对照。代码见 `script/vm/field.lua`、`script/vm/value-cache.lua`。

## 逻辑短路与推测假值（2026-12-29）

- 断言：推测字符串与整数 1 做逻辑与，原结果为 `false | nil | 1`，修正后为 `(false~ | 1)?~`。左侧为 `(string?)~` 时结果为 `1?~`。左侧明确含有布尔假值或空值时，该成员保持确定。
- 证据：`test/vm/speculative.lua` 对照分支内的判空、判假与逻辑短路。`test/feature/class-index.lua` 中，短路返回的推测假值不触发 `type-not-indexable`，显式假值仍有一条。缓存读取与明确返回实例合流时，访问缺失字段仍有一条 `type-undefined-field`。
- 代码：`script/vm/flow.lua`。
- 状态：定向测试通过。

## 合流时的单项变化和相邻读点的写入距离（2026-12-29）

- 断言：来源在一个分支变空，后续复制到可空形参时必须撤回目标的非空事实。对回边前后的两个读点，共用写入距离不能让后一读点读到同一流点后方的写入。
- 证据：`test/vm/flow.lua` 的局部复制和环路用例。去掉复制保护后，读点由 `integer | nil` 变成 `integer`。不排除已访问写入点时，第二处从一笔写入变为两笔。
- 反例：直接构造的四点环路中，一个流点先于所有前驱参与分析，过早记为空集会让入口写入的必经性反复变化。等待前驱结果后，入口写入必经，回边写入为条件写入且距离为 2。正常源码构图未复现该乱序。
- 代码：`script/vm/flow.lua` 和 `script/vm/flow-read.lua`。
- 状态：成立。

## 回退表达式中的真值类型守卫（2026-12-27）

- 断言：开放索引和可空键别名经过短路回退后，完整的字面量返回重载能让提前返回后的当前读点和闭包读点都得到 `string`。排除字符串时保留开放真值与未排除的成员。纯真值匹配布尔标签时只得到 `true`。
- 反例：漏掉用户数据、只覆盖整数、备用值可空却不接受空值，或 LuaJIT 下未覆盖 `cdata`，均保留输入。重赋数值后两处字符串传参仍各报告一次。
- 证据：`test/vm/type-guard.lua`、`test/feature/type-guard.lua` 和 `test/feature/stdlib.lua`。两种运行时的语言服务器复查见 [声明包核查记录](../../../../docs/v4-meta-audit.md#回退表达式中的真值类型守卫)。
- 代码：`script/parser/init.lua`、`script/vm/signature-overload.lua`、`script/vm/semantic.lua` 和 `script/vm/index-guard.lua`。
- 状态：成立。

## 嵌套表字段的分支覆盖（2026-12-27）

- 断言：同一局部子表的同一固定键在每条来路均已写过时，合流读取只保留每条路径最后一次写入。字段直接传参、别名传参和传入外层记录所得的成员一致。
- 证据：`test/vm/returned-table.lua`、`test/vm/flow.lua`、`test/vm/record-input.lua`、`test/feature/record-input.lua`。涵盖字符串、数字和布尔键，换表、删除、编辑后流复用、工厂、多返回值与长分支。
- 反例：不同表的同名键、存在绕过路径和不能确定的闭包写入不能证明全部覆盖。分支执行相同次数的写入也不能证明两出口都经过一侧写入。
- 代码：`script/vm/flow-field-coverage.lua`、`script/vm/flow-write-prefix.lua`、`script/vm/flow-read.lua`、`script/vm/field.lua`、`script/vm/signature-index.lua`。
- 状态：成立。

## 条件赋值合流时按来源保留真假判断（2026-12-27）

- 断言：多个可达写入的读点只按各自的必经条件筛选该来源。真值条件同时排除 `false` 与 `nil`，不等于空值只排除 `nil`。明确写回的假值、空值和仍可为空的值保留。
- 证据：`test/vm/flow-sources.lua`、`test/feature/diagnostic/flow-sources.lua`。推断值、显式声明、形参、循环、混合条件和失效路径均有对照。显式写入不受读点收窄限制，错误类型仍在赋值右侧报告。
- 反例：能绕过判断、重绑、闭包写入以及类型转换不能继承旧判断。推测空值的例子中，另一来源写入可空值后先判空再合流，读点仍为 `string?~`。省去判断时为 `string | nil`。
- `test/vm/narrowing.lua` 有三例在来源为真时直接将其清空，未进入分支的可空字符串也只能为空。用 24 个位置对照移除、正用、反用及替换条件标记，必然清空的 12 处均为 `nil`，允许绕过清空的 12 处均为 `string | nil`。
- 代码：`script/vm/flow.lua`、`script/vm/flow-read.lua`、`script/vm/semantic.lua`、`script/vm/speculative.lua`。
- 状态：成立。

## 末次字段读取与调用断言（2026-12-26）

- 断言：通过局部别名调用带真值断言的函数后，后续按同名固定下标读取的可空字段仍能收窄。若调用只出现在条件分支，合流后保留原类型。
- 证据：`test/vm/narrowing.lua`、`test/vm/flow.lua`。顺序传入各不相同的字段时，原有绑定和可达性检查会重复传播没有后续读点的候选断言。
- 代码：`script/vm/flow.lua` 的 `addRead` 和 `collectArgumentTruth`。键仍有其他读取或控制流可能重复时保留候选，已知签名的断言照常处理。

## 同步内联回调读取已判空的捕获变量（2026-12-25）

- 断言：外层已判空的局部变量即使有闭包写入，只要全部重赋值都能证明非空，直接传入同步回调后读取时仍能排除空值。判真的可空布尔变量在回调中为 `boolean`。
- 证据：`test/vm/narrowing.lua` 和 `test/feature/diagnostic/nil-field.lua`。多处写入含可空工厂或直接清空、未判空、保存后再传的函数、延迟形参和回调返回的另一层闭包仍保留检查。
- 实测：DM44 服务端 `gamePlay2/lib/EquipEvilsoulTransaction.lua` 第 257 行的 `result` 悬浮由可空记录变为完整记录，`mailId` 仍为 `number | nil`。五个独立用例原有两条警告，修复后只保留回调前显式清空变量的一条。
- 代码：`script/vm/flow-sources.lua` 的 `callbackWriteProof` 合并写入，`script/vm/flow.lua` 的 `captureCallbackFacts` 和 `applyCreationFacts` 关联直接读取，`script/vm/semantic.lua` 在求值时检查延迟形参和工厂返回值。
- 状态：成立。

## 闭包写入外层变量后的字段判空（2026-12-25）

- 断言：闭包可以重绑外层变量时，当前函数内的一级固定字段判空在下一次调用、接收者重绑或相关字段写入之前有效。实参中的读取先于该调用。
- 证据：`test/vm/narrowing.lua`、`test/feature/diagnostic/nil-field.lua`。短路判断和提前返回后的等价字符串键均能排除空值。同一实参列表中，插入重绑调用后第二次读取仍报警。直接重绑、写入同名字段、写入动态键和进入另一个闭包也不沿用旧结论。
- 实测：DM44 服务端 `gamePlay2/lib/EquipEvilsoulTransaction.lua` 第 154、155 行的 `givenItems` 和 `overflowItems` 在检查处的悬浮类型均为 `table | nil`，取下标处均为 `table`。第 257 行在另一个回调中读到的接收者仍可空。
- 代码：`script/vm/flow.lua` 的 `subjectOf`、`mutatesBefore`、`isGuardedFieldRead` 和 `narrowRead`。
- 状态：成立。

## 动态下标写入与局部接收者来源（2026-12-25）

- 断言：一级字段判空或写入非空值后，向无共同来源的局部表或其固定子表写入动态键，保留原字段非空性。把两个接收者传给同一个普通函数也不会使它们成为别名。
- 证据：`test/vm/narrowing.lua`、`test/feature/diagnostic-vm.lua` 和 `test/feature/diagnostic/nil-field.lua`。写入原表、正反向别名、分支重绑、表构造器内引用、通过不同名字写入的同一子表及循环内的别名仍使收窄失效。70 层别名链保留判空检查。
- 实测：DM44 服务端 `gamePlay2/class/CSRecordData.lua` 第 1128 行写入事件表。Insiders 完成 447 个文件诊断，警告由 21 条降至 19 条，仅第 1130、1131 行消失。两处 `progress.intent` 悬浮均为 `table`。七个独立示例由 6 条警告降至 3 条，保留直接写入、已知别名和条件别名。
- 性能：固定副本 433 个 Lua 文件、23,441,084 字节，另含 14 个标准库文件。相同宿主运行 `--test project.snapshot --mem-limit=2`，仅替换 3 个流分析模块。按改前、改后、改后、改前顺序，加载墙钟为 6.307、5.433、5.326、5.683 秒，诊断墙钟为 17.680、19.391、17.111、17.628 秒，诊断后回收的 Lua 堆为 114.63、114.64、114.65、114.64 MiB。含提示的诊断依次为 49、47、47、49 条。此前同目录两轮改前为 16.892、17.053 秒，两轮改后为 17.708、19.162 秒。诊断耗时有波动，不能排除小幅回退。
- 代码：`script/vm/flow-sources.lua` 的 `affectsDynamicField`，由 `script/vm/flow.lua` 的分支失效判断和最近字段写入查询共用。
- 状态：成立。

## 真值键访问索引表（2026-12-25）

- 断言：未注解参数通过真值检查后，读取整数索引表仍得到声明的值类型。嵌套表传给 `pairs` 时，正反序求值均得到整数键和技能对象，查找结果保留空值。
- 反例：真值键写入可能改变下标 1 的值，不能改变下标 `false` 的值。
- 证据：`test/vm/field-key.lua`、`test/feature/stdlib.lua`。改前显式真值键写入 42 后读取为 `nil`，循环键求值未完成。改后同键读取为 42，内层循环值为 `Ability`，调用结果为 `nil | Ability`。
- 代码：`script/vm/field-key.lua`。
- 状态：成立。

## 局部变量成对赋值（2026-12-25）

- 断言：两个局部变量从空值开始，在同一分支一起赋值。确认其中之一非空时，另一个只保留赋值来源。
- 证据：`test/vm/flow.lua` 的循环用例在判空前得到 `nil | 1`，提前返回后的直接读取和两层回调均得到 `1`。`test/feature/diagnostic-vm.lua` 的判空警告由三处降至一处，保留判空前的读取。
- 反例：右侧表达式本身可空或为假时保留这些结果。两次赋值分属不同分支、存在额外写入或闭包改写、回调创建过早、两变量生命周期跨循环不一致时，不排除初始来源。
- 代码：`script/vm/flow-linked.lua` 按赋值语句段和声明所在块匹配，`script/vm/flow-read.lua` 和 `script/vm/flow.lua` 分别校验当前读点和闭包创建点。
- 状态：成立。

## 局部条件变量重写后的判空（2026-12-25）

- 断言：局部标记由非空比较初始化，随后仅在来源为真时重新计算，在其他分支写假。标记为真能排除来源的空值，为假不能反推来源为空。
- 证据：`test/vm/narrowing.lua` 中，重写前后的真分支从 `string | nil` 收窄为 `string`，将无目标分支改成赋真再撤销时恢复和再次排除空值。`test/feature/diagnostic-vm.lua` 中两条判空警告只保留假分支的一条。
- 反例：写入来源变量、重写捕获变量、循环回边无条件赋真、同一句重复写标记、仅能证明非空却要求真值、依赖其他待校验标记时不继承原结论。保护与写入间有 70 次调用时仍能推断，再在写入与判断间加入 70 次调用后因共享预算放弃推断。
- 代码：`script/vm/flow.lua` 传递标记分支的真假，`script/vm/flow-linked.lua` 先查标记写入，再验证其直接保护条件。
- 状态：成立。

## 闭包读取外层同键写入（2026-12-25）

- 断言：局部空表被闭包捕获，唯一的外层写入发生在闭包定义之后、唯一直接调用之前，并且实参与写入键来自同一稳定局部绑定时，形参索引读到写入值和推测空值。
- 证据：`test/vm/field-key.lua` 原先只得到 `nil`，改后得到 `Entry?~`。条件写入同样保留推测空值，写入显式可空值时保留普通空值。换成另一实参再撤销后读值依次为 `nil`、`Entry?~`。`test/feature/diagnostic-vm.lua` 中第二个实参对应的分组没有判空警告，另一张未写入的空表仍有一条。
- 反例：不同键、键重赋值、多次调用、转交回调、先调用后写、不可达写入、多处写入和直接别名清空时均未套用写入值。
- 代码：`script/vm/flow-read.lua` 标记候选，`script/vm/flow.lua` 保存调用点可达写入，`script/vm/signature-context.lua` 和 `script/vm/field.lua` 关联键并求值。
- 状态：成立。

## 单层局部包装函数的真值守卫（2026-12-25）

- 断言：稳定的单参数局部函数直接返回守卫与附加条件的合取时，只有成功路径能继承守卫证明的类型。
- 证据：`test/vm/type-guard.lua` 中，改前包装函数的两条路径均为 Unit，改后提前返回的路径仍为 Unit，成功路径为 Hero。已有 Knight 子类保留自身类型。交换查询顺序并将 `and` 改成 `or` 再撤销，结果依次为 Hero、Unit、Hero。`test/feature/diagnostic-vm.lua` 的两处未定义字段只保留失败分支的一处。
- 反例：检查另一对象、重绑函数、显式返回声明、取反、多返回、嵌套包装、仅比较不等于假以及超过扫描预算时均不传递守卫。
- 代码：`script/vm/semantic.lua` 在确定真值后查询 `script/vm/index-guard.lua`，复用显式守卫的签名。
- 状态：成立。

## 已声明形参和局部变量的重赋值（2026-12-24）

- 断言：形参归一化后，下一处读取使用转换结果。后续写入仍按声明检查。
- 证据：`test/vm/narrowing.lua` 覆盖普通形参、受约束泛型、局部变量、两分支写入和第二返回槽。`test/feature/diagnostic/speculative.lua` 验证字符串转换后可使用字符串接口，联合声明仍能写入数字并拒绝布尔值。
- 反例：可能绕过赋值、存在闭包写入或写入不符合声明时保留原读值。`test/vm/type-guard.lua` 验证显式清空会覆盖旧守卫，`test/vm/signature-body.lua` 验证显式重写后的字面量。
- 代码：`script/vm/semantic.lua` 根据可达来源求值。`script/feature/diagnostic/providers/need-check-nil.lua` 区分形参入口和后续清空。
- 状态：成立。

## 裸全局名的判空收窄（2026-12-24）

- 断言：共享环境中的全局变量在同一函数内判空后，普通调用保留非空结论。
- 证据：`test/vm/narrowing.lua`、`test/feature/hover/flow.lua` 里，可空的 HostValue 经过提前返回和普通调用后为 `string`。`test/feature/diagnostic-vm.lua` 中，OnReady 只在保护前及独立闭包里触发参数类型警告。`test/vm/cache.lua` 验证首次查询和删除保护条件后重新查询，未参与判断的全局名不触发流构建。
- 反例：直接赋空、经共享环境或其局部别名赋空后为 `nil`。可能执行的赋空分支汇合后仍含 `nil`。局部遮蔽、重绑环境和已知改写同名全局的调用均不沿用旧结论。独立局部表的同名字段写入不影响全局变量。
- 代码：`script/vm/ast.lua`、`script/vm/semantic.lua` 按名决定是否请求流信息。`script/vm/flow.lua`、`script/vm/flow-sources.lua` 处理共享环境的读写和调用，`script/vm/environment-field.lua` 合并条件写入前后的值。
- 状态：成立。

## 单参数泛型守卫与类联合（2026-12-24）

- 证据：`test/vm/type-guard.lua`。只有一个泛型实参或方法接收者时，单类判断在分支中区分 Knight 和 Pet。目标为 Hero 与 Pet 的联合时，输入 Knight、Pet 与 nil 的联合在成功分支保留两个具体类，失败分支仅保留 nil。注解索引键中含有联合别名时，先展开键再查询。可空的 Hero 与 Pet 别名用于英雄判断时，返回值可展开为 `true | false`。
- 反例：泛型约束不满足、实参多余、真假比较使用字符串或成功键混入普通字符串类型时不收窄。函数签名和重载集合都能通过 `isFunctionSignature`，只有前者可直接读取单个签名的返回槽。见 `test/vm/type-compatibility.lua`。
- 代码：`script/vm/index-guard.lua` 复用签名参数绑定与覆盖检查，`script/vm/semantic.lua` 在布尔条件下应用签名。直接判断签名和重载集合后可移除 81 处手工断言。

## 标签和类名共用判断签名（2026-12-23）

- 证据：[隔离实验和最小签名](../../../../docs/v4-guard-20261219.md#标签和类名共用判断签名2026-12-23)。在 `aa90485d7` 上，带标签的方法和带类名的函数都保留原联合。隔离原型中两者均能把 Knight 和 Pet 的联合分成两支，开放基类在失败时保留原类型。
- 反例：目标为 Hero 时，若差集包含 Pet 和空值，只查单独的空键会让返回类型混入空值。未声明的类名可产生占位类型，主线不会触发反引号泛型的默认值。原型只对直接字符串字面量反推。
- 证据：`test/vm/type-guard.lua`、`test/feature/type-guard.lua`。按标签或类名判断都能保留真分支的 Knight 和假分支的 Pet。失败键为整个基类时，失败分支保留原联合。撤回别名后恢复原联合，重新发布后再次收窄。
- 证据：`test/vm/generic-defaults.lua`、`test/vm/type-value.lua`。显式默认值接收缺失的类型名，未写默认值的声明仍保留名义类型。单独空键优先，否则合并含空值的联合键。运行期下标行为不变。
- 实测：ZL1 云端 `skill.lua` 去掉手动转换后，Insiders 第 164、178 行的两个对象都显示 Unit，第 180 行仅剩坐标表，第 211 行合流后恢复联合。七组重赋值对照均撤回旧判断，但显式联合形参被赋为 Pet 后，两版都读回声明的联合。
- 状态：固定字符串标签及类名已接入。普通变量传标签和先存储布尔值再判真仍不反推。

## 循环写入依赖同一读点（2026-12-23）

- 断言：捕获变量和表字段的非空检查遇到同一读点的循环依赖时停止追溯。不能仅靠回边证明非空，确定的常量写入仍能排除空值。
- 证据：`test/vm/narrowing.lua`。ZL1 客户端 `y3/game/lobby/bob.lua` 第 1271 行的累加曾经反复求值同一个读点，导致第 1274 行的参数检查栈溢出。修复后单独加载时完成 259 份诊断。
- 反例：参与累加的成员类型为 `any`，读取捕获参数时仍保留 `integer | nil`。循环中改为写入整数常量时得到 `integer`。
- 代码：`script/vm/semantic.lua`、`script/vm/flow-sources.lua`。
- 状态：成立。

## 断言正常返回后的重载反推（2026-12-22）

- 断言：断言内的读取仍包含空值，正常返回后按比较命中的签名收窄。固定字段、比较两侧交换、布尔重载和不同断言参数位置均有覆盖。
- 反例：无断言声明、位置错误、条件可绕过、外层析取、捕获写入、重赋值、字段被清空或重载覆盖不足时不保留原结论。
- 证据：`test/vm/type-guard.lua`、`test/feature/type-guard.lua`。utility 序列化测试第 389 和 391 行的 `nt5` 均显示为 `table`。
- 代码：`script/vm/flow.lua`、`script/vm/semantic.lua`。

## 一级固定字段的真值断言（2026-12-22）

- 断言：无目标类型的 `@narrow` 在正常返回后排除一级固定字段的 `nil` 和 `false`。与 `nil` 比较不等时只排除 `nil`。点号和等价的固定下标共享结果，断言实参仍显示检查前的类型。
- 反例：普通函数、遮蔽同名函数、错误的实参位置、动态下标、析取、绕过断言、接收者重绑和可能清空该字段的写入均不提供保证。断言函数本身清空字段时不套用旧值的真值结论。局部函数向数组末尾追加元素仍可能影响数字键。
- 证据：`test/vm/narrowing.lua`、`test/feature/hover/flow.lua`、`test/feature/diagnostic-vm.lua`。utility 的 `doctor.lua` 第 512 行保留空值，第 514、521、535 行均排除空值。初次只接入字段断言时第 514 行已生效，后两处仍受辅助函数动态写入影响。
- 代码：`script/vm/flow.lua` 记录字段断言并按写入撤销，`script/vm/flow-sources.lua` 区分数组追加与可能清空任意字段的写入。经过普通调用只延续非空性。

## 保存调用结果后的字面量比较（2026-12-22）

- 断言：同一函数内将单实参调用的结果存入稳定局部变量，在字面量比较的分支中，原实参按调用签名的重载收窄。自定义重载、字面量在左侧、反向判断与提前返回均可用。
- 反例：任一绑定被重新赋值或被闭包写入、再次转存结果、传入额外实参、只有宽返回类型或合流后有多个可选标签时，不据此缩小原实参的类型。
- 证据：`test/vm/type-guard.lua`、`test/feature/type-guard.lua`。utility 的 `doctor.lua` 第 170、179、194 行的 `obj` 分别为 `function`、`table`、`userdata`。第 171 行的 `info` 为 `table`，原判空警告撤回。
- 代码：`script/vm/flow-linked.lua` 关联标签和实参，`script/vm/flow.lua` 沿用读点有效的比较条件，`script/vm/semantic.lua` 复用直接调用的重载反推。

## 单次条件赋值的关联收窄（2026-12-22）

- 断言：局部变量初始为空，唯一赋值在稳定参数为真时发生。之后对局部变量判真或判假提前返回，原参数从可空表收窄为表。反向分支和无条件合流后仍可空。
- 反例：增加写入、重绑来源、闭包可能写入任一变量，或循环外的标记在下一轮对应了新的局部变量，均不沿用原条件。
- 证据：`test/vm/flow.lua`、`test/feature/hover/flow.lua`。utility 的 `doctor.lua` 第 79 行原为 `table | nil`，现为 `table`，该行参数警告撤回。
- 代码：`script/vm/flow-linked.lua` 在本轮流分析中关联唯一写入点和已有的真值条件，`script/vm/flow.lua` 只在条件仍成立的局部读点应用。

## 类在运行时类型守卫中的归属（2026-12-22）

- 断言：未指定基础类型的类默认按表收窄。显式继承表的结果相同。对象可调用不代表其运行时类型为函数。
- 证据：`test/vm/type-guard.lua` 用自定义字面量重载验证提前返回后只剩数字，`test/vm/type-compatibility.lua` 覆盖父类替换、撤回和恢复。utility 的 `big-number-y3.lua` 第 129、132、133、135 行在 Insiders 依次为 `BigNumberY3`、`number | string`、`string`、`number`。
- 反例：两个类都未指定基础类型时，utility 的 `fs-utility.lua` 第 540 行会得到 `never`。按本地 bee.lua 绑定在 `meta/filesystem.lua` 为 `fs.path` 声明 `userdata` 后，第 536 行为 `fsu.dummyfs`，第 540 行为 `fs.path`。
- 代码：`script/vm/class-identity.lua` 在继承链查找结束后取默认值，`script/vm/semantic.lua` 对基础类型的守卫按严格子类型求交。

## 共享全局表的嵌套写入冲突（2026-12-24）

- 证据：`test/vm/cache.lua`。两个外部文件分别写入 `Catalog.sub.id`，冲突的读点无法确定值，`Catalog.sub.fetch()` 仍返回 7。带类声明的表上，冲突的函数和数字键保留字段存在性，相邻函数返回 42，相邻数字键返回字符串。撤回和重新发布冲突来源时读点随之更新。
- 现场：在 LuaLS 自身，`test/vm/cache.lua` 对 `ls.vm.evaluateField` 的临时替换曾令 `ls.vm.isSignature` 在其他文件中求值失败。修复后 `script/feature/async.lua`、`script/vm/class-overload.lua` 和 `script/vm/flow.lua` 的调用目标都能直接取得签名。`script/vm/signature.lua` 内的首次调用早于同文件定义时仍读到 `nil`，将定义移至首次使用之前后，三个调用点均能直接求值。
- 性能：`test/vm/cache.lua` 的嵌套字段读取加入五组列表追加后，在同一夹具上关闭和开启按键预筛时均返回 12，字段求值次数分别为 503 和 3。读取固定字符串键时不必先求出其他固定键写入或列表追加的接收者，动态键与签名写入仍走原有匹配。
- 边界：当前文件在读点之前的同路径写入仍优先。不能用一份局部结果声称整张表已知，也不把未解析的导航候选当作实际调用目标。

## 局部副本与互斥类型守卫（2026-12-23）

- 断言：从已声明的表类型字段取得局部副本后，排除非字符串的分支返回，剩余读点为 `never`。把字段声明为 `any` 时，同一读点为 `string`。
- 证据：`test/vm/type-guard.lua`、`test/feature/type-guard.lua`。修复前，明确声明的副本在守卫后仍为 `PacketData`，修复后悬浮为 `never`，传参不再报错。
- 反例：未注解表字段和替换初值后的字符串保留推断字面量；多条赋值可能到达时不取其中一条推断冲突。
- 代码：`script/vm/semantic.lua` 的 `hasDeclaredInput`。仅在交集确认为空后查询。

## 显式输入与类型守卫冲突（2026-12-22）

- 证据：`test/vm/type-guard.lua` 的字符串形参、反引号泛型、注解局部、类字段与记录字段在互斥分支中得到 never。无注解的字符串局部和推断出的字段保留原字面量。联合中的 Hero 仍保留，分支内的 never 与 Unit 合并后得到 Unit。
- 实测：utility 的 `class.lua` 副本中，`M.new` 的类名参数只声明反引号泛型时，第 408 行从 string 变为 never，第 416 行得到 Class.Base。加入 table 分支后，Insiders 第 408 行为 table，第 416 行为 Class.Base | table，第 417 行的 config 为 any。副本传入已知类名 Sample 时，两种签名的返回值分别为 Sample | function 和 any | function，联合内的泛型推断仍待核对。
- 代码：`script/vm/semantic.lua` 只在签名比较成功且交集为空时核对输入声明，跨调用只保留非空性的读点不使用此规则。

## 捕获变量在直接赋值后的非空性

- 断言：闭包把非空工厂的返回值直接赋给有可空注解的捕获变量，紧随其后的读取不带 `nil`，声明和其他闭包入口仍可空。
- 反例：调用能清空该变量的函数后，或工厂本身可能返回空值时，仍报告判空警告。
- 证据：`test/feature/diagnostic/nil-field.lua` 中 `current`、`cleared`、`optional` 三处读取仅后两处报告。ZL1 两处计时器创建后的直接调用见[诊断记录](../../../../docs/diagnostic-history.md#闭包内直接赋值后读取计时器)。
- 代码：`script/vm/flow.lua`、`script/vm/flow-sources.lua`、`script/vm/semantic.lua`。
- 状态：成立。

## 捕获变量在普通调用后的非空性（2026-12-22）

- 断言：已判空或已赋表的捕获变量经过普通调用仍排除 `nil`。可空布尔值判真后经过调用只保留 `boolean`。在其他位置声明清空函数不会影响此处。
- 反例：直接清空、调用可定位的清空函数、把清空闭包作为参数传入、可空工厂和第二返回槽仍报告。多个回调的次序不改变结果。
- 证据：`test/vm/narrowing.lua`、`test/feature/diagnostic-vm.lua`、`test/feature/diagnostic/nil-field.lua` 和 `test/feature/hover.lua`。utility 的 `class.lua` 第 149 行仍为 `nil | {}`，第 155、156 行均为 `{}`，第 158 行为 `table`，第 178 行仍带 `nil`。
- 代码：`script/vm/flow-captured-writes.lua`、`script/vm/flow.lua`、`script/vm/flow-sources.lua` 和 `script/feature/hover/providers.lua`。
- 状态：成立。

## 隐式接收者、返回数组与非空断言

- 断言：普通方法表自作 `__index` 时，缺少实例字段信息不会把接收者字段判为空。直接读原表、类声明可空和当前方法清空字段仍按原规则检查。嵌套表的冒号方法能读到接收者字段的字面量。
- 反例：循环填充后返回的表存在可能的动态写入，调用方此前将其元素当作 `nil`。读取确实为空的本地表仍报告。
- 断言：带真值契约的函数断言局部不等于 `nil` 时，只排除 `nil`，仍允许 `false`。普通函数与重新赋值的读点不沿用该事实。
- 证据：`test/feature/diagnostic-vm.lua`、`test/vm/evaluation.lua`、`test/vm/narrowing.lua`。utility 原版空间测试 `bench-spatial.lua` 未添加注解，671 条警告降为零。
- 代码：`script/vm/field.lua`、`script/vm/semantic.lua`、`script/vm/flow.lua`。
- 状态：成立。

## 联合方法调用后的分支合流

- 断言：字符串与两个路径类的联合参数经 `type` 排除字符串后，在分支内只剩两个类。两个同名方法都返回字符串时，用调用结果重写参数，合流读点可传给字符串形参。
- 反例：转换前或其中一个方法返回整数时，仍报 `type-param-mismatch`。普通调用的目标含 `nil` 或整数时，求值保持未完成。
- 证据：`test/feature/diagnostic-vm.lua`、`test/vm/evaluation.lua`、`test/vm/signature-pack.lua`。utility 的 `fs-utility.lua` 第 28、58 行在 Insiders 中从 `fsu.path` 变为 `string | ''`。
- 代码：`script/vm/signature.lua` 逐个求值，`script/vm/signature-overload.lua` 合并返回值组合。
- 状态：成立。

## 开放类型排除具体类型

- 断言：单参数字面量返回重载反向排除 `table` 时，`any` 保持开放；排除 `nil` 后为 `unknown`。原本可确定的联合仍会移除不可能的成员。
- 反例：原先标准库类型测试的负分支展开为包含 `nil` 的有限联合，导致向数值转换函数传参时误报。显式含 `nil` 的联合仍需检查。
- 证据：`test/feature/stdlib.lua`、`test/feature/diagnostic-vm.lua`、`test/vm/type-compatibility.lua`。

## 终止守卫与多返回值

- 断言：同一次调用返回 `[string, integer] | [nil]`，首项为假时调用外部终止函数或其局部别名，第二项由 `integer | nil` 收窄为 `integer`。反向守卫保留 `nil`。把外部声明改成普通函数或混入可返回的重载，第二项恢复 `integer | nil`。改回后再次收窄。改写首项会使关联失效。
- 证据：`test/vm/narrowing.lua` 在同一 VM 替换外部声明。`test/feature/stdlib-text.lua` 用 Lua 5.1 至 5.5 及 LuaJIT 的标准库检查四捕获匹配和 `error` 局部别名。
- 代码：`script/vm/flow.lua`、`script/vm/signature-pack.lua`。
- 状态：成立。

## DM44 工厂补值与表构造器（2026-12-19）

- `cdb53190f` 的固定副本中 `y3/object/runtime_object/timer.lua` 第 168 行悬浮为 `Timer | truly`，执行方法后第 171 行为 `nil | Timer | truly`。按读点核实重赋值来源后，两处均为 `Timer | truly`，只少第 171 行的一条判空。`test/feature/diagnostic-vm.lua` 中清空、可空工厂、第二个可空返回槽、未知调用及 `any` 的反例仍报告。
- 单独加上表构造器的非空证明后，`LeaderboardCompetitionSystem.lua` 第 1391、1395 行的 `_pendingChallenge` 均由 `table | nil` 变为 `table`。第 1371 行赋值目标仍为 `table | nil`。第 43 行声明只提供可空表，不提供成员类型。减少一条参数不匹配和一条判空。`test/feature/diagnostic/nil-field.lua` 中赋值前的读取仍报告。
- 代码见 `script/vm/flow-captured-writes.lua`、`script/vm/flow-sources.lua`、`script/vm/semantic.lua`。两轮独立 CLI 会话均完成 1,170 份诊断。

## DM44 全局表字段与回调赋值（2026-12-19）

- 基线 `a65ef44eb`。[固定副本](#dm44-固定字段和回调的判空复核2026-12-19)的独立 CLI 会话完成 1,170 份诊断。`CBaseUIComponent.lua` 第 89、102 行分别在第 86、99 行判断 `m_hDragingUI`。两处实参悬浮均为 `CBaseDragUIComponent` 和 `UI | nil`，仅第二个参数仍有 `type-param-mismatch`。第 117、118 行分别赋值后，第 134 行悬浮为 `CBaseDragUIComponent` 和 `UI`，两个参数都未报告。
- `DecomposeFormUI.lua` 第 628、646 行创建弹窗。第 632、637、650、655 行的 `self._activePopup` 悬浮均为 `CUIConfirmPopup`，不再报告判空。`CUIConfirmWindow.lua` 第 245、253 行定义的两个注册方法把回调保存到字段，形参均只写了 `function`。这四处不能证明回调执行时字段仍非空。
- [收窄用例](../../../../../test/vm/narrowing.lua)中的点号与固定下标保留同一判空。局部遮蔽、替换全局表、切换环境和动态键写入后仍含 `nil`。[回调诊断](../../../../../test/feature/diagnostic-vm.lua)中的延迟形参、只在部分路径赋值、赋值可能为空、回调内清空和换表均仍报告。代码见 `script/vm/flow.lua`、`script/vm/flow-sources.lua` 和 `script/vm/semantic.lua`。

## DM44 原始字段读取后的补值（2026-12-19）

- 同一固定副本的 CLI 会话中，`y3/util/custom_event.lua` 第 41 行的 `rawget` 悬浮返回 `EventManager | nil`。第 42 行分支内对 `custom_event_manager` 赋值时悬浮为 `EventManager`。第 51 行读取字段时悬浮为 `EventManager | nil`，该文件只报告此处一条 `type-need-check-nil`。
- 加入 `@reads` 后，独立 CLI 会话完成 1,170 份诊断。第 51 行悬浮为 `EventManager`，该文件零诊断。`test/vm/signature-writes.lua` 使用真实标准库模板，并验证跨文件别名在依赖文件撤回和重新加入注解后依次为 `string`、`string | nil`、`string`。
- `test/feature/diagnostic/nil-field.lua` 覆盖缺值补齐、参数换序、点号与冒号、同一接收者的连续检查和回调。不同对象、键不符、未知键、同名遮蔽、空值分支、重绑及写入后仍报告。`test/vm/narrowing.lua` 验证全局接收者以及原始读取为空时普通字段仍可非空。实现见 `script/vm/signature-reads.lua`。

## DM44 内联回调和延迟执行属性（2026-12-19）

- 独立 CLI 会话完成固定副本的 1,170 份诊断。按文件、位置和诊断码复核[原来的 29 处](#dm44-固定字段和回调的判空复核2026-12-19)，先前解决的 15 处未恢复，9 处回调内的判空消失，另 5 处边界保留。`CBaseAbility.lua` 第 1025 行、`CBaseUIComponent.lua` 第 89、102、129、134、561、622 行、`MercSystem.lua` 第 1574、1803 行和 `LongPressRepeatHelper.lua` 第 161 行的回调字段悬浮均为 `function`。
- `CBaseUIComponent.lua` 第 89、102、134 行各新增两个参数不匹配。第 89、134 行实测悬浮为 `CBaseDragUIComponent | nil` 和 `UI | nil`。全局表 `UIDragHelper` 在 `game2/ts_lib/lib/UIDragHelper.lua` 第 5、6 行将两字段声明为可空。第 86、99 行只检查第一个字段，第 117、118 行给两字段赋值。此次局部接收者的判空传递不涉及全局表。
- `test/feature/diagnostic/nil-field.lua` 对照普通和延迟形参，覆盖点号、冒号、可选调用、别名、泛型、变参、按字面量选取的重载、嵌套闭包和写入失效。`test/feature/diagnostic-vm.lua` 中同一方法的普通内联调用不再报告，明确延迟时仍报告。最初悬浮和签名帮助都展示 `(deferred)`。2026-12-22 更新 `test/feature/partial-signature.lua` 后，默认隐藏，展开悬浮才显示。

## DM44 固定字段补值与循环回边（2026-12-19）

- 同一[固定副本](#dm44-固定字段和回调的判空复核2026-12-19)的 CLI 会话完成 1,170 份诊断。逐文件核对原来的 29 个位置，7 处同函数内判空或补值、2 处写入动态子项和 6 处循环读取均不再报告。9 处回调以及其余 5 处仍报告。
- 逐点读取悬浮。`log.lua` 第 216、217、220 行均为 `file*`，`c2s.lua` 第 212 行为 `RPC.Error`，`event_manager.lua` 第 73 行为 `LinkedTable`。`projectile.lua` 第 191、214 行为 `Unit | Player`，填入 `Player` 并未把原本可能存在的 `Unit` 排除。
- `event.lua` 第 62、70 行均为 `{ [any]: LinkedTable }`。`class.lua` 第 741、747、753 行均为 `{ [string]: boolean }`。`AchievementCompUI.lua` 第 66 行为 `table`，`BattlePassFormUI.lua` 第 258 行为 `table[]`，`ElkEquipTracker.lua` 第 339 行为 `{ [string]: string }`。对照 `CBaseUIComponent.lua` 第 89 行的回调内方法仍为 `function | nil`。
- `test/feature/diagnostic/nil-field.lua` 中同一表达式内的普通调用和声明写入的函数别名分别保留、撤销字段非空性。直接改写动态键、通过局部别名或指回父表的字段清空、循环内重绑与迭代器清空仍报告。复制前检查与写入不在同一张表时仍报告。`test/vm/narrowing.lua` 和 `test/feature/diagnostic-vm.lua` 覆盖比较结果跨普通调用只排除空值，不能继续将混合类型当作表。

## DM44 固定字段和回调的判空复核（2026-12-19）

- `7c79f987b` 的 DM44 固定副本有 598 条警告，其中 549 条为 `type-need-check-nil`。以下均为副本行号。用独立 CLI 会话读取诊断和悬浮，另用 Insiders 原工程会话按源码行和诊断码核对。筛选的 29 个位置均能在两边找到，包含 28 条判空和 1 条参数不匹配。下列计数是复现数，不代表全是误报。
- 同一函数的守卫或补值后仍被判空，共 7 处。`y3/tools/log.lua` 第 198 行为空就返回，第 216、217 和 220 行读 file 仍带 nil。第 218 行的清空在前两次读取之后，第 220 行在另一分支。`c2s.lua` 第 209 行判断 data.error，第 210 和 211 行为 RPC.Error，第 212 行在同一分支又带 nil。`y3/util/event_manager.lua` 第 69–71 行按需创建 stack_list，create 悬浮只返回 LinkedTable，第 73 行仍可空。`y3/object/editable_object/projectile.lua` 第 177–179 行为空时填入 get_by_id 的返回值，悬浮声明返回 Player，第 191、214 行仍为 Unit、Player 或 nil。
- 动态下标和循环共 8 处。`y3/util/event.lua` 第 59、60 行父表 triggers_custom 已不含 nil，写入动态子项后第 62 行再次可空，triggers_with_args 在第 70 行同样报告。`y3/tools/class.lua` 第 725 行创建 extendsKeys，第 741、747、753 行在循环内报告。`AchievementCompUI.lua` 第 53 行把 table 赋给 _cfg，第 66 行在循环内为 table 或 nil。`BattlePassFormUI.lua` 第 254 行为空就返回，第 256 行 _creationQueue 为 table[]，第 258 行循环内又带 nil。第 269 行写入另一字段的动态下标，队列本身的清空在循环后。`ElkEquipTracker.lua` 第 330 行检查快照类型，第 339 行在循环内报告。
- 外层检查回调字段、内层通过 SafelyCall 调用共 9 处。`CBaseAbility.lua` 第 1025 行，`CBaseUIComponent.lua` 第 89、102、129、134、561、622 行，`MercSystem.lua` 第 1574、1803 行。`game2/ts_lib/lib/Util.lua` 第 26–31 行直接调用或用 pcall 调用传入函数。该行为来自项目实现。仅从回调形参类型无法推断任意函数会立即执行回调。
- 另 5 处保留边界。`custom_event.lua` 第 51 行通过 rawget 判断后补值。`LeaderboardCompetitionSystem.lua` 第 1391、1395 行在广播事件后读取 _pendingChallenge，另一段代码可能清空该字段，参数还有独立的整数约束。`timer.lua` 第 168 行 timer 不含 nil，第 171 行在调用 execute 后又带 nil。`AchievementBroadcastUI.lua` 第 82–84 行长度判断和移除首项之间有另一次方法调用。
- 对照：`UIBase.lua` 用空路径查询根节点时，`y3/object/scene_object/ui_prefab.lua` 第 63–68 行声明返回可空 UI 且确有返回 nil 的分支。`y3/ui_framework/share.lua` 第 9–10 行将 event 和 uiMgr 声明为可选，初始化在另一个模块。不能只凭同一字段有多处诊断推定全部误报。

## 未声明实例字段的可空初始化（2026-12-19）

- `test/vm/field-narrow.lua` 的 nullable 中，函数体有显式空值返回分支。改前，跨文件读到 Dog 或 nil。改后，先查外部读到 Dog，再查调用结果和写入后的读点仍为 Dog 或 nil。非空覆盖后为 Dog，条件写回后为 Dog 或 nil。补上可空字段声明再撤回时，外部读点随之更新。
- 同一套件的 slots 和 field-boundaries 覆盖多返回值、别名、仅返回 nil、假值、字符串下标、普通表和静态赋值。`test/feature/diagnostic/nil-field.lua` 的可空参数和工厂调用保留局部检查，跨方法按非空读取。这项结果更新了下一节对可空调用的记录。
- `test/feature/diagnostic-vm.lua` 中，只有无声明的可空写入在字段名称处收到 `type-assumed-initialized`，没有不必要代码标记。继承声明、另一次写入上的类型注解、直接清空和静态赋值均未触发提示。单行抑制后其他方法依然按非空读取。
- DM44 固定副本中，`AchievementBroadcastUI.lua` 第 23 行的 `_noticeRoot` 悬浮为 UI 或 nil，第 125 行为 UI。`UIBase.lua` 第 11 行的 `get_child` 仍返回 UI 或 nil。`CBaseUnit.lua` 第 43 行给 `_cfg` 声明了可空类型，`MonsterActor.lua` 第 312 行仍为 table 或 nil。

## 未注解类字段的直接清空（2026-12-19）

- `test/vm/field-narrow.lua` 的 Shelter 中，其他文件及另一个方法读到 Dog。同一实例在清空前、清空后和恢复后分别读到 Dog、nil 和 Dog。另一实例仍为 Dog。补上显式可空字段后外部读取变为 Animal 或 nil，撤回后恢复 Dog。
- `test/feature/diagnostic/nil-field.lua` 中，未注解字段的直接赋空不再影响其他方法，即使只在条件分支内填值、存在跳转或提前退出。可空函数返回值在隐式接收者和普通形参上都要求判空。`test/vm/evaluation.lua` 的显式递归声明仍保留原有契约。
- `script/vm/class-field.lua` 合并类字段时不采纳直接赋空的字面量。`script/vm/class-initializer.lua` 对未注解字段按当前读点的接收者和可达写入叠加清空。条件清空、清空后部分路径恢复均保留空值，所有路径填入 Dog 后恢复 Dog。下节为采用此规则前的阶段性记录。

## 类方法内覆盖初始空值（2026-12-19）

- `test/vm/field-narrow.lua` 中，初次写入 nil 后用字符串下标写入 Dog。改前另一文件的形参读到 Dog 或 nil，另一方法的隐式接收者读到 nil。改后两者均为 Dog，当前方法内仍先读到 nil 再读到 Dog。加入提前返回后两者均为 Dog 或 nil，撤回修改后跨文件读取恢复为 Dog。
- `test/feature/diagnostic/nil-field.lua` 中条件填值、跳转、重绑、可空实参、其他方法清空与显式可空字段仍报告。`test/vm/field-narrow.lua` 的子类实例在另一方法中仍读到基类声明的 Animal 或 nil。
- `script/vm/class-initializer.lua` 使用同名写入和已有可达返回点判断覆盖。`script/vm/class-field.lua` 在合并未注解的类字段值时跳过被覆盖的占位。`script/vm/field.lua` 在原始表查询有其他写入、值未确定时让隐式接收者复用类字段查询。

## 普通调用后的固定字段非空性（2026-12-19）

- `test/feature/diagnostic/nil-field.lua` 中，控件判空后连续调用方法、给字段补值后调用普通函数、把接收者作为实参都不再报告。直接置空、重绑、捕获重绑、稳定局部函数改写同名键及 `@writes` 命中同名键或动态键仍报告。数字、布尔和字符串的不同键不会清除原字段的判空结论。
- `test/vm/narrowing.lua` 验证同一表达式中的读取顺序、短路和可选调用。`test/vm/field-narrow.lua` 中字段写入 Dog 后直接读取为 Dog，普通调用后为 Animal，改前此处为 Animal 或 nil。`test/feature/diagnostic-vm.lua` 中延后初始化的计时器在判空后连续使用时不再报告第二次读取缺字段。
- `script/vm/flow.lua` 仅传递非空性。普通调用前的具体子类、真假和字面量不能借此延续。下文较早记录的普通调用使字段判空失效属于当时行为。捕获变量、数组长度、类型比较的反例仍保留。

## 普通字段在分支合流后的非空性（2026-12-19）

- 证据：`test/feature/diagnostic/nil-field.lua` 中隐式 self 的队列、等价的点号与字符串下标、非空工厂与可调用字段，改前误报四处，改后无判空诊断。别名声明的可空字段也按读点排除 nil。固定数字下标、记录短路补值与普通构造器初值见同一套件和 `test/feature/constructor.lua`。
- 反例：可能跳过写入的分支、可空工厂、其他实例写入、未知调用、动态键、重绑、再次写空和分离的读写声明均保留检查。函数入口的 while 只在循环体中赋值时，改前漏报，改后读取仍可为空。
- 证据：`test/vm/field-narrow.lua` 中原有 Animal 或补入 Dog 的路径汇合后读取 Animal。另一实例在写入前仍为 Animal 或 nil。不同分支各写入 Dog 和 Cat 时，读取不带 nil，也不会选其中一条路径的子类。
- 证据：`test/feature/diagnostic/nil-field.lua` 的 register 在回调内补齐捕获变量。改前立即访问仍报告，改后仅可空工厂、可空的第二返回槽和可能重置变量的调用之后报告。
- 代码：`script/vm/flow.lua` 按绑定和固定键回溯，全部路径共用 12 条前驱边的上限。`script/vm/semantic.lua` 按读点求值并核对非空来源。合流结果只用于判空，单一写入的子类推断仍走原路径。

## 命名类的正常返回断言（2026-12-19）

- 证据：`test/vm/narrowing.lua` 中 requireSummon 声明参数为 Unit，正常返回约束为 Summon。修复前 Unit 的第二次读取变成 never。修复后 Unit、Summon、any 和 Hero 与 Summon 的联合都得到 Summon，派生类 Pet 仍为 Pet。无交集的单独 Hero 按既有矛盾断言策略保留原值。
- 原因：`script/vm/flow.lua` 同时把命名类型断言作为同名字段的真值条件，导致成员筛选剔除没有该字段的实例。现在两种事实分开记录，`script/vm/semantic.lua` 在命名类间按包含方向取较窄者。

## 可空字段的判空与连续访问（2026-12-19）

- 证据：`a8122ebcf` 的本仓 stdio LSP。Box 的可选字段 item 为 Item，Item 声明整数字段 id。直接访问 `obj.item.id` 时，接收者 `obj.item` 悬浮为 `Item | nil`。在真分支、否定条件提前返回后、显式判不等于 nil 的分支和短路 `and` 右侧均显示 Item。用固定字符串下标判空再以点号访问也得到 Item。短路表达式整体仍可能为空。
- 对照：隐式 self 与普通记录的一层可选字段同样收窄。对 `Item?[]` 的固定下标 1 判空后，同一下标的读值保存到局部得到 Item。改用整数形参 i，保存的读值仍为 `Item | nil`。检查 `obj.sub.item` 后再次读取该路径、检查调用结果后重新调用、通过另一个别名读取，均未排除 nil。
- 失效：给同一对象的另一个已知字段赋值不影响收窄。清空目标字段、接收者重绑或经过未知调用后，原字段再次显示 `Item | nil`。
- 代码：`script/vm/flow.lua`、`script/vm/semantic.lua`。本项对照悬浮和局部接收者的诊断。直接连续访问的诊断范围见[类型检查台账](type-check.md#连续访问中的可空接收者2026-12-19)。
- 状态：实测现状。未修改收窄与诊断实现。

## 函数签名与类实例作为动态键（2026-12-19）

- 证据：`a8122ebcf` 的本仓 stdio LSP。DM44 副本 `y3/third_party/NPBehave/tools/util.lua` 第 19 至 22 行按函数索引缓存，返回时报 `type-return-mismatch`，推断值为 `nil`。单独取局部表，排除缓存初始化、闭包和返回类型声明的影响。
- 对照：形参 a 与 b 类型相同。对空表执行 `cache[a] = 42` 后读取 `cache[a]`，声明为 `function`、`table` 或 `string` 时悬浮为 `42`，声明为 `fun()`、`fun(...)` 或具名类 Obj 时为 `nil`。局部定义的函数直接作键也能读回 `42`。
- 反例：再写入字符串 `'x'` 后重新读 a。对前三种类型，第二次用 a 或 b 作键都得到 `42 | 'x'`。对后三种类型，两种情况仍为 `nil`。未重绑的同一个局部键和两个可能指向同一对象的参数是不同情形。
- 代码：`script/vm/field-key.lua` 的 `isDynamicFieldKey`，`script/vm/field.lua` 的 `evaluateRawField` 与 `canMatch`。
- 状态：未满足（open）。直接写入后以同一键读取会丢失已知写入。尚未改动求值逻辑。
- 后续验证：`test/vm/field-key.lua` 的七种键均保留同一稳定绑定的最后一次必经写入，清空得到 nil。其他可能相同的键、分支、重绑和捕获写入保留多个可能值。DM44 同一位置的实际返回值从 nil 变为 function，仍与声明的具名回调类不匹配。

## 字面量重载的基础守卫（2026-12-19）

- 证据：`test/vm/type-guard.lua`。改前，局部 Unit 在判断无参方法返回真后仍为 Unit，绑定到原表的 self 仍为 table。改后，两者都收窄为 Hero。单向保证的失败分支保留原值。以 Knight 或 Pet 为输入，成功时保留 Hero 的子类 Knight，失败时仍允许两者。完整的二选一签名能区分两支。普通函数、显式接收者、固定字段、取反、短路和稳定闭包各有用例。
- 反例：子类列表未覆盖基类、额外的宽布尔返回、直接判断含字符串的重载、保存结果再判断和 65 条布尔重载都保留原类型。重绑、捕获写入和字段覆盖不沿用旧结论。
- 证据：`test/feature/type-guard.lua`。改前，判断成功和未保证成功的分支各有一条方法可空警告。初次实现消除前者后，悬浮仍显示基类。改后只有成功分支显示 Hero 并提供专属方法 counter，另一支仍提示方法可能为空。
- DM44 固定副本的独立 stdio 会话中，只在内存文档替换 `_base.lua` 中 `IsHero` 的宽返回声明，分别声明英雄返回真、基础实体返回假。`CBaseUnit.lua` 第 1144 行的 self 从 CBaseUnit 变为 CBaseUnit_Hero，冒号补全从 99 项变为 151 项，新增 SetSeatBillboard，反击方法不再可空。额外保留宽返回或撤销重载后，基类悬浮和原警告均恢复。撤销后补全恢复 99 项。
- 状态：下节中直接调用的字面量重载反推已接入。后续支持了[保存调用结果后的字面量比较](#保存调用结果后的字面量比较2026-12-22)。后续接入了[固定标签的泛型索引反查](#标签和类名共用判断签名2026-12-23)。保存布尔方法结果后直接判真仍未接入。

## 三种类型标签声明与方法判断（2026-12-19）

- 断言：`a8122ebcf` 上，用 `test/include.lua` 的三份声明替换同名局部函数 `classify` 的签名。参数为 `number | string` 时，直接比较调用结果与数字标签，只有 `type` 重载版的两支分别得到 `number` 和 `string`。换成 `any`，仅重载版在相等侧得到 `number`。先把结果存到局部再比较，三版均未收窄原参数。
- 证据：本仓宿主通过 stdio LSP 读取悬浮和赋值诊断。传入 42 和普通字符串时，三版都拒绝把数字标签赋给字符串标签类型。传入 `nil` 时，重载版悬浮为字面量 `'nil'`，`type2` 显示 `nil`，`type3` 显示 `TypeView<nil>` 且无法赋给 `'nil'`。`type2` 传入可空数字得到 `'number' | nil`。
- 对照：把 `type2` 的八项映射内联为 `@return { … }[T]`，与具名映射结果一致。实参为 `{ id: integer } | string` 时，两种写法都返回 `'table' | 'string'`，与 `'table'` 比较后两支仍保留原联合。重载版分别保留原记录和字符串。内联版传入 `nil` 同样得到空值而非字符串标签。
- 反例：Hero、Pet 继承 Unit。完整重载或直接索引都能算出 Hero 与 Pet 各自的标签，以及询问 Pet 是否为英雄时的 `false`。包装后的泛型别名同样拒绝把这个结果赋给 `true`。接收者为 `Hero | Pet` 时，比较标签或直接判断布尔方法，两支仍为原联合。只列两条返回 `true` 的重载，询问 Pet 是否为英雄也显示 `true`。
- 边界：按标签查类后用对应类映射到 `true`、Unit 映射到 `false`。询问英雄标签时，Hero 和 Unit 得到 `true | false`，Pet 和第三个独立子类 Npc 得到 `false`。换成从 Hero、Pet 的联合中减去对应类来映射 `false`，Hero 得到 `true`，Npc 得到 `nil`。标签超出声明或传入普通字符串时有参数不匹配诊断。
- 用途对照：独立 LSP 用例模拟 `script/class.lua` 的 `isInstanceOf`，用泛型 T 绑定对象、反引号泛型 C 绑定目标类名，返回 `{ [C]: true, [any]: false }[T]`。目标为 Hero 时，Pet 得到 `false`，Hero、Hero 的子类和 Unit 得到 `true | false`。传入空值时推成 `nil`，与实现的 `false` 不符。传入 Hero 与未解析的类名时得到 `any`，动态字符串得到 `true | false`。未修改类库。
- 代码：`script/vm/flow.lua` 的 `comparisonSubjectOf` 排除冒号及多实参调用，`script/vm/signature-overload.lua` 的 `eachLiteralOverload` 只接受单基础类型形参与单字面量返回。历史对照见 `688e8c889` 的 `test/coder/flow.lua` 第 799、829、859 行，属于旧版预期。
- 状态：此项为预研前的基线。后续进展见[字面量重载的基础守卫](#字面量重载的基础守卫2026-12-19)。

## 单实参重载检查固定字段（2026-12-19）

- 断言：当签名可按返回字面量区分实参类型时，检查局部接收者的固定字段后，同名下标读取获得对应类型。直接对字段的检查不把返回标签作为字段类型。先通过 `and` 检查同一接收者再取字段时，排除所有短路结果后，该路径上还可排除接收者的假值。
- 反例：自定义重载将 `boolean` 和 `table` 都映射到同一标签，无法排除短路。其他字段、未知调用之后、同键写入、接收者重绑、闭包内部及无条件合流后均不继承字段检查。
- 证据：`test/vm/narrowing.lua` 的 `classify` 和 `test/feature/diagnostic-vm.lua` 的 `part` 用例。DM44 试改副本 `LeaderboardCompetitionSystem.lua` 第 179 行的 `packDelta` 为 `table | nil`，第 180 行改前仍为 `table | nil`，改后为 `table`。
- 代码：`script/vm/flow.lua`、`script/vm/flow-comparison.lua` 和 `script/vm/semantic.lua`。
- 状态：成立。

## 判空分支中的短路表达式赋值（2026-12-19）

- 断言：可空整数形参仅在为空时赋值，右侧为条件选择 1 或 0，分支合流后读取为整数。对照直接写入 0 和带括号的短路兜底。`false` 可排除 `nil`，不证明结果为真。
- 反例：兜底为 `nil` 或可空变量、赋值可能绕过、后续可空写入，均保留 `nil`。可空表用自身或 `false` 赋值时仍检查默认值相容性，给自身加括号不影响结果。
- 证据：`test/vm/narrowing.lua`、`test/feature/diagnostic-vm.lua`。DM44 试改副本 `MallMgr.lua` 第 1315 行和独立 LSP 最小用例改前返回值包含 `nil`，改后返回值警告撤回。
- 代码：`script/vm/flow.lua` 的 `addTargetWrite` 只沿短路表达式的兜底分支查看语法，同一绑定的默认值检查仍由 `script/vm/semantic.lua` 的 `narrowDefaultAssignment` 处理。
- 状态：成立。

## 连续写入后的只读循环（2026-12-18）

- 断言：顺序写入同一字段 64 次，读取后改写一次，再进入只读循环。前一读点只能看到前 64 次写入，循环内外均读到最后一次写入，三个读点共享首个写入候选。
- 反例：条件写入、跳转绕过写入和循环内写入均保留条件候选。
- 证据：`test/vm/flow.lua`。改前只读循环未复用写入候选。
- 代码：`script/vm/flow-write-prefix.lua`。
- 状态：成立。

## LuaJIT 的类型标签与分支收窄（2026-12-18）

- 断言：LuaJIT 的 `type` 和稳定别名可以按九种字面量结果收窄，`cdata` 与 `userdata` 能在两个分支中分开，保留具体的 FFI 类和虚数类型。重赋值丢弃先前的判断，普通同名函数没有该效果。
- 证据：`test/feature/stdlib.lua` 核对六个运行时的比较补全、JIT 长整数、虚数、FFI 对象和分支。改前 LuaJIT 对字符串只返回 `Lua.Type`。`test/vm/type-compatibility.lua` 区分数字到虚数的赋值和子类型关系。`test/lsp/stdio-restoration.mjs` 切换到 LuaJIT 并关闭扩展语法后，三个读点依次悬浮为 `string`、`cdata`、`userdata`。
- 代码：`meta/template/basic.lua`、`meta/template/ffi.lua`、`meta/template/string.buffer.lua`、`script/vm/semantic.lua`、`script/vm/type.lua`、`script/vm/signature-overload.lua`。
- 状态：成立。更新 S19d 中 LuaJIT 使用宽签名的历史结论。

## 主线程识别未注解的断言包装（2026-12-16）

- 断言：单一直接返回的断言包装在正常返回时得到真值和原消息，省略消息仍有第二槽，值为 `nil`。使用 Lua 5.5 标准库声明或等价的改名声明，独立调用后的表与字符串联合收窄为表。仅条件调用、重写实参、分类标签歧义或替换被调声明时，不保留该收窄。
- 证据：[标准库、改名、撤回及恢复](../../../../../test/vm/signature-body.lua)。
- 代码：`script/vm/signature-body.lua` 的 `inferBodySignature`、`script/vm/flow.lua` 的 `buildFlow`、`script/vm/semantic.lua` 的 `narrowCallAssertions`。
- 状态：成立。仅覆盖正常返回，未推导已知失败调用后的不可达性。

## 未注解断言包装的正常返回（2026-12-16）

- 断言：标准库断言收到布尔比较和消息时，原包装函数的第二个返回值被推为 `any`。独立原型使用可选泛型参数、默认值 `nil` 及类型收窄注解，省略消息时第二槽为 `nil`，传入 `false` 时保留 `false`。单独调用后，表与字符串联合收窄为表。
- 证据：[断言包装的签名和失败边界](../../../../docs/v4-trial-2026-12-16.md#断言包装与字段返回的后台推断)。已知传入字符串时，候选契约没有将失败后的代码标为不可达。
- 代码：`meta/template/basic.lua` 的断言与类型查询声明、`script/vm/signature.lua` 的 `inferTypeArguments`、`script/vm/flow.lua` 的 `collectArgumentAssertions`。
- 状态：独立实验。当时的正式服务没有自动生成该契约，后续进展见上条。

## 项目扫描中的字段流分析与重复求值

- 断言：不同固定键的字段写入无需互查覆盖，布尔值 `false` 是固定键。动态键在任一侧都可能匹配。字段覆盖关系按候选覆盖点阻断后的逆向可达性判断，保留循环及绕过路径，不为每个读点构造全部流点的后支配集合；已完成且非 nil 的字段值随 VM 代数缓存，递归重入返回未完成。
- 证据：`test/vm/flow.lua` 的固定键、动态键、循环与绕过路径、`test/vm/cache.lua` 的嵌套字段查询和跨文件缓存失效、`test/vm/narrowing.lua` 的字段及多返回槽组合。
- 实测：2026-12-12，当前 VM 单独重建 v3 项目 `tools/lua51.lua` 的图，483 个字段读点。按键分组前三次 768–798 ms，分组后 111–113 ms，GC 后堆增量从约 63.5 MiB 降至 8.8 MiB。
- 实测：2026-12-11，撤掉字段缓存命中时，12 次嵌套字段写入触发 8192 次字段求值；修复后小于 100 次。相同忽略范围的当前项目第一个文件，改前求值超过 28 秒，替换后支配集合算法后约 0.98 秒；最终 294 个文件同步加载墙钟 0.990 秒、逐节点求值墙钟 16.287 秒，求值后 GC 堆约 122.77 MiB。
- 代码：`script/vm/flow-read.lua`、`script/vm/semantic.lua`、`script/vm/flow.lua`。
- 状态：成立。项目快照测试不执行语义诊断，也不自动加载库根与标准库；不以该测试结果宣称达到 v3 同口径诊断性能目标。

## 调用链与字段读点的重复分析

- 断言：同一观察点对同一声明的块内覆盖结论可复用。若仍依赖入口，各调用方的初始化顺序仍须分别判定。同一点的可达字段写入仅在没有中间写入、无需接收者专用重绑定信息时共享。顶层调用转移的固定字段写入必须保留键，避免在不同字段之间建立无效的覆盖关系。
- 断言：事实失效只检查读点之前可能改变对象的事件。字段回溯可以跳过本点及前驱均无写入的路径。前驱存在写入不代表写入必然发生，回边上的写入可按最短距离到达，仍需保留绕行信息。
- 证据：`test/vm/flow.lua` 覆盖初始化前后调用、同一点多次字段写入和调用之间的读取，以及写入仅由回边到达且存在绕行路径的情况。`test/lsp/incremental.lua` 验证恢复后列表共享和写入身份。性能对照见 LSP-33。
- 代码：`script/vm/flow-call-writes.lua`、`script/vm/flow-read.lua`、`script/vm/flow-reuse.lua`、`script/vm/flow.lua`。
- 状态：成立。

## 同行空白重定位与字段写入

- 断言：已证明词元与行结构不变时可沿用语义代数。图中全局写入、其流副本、字段写入和调用转移的写入均带有字节终点。按所有者各移动一次，按节点或读点索引的同一对象不能重复移动。
- 证据：`test/lsp/whitespace.lua` 逐位置对照完整解析、写入记录和跨文件读值，验证实际改值后原缓存失效。`test/feature/diagnostic/pull.lua` 验证诊断版本和范围。
- 代码：`script/parser/whitespace.lua`、`script/vm/vm.lua`、`script/vm/flow.lua`。
- 状态：成立。

## 编辑后复用叶函数流分析

- 断言：源码相同的函数仍可能因后文重绑捕获变量而改变读值。只有前缀节点身份、外部绑定和控制流依赖都稳定时才复用；字段覆盖集合按新图写入对象重新建键。跨函数调用证明所需的观察点仍由新图生成。
- 证据：`test/lsp/incremental.lua` 以全新 VM 为对照，覆盖中间函数插入读取、跨版本连续编辑、增加或撤销捕获写入、共享环境、嵌套闭包、字段写入和关闭重开。
- 代码：`script/vm/flow-reuse.lua`、`script/vm/flow.lua`、`script/vm/vm.lua`。
- 状态：成立。跨文件求值缓存的失效范围见下一节。

## 局部编辑后的跨文件求值复用

- 断言：文档版本更新并不必然使其他文件的求值结果失效。简单的末尾局部读取可保留已证明未变的前缀。没有跨文件声明、写入或模块访问的独立文件可以单独失效。模块尚无返回值时也要记录访问，避免调用方沿用旧的回退结果。
- 证据：`test/lsp/value-cache.lua` 覆盖连续输入、同号节点换字段、撤销、引用索引、具名别名、表来源、模块返回值、同内容重开、未保存编辑回退和保守失效。`test/vm/worker.lua` 覆盖同批局部读取与外部写入。
- 代码：`script/vm/value-cache.lua`、`script/vm/vm.lua`、`script/vm/semantic.lua`、`script/vm/annotation.lua`、`script/vm/type.lua`、`script/vm/field.lua`。
- 状态：成立。未建立通用的跨文件依赖图。

## 声明求值与补全的流分析边界

- 断言：声明的类型、方法可见性和函数签名都来自绑定。已有明确返回注解时可以直接生成签名，无注解时仍要求解函数体。点号补全应同时收集具体值与绑定类的数字键和具名字段。
- 证据：`test/vm/cache.lua` 验证稳定局部类接收者的绑定状态、明确与推断的返回值。`test/feature/completion-vm.lua` 的 BoundIndexed 验证数字键替换点号，普通字段保留点号。逐字输入对照见 LSP-33。
- 代码：`script/vm/semantic.lua`、`script/vm/field.lua`、`script/vm/class-field.lua`、`script/feature/completion.lua`。
- 状态：成立。

## 共享环境别名与全局类表补全

- 断言：当前共享环境别名判定只沿名称与括号递归。所有局部写入都不可能是此类来源时，可在绑定阶段排除。重新赋为环境别名时仍须按读点判定。
- 断言：仅有一个外部全局类表声明且没有相关本地写入、转换或环境重绑时，数字键与具名字段补全可复用全局字段查询，调用方无需建流图。
- 断言：补全时新输入的名称在旧树中没有读点。`VM:getStableCompletionReceiver` 只复用未重绑、无捕获写入和转换的局部类声明，或已证明不依赖读点的外部全局类引用。无法确认时回退最新快照。见 `test/lsp/completion.lua` 和 `test/vm/cache.lua`。
- 证据：`test/vm/cache.lua` 对照强制流分析前后的名称、来源和函数签名，覆盖动态下标、局部遮蔽、环境重绑、转换、同名冲突和括号包裹的环境重赋值。
- 代码：`script/vm/ast.lua`、`script/vm/field.lua`。
- 状态：成立。

## VM 的可选链短路流

- 断言：确定为 `nil` 的安全调用或索引跳过实参、索引中的调用，不使已收窄字段失效；确定非 `nil` 的安全调用仍使字段事实失效。可选调用的返回槽关联可用于后续收窄。
- 断言：可选链作为条件时，短路直接进入假分支。取到真值的路径保留安全接收者的非空事实和固定字段的真值事实；后续写入仍使相应事实失效。
- 证据：`test/vm/narrowing.lua`、`test/feature/diagnostic-vm.lua`；后者保留写回 `nil` 与假分支的精确反例。
- 代码：`script/vm/flow.lua` 按链建立执行与跳过路径；`script/vm/signature-overload.lua` 保留返回路径。
- 状态：成立。目标工程语义诊断入口未恢复，基线不可测。

## 唯一函数写入的自递归局部

- 断言：局部变量唯一一次写入直接存入函数时，该函数自身的跨函数读点使用这次写入，不合并函数存入前的初值。多重赋值中缺少对应右值仍计为写入，且其他函数体不能借用此证明。
- 证据：`test/feature/diagnostic-vm.lua` 中的自递归、清空后调用和存入前调用三个对照。
- 代码：`script/vm/ast.lua`、`script/vm/flow.lua` 登记写入目标；`script/vm/flow-read.lua` 按完整写入集判定。
- 状态：成立；真实项目判空报告净减少 18 条，没有新增报告。

## S21 隐式词法环境重绑的读点来源

- 断言：隐式 `_ENV` 的顺序和分支重绑、循环及闭包读取按可达来源求值；恢复共享环境后裸名写入和字段转换生效。环境身份不明时，`undefined-global` 保守跳过；重绑环境绑定注解时可报告缺字段。
- 证据：`test/vm/evaluation.lua`、`test/feature/diagnostic-vm.lua` 和 `test/feature/completion-vm.lua` 的隐式环境用例；修复前分支重绑后的裸名误报全局未定义，注解字段读为 `nil`。
- 代码：`script/vm/ast.lua`、`script/vm/flow-read.lua`、`script/vm/semantic.lua` 与 `script/feature/diagnostic/providers/undefined-global.lua`。
- 边界：未知调用可能改变被闭包捕获的环境时保持未完成；多路径和跨文件引用继续核对。目标工程语义诊断入口未恢复，基线不可测。
- 状态：部分成立（2026-12-08）。

## S20 语句式 cast 的字段写入与路径合流

- 断言：普通表多级字段和已声明记录字段上的 cast 在后续读点生效；普通表的直接别名可读取转换结果，重绑后的对象、其他同型记录与未命中动态键保留各自结果。共享环境裸名和显式环境字段可互读转换结果；后续确定写入覆盖转换，条件写入保留各路径值。互斥分支均转换同一字段时，合流不额外保留转换前值。
- 证据：`test/vm/narrowing.lua` 覆盖普通表与注解记录、直接别名与重绑、同型隔离、全局和环境别名、连续转换、动态字符串键、分支及循环。
- 代码：`script/vm/ast.lua` 登记 cast 字段写入，`script/vm/flow.lua` 与 `script/vm/flow-read.lua` 收集读点可达写入并计算转换路径覆盖；`script/vm/field.lua` 和 `script/vm/semantic.lua` 对读点应用转换。
- 边界：更复杂的别名链、动态路径和跨快照写入尚未全部验收；目标工程语义诊断入口未恢复，基线不可测。
- 状态：部分成立（2026-12-08）；本事实不宣称所有 cast 目标均已覆盖。

## S20a 可重绑局部的语句式 cast

- 断言：在当前流程内，显式 cast 可以作用于被闭包重绑的局部；经过可能触发重绑的调用后失效。同一表达式中的读点也按求值顺序区分调用前后，不把规则扩展到被重绑接收者的字段。
- 证据：`test/feature/diagnostic-vm.lua` 覆盖同一实参表中调用前后的读点，以及调用后的后续语句。修复前有三条判空报告，修复后只保留调用后的两条。`test/vm/narrowing.lua` 确认可空数组转换后保留数组类型。
- 代码：`script/vm/flow.lua` 共用局部收窄的调用失效判定，分别处理合流边和点内读序。目标 `script/json.lua` 的三个下游读点可用局部 cast，首次访问未初始化状态仍报告。
- 状态：成立（2026-12-12）。

## S1 VM 的首步局部判空收窄

- 断言：`if value ~= nil then` 只从真分支内同一局部绑定的已知联合读值排除 `nil`。`boolean` 成员、其他分支和分支出口不变；同一绑定直接或可能被写入后回到原类型。闭包可能写入的绑定和含 `goto` 的分支保守不使用该事实。
- 证据：`test/vm/narrowing.lua`。真分支用例改前为 `string | nil`；写入和闭包用例在只接通过滤后仍误得 `string`。迁移后独立收窄套件通过。目标工程语义诊断未启用，改前、改后、移除和新增均不可测。
- 代码：`script/vm/ast.lua` 遍历分支；`script/vm/flow.lua` 处理分支事实、写入失效与读取收窄；`script/vm/semantic.lua` 在缓存读值前应用收窄结果。
- 状态：成立；正常落空路径的边界不变，提前退出后的扩展见 S2。

## S2 局部判空在可达出口合流

- 断言：同一函数或主块内，`x == nil` 的假路径携带非空事实。合流保留所有可继续执行的出口共有事实；显式 `return` 的路径不参与合流，闭包内的 `return` 不影响外层。跳转目标处不沿用先前判空事实。
- 证据：`test/vm/narrowing.lua`。改前提前返回后的 `elseif` 读出 `string | nil`；改后该读取和合流后的读取均为 `string`。可能继续执行的写入仍撤销事实，只有返回路径写入时则保留。目标工程语义诊断未启用，无基线。
- 代码：`script/vm/flow.lua` 合并出口事实；`script/vm/ast.lua` 传播是否可继续执行，并保留不可达语句的绑定。
- 状态：成立。

## S3 循环和跳转的局部判空合流

- 断言：循环回边与 `break` 可撤销非空事实；`goto` 在词法范围内按标签合流，到达标签的路径都已证明非空时保留事实。
- 证据：`test/vm/narrowing.lua`。改前 `while value == nil` 的正常出口读取为 `string | nil`；改后为 `string`，可经 `break` 退出时仍为 `string | nil`。另覆盖 `repeat` 条件、两类 `for`、嵌套 `break`、同名标签和绕过守卫的路径。
- 代码：`script/vm/flow.lua` 按函数或主块计算可达前驱的事实交集；`script/vm/ast.lua` 先完成词法绑定。
- 状态：成立；标签和循环边界的保守清空规则由 S3 取代。

## S4 固定字段读点应用非空事实

- 断言：同一局部绑定的点号字段与等价的字符串下标共享非空事实；接收者重绑、同键可能写入与未知调用使事实失效，不同键的写入不影响该事实。
- 证据：`test/vm/narrowing.lua`。改前 `box.uri` 判空后读取 `box['uri']` 仍为 `string | nil`；改后为 `string`。另覆盖别名写入、动态键写入、环境写入、调用和分支出口合流。
- 代码：`script/vm/flow.lua` 按绑定和字面量键计算字段事实；`script/vm/semantic.lua` 在字段完成求值后过滤读值。
- 状态：成立。目标工程语义诊断未启用，基线不可测。

## S4.1 未逃逸局部表的动态键写入

- 断言：直接由表构造初始化且未重绑的局部，若在动态键写入前没有可能逃逸，只使该表自身的字段事实失效。可能已取别名、传出或被闭包捕获的表保留保守失效；写入后的传出不影响先前读点。
- 证据：`test/feature/diagnostic-vm.lua` 覆盖写入独立表、写入原表别名与先传出再写入；目标 `script/lazytable.lua:99` 的 `info[3]` 实参报告消失。
- 代码：`script/vm/flow.lua` 记录候选写入接收者，`script/vm/flow-read.lua` 沿流图扩散逃逸状态，将可能逃逸的接收者恢复为未知写入。
- 状态：成立。目标复扫 617 → 616，无新增报告。

## S5 稳定局部调用的不返回签名终止顺序路径

- 断言：普通调用语句沿未重绑的局部初始化链找到 `---@noreturn` 目标时，不参与后续顺序合流；分支或闭包重绑、普通未标注目标和可选调用均不触发该规则。
- 证据：`test/vm/narrowing.lua`。稳定别名守卫后的读点改前为 `string | nil`，改后为 `string`；四个负例继续保留 `nil`。
- 代码：`script/vm/ast.lua` 记录签名属性和局部重绑，`script/vm/flow.lua` 查证目标并决定顺序后继。
- 状态：成立。目标工程语义诊断未启用，基线不可测。

## 正常出口按跨快照的不返回签名复核

- 断言：落空路径都以普通调用结束，且各调用的所有候选签名均为 `@noreturn` 时，不报告 `missing-return`。存在绕过调用的路径、局部遮蔽后实际调用可返回的同名函数，仍报告缺返回。
- 证据：`test/feature/diagnostic/deprecated-meta.lua` 以真实标准库 `error` 验证；修复前 3 条，修复后只保留两处精确的预期错误。
- 代码：`script/vm/flow.lua` 记录正常出口对应的调用并按求值签名复核，`script/feature/diagnostic/providers/missing-return.lua` 消费结果。不改变返回值推断；后续读点证明见下。
- 状态：成立（2026-12-11）；同一项目复扫 788 → 778 条。

## 不返回包装函数的正常出口复核

- 断言：包装函数没有可达的显式 `return`，且所有落空出口都经已证明不正常返回的调用时，调用方的 `missing-return` 检查可排除以它结束的路径。可返回的候选、无法求值的目标及未证明的循环调用不排除。
- 证据：`test/feature/diagnostic/deprecated-meta.lua` 的两层包装、含显式 `return` 的包装及递归反例。改前两层包装多报告一次。
- 代码：`script/vm/flow.lua` 按函数签名指向的定义复用出口证明，限制追踪深度并以未证明的结果打断循环。不修改返回值求值或调用后的流事实。
- 状态：成立；真实项目 485 → 482 条。

## 跨快照终止守卫后的局部读点

- 断言：没有其他分支且只执行一次普通裸名调用的守卫，可在读点按实际调用签名复核。所有候选必须不返回，才采用跳过该分支时的局部非空事实；可选调用、同名可返回函数、可能被闭包重绑的局部及事实已被后续写入覆盖时不得收窄。
- 证据：`test/feature/diagnostic/deprecated-meta.lua` 使用标准库签名覆盖短路守卫、名称遮蔽、可选调用和后续赋值。改前额外报告守卫后的实参，改后只保留反例。
- 代码：`script/vm/flow.lua` 预先记录跳过分支的事实，`script/vm/semantic.lua` 在读点求值中复用终止签名证明。不在建图阶段求值其他快照，也不改变函数末尾的落空判断。
- 状态：成立。相同目标源码 193 → 191，只移除文档加载和 Lua 5.1 兼容层两条判空误报。

## S6 稳定局部调用正常返回后的真值收窄

- 断言：无目标类型的 `---@narrow 参数名` 在稳定局部调用正常返回后收窄对应的直接局部实参。真值与非空合流只保留非空，重新赋值清除事实。
- 证据：`test/vm/narrowing.lua`。稳定别名调用后改前为 `string | false | nil`，改后为 `string`；和仅非空路径合流为 `string | false`。覆盖重绑、显式类型注解不生效，以及 `boolean` 收窄为 `true`。
- 代码：`script/vm/ast.lua` 将注解绑定到形参位置，`script/vm/flow.lua` 应用顺序路径上的真值事实并合流。
- 状态：成立。目标工程语义诊断未启用，基线不可测。

## S6a 按实际签名验证真值断言

- 断言：普通名称调用正常返回后，只有解析到的所有签名均对该实参槽声明真值断言，才能过滤该槽的直接局部实参。`and` 的整体为真时也可过滤对应的局部操作数，`or` 不提供此保证；绕过调用、重绑、cast 或闭包写入后不使用旧事实。
- 证据：`test/feature/diagnostic/deprecated-meta.lua` 通过生成标准库 `assert` 的局部别名验证复合断言，以及普通调用、重绑、分支合流和析取反例。修复前多出两条参数类型报告。
- 代码：`script/vm/flow.lua` 传递必经的调用和实参槽；`script/vm/semantic.lua` 在读点按实际调用目标的签名复核，不按函数名分派。
- 证据：`test/vm/narrowing.lua` 中可调用类表用 `@overload $witness` 引用断言签名，修复前后返回类型从 `string | false | nil` 变为 `string`。稳定别名断言非空仍保留 `false`，分支绕行、重绑、混合继承签名和字段改写均不沿用断言。`test/vm/type-guard.lua` 覆盖断言内的类型判断和混合重载。
- 状态：成立。当前工作区诊断 360 → 357 条。

## VM：多次写入合流时的非空证明

- 断言：按每个写入来源独立检查到读点的可达路径。仅当所有保留该次写入的路径都经过非空守卫，才从该来源移除 `nil`。其他来源不继承此证明。闭包可能重绑、cast 和清除事实的跳转仍保守处理。
- 证据：`test/feature/diagnostic-vm.lua` 的两个分支分别写入整数和可空整数，后者判空后返回。改前在合流处多报一条参数不匹配，改后仅在能绕过守卫的反例报告。
- 代码：`script/vm/flow-read.lua` 按写入节点缓存未经过守卫的可达点，`script/vm/semantic.lua` 在各来源合并前应用证明。
- 状态：成立（2026-12-12）。

## VM：默认值补写后的初始来源

- 断言：有多个可达来源的局部在合流处，如果保留初始值的所有路径均经过该绑定的非空守卫，则只从初始来源移除 `nil`。后续写入仍按各自的值合并，能绕过守卫的路径、可能被闭包重绑的局部、cast 目标和无法确认的跳转不使用这条证明。
- 证据：`test/feature/diagnostic-vm.lua` 覆盖可空返回槽的补写、绕过补写以及补写仍可空。改前额外报告已补写后的实参。
- 代码：`script/vm/flow.lua` 登记非空边，`script/vm/flow-read.lua` 按写入节点缓存未经过守卫且仍保留对应值的可达点，`script/vm/semantic.lua` 在合流时应用证据。
- 状态：成立；无探针项目报告 338 → 328。

## S7 稳定局部调用正常返回后的显式类型收窄

- 断言：显式命名类型断言只影响稳定局部调用正常返回后的直接局部实参读点；不相交时保留原类型，写入或可达路径绕过断言时不沿用约束。
- 证据：`test/vm/narrowing.lua`。稳定别名调用后改前为 `string | nil`，改后为 `string`；`any` 也收窄为 `string`，`number` 保持不变。另覆盖命名别名、两条路径的相同约束、真值组合和重绑。
- 代码：`script/vm/ast.lua` 绑定形参约束，`script/vm/flow.lua` 传递共有约束，`script/vm/semantic.lua` 在读点解析并过滤类型。
- 状态：成立。目标工程语义诊断未启用，基线不可测。

## S8 条件分支的局部和固定字段真假收窄

- 断言：局部和固定字段的 `any` 读值在真侧为 `truly`，假侧为 `false | nil`；相反两侧无条件合流时恢复为 `any`。
- 证据：`test/vm/narrowing.lua`。固定字段守卫后改前为 `string | nil`，改后为 `string`；另覆盖 `not`、已知联合成员、布尔、写入与调用失效、与非空条件叠加及循环正常出口。
- 代码：`script/vm/flow.lua` 按边传播真假约束，在读点过滤可能值；`script/vm/semantic.lua` 合用真假约束和显式类型断言。
- 状态：成立。目标工程语义诊断未启用，基线不可测。

## S9 短路的读点、出口和操作数结果

- 断言：右侧读点继承令其执行的左侧事实，条件与值位置分别合流，跳过的调用不清除字段事实；结果保留实际操作数的首值。
- 证据：`test/vm/narrowing.lua` 的右侧实参从 `string | nil` 收窄为 `string`，重复字段条件保护的调用不参与合流；`test/vm/evaluation.lua` 的 `false and require 'missing'` 从 `any` 改为 `false`，另覆盖两侧值的联合、普通表和单返回槽位。
- 代码：`script/vm/flow.lua` 按短路路径记事实，`script/vm/semantic.lua` 筛选左值并按需取右值。
- 状态：成立。目标工程语义诊断未启用，基线不可测。

## S10 联合独立存储后保留收窄和字段边界

- 断言：独立的 `VM.Union` 按显式成员数遍历，保留 `nil` 和 `false`；联合既不暴露整数槽和 `n` 为 Lua 字段，也不把联合键造成的可能写入当成确定命中。
- 证据：`test/vm/evaluation.lua` 和 `test/vm/narrowing.lua`；VM 专项及启用的全量回归通过。
- 代码：`script/vm/union.lua`、`script/vm/flow.lua`、`script/vm/field.lua`。
- 状态：成立。目标工程语义诊断入口未恢复，基线不可测。

## S11 局部读点保留字面量

- 断言：未显式注解的局部变量按可达写入求值；确定写入覆盖旧值，分支和循环合流保留各路径的字面量。数值折叠和泛型调用消费读点值，不宽化。
- 证据：`test/vm/evaluation.lua`。初始化读点由 `integer` 改为 `42`，条件赋值后为 `42 | 7`，确定重赋值后的算术使用新值。
- 代码：`script/vm/flow.lua`、`script/vm/semantic.lua`、`script/vm/signature.lua`。
- 状态：成立；目标工程语义诊断入口未恢复，基线不可测。

## S12 VM 的联合字段读值

- 断言：联合成员中确定缺失的字段贡献 `nil`；显式可选字段包含 `nil`。未解析的继承关系保持未完成，补齐声明后可重新求值。字段状态在成员混合命中与缺失时为 `unknown`，全部命中为 `found`，全部缺失为 `missing`。
- 证据：`test/vm/evaluation.lua` 的类与记录联合、可选字段、`false` 字段、未解析继承及发布后重试；接入前类联合读取未完成，接入后 VM 专项通过。
- 代码：`script/vm/field.lua` 按联合成员求字段值并合并，同时保留状态查询与未完成边界；类字段读取保留可选标记。
- 状态：成立。目标工程语义诊断入口未恢复，基线不可测；旧引擎历史见 F24。

## S13 VM 的收窄基值与动态索引

- 断言：可选类实例经守卫排除 `nil` 后，从其实例字段取得数组，再用动态整数索引读取，得到元素类型；经局部变量和直接链式读取均成立，显式可选元素仍包含 `nil`。
- 证据：`test/vm/narrowing.lua` 的守卫后 `state.lines` 和 `lines[index]` 用例；快照收窄专项通过。
- 代码：`script/vm/field.lua` 从当前读点求值接收者，再读取字段和数组元素。
- 状态：成立。目标工程语义诊断入口未恢复，基线不可测；旧引擎历史见 F11。

## S14 终止分支、赋值和 continue 回边

- 断言：`return`、`goto`、`break` 或 `continue` 的分支不会把守卫假值混入存活分支的新赋值。`continue` 跳到最近循环的条件或迭代，后续语句不参与本次循环合流；`repeat` 先执行 `until` 条件。
- 证据：`test/vm/narrowing.lua` 的四种分支和各类循环回归；改前 `continue` 分支的赋值读出 `any | string`，改后为 `string`。
- 代码：`script/vm/flow.lua` 构建控制流时将 `continue` 连到循环后继，再按可达前驱计算事实和赋值来源。
- 状态：成立。目标工程语义诊断入口未恢复，基线不可测；旧引擎历史见 F17。

## S15 VM 的单值判等尚未收窄

- 断言：`---@type string` 的局部变量与字符串字面量判等时，VM 的相等分支读值仍为 `string`。
- 证据：临时VM 用例 `if value == 'ready' then use(value) end` 实测为 `string`；旧引擎相等分支读作字面量，见 F18。
- 代码：`script/vm/flow.lua` 的判等分支目前只为右侧 `nil` 建立收窄事实。
- 状态：历史缺口；修复后的VM 行为见 S16。

## S16 VM 的字面量判等收窄

- 断言：局部变量和固定字段与字面量判等，相等侧取交集，不等侧保留宽类型或排除确定相等的成员；短路相等路径合流保留字面量联合。局部重赋值、字段写入、调用和语句式 cast 分别使相关旧事实失效。
- 证据：`test/vm/narrowing.lua` 的字符串、布尔、整数、`nil`、操作数换位、短路和失效回归；接入前 `string == 'ready'` 的相等分支仍读作 `string`。
- 代码：`script/vm/flow.lua` 登记比较与读点事实，`script/vm/flow-comparison.lua` 合流比较限制，`script/vm/semantic.lua` 在语句式 cast 之后应用比较收窄。
- 状态：成立。目标工程语义诊断入口未恢复，基线不可测；旧引擎历史见 F18。

## S17 VM 的字段写入按可达路径收集

- 断言：互斥分支里的字段写入不影响另一分支的读点；分支合流后仅合并可达写入；函数中出现 `goto` 时，标签之后确定顺序执行的写入仍算确定写入，不会退化为条件写入；逆向跳转后仍可能最后执行的条件写入也保留在读值里；函数字面量作为字段初值时，字面量体内的读点已能看到该写入。
- 证据：`test/vm/narrowing.lua` 的互斥分支与 `goto` 用例；改前互斥分支读出 `8 | 1`、标签后顺序写入读出 `8 | 1`，改后分别为 `1` 和 `8`。同一收集改动使循环体内提前 `return` 的写入不再影响循环后的读取（`test/vm/evaluation.lua` 动态键用例由 `100 | 300` 收敛为 `100`）。逆向跳转的反例改前只读出 `8`，改后读出 `8 | 1`，而确定覆盖的 `goto` 用例仍只读出 `1`；自引用写入用例改前读出 `nil`，改后读出 `function`。
- 代码：`script/vm/flow.lua` 在流图上按前驱可达性收集写入，并用「所有路径都已执行」的必定写入分析标记条件写入；`script/vm/flow-read.lua` 求解各流点到读点的后必经点，登记每次写入所在流点与事件序号，条件写入只在被确定写入后必经时视为已覆盖；`script/vm/field.lua` 对进入流图的读点直接消费该结果，读到落在初值函数字面量范围内的读点时按已写入处理，闭包外层写入仍按作用域与源码位置保守取舍。
- 状态：成立。目标工程语义诊断入口未恢复，基线不可测。

## S17a 循环控制流的后必经分析收敛

- 断言：有回边的流图在字段读取分析中收敛；循环出口必经的写入覆盖循环前写入，存在绕行路径时不视为覆盖。
- 证据：`test/vm/flow.lua` 的环形流图与绕行反例；`test/vm/narrowing.lua` 的循环字段写入；改前全量测试在 `test/vm/coder.lua` 的泛型 for 用例持续迭代，改后通过。
- 代码：`script/vm/flow-read.lua` 从完整候选集合递减求后必经点，读点仅包含自身。
- 状态：成立（2026-12-08）。目标工程语义诊断入口未恢复，基线不可测。

## S17b 模块初始化调用的固定字段写入

- 断言：不重绑的模块局部表仅用于字段访问或在模块出口返回，且顶层无跳转时，无实参的直接字段调用可采用调用前确定写入的唯一函数字面量。只传递同一接收者上全部正常出口必经的唯一固定字段写入；表传出、可能跳过写入及后续写回同键不使用该证明。若固定字段用表构造初始化、且内容可变，没有显式类型契约时只传递表类型，不使用构造器的表项，也不假定任意键存在。
- 证据：`test/feature/diagnostic-vm.lua` 覆盖模块初始化后的读点、条件跳过写入、传出表后替换方法、写回 `nil`，以及动态键写入后消费整张表和读回表项。该表仍不能作为整数实参。
- 代码：`script/vm/flow.lua` 与 `script/vm/flow-read.lua` 收集正常出口的必经写入；`script/vm/flow-call-writes.lua` 按调用位置登记，`script/vm/field.lua` 在字段读取时使用该来源，不改定义索引。
- 状态：成立。早期确定写入证明让目标 318 → 314；区分可变表内容后 224 → 221，只移除文件映射、动态库映射、工作区列表的三个实参误报，均无新增。直接传递表构造的内容会误判动态键；使用裸 `table` 则会令基础类索引漏出自由的 `V`。开放索引形状只表示内容未知，不改裸泛型类规则。
- 补测：已证明的初始化写入有显式类型契约时，即使来自调用且表项之后可变，也只传递声明的类型，不采信初始化器内容。`test/feature/diagnostic-vm.lua` 覆盖带键值类型的表契约与可空反例。目标 183 → 182，只移除 `script/files.lua:883` 的 `stateTrace` 实参误报。

## S17c 首次观察模块表前的前向方法字段

- 断言：对于不重绑的局部表字面量，直接写入该表的函数字面量能读取随后定义的兄弟方法或初始化调用的已证实写入，前提是该固定字段先于读取方法的所有可能观察点完成唯一写入。引用另一方法会传递可能的观察位置；动态取键或传出整个模块表会观察所有方法。提前取出方法、可绕过的写入、未知字段写入、隐式传递接收者和裸名环境访问不使用此证明。
- 证据：`test/feature/diagnostic-vm.lua` 覆盖延迟导出、提前交出方法、条件定义、经 `_ENV` 裸名调用，以及模块初始化时的间接提前调用和动态分派。目标 `script/plugins/astHelper.lua` 的 `addDoc`、`script/provider/formatting.lua` 的 `updateNonStandardSymbols` 和 `script/workspace/workspace.lua` 的 `remove`。
- 代码：`script/vm/flow-call-writes.lua` 按原始绑定检查固定写入，并沿已知方法引用传播最早观察位置；`script/vm/field.lua` 只在获证的字段读点接受前向写入。
- 状态：成立。目标 307 → 305，逐条对账无新增。
- 补测：目标 191 → 190，只移除 `script/workspace/workspace.lua:62` 的列表实参误报。
- 2026-12-25：嵌套闭包的模块字段读取沿 `graph.functionParents` 查找同一模块表的外层方法，共用其最早观察位置。`test/feature/diagnostic-vm.lua` 中两层闭包仍能按稍后定义的方法签名报告参数错误。提前调用、提前交出方法、经另一方法的回调提前调用和同名表遮蔽仍报未定义字段。
- 实测：DM44 服务端 `gamePlay2/lib/MoshenRank.lua` 第 1030 行调用处从 `nil` 恢复为函数，参数和说明与第 1037 行定义处一致。五个独立用例仅消除正常导出时的嵌套回调误报，保留两处提前调用警告。

## S18 VM 的读取与副作用顺序

- 断言：同一流点内按求值顺序登记读取、调用与写入事件；字段读位于副作用之前时保留已证明事实，位于其后则失效；可选链跳过的调用不使事实失效。
- 证据：`test/vm/narrowing.lua` 的 `box.uri == mutate()` / `mutate() == box.uri` 用例和 `f?()` 跳过用例；改前两种顺序都读出 `string | nil`，改后前者为 `string`，后者仍为 `string | nil`。
- 代码：`script/vm/flow.lua` 的 `VM.FlowEvent` 事件流与 `mutatesBefore`；读点事实、比较限制和赋值来源都按事件序号判断，跨边失效仍看整点事件。
- 状态：成立。目标工程语义诊断入口未恢复，基线不可测。

## S19 跨函数局部读取合并赋值来源

- 断言：读取词法外层、由赋值推导类型的局部变量时，不继承声明函数任意读点的局部收窄；声明初值和所有函数中的赋值来源合并为 union，包括尚无法证明会执行的闭包写入。已证明可以排除的初值及稳定捕获量的创建点事实分别见 S19a、S19e。
- 证据：`test/vm/narrowing.lua` 的一层与两层闭包赋值/读取；`test/feature/diagnostic-vm.lua` 的单层、双层闭包参数不相容及跨函数赋值 union。
- 代码：`script/vm/ast.lua` 记录局部声明所属函数；`script/vm/flow.lua` 将所属函数传给 `readLocalWrites`；`script/vm/flow-read.lua` 按声明收集赋值来源；`script/vm/semantic.lua` 合并来源值。
- 状态：成立（2026-12-05）；VM 与 feature 定向测试通过，目标工程语义诊断基线不可测。

## S19a 可追踪闭包首次可能被观察前的局部初值

- 断言：捕获的局部在所属函数的一次执行内至多声明一次、不会被内层函数重绑，且所有闭包的调用或逃逸路径都在覆盖初值之后时，跨函数读取可以排除初始来源。无法追踪调用的闭包，以同一所属函数中的创建点作为最早可能的逃逸点；若创建发生在更深的函数内，沿词法父函数继续查找捕获变量所属函数中的观测点。之后的赋值仍须合并；无法找到同一所属函数中的观测点、跳过赋值及重复声明不使用该证明。
- 证据：`test/feature/diagnostic-vm.lua` 覆盖经另一闭包转交、提前逃逸、条件赋值、逃逸后清空、赋值后才创建的表字段方法和匿名回调、更深层的闭包创建，以及循环和向后跳转捕获不同局部值。缺少回边检查时，循环反例会被误判为非空。
- 代码：`script/vm/flow-read.lua` 沿稳定局部闭包的读点追踪调用或逃逸；其他入口由 `script/vm/flow.lua` 登记创建事件。用流图前驱检查声明回边和观测点的可达写入；各函数的流图处理完后才应用证明。
- 状态：成立。首批真实扫描 534 → 506 条，扩展到创建点后 482 → 405 条。
- 外部目标 `a58fc7b01`：沿词法父函数查找观测点后，复扫 704 → 687 条，只移除 17 条 `need-check-nil`。同一诊断套件验证赋值后才注册外层回调不报、赋值前可能执行仍报。

## S19a.1 可被闭包重绑的局部在直接读点的真假事实

- 断言：在当前函数内，局部变量即使可能被闭包重绑，也可在直接读点使用仍有效的真假事实。例如，已判真与确定初始化两个分支合流后，可排除该局部的 `nil`。后续未知调用通常使事实失效，包括同一表达式中位于调用之后的读取。仅写入非空值的例外见下文。该证明不用于剪枝，也不扩展到字段或比较事实。
- 证据：`test/feature/diagnostic-vm.lua` 的惰性缓存、跨语句未知调用和同一调用表达式内的先读、再调用、再读用例。
- 代码：`script/vm/flow.lua` 记录流点内首个调用事件的序号；流边不传播可能被调用覆盖的绑定事实，点内读取只使用在该读取前未被调用打断的事实。
- 状态：成立。外部目标 `a58fc7b01` 复扫 675 → 667 条，无新增。

### 所有写入都非空时经过调用保留判空结果（2026-12-19）

- 断言：可空函数变量经过判空，唯一的写入把必填函数形参赋给它，形参没有重绑或转换。未知调用后只排除 `nil`。可空布尔值判真后，若闭包能写 `false`，经过调用后读为 `boolean`，不再是 `true`。
- 反例：加入写空值的闭包、把来源改为可选或可空形参、无注解值、调用结果、重载形参或已重绑形参，均保留 `nil`。同一表达式内的调用前后分别判断。
- 证据：`test/vm/narrowing.lua` 和 `test/feature/diagnostic-vm.lua`。LSP 连续编辑中添加和撤销清空函数，调用点悬浮和判空警告同步变化。DM44 试改副本 `y3/tools/await.lua` 第 24 行仍为 `function | nil`，第 32 行为 `function`。
- 代码：`script/vm/flow-captured-writes.lua` 和 `script/vm/flow.lua`。
- 状态：已废弃。普通调用改按[当前调用可见的写入](#捕获变量在普通调用后的非空性2026-12-22)判断。

## S19a.2 当前函数写入外层局部

- 断言：读取外层局部时，若当前函数的所有入口到读点路径都经过赋值，读点不再合并声明初值。没有调用打断时用可达写入；否则仍合并所有赋值来源。可跳过赋值及调用可能重新写入 `nil` 的路径不能消除判空。
- 证据：`test/feature/diagnostic-vm.lua` 覆盖赋值后未知调用、闭包清空、条件绕过赋值；目标 `script/parser/relabel.lua:115、116` 的 `setmetatable` 实参误报消失。
- 代码：`script/vm/flow-read.lua` 对当前函数写过的捕获局部复用 `localSourcesAtRead`；调用干扰时只排除已经被全路径覆盖的声明来源。
- 状态：成立。外部目标 614 → 609，无新增报告。

## S19a.3 稳定局部函数调用覆盖声明初值

- 断言：捕获的未初始化局部在稳定局部函数的每个正常出口之前都被直接赋值，且当前读点之前的每条路径都覆盖初值时，可从该读点的合并来源中排除声明初值。别的写入仍参与合并，未知调用仍能带来显式写入 `nil`。提前返回绕过赋值、函数可能重绑以及读点先于调用都不使用该证明。
- 证据：`test/feature/diagnostic-vm.lua` 覆盖双出口赋值、提前退出、重绑、同一表达式中的读写顺序和未知调用可清空；目标 `script/parser/compile.lua:5134–5151` 的 9 个 `State` 读点不再误报。
- 代码：`script/vm/flow.lua` 复用稳定被调函数解析并登记可达出口；`script/vm/flow-call-writes.lua` 按本文件流图证明直接写入覆盖，保留其余来源。
- 状态：成立。目标 576 → 567，无新增。

## S19a.4 私有调用点传递声明初值覆盖

- 断言：文件级捕获局部的初值覆盖可沿私有稳定局部函数的全部可达直接调用传入其入口。入口必须能追溯到已覆盖的调用点；递归不会把可绕过的初始化变成确定初始化。用作参数、返回值等非直接调用的函数不沿用该证明；不追踪表分派。
- 证据：`test/feature/diagnostic-vm.lua` 覆盖经中间函数的递归调用、条件绕过初始化和把被调函数传出；目标 `script/parser/compile.lua:5052` 的判空误报移除。
- 代码：`script/vm/flow-call-writes.lua` 区分覆盖、声明初值重现和入口依赖，沿未逃逸函数的调用点反向检查。
- 状态：成立。引擎单独修复后露出同一位置的字段未定义报告；配合类表别名解析与目标真实字段声明后消失。

## S19a.5 顶层闭包创建前的调用初始化

- 断言：文件级捕获局部在到达顶层闭包创建点的所有路径上均已覆盖声明初值时，闭包即使传出也不再合并该初值。证明可通过稳定调用的正常出口建立；条件绕过初始化或有其他写入 `nil` 的来源时仍保留判空报告。
- 证据：`test/feature/diagnostic-vm.lua` 覆盖初始化后导出的闭包、可绕过的初始化、导出的清空操作及此前已有的提前逃逸反例。目标 `script/parser/relabel.lua` 的三个缓存各有两处判空误报消失。
- 代码：`script/vm/flow-call-writes.lua` 从顶层流图的闭包创建事件出发，复用稳定调用的初值覆盖检查，其他写入仍参与合并。
- 状态：成立。目标 506 → 500，无新增。
- 顶层直接后赋值也可作为入口证明：对只声明一次且不被闭包重绑的局部，若沿可达调用或逃逸回溯到的调用者本身在覆盖初值后才创建，不再追溯更早创建的包装回调。`test/feature/diagnostic-vm.lua` 覆盖提前创建包装器、递归转接的正例，以及提前调用和条件跳过赋值反例。目标 `script/plugins/ffi/c-parser/ctypes.lua` 的 `get_fields` 和三处 `calculate` 判空报告消失，未新增。

## S19a.6 单次后赋值的闭包与传出位置

- 断言：无声明初值且仅在所属函数内赋值一次的函数字面量，可作为局部绑定的可能调用目标。所有可达调用和提前交出该函数值的位置都须证明已覆盖捕获局部的初值；传出本身不构成确定调用。条件跳过初始化、提前传出及写回 `nil` 仍保留报告。
- 证据：`test/feature/diagnostic-vm.lua` 覆盖初始化后传出再调用、提前调用或传出、显式清空，以及可跳过的后赋值函数调用。目标 `script/parser/compile.lua` 的 `parseExp` 传给 `parseMultiVars` 的位置已位于初始化之后。
- 代码：`script/vm/flow-call-writes.lua` 复用 `script/vm/flow-read.lua` 的单函数绑定映射。直接调用在实参求值后检查，传出在读取函数值时检查；确定写入仍只接受稳定被调函数。
- 状态：成立。目标 436 → 359，移除 82 条判空报告，露出 5 条字段报告；核实并补充目标的两个可选字段后为 354。

## S19a.7 经局部表观察的闭包

- 断言：不重绑的局部表字面量中直接保存的闭包，以该表所有可达读取作为保守的可能观察位置。直接写字段的接收者不暴露表；表提前传出仍保留初值。动态键读取无须推断具体键，不把字段调用当作确定写入。
- 证据：`test/feature/diagnostic-vm.lua` 覆盖字段定义后的动态分派、表构造后延迟传出、初始化前传出。目标 `script/json-beautify.lua` 的编码表只在初始化后的调用链内读出；`script/json.lua` 的原始编码表在初始化前导出，报告不变。
- 代码：`script/vm/flow-call-writes.lua` 按表绑定共享观察点，复用闭包入口的初值覆盖检查；其他写入仍参与合并。
- 状态：成立。目标 354 → 330，只移除 23 条判空与 1 条实参类型误报。

## S19b 显式移除可空成员

- 断言：对变量或字段执行 `-nil` 与 `-?` 一样，仅从当前值移除 `nil`。没有执行转换的读点仍可包含 `nil`。
- 证据：`test/vm/narrowing.lua` 的可空字段转换和 `test/feature/diagnostic-vm.lua` 的可空形参前后实参报告。改前两用例均失败。
- 代码：`script/vm/semantic.lua` 在类型解析成功后识别用 Lua `nil` 表示的内建 `nil` 类型，复用成员移除逻辑。
- 状态：成立。当前项目的解析器入口少 21 条参数类型误报。

## S19c 同组声明的字面量守卫与初值

- 断言：在同一函数内，若保留某个局部声明初值的路径无法越过它自己或同组局部的字面量守卫，则读点不合并该初值。用初始为 `nil` 的局部证明时，单独写过该局部的路径不能继续用 `nil` 排除；闭包写入、cast 和未知路径仍保守处理。
- 证据：`test/feature/diagnostic-vm.lua` 的三返回槽查询及状态单独写入反例。改前查询的已填写槽位误含 `nil`；反例可跳过目标赋值，仍须报告。
- 代码：`script/vm/flow-read.lua` 从局部声明沿未重绑目标的路径验证可达性，以现有字面量比较流边排除与初始 `nil` 矛盾的路径。
- 状态：成立。当前工作区诊断 405 → 403 条。

## S19d 字面量返回重载的参数守卫

- 断言：普通单实参调用与非空字面量比较时，若所有重载均为单个基础类型参数和单个字面量返回值，且覆盖实参类型，在同一局部绑定的后续读点按匹配的形参类型收窄。两侧分支各按自己的比较结果过滤；重绑、cast、分支合流或可被闭包重绑时不能沿用旧事实。
- 证据：`test/feature/diagnostic-vm.lua` 覆盖自定义重载、局部函数别名、实参覆盖不全、分支合流和重绑反例；`test/feature/diagnostic/deprecated-meta.lua` 验证生成标准库的 `type` 别名；`test/feature/completion-vm.lua` 验证比较补全仍提供完整标签，接收值重绑后不会建议旧标签。
- 代码：`script/vm/flow.lua` 记录调用比较事实，`script/vm/signature-overload.lua` 按普通符号解析后的签名绑定实参与返回字面量，`script/vm/semantic.lua` 在读点过滤现有值；不按函数名称分派。比较补全从直接调用或稳定的首返回槽读取声明的标签。
- 状态：成立。当前工作区参数类型报告 78 → 48 条；LuaJIT 标准库仍使用原有宽签名。

## S19d.1 分支重绑后的声明初值

- 断言：在同一函数的合流读点，如果所有保留声明初值的路径都经过同一个重载比较分支，可以仅收窄初值，再合并符合原声明的可达写入。可绕过守卫、写入不相容或无法求值时，不用该证明缩窄原声明。
- 证据：`test/feature/diagnostic-vm.lua` 覆盖字符串转数组、附加条件可绕过赋值及写入声明外类型；目标 `script/plugin.lua:113` 的实参报告消失。
- 代码：`script/vm/flow.lua` 记录签名守卫的分支边，`script/vm/flow-read.lua` 验证绕过该边时初值能否到达，`script/vm/semantic.lua` 分别过滤初值与检查写入。
- 状态：成立。目标复扫 618 → 617，无新增报告。

## S19d.2 守卫排除明确不相容的类成员

- 断言：字面量返回重载将实参收窄为基础类型时，类成员若经既有类型相容性检查确认为不相容，可以从联合中移除。相容或未判定的类成员仍保留；无守卫处不受影响。
- 证据：`test/feature/diagnostic-vm.lua` 覆盖字符串与类的联合实参在类型守卫前后的实参诊断；目标 `script/vm/compiler.lua:104` 的 `getSets(key)` 误报移除。
- 代码：`script/vm/semantic.lua` 在断言求交中复用 `ls.vm.canCast`，不按被调函数名判断。
- 状态：成立。目标 560 → 559，无新增。

## S19d.3 注解形参的分支重绑

- 断言：S19d.1 同样适用于有显式 `---@param` 类型的形参。保留形参初值的路径从函数入口检查守卫；写入必须符合原参数类型。可绕过转换与写入不相容类型的路径均不缩窄原声明。
- 证据：`test/feature/diagnostic-vm.lua` 的字符串统一转换、可绕过转换和不相容写入；目标 `script/fs-utility.lua` 的 `saveFile` 参数补准确类型后，经分支转换可传给 `ioOpen`。
- 代码：`script/vm/flow.lua` 收集形参守卫，`script/vm/flow-read.lua` 记录入口初值，`script/vm/semantic.lua` 复用原有声明初值和写入合并。
- 状态：成立。目标 546 → 545，无新增。

## S19d.4 注解局部补默认值后的非空读值

- 断言：读点的全部可达来源都是同一绑定的 `or` 默认值写入，且默认值能证明非空并符合声明时，可从声明去掉 `nil`。保留其余声明成员；可绕过写入、写回 `nil`、`any` 或不相容的默认值以及语句式 cast 不使用该证明。
- 证据：`test/feature/diagnostic-vm.lua` 覆盖形参补默认表及上述赋值反例；`test/vm/narrowing.lua` 保留自赋值清除守卫的预期。目标 `script/core/completion/completion.lua` 的 `insertEnum` 不再在补默认值后报告两处 `mark` 读取。
- 代码：`script/vm/semantic.lua` 使用流图已有的可达来源，验证 `or` 为当前绑定提供非空的兼容默认值，不沿用赋值前的守卫。
- 状态：成立。目标 508 → 506，无新增。

## S19d.5 重载比较保留读点的真假事实

- 断言：宽参数经局部 `nil` 守卫后，再用字面量返回重载细化类型，仍应排除 `nil`。没有前置守卫，或生效的语句式 cast 明确放宽该值时，重载仍可以得到含 `nil` 的联合。
- 证据：`test/feature/diagnostic-vm.lua` 覆盖受守卫、未守卫和转换后的读点，后两例保留精确的判空报告；改前受守卫处也报告。
- 代码：`script/vm/semantic.lua` 在重载比较改变读值且没有读点 cast 时，再用已有真假事实筛选候选。
- 状态：成立。目标 226 → 225，只移除 `script/plugins/ffi/c-parser/ctypes.lua` 对 `name_src.declarator` 的判空，无新增。

## S19d.6 闭包读取归一化后的注解形参

- 断言：如果保留注解形参初值的路径必须通过重载比较守卫，才能到达捕获闭包的所有创建点，则在闭包读点仅过滤初值；其他赋值（包括创建后重绑）仍按原规则合并。守卫可绕过、闭包提前创建、形参可被内层重绑或受语句式 cast 影响时，不传递该证明。
- 证据：`test/feature/diagnostic-vm.lua` 覆盖归一化后间接捕获、可绕过的转换、创建后重绑和提前创建。目标 `script/utility.lua:696、697` 的排序回调不再误含 `nil`。
- 代码：`script/vm/flow-read.lua` 复用不经守卫的初值路径检查；`script/vm/flow.lua` 沿词法父级记录读点的初值比较；`script/vm/semantic.lua` 仍验证其他赋值的类型相容性。
- 状态：成立。目标 190 → 188，无新增报告。

## S19e 稳定捕获局部的创建点事实

- 断言：闭包创建时已成立的局部真假事实可以传入闭包及其嵌套闭包，但局部必须从未重绑、未被闭包写入且未做语句式 cast。闭包提前创建时不继承后续守卫；字段可变，不继承字段事实。
- 证据：`test/vm/narrowing.lua` 验证非空布尔绑定与同名遮蔽；`test/feature/diagnostic-vm.lua` 验证悬浮模块同类判空、回调传参及提前创建、重绑和 cast 反例。
- 代码：`script/vm/flow.lua` 汇合每个闭包创建点已有的局部真假事实；各流图完成后，仅沿读点所属函数的词法父级应用稳定绑定的事实。
- 状态：成立。当前工作区诊断 373 → 360 条。

## S19f 稳定捕获局部继承创建点的重载守卫

- 断言：捕获局部未重绑、未被闭包写入、未被语句式 cast 时，嵌套闭包可继承其创建点各可达路径共同成立的字面量返回重载比较；提前创建、创建后重绑、可绕过守卫的路径均不继承该约束。
- 证据：`test/feature/diagnostic-vm.lua` 的复合提前返回与嵌套闭包用例；工作区复扫在 `script/vm/field.lua` 的 `readValue` 中少 4 条参数类型误报。
- 代码：`script/vm/flow.lua` 在闭包创建点保存比较流事实，沿词法父级传给读点；`script/vm/semantic.lua` 沿用原有签名覆盖及实参类型检查。
- 状态：成立。只继承稳定局部的调用比较，不继承字段事实。

## F1 跳转结尾的分支不参与 fall-through 合并
- 断言：`if not x then goto L end`（`break`、`continue` 同理）之后，x 的收窄保留，读值不含 nil
- 旧引擎证据（Git `e9e6ab8fc`）：test/coder/goto-narrow.lua（5 例）；test/feature/diagnostic/param-type-mismatch.lua 末 2 例
- 代码：parser `block.exits` → coder if 分支 `'exit'` 标记 → `W:traceIfChild` 认作 terminated
- 状态：成立（2026-09-22，4c47fb0ff）

## F2 反推（返回值相等 / 谓词真值）不得比实参自己的类型更宽
- 断言：`traceCallEqual` 写入实参的值必须能 cast 到实参自己的类型（`getExpectValue`）；
  实参确定非 nil 时按同名去掉反推结果里的 nil
- 旧引擎证据（Git `e9e6ab8fc`）：test/coder/narrow-branch.lua（2 例）；目标工程 provider/diagnostic.lua:257/267 等 8 处误报消失
- 代码：`script/node/tracer.lua` `W:traceCallEqual`
- 状态：成立（2026-09-21，3054c26b0）
- **补充（2026-09-23）**：实参**没有声明类型**时（for-in 循环变量、未注解局部）原过滤器没有基准，
  反推会把实参放宽（目标工程 `plugins/ffi/cdefRerence.lua:24` 的 `uri` 被写成 `string | number`、
  `tools/lua51.lua:201-203` 的 `mod` 被写成 `... | nil`）。已落地：`expectValue` 缺失/为 any/unknown 时
  退回用**实参自己的当前读值**（`getFieldNarrowValue(id)`）当基准 → 目标工程 282 → **281**
  （移除 `utility.lua:667` 的 `text:sub(offset, nl)` 那一族，新增 0）
- **补充 2（2026-09-23）**：同一条过滤原来只有 `W:traceCallEqual` 有，`W:traceCallTruthy`（调用真值反推）
  只有 nil 处理 → `if find(uri, …) and …` 一族的反推照样放宽。已抽成 `limitByOwnValue` 并接到两处 →
  目标工程 281 → **278**（移除 110 / 新增 12），`cdefRerence.lua:24` 消失。
  定位方式：instrument `W:setNarrowResult`（过滤 id）+ 打调用栈，直接看到
  `uri@22:9` 先被写成 `uri`（正确）又被 `traceCallTruthy` 覆写成 `string | number`
- 状态：成立（2026-09-23；两处过滤都带「实参自身值」兜底）

## F3 收窄结果必须与变量自己声明的类型相容
- 断言：任何写进收窄栈的读值都要能 cast 到该变量自己的类型，不相容就丢弃（不写）
- 证据：目标工程误报 auto-require.lua:123、duplicate-set-field.lua:68/88/89、luadoc.lua:1973
  （`def == src` 两变量比较把 `def` 反推成 `{ uri: uri }`；字段比较 `a.t ~= 'x'` 反推成 `never`）
- 试过：按 canCast 过滤 exit 分支的 otherSide 三方向 —— value→outer：rm28+add25；
  outer→value：rm18+add233；只滤字面量表：rm28+add25。都会连带丢掉大量正常收窄，均不可行
- 试过（2026-09-22 第二轮，定位到具体那一处）：`Node:narrowByField`（`script/node/node.lua`）
  对**类/实例**基值走的是 `myValue = self:get(key)` + `if myValue:canCast(value)` 二选一：
  字段声明类型比比较值宽时（`parser.object` 的 `type: string` 对 `type == 'getlocal'`）
  `myValue:canCast(value)` 为假 → 返回 `(NEVER, self)` → 基变量被写成 `never`
  （目标工程 `auto-require.lua:88` 的 `targetSource` 就是这样，随后 `vm.getDeprecated(targetSource.node)` 的实参报 `parser.object | nil`）。
  探针实测：`PROP2 targetSource@83:23 key=type pvalue=parser.object narrowed=never`，
  且此时传进来的 `value` 本身已经是 `never`（上一级就已经判成不可能）。
- **落地形式（决策，2026-09-22）**：不改宽 `narrowByField` 的整体判据
  （试过「两个方向任一能 cast 就算可能」：目标工程 377 → 371（移除 12 / 新增 6），
  但会打破全局变量的真值收窄——`test/feature/hover/manually.lua:56`
  `if GB then print(GB) end` 里 GB 从 `string` 变回 `string | nil`，因为 `_ENV` 那一级被写成 `_G` 而不是 `never`），
  改为加一条**前置守卫**：传入的 `value` 已经是 `never` 时不做任何收窄，直接返回 `(self, NEVER)`
  （`script/node/node.lua` 的 `M:narrowByField`）。
  效果：目标工程 377 → **376**（移除 7 / 新增 6），全量 `--test` 绿；`test/node/narrow.lua` 钉住该语义。
- **新增 6 处（待分诊，都是先前靠 `never` 侥幸压住的老问题被暴露）**：
  `vm/operator.lua:157/158/163`（`c.node`/`c.signs`，那里 `c` 只推成 `vm.global` 一个类）、
  `hover/description.lua:263/264`（`enum.default`），另有 `plugins/ffi/c-parser/c99.lua:66`、
  `vm/compiler.lua:2320`、`vm/function.lua:444`、`vm/node.lua:272/307-309`、`vm/type.lua:886`。
  下一步是逐条判断「我们推得太窄」还是「目标工程注解该补」。
- 状态：**部分满足**（撤 `never` 污染这一支已落地；「收窄结果必须与变量自身类型相容」的完整约束仍未立）

## F4 `and` / `or` / `not` 的值位置不做真值收窄（但子树 SHALL 被走一遍）
- 断言：值位置只遍历操作数条目取 currentValue；右操作数拿不到左侧收窄（`x = s and #s` 里 `#s` 是 `op.len<string | nil>`）
- 证据：无测试（调研数据见[诊断实践纪要](../../../../docs/diagnostic-history.md)「2026-09-21（第二轮）」）
- 代码：`W:traceUnit` 的 `and`/`or`/`not` 分支；`traceAnd`/`traceOr` 只在 condition 位置被调用
- **2026-09-30**：同族残留——**值位置 `and` 的右操作数拿不到左侧收窄**，典型写法
  `local x = child and child.finish or uop.finish`：右操作数读 `child.finish` 时 `child` 仍带 nil，
  nil 成员没有 `finish` ⇒ 报 `undefined-field`（目标工程 `parser/compile.lua:3375:42`，
  是上一轮 pass 边界重算把原来的 `need-check-nil` 换成了它 —— 净条数不变，但仍是误报）。
  修法方向：值位置 `and`/`or` 把左侧的真值收窄传给右操作数（coder 已有操作数边界标记，见 F14）
- **2026-09-30**：`not` 原先**没有**这个分支（`traceUnit` 只认 and/or）⇒ 值位置 `not` 的整棵子树
  都不被走，内部读点拿不到 `currentValue`，退化到 `getStaticValue()`/`getGuessValue()` 兜底。  实例：目标工程 `plugins/astHelper.lua:72` 的 `return not not _M.addClassDoc(ast, arg, classname), arg`
  —— 实参读 `var:arg@72:44-72:46` 的 `currentValue = nil`（插桩 `W:traceRef` 整轮一次都没进），
  而同行的返回值读 `arg@72:61` 正常收窄成 `parser.object`。
  修法：把 `and`/`or` 分支扩成 `and`/`or`/`not`（只走子树、不收窄）。
  数字：目标工程 **156 → 154（移除 2 / 新增 0）**（另一条 `core/diagnostics/undefined-doc-name.lua:26`）；
  回归测试 `test/node/tracer.lua`（撤掉修法立刻红）。**注意与 F27 区分**：F27 是「算过被 flush 清掉」，
  本条是「压根没算」，症状相同、修法无关。
- **2026-10-10（值位置收窄的第一次尝试，未采用已回退）**：做法 = 值位置 `and`/`or` 不再平铺走子树，
  而是**套一层临时栈**后**复用条件位置的 `traceAnd`/`traceOr`**（左侧收窄垫给右操作数继承），
  出栈即丢（值位置不外传）。
  - 数字：目标工程 **103 → 99（移除 8 / 新增 4）** ⇒ 净变差，回退。
  - 新增的 4 条说明**收窄不只落在栈里**：
    `core/completion/completion.lua:1365`（`src.node or {}` ⇒ `src.node` 报 `undefined-field`）、
    `parser/compile.lua:3697`（`lastValue and lastValue.finish or lastVar.finish` ⇒ `need-check-nil`）、
    `vm/compiler.lua:1651`（`doc.extends.types or {}` ⇒ `undefined-field`）、
    `vm/sign.lua:110`（`object.pattern and ... or n[1]` ⇒ `string | number` 传给 `string`）。
    共同点：操作数是**字段读取**，假值侧的收窄沿 `parentMap` 上行（基变量被收窄）、
    或被 `traceRef` 的 `setCurrentValue` 按**收窄后**的值写回读点。
  - 结论：**复用条件位置的走法太粗**；下次要么只给「右操作数的读点」垫环境（左侧仍按旧法平铺追踪），
    要么先定位那两个持久副作用的入口（`traceRef` 的 `setCurrentValue`、`traceByValue` 的上行收窄）
    再决定收窄范围。开工前先在本条下面补一条实测（试过 = 上面这组数字）。
- **2026-10-10（变体 B：只给右操作数垫环境，未采用已回退）**：值位置 `and`/`or` 仍在 `traceUnit`
  里平铺追踪（左侧与其余部分不变），只在走**右操作数**前把左侧的收窄按**值**算好垫进一层临时栈
  （不调用条件位置的 `traceConditionUnit`，避免 A 的持久副作用；只采纳可靠事实：
  `and` 为真 ⇒ 两侧为真、`or` 为假 ⇒ 两侧为假，反向不出事实 —— 否则 `(A and B) or (C ...)`
  会把 `C` 里的基值凭空收成 nil，实测新增 5 条）。
  - 结果：**安全但无效** —— 目标工程 103 → 103（移除 0 / 新增 0）；最小用例
    `---@param x string? … return x and f(x)` 仍然报 `param-type-mismatch`。
  - **根因（探针实测）**：垫值写进去了（`[F4seed] id=x@7:18 narrowed=string`），但**右操作数的读点是另一个 read-site id**
    （`id` 是「名字@行:列」= 按读取点编码），按 id 键的收窄到不了右侧读点。
    ⇒ 要做这条修法，需要一套**按变量（节点）键**的临时收窄通道（右操作数的读点在 `traceRef`
    里先查它、再回退到 `getStaticValue`），而不是复用按 id 键的收窄栈。
- **2026-10-10（变体 C，基础值部分落地，change `short-circuit-variable-narrowing`）**：新增按 masterVariable/变量身份键的独立临时环境，仅限右操作数；直接 ref 与 not、and 真方向、or 假方向收集可靠事实。复用左侧 traceRef 返回值快照，不再次读取或向 parentMap 上行。
  - 完整类/表方案：103 → 99（移除 5 / 新增 1），新增 `parser/compile.lua:3697:34` 的 need-check-nil；去掉普通临时栈、跳过无变化结果、同步临时 id、避免重复 traceRef 均未改变该数字，未采用。
  - 落地范围：仅可转为 string/number/boolean/nil 的基础值收窄（含 uri 别名），103 → 100（移除 3 / 新增 0）：`workspace/require-path.lua:81`、`workspace/workspace.lua:196`、`provider/provider.lua:1565`。
  - 旧引擎证据（Git `e9e6ab8fc`）：test/feature/diagnostic/param-type-mismatch.lua（8 个短路用例：直接变量、not/or、嵌套合取、字段、外泄及真实不匹配）。
  - 历史证据（旧 tracer）：`test/node/tracer.lua`（不同 read-site id 的 and/or 与表达式之后恢复）；当时全量通过。
  - 边界：类/表与动态键收窄仍未新增支持；基础值通道已成立。动态键诊断 harness 的可选表索引用例未报，不能据此建立防回归断言，未保留该用例。
- **2026-10-10（重新分诊 C）**：完整方案相对基础值方案 100 → 99（移除 2 / 新增 1）。新增 `parser/compile.lua:3697:34` 已确认误报：该读点是受 `lastValue and` 保护的 `lastValue.finish`，不是无保护的 lastVar；parseVarTails 的 rest 只含成功解析的非 nil 节点，lastVar 初始化于已校验的 n1，随后只赋 n2/n。
  - 额外移除 `core/hover/return.lua:42`（rtn and 内 getInfer(rtn)）与 `provider/provider.lua:1439`（lstate and 内 packRange(lstate)）均有真实短路守卫，不是因源码缺判空导致的真实错误。
  - 探针：`var:lastValue@3697:20` 和受保护读点 `var:lastValue@3697:34` 均为 `parser.object | truthy | nil`；生成 flow 的 and 两侧使用同一逻辑 id `lastValue@3670:11`，右侧先 ref 基值再 ref finish。此例不是变体 B 的 read-site id 不同问题。
  - 最小抽取（循环赋 lastValue/lastVar，再 return lastValue and lastValue.finish or lastVar.finish）在完整方案不报；类类型成对测试证明短路有效且无守卫访问仍报。先 simplify 再 narrowEqual 实测仍 100 → 99（移除 2 / 新增 1），未采用。完整工程剩余误报还需定位求值/收窄缓存与当次快照，尚不能断言具体缓存根因。
  - 保持基础值实现并保留 test/feature/diagnostic/need-check-nil.lua 的无守卫类访问正向断言；完整方案与抽取通过用例本轮仅实验。不能仅以新增数判断方案，但本例已确认新增误报，完整方案暂未落地。
- **2026-10-10（C 完整落地：临时联合体成员快照）**：collect/apply 取证时收窄值均不含 nil；结果联合体仍携带变量包装 rawNodes，后续重新展开受源变量变化污染。收集器最小回归（人工设置 truthy 返回含包装的联合体）证明：源变量 string → nil 并 flush 后，无快照 `string | truthy` → `truthy | nil`，复制已解析 values 重建则保持 `string | truthy`。
  - 代码：`W:collectLogicValues` 联合体结果通过 `rt.union { table.unpack(narrowed.values) }` 固定当次成员；去掉基础值 canCast 限制，恢复类/表通道。不改 Union 全局语义。
  - 旧引擎证据（Git `e9e6ab8fc`）：test/feature/diagnostic/need-check-nil.lua（循环赋值后短路字段、可选类受保护读取、无守卫访问仍报）；目标工程 parser/compile.lua:3697 的误报消失。
  - 历史证据（旧 tracer）：`test/node/tracer.lua` 首例（修复前失败、修复后通过的快照回归）。
  - 数字：基础值 100 → 98（移除 2 / 新增 0）；原始 103 → 98（移除 5 / 新增 0）。两个额外移除点仍是受守卫的 rtn/lstate，不用 any/never 掩盖。动态键仍不新增支持。
- 状态：成立（基础值、类/表短路右侧支持；动态键不在本条新增范围）

## F5 真假标记 `truthy` 会作为读值出现（无成员集）
- 断言：`any` 上的真值收窄得到 `type truthy`，它没有字段 → 作为读值会引发「未定义字段」/形参不匹配
- 证据：目标工程 vm/global.lua:602、vm/type.lua:605、completion.lua:1861/1884 仍是 `truthy` 相关误报；
  2026-09-23 第六轮后新增的 `cli/doc/export.lua:75/79`（`if a.name and b.name and a.name ~= b.name` 里
  `a.name` 被收成 truthy，随后 `truthy:get('name')`/`truthy ~= …` 报未定义字段 / Need check nil）、
  `plugins/ffi/c-parser/c99.lua:66` 同类
- 代码：`rt.TRUTHY`（`script/node/runtime.lua`）；`W:traceByValue` / `W:traceCallTruthy`
- 试过（2026-09-23，未采用）：在 `W:traceByValue` 里对 `any`/`unknown` 的真值收窄直接跳过 ——
  会挂 `test/coder/narrow-branch.lua:47`：`if not args or not other then return end` 之后的
  `args` 靠这个 truthy 标记提供「确定非 nil」证据，反推时才会去掉结果里的 nil（F2 的边界）
- 状态：未满足（open；当前结论：标记要留在 flow 里，不能作为读值暴露给消费方，修点在消费侧）
  - 已做（2026-09-23）：`undefined-field` 不再对 `truthy` 目标报未定义字段（与 nil/never 同等对待）；
    目标工程数字未变，剩余 `cli/doc/export.lua:75/79` 那 4 条的读值不是纯 `truthy`，需要继续查
  - 已做（2026-09-24，openspec change `truthy-marker-field-read`）：`Node.Type:get` 把 `truthy` 并入
    `any` / `unknown` 那一支（读它的字段恒为 `any`）。目标工程 278 → 278（移除 0 / 新增 0）——
    探针确认 `c-parser/c99.lua:66` 的 `decl.ids[1].decl` 已从「未定义」变成 `any`，
    但那条 FP 的外层成因是 `decl.ids[1]` 被写成 `false | nil`（真值收窄的 **falsy 降解**）：
    `if A and B and C` 链里后面的操作数继承了前面的 falsy
  - 已做（2026-09-24，openspec change `falsy-degradation-leak`）：falsy 降解经由
    `and` 的「另一侧事实」漏键泄漏给后续操作数，已在 F16 修掉 → `c-parser/c99.lua:66` 消失
  - 遗留（候选，未验证）：`or` 的 `current` 合并只并「两侧都有的键」（`W:traceOr`），
    在「追踪 `or` 为假」的合取方向同样会漏键，形状是 `if not (A or B or C)`
    （`(A or B) or C` 的嵌套左侧）——需要先构造目标工程实例再决定动不动

## VM：取反 OR 的短路读点收窄
- 断言：在 `if not (first or second or third)` 中，每个操作数在自身真假值被测试前保留原类型；
  条件成立分支中的各操作数读取均收窄为 `false | nil`。
- 证据：`test/vm/narrowing.lua`（`negatedOr`）
- 状态：成立（VM 回归；不改变上方旧 tracer 遗留项的状态）

## F6 `type(x) == 'string'` 一族的收窄依赖 F2 的反推，不能一刀切
- 断言：实参自己**没有**类型（`any`/`unknown`）时，反推是该族收窄的唯一来源，必须保留
- 旧引擎证据（Git `e9e6ab8fc`）：test/coder/flow.lua（`--!include type` 的两组用例：未注解 `local x`、`string|number|boolean`）
- 状态：成立（作为 F2 的边界条件；2026-09-21 实测：全局弃用反推会挂测试）

## F7 判等收窄只在单值比较上成立（多值比较不产生 `never`）
- 断言：比较值是单值类型（字面量、`nil`、`never`）时判等才收窄；比较值是**多值**类型
  （`any`、`unknown`、同类型变量、类/表/基础类型）时，两个分支都保持原类型
- 旧引擎证据（Git `e9e6ab8fc`）：test/node/narrow.lua（4 例：`any == any`、`string == any`、`string == unknown`、`string == string`、
  `value(1) == number`、联合体）；test/coder/flow.lua（`字段 == any` 的 auto-require 形状 + 6 例多值比较）；
  目标工程 `script/core/completion/auto-require.lua:106` 的 `Undefined field 'match'` 消失
- 代码：`Node:isMultiValue`（`script/node/node.lua`）；`script/node/{type,value,union}.lua` 的 `narrowEqual`；
  `script/node/tracer.lua` `W:traceByValue` 入口守卫（比较值为多值时连向上反推都跳过）
  - `type.lua` 的身份短路（`self == other → (self, NEVER)`）必须排在多值守卫与 `any`/`unknown` 反推分支**之后**，
    否则 `any == any` 先命中短路，另一侧又被写成 `never`
  - `narrowByField` **不加**同样的守卫：会打断 `if x.a then x is A else x is B` 的字段筛选（test/coder/flow.lua:234 挂）
- 参照：TS 实测（`tmp/ts-narrow.ts`、`tmp/ts-narrow2.ts`）——`string === any`、`'x' === string`、`{a} === {a}`
  都不收窄，`'x' === 'y'` 才收窄（true 支 `never` / else 支 `"x"`）
- 数字：目标工程诊断基线 376 → 372（移除 7 / 新增 3）
- 新增 3 处（待分诊，先前靠 `never` 压住）：`core/diagnostics/missing-return-value.lua:30/31`
  （`ret` 推成 `parser.object[] | nil`，循环变量元素类型精度问题）、`vm/node.lua:309`
  （`c.name` 为 `'' | parser.object | string | nil`，与 `vm.isSubType` 形参不兼容）
- 状态：成立（2026-09-23）

## F8 `narrowByField` 的「字段能否等于比较值」判据：单值比较不排除基值
- 断言：`x.key == 字面量/nil` 时，若字段的取值域只是**包含**该值（`字段: string` 对 `'x'`）
  或字段值**不可知**（`字段: any`），则两侧都保持原样；只有字段域被该值覆盖（`字段: 'x'` 对 `'x'`）
  或字段域与该值不相交时才做二选一
- 旧引擎证据（Git `e9e6ab8fc`）：test/node/narrow.lua（宽字段 → 两侧 self；`any` 字段 → 两侧 self；同值 → `(self, NEVER)`；
  不相交 → `(NEVER, self)`；联合体成员拆分）；test/coder/flow.lua（`{ type: string }` 基值在相等一侧保持）；
  目标工程 `vm/compiler.lua:174/181/945/956`、`vm/node.lua:309/351`、`vm/compiler.lua:1687` 的误报消失
- 代码：`script/node/node.lua` `M:narrowByField`（新增「单值域内」「字段为多值」两条判据）；
  `script/node/union.lua` `M:narrowByField`（同样判据；`Node.Key` 允许字面量，入口先规范化成节点）
- 与 F3 的关系：F3 试的「两向 canCast 任一成立就都算可能」被否掉（全局真值收窄回归）；
  本条的判据多了「比较值是单值」这一层限制，因此不影响真值过滤（真值路径传进来的 `value` 是类型，走原逻辑）
- 数字：目标工程 372 → 367（移除 7 / 新增 2）；对最初基线 376 → 367（移除 13 / 新增 4）
- 新增 2 处（待分诊）：`core/hover/label.lua:36`（`doc.extends` 注解为 `parser.object[] | parser.object`）、
  `vm/function.lua:444`（F3 已记）
- 试过（2026-09-23，未采用）：把 `type.lua:narrowEqual` 的单值比较也收窄到字面量
  （`string == 'x'` → true 支 `'x'`，对齐 TS）。372 → 370（移除 8 / 新增 6），
  新增的 4 条是宽字段成员进入 narrowed 后的 `Undefined field`（`vm/node.lua:190/228`、`vm/function.lua:37`、
  `vm/tracer.lua:103`），净收益反而更小；且该方向与 F8 的联合体判据耦合，先不落地
- 试过（2026-09-23，未采用）：联合体里让「字段可能相等」的成员**同时**留在其它侧
  （语义上更保守：既不排除 narrowed 也不排除 else）。367 → 372，新增 5 条
  （`core/semantic-tokens.lua:195/212/222` 的 `Undefined field` / `Need check nil`：
  宽字段成员留在 else 侧后被继续读字段）。故联合体只把成员放进 narrowed
- 状态：成立（2026-09-23）

## F9 动态键读取（`t[expr]`）按基值求值，不读共用槽位
- 断言：`t[expr]`（键解析不出字面量）的读值按**基值**求未知键：Array → 元素、List → rest 元素、
  其它 → `get(unknownkey)`；不再采用共用槽位（`t[unknown]`）上被别的动态键读写/真值收窄污染过的流值。
  槽位上有本文件的动态键写入（`t[expr] = v` / `t[expr].f = v`）时仍以写入为准（`test/coder/common.lua` 钉着）
- 旧引擎证据（Git `e9e6ab8fc`）：test/coder/flow.lua（`arr[i]` → `integer`、`arr[1]` → `integer`、`optArr[i]` → `integer | nil`、
  类字段链 `lines[i]` → `integer`）；目标工程 376 → 359（移除 29 / 新增 12），
  `parser/compile.lua:712/715/718/2556/2863/2886/2921/3960/3961/4113/4583/4703/4785/4820`
  的 `getPosition(Tokens[Index], 'left'/'right')` 一族误报消失
- 代码：`Node.Variable:getDynamicKeyValue`（`script/node/variable.lua`），接入 `getStaticValue` 与 `value` getter
- 未满足（open）：目标工程 `core/completion/completion.lua:270` 仍是 `integer | nil`。
  该链的 parent 落在 master 变量上（注解链 `state: parser.state?` → `state.lines` = `integer[] | nil`），
  收窄后的值只在 read-site shadow 上，`getDynamicKeyValue` 取不到；
  下一步：找出 `getChild`/`childs` 解析到 master 的原因，或让读值优先取 read-site 值
- 新增 12 处（待分诊）：`parser/luadoc.lua:753/754/755(x2)/756/757`（`content:sub` 一族 Need check nil，
  该处 `---@return string` 但动态读值现在推成 `string | nil`）、`vm/function.lua:326`、`vm/sign.lua:274`，
  以及 F3/F7/F8 已记的 `vm/function.lua:444`、`hover/label.lua:36`、`missing-return-value.lua:30/31`
- 状态：部分满足（动态键读取这一半已落地；「用收窄后的基值而非注解基值」这一半仍未立）

## F10 动态键写入只标记「开放结构」，不用写入值做读取推断
- 断言：`Table:get(unknownkey)` 返回 `any`（不做值推断）；写入记录仍保留 →
  `hasDynamicKey` 为真、具名字段读取仍不报未定义字段；`T[XXX] = 1` 不再让 `T[YYY]` 读到 `1`
- 旧引擎证据（Git `e9e6ab8fc`）：test/coder/flow.lua（`T[x] = 1; T[y]` → `any`）；test/node/get.lua、test/coder/common.lua
  （结构视图 `{ [unknownkey]: ... }` 与变量链读取不受影响）；目标工程 376 → **342**（移除 44 / 新增 10）
- 代码：`script/node/table.lua` `M:get` 的 `unknownkey` 分支
- 试过（未采用）：
  - **写入端不记录**（`state.lua` `compileAssign` 键解析不出时 `return`）：376 → 355，但 `hasDynamicKey` 随之失效，
    回来 8 条 `Undefined field`（`await.lua:60`、`completion.lua:1065/1068`、`provider.lua:1663/1664`、
    `pub.lua:149`、`string-merger.lua:67-72`、`doctor.lua:572`）
  - **写入端记录 `[unknownkey] = ANY`**：376 → 358，那批 `Undefined field` 依旧在
  - **coder 端给基值打开放结构标记**（`Variable:setTableLike` + 写侧 `{base}:setTableLike()`）：
    写入目标的基值 key 在 `coder.map` 里查不到（`No such key: var:self@...`），显式 `coder:compile(base)`
    又会 `Source already compiled: var` —— 要先摸清 coder 的注册/prelude 时序，性价比不如读侧改法
- 新增 4 处（待分诊）：`parser/luadoc.lua:2223`（`old = docs[param1]` 动态读，`old.virtual` 报
  Need check nil / Undefined field）、`utility.lua:857`、`vm/global.lua:74`（返回类型注解不符）
- 状态：成立（2026-09-23）

## F11 动态键/字段链读值仍在用「注解基值」而不是「收窄后的基值」（评估：暂缓）
- 断言（未满足）：`local lines = state.lines` 这类链，`state` 已被 `if not state then ... end` 收窄，
  但字段读的静态链仍取注解的 `parser.state?` → `state.lines` = `integer[] | nil` → 元素/动态键读带上 nil
  （目标工程 `core/completion/completion.lua:270` 的 `Cannot assign 'integer | nil' to 'integer'` 即此）
- 机制（探针实测）：动态键子变量（`t[unknownkey]`）的 parent 解析到 **master 变量**（`getChild` 走
  master 的 `childs`），所以收窄后的值（只在 read-site shadow 上）在这一层取不到；
  `getStaticValue` → `getExpectValue`/`getGuessValue` → `parentFieldValue` 于是给出注解链的 `| nil`
- 试过（2026-09-23，均未采用，测试全绿但那条无效/卡住）：
  - `var.lua` 给非字面量 index 登记 `parentMap = { base, rt.UNKNOWNKEY }`，想让 tracer 的
    `deriveFieldValue` 按基值当前值求：这条对我写的 `t[expr]` 形状有效（F9 已覆盖），但对
    `completion.lua:270` 无效 —— `deriveFieldValue` 里 `self:getValue(基值 id)` 为空（基值只写了节点
    `currentValue`，没进 tracer 的 id 值表）
  - coder 端 `{base}:setTableLike()` 标记：写入目标的基值 key 不在 `coder.map`
    （`No such key: var:self@...`），补 `coder:compile(base)` 又 `Source already compiled: var`
- 评估（2026-09-23）：单独为这条深入**不值** —— 收益 1 条，而可行修点都指向
  「变量身份/master-shadow 解析」或「tracer 派生顺序」这类核心路径，回归面覆盖所有字段读；
  建议等下次因别的原因必须动 tracer 派生时一并处理
- 状态：未满足（open，已记评估结论，不要重走上述两条）

## F12 动态键读取的 tracer 值也按基值求（不取共用槽位的流值）
- 断言：`t[expr]` 读取在 tracer 里的值 = `Node.Variable:getDynamicKeyValue()` 的结果
  （Array → 元素、List → rest 元素、其它 → `get(unknownkey)`），不再采用共用槽位上的流值
- 旧引擎证据（Git `e9e6ab8fc`）：test/coder/flow.lua（`if arr[i] then X = arr[i] end` → `integer`，此前是 `integer | truthy`；
  `arr[i]` → `integer`；`op.*` 仍可 cast 到 integer/number）
- 代码：`script/node/tracer.lua` `W:traceRef` 的 `isDynamicKeyRef` 分支
- 数字：目标工程 342 不变（收益体现在读值不再被其它动态键的真值收窄污染）
- 状态：成立（2026-09-23）

## F13 目标工程 `parser/compile.lua` 的 `Chunk[i]` 一族（约 35 条，下一步高价值目标）
- 现象：`local chunk = Chunk[i]` 之后 `chunk.locals` / `chunk.globals` / `chunk.type` 等报未定义字段
  （`compile.lua:761/820/848/864/898/919/2522/2525/3761-3764/4145-4159/4252-4288/4863-4883`）
- 探针（2026-09-23）：读取节点 `field@761:24-761:35` 的 view 已是 `any` ✓，但同处的局部变量
  `var:chunk@761:24-761:28` 的 `rawCurrent`（tracer 写入）仍是**动态键写入记录里的那张表**
  （字段 `breaks/gotos/hasBreak/hasExit/hasGoTo/hasReturn/returns/vararg`，与 `Chunk[#Chunk+1] = {...}`
  写进去的字面量一致）→ 缺 `locals/globals/type` → 报未定义字段
- 已知：F12 的 override 打点里没看到该读取的 id（只看到 `locals@761:15[unknown]`、`Tokens@238:44[unknown]` 等），
  即要么它不是 UNKNOWNKEY 槽位（键来自 `#Chunk+1` 这类表达式节点），要么 `getDynamicKeyValue` 返回 nil；
  局部变量的值走静态合并链（`equivalentValue`），绕过了 F9/F12 的读侧修正
- 下一步：查 `local chunk = Chunk[i]` 的值为何取到「表达式键写入记录」的字段值
- **定位（2026-09-23 补充）**：就是 `Node.Variable:getDynamicKeyValue` 里那条前置守卫
  （「槽位上有本文件的动态键写入（`assignValue`/`childsValue`/`fields`）时以写入为准，不派生」）。
  去掉守卫后 `Chunk[i]` 走派生值（`Table:get(unknownkey)` → `any`，F10）✓，`compile.lua` 那簇 48 条消失
- **试过（2026-09-23，未落地，待决策）**：去掉守卫，并把字段链基值从
  `parent:getCurrentValue()/getStaticValue()` 扩到 `parent.value` → 目标工程 334 → **307**
  （移除 93 / 新增 24）。代价：
  - 新增 11 条在 `files.lua:232-244`：`local file = m.fileMap[uri]` 之后 `file` 被推成 `false | nil` ——
    真值收窄的 falsy 标记（`any.falsy = false | nil`，F5）泄漏成读值；
    加上共享槽位，让「写入后同键读取」不再可见（`if not m.fileMap[uri] then ...写入... end` 之后读不到那张表）
  - 新增 3 条 `tools/lua51.lua:201-203`；`test/coder/common.lua:42-44` 的旧钉
    （`{ [unknownkey]: { C: 1 } }` / `A[unknownkey].C` = 1）要改
- **决策点（留给用户）**：A. 保留守卫（334：`write → 同键 read` 可见，但共享槽位污染 compile.lua 那簇）；
  B. 去掉守卫（307：与 F10「动态键只标记结构、不做值传播」一致，但 falsy 标记泄漏的 11 条要配 F5 一起修）
- **落地（2026-09-23 第七轮，用户选 B）**：去掉守卫 + 字段链基值补 `parent.value`；并把 `Variable:get`
  也接到派生值（视图与字段读一致）。目标工程 307（移除 93 / 新增 24）
- 状态：成立（2026-09-23）

## F14 `and`/`or`/`==`/`~=` 的操作数边界由 coder 标记（基值不再被当操作数收窄）
- 断言：这些复合节点的子节点是「左组…, '|', 右组…」，每组最后一个子节点才是操作数
  （前面是它自己的路径 ref）；tracer 按标记切分，只把操作数当条件/比较值、其余按 ref 追踪
- 历史证据（旧 tracer）：`test/coder/*`、`test/feature/diagnostic/*`（当时全量通过）；`test/node/tracer.lua` 的手工 flow（无标记）
  走回退读法且仍保留中间 ref；目标工程 `files.lua:222` 的基值不再被收成 `false | nil`、
  `cli/doc/export.lua:75/79` 的 `a.name ~= b.name` 不再把 `b` 当比较值收窄
- 代码：`script/vm/coder/tracer.lua` `T:markOperand`；`script/vm/coder/exp.lua` 的 binary provider
  （`and`/`or`/`==`/`~=`）；`script/node/tracer.lua` 的 `splitLogicOperands`（无标记时回退到
  「最后两个子节点 + 其余为副作用 ref」的旧读法）+ `W:traceAnd`/`W:traceOr`/`traceConditionUnit` 的 `==`/`~=` 分支
- 试过（2026-09-23，未采用）：在 tracer 里靠「前两个子节点是否都是 ref」猜操作数边界 ——
  335→295 但新增 26 条（`cli/doc/export.lua`、`vm/compiler.lua:272` 等），不如标记法（282 / 新增 13）
- 数字：目标工程 334（B 之前）→ 307（B）→ 286（and/or 标记）→ **282**（比较运算也标记）
- 状态：成立（2026-09-23）

## F15 以 `error(...)` 结尾的分支不算终止（`error` 没有 `never` 返回标注）- 断言（未满足）：`if not x then error('…') end` 之后 `x` 应当非 nil；当前 `error` 在我们的
  meta 与目标工程的 meta 里都只写着 `function error(message, level) end`（无 `never`），
  该分支不计终止 → 合并后仍带 nil
- 证据：目标工程 `tools/lua51.lua:201/202/203`（`mod._M = mod` 等三条 `Need check nil`，
  `mod` = `table | nil`；`findTable` 补注解后从 `... | nil` 收敛到 `table | nil`）
- 代码：`meta/whimsical/basic.lua` 与 `meta/<版本>/basic.lua` 的 `error`（数据层）；
  tracer 侧终止判定见 F1（goto/break/return 一族）
- 未落地原因：改 meta 会影响所有 `error(...)` 守卫的收窄（量级大，需单独一轮基线比对）；
  引擎侧维护「永不返回」内建清单更 hack。先记录取舍
- **实测（2026-09-24，不采用，见 openspec change `error-never-return`）**：
  - 做法 A（`meta/template/basic.lua` + `meta/whimsical/basic.lua` 给 `error` 加 `---@return never`）：
    目标工程 278 → 278（移除 0 / 新增 0）——**惰性**：分支终止只看 `block.exits`（goto/break/continue）这类语法信息
  - 做法 A + B′（`script/node/tracer.lua` 新增 `traceCallStatement`：语句级调用返回 `never` ⇒ 该分支不落地；
    `traceIfChild` 的 `terminated` 改成 `terminated or stack.terminated` 保留它）：278 → **281**
    （移除 1 / 新增 4），净变差；新增的 4 条都在 `parser/compile.lua`（本该非 nil 的值变回 `... | nil`）。
    而且目标工程自己的 meta 里 `error` 没有 `never`，会盖住我们的注解，`tools/lua51.lua:201-203` 并未修掉
  - 已全部回退（`git checkout -- meta script/node/tracer.lua`），目标工程回到 278
  - 结论：先不做；将来要做需同时解决「目标工程 meta 覆盖」，并先在 `test/` 里钉出「`never` 调用终止」的回归
- **已落地（2026-09-29，openspec change `noreturn-narrowing`）**：换成「注解 + 推断 + 分支末位调用终止」——
  1. LuaCats `---@noreturn`（无参，与 `---@async` 同路，**不注册 cat parser**）；
  2. `Node.Function:isNoReturn()`：注解优先，否则看函数**自身 flow 的末位 unit** 是否是对 noreturn 函数的调用
     （这是上一次「做法 B′」失败的关键差异：只认**末位**那条调用，且要求目标**全部** noreturn——
     `matchedFuncs` 为空 / 有任一能返回的成员一律 false）；
  3. meta 的 `error` 标 `---@noreturn`（template + whimsical 两处）
  实测：目标工程 **216 → 199（移除 17 / 新增 0）**，F15 列出的 `tools/lua51.lua:201-203` 一族
  （现为 170/204/205/206）与 `json-edit.lua:405` 的 `return-type-mismatch` 全部消失。
  详见下一条 F26（机制与反例）
- 状态：成立（2026-09-29；三次实测：`---@return never` 0/0、语句级 `never` 净变差、本轮 -17/0）

## F16 `and` 的「另一侧事实」必须覆盖单侧独有的键（合取方向）
- 断言：`and` 节点向外暴露的 `otherSide`（另一分支的事实）在**另一侧是合取**时 —— 即追踪
  `and` 为假、另一侧 = 「A 且 B 为真」—— 必须把两侧操作数各自贡献的键都带上；
  只有「另一侧是析取」（追踪 `and` 为真，另一侧 = 「A 假 或 A 真且 B 假」）时才只并共有键
  （单侧键在另一分支未必成立，采纳会过度收窄：`if x and y` 的 else 里 x 会从 `string | nil` 变成 `nil`）
- 历史证据（旧 tracer）：`test/node/tracer.lua`（新增「`(A and B) and C` 里 C 读 B 为真」一例：`x.a.b3` 必须是
  `truthy`，撤掉修复即为 `false | nil`；同文件既有的 `if x and y` / `if x or y` 一族的 else 读值钉住析取方向）；
  目标工程 `script/plugins/ffi/c-parser/c99.lua:66` 的 `Undefined field 'decl'` 消失
- 代码：`script/node/tracer.lua` `W:traceAnd` 末尾的 `otherSide` 合并（`seedValue == stack1.otherSide`
  即种子取自 stack1 的另一侧 ⇒ 合取方向；析取方向保持原来的「共有键 `|` 并集」）
- 机制：嵌套左侧（`(A and B)` 是外层 `and` 的左操作数）的 `B` 的真值事实只出现在**内层** `stack2.otherSide`，
  原来的「只并两侧都有的键」把它丢掉 → 外层 seed 没有 `B` → 右操作数 `C` 读 `B` 时穿透到
  `stack1.current` 的假值降解（`any.falsy` = `false | nil`）→ 对 `B` 取字段报未定义字段
- 数字：目标工程 278 → **277**（移除 1 / 新增 0），全量 `--test` 绿
- 状态：成立（2026-09-24）

## F17 终止分支的 guard 事实会盖掉存活分支的赋值（未满足）
- 断言（未满足）：`W:traceIf` 把终止分支（`return` / `goto` / `break` / `continue`）的 `otherSide`
  当作 fall-through 事实合并（F1 的 guard 收窄机制所需），但该 `otherSide` 是在**分支体跑完之后**
  读的，会带上分支体内嵌套收窄写入的键；存活分支已给同一键赋值时，两值并在一起就把**标记**混成读值
- 证据（目标工程）：`script/vm/value.lua:176/200/223` 的 `return-type-mismatch` 读值是
  `false | parser.object | any | nil`——`if result then return nil else result = n[1] end` 里
  `result` 的假值事实（`any.falsy` = `false | nil`）与 else 分支的赋值合并（`vm/getString` 一族）
- 代码：`script/node/tracer.lua` `W:traceIf` 的合并循环；相关 `W:traceIfChild`（分支栈的 `current`/`otherSide`）
- 试过（2026-09-24，见 openspec change `ifguard-assigned-skip`，**不采用已回退**）：
  先收集存活分支（含 `changed`），再把终止分支的 `otherSide` 按「未被存活分支赋值的键」补进来 ——
  目标工程 278 → **279**（移除 1 / 新增 2，净 +2 且零移除）：
  - 收益：`vm/value.lua:176/200/223` 的读值里 `false` 消失（诊断本身没消失，`parser.object` 仍不可 cast 到 `string`）
  - 代价：`vm/type.lua:529/562` 新增 `Cannot assign 'table | nil' to parameter 'table'`——
    `mark = mark or {}` 的收窄丢失（读值退回注解 `table?`），且 `var:uri@396`、`var:errs@394/397/398/399`、
    `var:n@493`、`var:child@498`、`field@399`、`unary@397/398/399` 一簇变成 **`never`**（读值污染）
  - 机制未查清：`W:traceIf` 末尾 `union[#union+1] = stack.current[id]` 在值为 `nil` 时留下数组空洞，
    `rt.union` 见此走 `#nodes == 0 ⇒ NEVER`（`script/node/runtime.lua:243`）
- 状态：未满足（open；重走前置条件：先查清 `never` 簇，或改从**标记的生产侧**
  `narrowEqual` / `narrowByField` 入手，让标记不进读值）- 同族线索（未修）：`parser/compile.lua:2263` 一族的 `assign-type-mismatch` 里出现
  `type: never`、`args: { [1]: never }`、`finish: … | truthy | …`；`vm/compiler.lua:346` 的
  `return { … type: never … }`；`vm/function.lua:444`、`vm/global.lua:74`、`utility.lua:857`

## F18 多值类型与单值比较：相等侧是那个单值（不是 `never`），不等侧保留多值成员
- 断言：`---@type string` 的 `x` 与 `'a'` 判等，相等侧是 `'a'`（交集），不相容才是不可能；
  联合体 `'generic' | string` 与 `'doc.field'` 判等，相等侧是 `'doc.field'`、不等侧保留
  `'generic' | string`（多值成员去掉一个字面量后还有别的取值，不能整块排除）。
  另外 `x.key ~= 值` 的**不等于**方向不得按字段把 `x` 收窄成「缺 `key` 的成员」
- 旧引擎证据（Git `e9e6ab8fc`）：test/node/narrow.lua（多值类型与单值比较 3 组：`string` 对字面量、不相容、
  联合体不等侧）；test/node/tracer.lua（成员缺字段时 `~=` 反推不写回：去掉判断即退回 `never`）；
  目标工程 `vm/vm.lua:75:41` 的 `parser.object | nil` 实参误报消失，
  `vm/compiler.lua:346` 返回表里的 `type: never` 变成 `type: string`
- 代码：`script/node/type.lua` `M:narrowEqual`（尾部相容判定）、`script/node/union.lua`
  `M:narrowEqual`（相等侧取成员收窄结果、不等侧按 `isMultiValue` 保留）、
  `script/node/tracer.lua` `W:traceByValue`（`isFieldReadable`）
- 机制：原来多值类型与单值比较一律 `return rt.NEVER, self`，`never` 随即作为读值
  写进流并向上反推（`if field.type ~= 'doc.field' … return nil end` 之后 `field.type` 是 `never`）
- 数字：目标工程 278 → **276**（移除 2 / 新增 0；本轮净 −1，诊断消息里的 `type: never` 9 → 8 处）
- 状态：成立（2026-09-24）
- 试过但未采用（见 openspec change `narrow-multi-value-equality`）：
  只改联合体成员分类（`never` 仍在）／相等侧整块留下多值成员（新增 `vm/compiler.lua:945/956`、
  `vm/type.lua:886`）／`isFieldReadable` 对两个方向都生效（多移除 4 条但新增 3 条值质量回归）

## F27 收窄值被 `class.flush` 清掉后不会重算，读值退化成静态/猜测值

- 断言：walker 写进 `Node.Variable.currentValue` 的收窄值是 **getter 字段**，
  `rt:flushCacheNow()`（`class.flush`）会把它清掉；而 `W:start` 的 `started` 守卫让每个 walker
  **一生只走一次** ⇒ flush 之后同一读取点不会重算，`Node.Variable.__getter.value` 落到
  `getStaticValue()` / `getGuessValue()` 兜底，诊断/悬停等消费者读到**未收窄**的值。
  修法：**在诊断 pass 边界（求值链之外）作废一次 walker**，让本 pass 的读取重算。
- 证据（目标工程 `script/parser/compile.lua:459`，代码本身没问题：`if nestOffset and nestOffset < finishOffset then` 守卫过）：
  - 报告原为 `param-type-mismatch`「Cannot assign `integer | nil` to parameter `integer`」，
    探针 `--probe-file=parser/compile.lua --probe-filter=var:nestOffset` 显示该读点 view = `integer`
  - 插桩 `param-type-mismatch` 打出：`rawKind=variable tracer=true cv=nil value=select view=integer | nil`
    —— 有 tracer，但 `getCurrentValue()` 为 nil（收窄值已被清）；`.value` 退化到静态值
    （`local nestOffset = sfind(...)` 编译成 `rt.select(call, 1)` ⇒ `integer | nil`）
  - 插桩 `W:traceRef`：walker 确实为这个 ref 算出过 `integer` 并 `setCurrentValue`（整轮只 1 次）
  - **规模**（修前）：该插桩统计 `param-type-mismatch` 199 条里有 **15 条**属于这一类
  - **最小复现不成立**：把结构抄进 `tmp/repro-nest/nest.lua` 不报 ⇒ 需要真实工程规模
    （中途发生 flush）才触发，单纯收窄逻辑没问题
- 代码：`script/node/variable.lua:1001-1016`（`currentValue` getter 字段 + `setCurrentValue` 的 `flushCache()`）、
  `script/node/tracer.lua`（`W:start` 的 `started`、`restart`、`walking` 护栏）、
  `script/feature/diagnostic/init.lua`（pass 边界作废）、
  `script/node/runtime.lua:568-599`（`flushCacheNow` / `class.flush`）
- 试过（**不采用，别重走**，均有实测）：
  1. 去掉 `W:start` 的 `started` 守卫（无条件重走）→ `C stack overflow`（`variable.lua:1180`）：walk 里重入
  2. flush 时作废 walker（`invalidateWalker` + `runtime.lua` 的 `flushOne` 钩子 +
     `_walker` 持久化 + `walkingDepth` 只在顶层重走）→ 仍 `C stack overflow`（`table.lua:97`）；
     **把 flush 钩子改成 no-op 也照样爆** ⇒ 爆栈不只在作废时机
  3. 让 `currentValue` 不被 flush（删 `M.__getter.currentValue` 声明）→ `intersection.lua:19 stack overflow`
     （getter 字段声明删掉后 class 机制本身失效）
  4. **在 `value` getter 里按需重走**（惰性嗅探：`setCurrentValue` 置普通字段 `tracedValue`，
     `__getter.value` 发现值丢了就 `retrace`；护栏 `walkingDepth == 0` 才重走）：
     护栏有效（`walkDebug`：walks=1000 / nested=125 / **maxDepth=10**，与基线同量级），
     但仍 `C stack overflow`（`table.lua:97`，`skipping 1981 levels`）—— 这次爆的是**求值环**
     （`__getter.value` → `mergeValueResults` → `Table:addChilds` → … 回到 `__getter.value`）：
     在 getter 里重走把本该命中缓存的环重新喂活
- **已落地**（`openspec change narrow-flush-rewalk`）：触发点改到 **`ls.feature.diagnostic(uri)`**
  （求值链之外），遍历该文件 `coder.map` 的 tracer 逐个 `Node.Tracer:restart()`
  （每个 tracer 每 pass 至多重走一次）；`W:start` 加 `walking` 护栏 + `xpcall` 异常清理；
  `hasWalker` 普通字段避免为没用过的 tracer 建对象。
  回归测试：`test/node/tracer.lua`（flush 后 `restart` 能恢复收窄 / 不 `restart` 则退化成 `integer | nil`）
- 数字：目标工程 **199 → 156（移除 36 / 新增 1）**，含本条的 15 条与 **F19 的 `child.*` 一族**；
  扫描耗时 10.3s → 10.56s（无回归）；全量 `--test` 绿、面板 0。
  **新增的那 1 条**：`compile.lua:3375:42` 的 `undefined-field`
  （`finish = child and child.finish or uop.finish` —— 值位置 `and` 的右操作数没拿到左侧收窄，见 F4；净 −35）
- 状态：成立（2026-09-29；方向固定为「pass 边界重算」，`value` getter 里重走这条路已实测排除）
- **2026-09-30 补充（面板残留 + 复现手段，未满足项）**：扩展自带 LS **仍报**
  `compile.lua:3043/3044`（`if child then … child.start` 守卫后的读）⇒ round 22 的修法没覆盖到这批。
  已确认面板 LS 跑的是 HEAD 代码（面板里有 #22 新增的 `compile.lua:3375:undefined-field`、
  没有 #23 修掉的 `astHelper.lua:72`）。
  - 批量 harness（全新一次性分析，甚至「`flushCacheNow` + 第二趟」）**都不复现** ⇒ 触发在增量/长会话。
  - **复现手段（实测可用）**：pass 边界除 `tracer:restart()` 外，再把「本次 walk 写过的收窄节点」
    用 `collectFlushNodes` 一起 flush（实现为 `W:markNarrowed` 记录 + `rt:lockCache/unlockCache` 一次 flush 批次），
    批量 harness 立刻**精确复现面板那批**：目标工程 **156 → 193（移除 3 / 新增 32）**，
    新增的 32 条就是面板的 `compile.lua:1290/1387/1407/3043/3044/…`。
  - 推论：不只是「缓存住的兜底值」问题，而是 **flush 之后的重走没能把收窄值写回去**；
    round 22 的 restart 只在「值缺失」那条路径有效。该改法净变差（+32），已 `git checkout` 回退。
  - 下一步入口：拿这个「强制 flush」复现查重走为什么写不回（`setCurrentValue` 之后被谁清掉、
    或 `W:start` 在 `walking`/`started` 护栏下没真正跑起来、以及 `flushCacheNow` 的处理顺序）。
  - **2026-10-08 结论（该残留已消失，根因不在「重走」）**：面板的 `compile.lua:3043/3044` 一族
    由 **F2 的依赖边缺失**解释 —— `local child = parseExp()` 的返回值在函数**返回集合未齐**时
    首次求值得到空集合（⇒ `nil`），把 `if child then` 判死后又因 `never` 掩盖/被 flush 暴露。
    落地 F2 依赖边（`facts/returns.md` F2，change `f2-dependency-edge`）后，用户确认**面板已不再报**
    `3043/3044`（批量同时移除同族 5 条）。
    ⇒ 上面「强制 flush 精确复现面板那批」是**症状放大**手段，不是修法方向；本条不需要再改「重走」。

## F19 守卫收窄 + 循环内重赋值：循环体里的读值退回未收窄的 guess（已关闭）
- 断言（未满足）：`if not exp then return nil end` 之类的守卫之后，`exp` 在**循环体**里的读值
  应当只含非 nil 的取值；现在会退化回 `guess`（含 nil）⇒ 误报 `need-check-nil`
- 证据（仓库内最小复现）：
  - `test/project/repro/guard-loop-reassign.lua` —— 复现（去掉文件里的
    `---@diagnostic disable-next-line: need-check-nil` 即见误报）：
    守卫 + `while true do …… exp = bin end`（循环内重赋值）+ 循环体内读 `exp.start`
  - `test/project/repro/guard-loop-noreassign.lua`（循环内不重赋值）与
    `test/project/repro/guard-noloop.lua`（无循环）都是**对照组：不报**
    ⇒ 诱因是「循环内重赋值 + 循环体内的读」这一步
  - 目标工程同族：`script/parser/compile.lua` 的 29 条 `need-check-nil`
    （`local child = parseExp()` + `if child then … child.start`，`parseExp` 是无 `---@return` 注解的递归局部函数）
  - **2026-09-29 收口**：根因确认与 F27 同一条（收窄值被 `class.flush` 清掉 + walker 只走一次），
    修法同 F27（诊断 pass 边界作废 walker）⇒ 本条的 `child.start/finish/parent` 一族
    （`compile.lua:3043/3044/3048/3051/3052/3053/3112/3113/…`）已从目标工程诊断里消失
- 状态：已关闭（2026-09-29，随 F27 的修法一并消失；修前记录见下）
- 机制（诊断 pass 里的临时打印，已回退）：
  - 诊断侧读到的是 `guess`（推断值，union 里带 nil 成员）；`Variable.tracer` 非空、`walker.started=true`、
    但 `currentValue = nil` ⇒ 收窄值没写进来（或写进来后被清掉）
  - 同一文件在 **probe 方式**下（不跑诊断 provider）读值是正确的、已收窄的
    ⇒ 与「walk 在哪个时机跑过、之后没有再跑」有关（`Walker.started` 会一直挡住重跑）
  - `Node.Tracer.Walker` 是 `__getter.walker` 缓存字段：一次 flush 会把它整个丢掉、下次读时**新建**
    ⇒ 「flush 之后不重算」只在没新建 walker 的路径上成立，这解释了为什么两种时机结果不同
- 代码：`script/node/tracer.lua`（`M:trace` / `W:start` / `Variable.__getter.value`）、
  `script/node/variable.lua`（`setCurrentValue` / `currentValue` 随 `class.flush` 失效）、
  `script/node/runtime.lua`（`flushCacheNow` / `cacheLocked`）
- 试过（2026-09-24，见 openspec change `tracer-flush-retrace` 与 `guard-loop-reassign`，**均不采用已回退**）：
  1. `flushCacheNow` 里「清掉 raw currentValue 就 +1 代数」+ `M:trace` 按代数重跑 ——
     目标工程 276 → 276；最小复现仍报（约 0.02s 的小工程，2 条 → 2 条）
  2. ①放宽成「每次 flush 批次都 +1 代数」—— 最小复现**修好了**（2 → 1 条），
     但目标工程扫描 **C 栈溢出**（`variable.lua:1001` ← `fcall` ← `value` 递归 2129 层）：
     walk 会触发 flush、flush 又推进代数 ⇒ 嵌套 walk 链爆炸
  3. `Function:addReturnDef` / `addReturnList` 里 `flushCache()` —— 276 → 276（那一族另有成因）
  4. （2026-09-29）F27 的 **pass 边界重算**：目标工程 199 → 156，本条一族随之消失
- 状态：**已关闭**（2026-09-29 随 F27 落地；上面第 2 条当时的爆栈正是「重跑被 flush 反复触发」，
  与 F27 记的第 2/4 次尝试同因，最终解法是**把触发点移到求值链之外**）

## F20 动态键标记（`unknownkey`）作为读值时字段读取恒 `any`
- 断言：读值恰为 `unknownkey` 时，字段读取按 `any` 处理（不报「未定义字段」）。
  典型来源：`for k in pairs(t)` 的键——表被动态键写过（`t[expr] = v`）时，键的类型就是 `unknownkey`
- 旧引擎证据（Git `e9e6ab8fc`）：test/node/get.lua（`rt.UNKNOWNKEY:get('anyField')` = `any`；去掉修复立刻退回 `never`）；
  目标工程 `service/service.lua:104`（`for cache in pairs(vm.cacheTracker) … cache.dead`）、
  `test/parser_test/perform/init.lua:42`（`path:string()`）两条误报消失
- 代码：`script/node/runtime.lua` 里给 `UNKNOWNKEY` 挂 `anykv`（「任意字段 → any」的类，
  与 ANY / UNKNOWN / PROVISIONAL / TRUTHY 一致）。**不要**改在 `Type:get` 里加特判（重复机制）
- 机制：`unknownkey` 与 `provisional` 的 `onCanCast` / `onCanBeCast` 配置本是一对，
  但只有 `provisional` 挂了 `anykv` ⇒ 前者字段读取走空的继承表返回 `never`
- 数字：目标工程 276 → **274**（移除 2 / 新增 0）
- 状态：成立（2026-09-24）

## F21 旧 tracer 的 `if` 分支赋值合流缺陷

- 旧实现观察：`if cond then v = X end` 之后读 `v`，旧 tracer 只保留了分支赋值 `X`，
  没有合并「条件不成立」路径的旧值；值应是两条可达路径的并集
  （`旧值 | X`）；旧 tracer 结果只剩 `X`（分支里的赋值把旧值顶掉了）——于是旧值才有的字段读被报
  「未定义字段」
- 证据（仓库内最小复现）：`test/project/repro/branch-assign-merge.lua`
  （去掉文件里的 `---@diagnostic disable-next-line: undefined-field` 即见
  `return c.a | Undefined field a`：`c` 只剩分支里赋的 `reproQ`）；
  `W:traceIf` 的合并循环只并各分支栈的值，没有把「不走本分支」那条路的值算进去
- 目标工程同族：`script/vm/operator.lua:157`（`if c.type == 'string' ... then c = vm.declareGlobal(...) end`
  之后读 `c.node`：`c` 变成类 `vm.global`，丢掉循环变量 `parser.object` 上的 `node` 字段）
- 代码：`script/node/tracer.lua`（`W:traceIf` 的 stacks / otherSide 合并、`W:traceIfChild` 的
  `otherSide` 播种、`W:traceVar` 写 `stack.current`）
- 试过（2026-09-28，**均不采用已回退**，基线 270）：
  1. 合并时把「不走分支」那条路也算上，该路的值取**条件反面的收窄结果**（`otherSide[id]`），
     没有就用变量在外层的值（新增 `W:getOuterValue`：收窄栈 → 变量注解值）——
     目标工程 **270 → 291**（移除 0 / 新增 21）：`operator.lua:157` 没修掉
     （那条路的 `otherSide` 里 `c` 是 `never`，并进并集等于没加），却多出 21 条
     （`need-check-nil` / `param-type-mismatch`，都是「`error` 不是 `never` 时条件不成立那条路
     真的可能走到」⇒ F15 一族被顺带解开）
  2. 同 1，但那条路的值**优先取外层旧值**（不用 `otherSide`）——目标工程 **270 → 309**
     （移除 1 / 新增 40）：`operator.lua:157` 修掉了，但新增里包含
     `cli/doc/export.lua` 的 `has_seen` 一族（`if not has_seen then has_seen = {} end`），
     等于把「条件反面已经排除的东西」又放宽回去
  3. 同 1，并把会被放宽的 id 收紧成**分支里真正被赋值**的 id（给 `Stack` 加 `assigned`）——
     目标工程 **270 → 289**（移除 0 / 新增 19）
  ⇒ 三次都是净变差：这条语义改动本身是对的，但会把 F15（`error` 没有 `never` 返回语义）
  一族一起解开，而那族的收敛方向（2026-09-24 受控测量）当时也是净变差 —— 两件事要一起做
- 观测（下次的入口）：
  - `otherSide` 里可能存着 `never`（`---@field a integer` + `if v.a then` 的反面：`v` = `never`，
    那条路语义上确实不可能；但目标工程 `operator.lua` 那条条件的反面不该是 `never`）
    ⇒ 「按字段判等收窄基值」仍有不健全的分支
  - 同一次调试里 `sval.view()` 抛过 `view.lua:61: table index is nil`（节点 view 崩），
    换个时序又正常 —— 与 F19 / `returns.md` F2 的「同一节点不同时机取值不同」同族
- 新VM 对照（2026-12-01）：`test/vm/narrowing.lua` 验收了普通布尔分支和字段守卫分支；
  两种情形下，块外读取都合并了未执行分支的原值与分支赋值。新实现用 CFG 可达前驱收集写入源，
  不复用旧 tracer 的 `otherSide` 合并方案。
- 状态：新 VM 等价场景成立；旧目标工程的 LSP 端到端行为未测。本条只验证 VM 收窄，不代表当前 LSP feature 诊断通道整体未接入。

## F22 动态键读取（`t[expr]`）的元素推导不掺基值里的「恒假」成员

- 断言：`t[expr]`（键不可静态解析）的读值按基值求；基值联合体里**恒假**的成员
  （`nil` / `false`，运行期不能被索引）不参与元素推导：
  `integer[] | nil` 的动态键读值应是 `integer`，不是 `integer | nil`。
  基值本身可能为 nil 这件事由读点上基值的 flow 值负责（那里是收窄后的值），不在这里补。
- 证据（仓库内最小复现）：`test/project/repro/array-index-nil.lua`
  （`local state = getState()` + `if not state then return 0 end` + `local lines = state.lines`
  + `lines[firstRow]`：修前 `integer | nil` 报 param-type-mismatch，修后 0 诊断）；
  目标工程 `script/core/completion/completion.lua:270`（`text:sub(lines[firstRow], lastOffset)`）同族
- 代码：`script/node/variable.lua` `Variable:getDynamicKeyValue`（循环里对
  `base:simplify()` 的结果先过 `dropFalsyMembers`：按 `v.truthy ~= NEVER` 过滤，
  全被滤掉或没滤掉就原样返回）
- 数字：目标工程 270 → **260**（移除 10 / 新增 0）
  —— `completion.lua:270`、`parser/guide.lua:817`、`vm/compiler.lua:758 / 873 / 1345 / 1378 / 1447 / 1485`、
  `vm/global.lua:74`、`vm/sign.lua:274`（都是 `数组[i]` 的读值里掺了「基值可选」那层 nil）
- 机制：`getDynamicKeyValue` 的基值来自**槽位**（`parent:getCurrentValue()` 会被 flush 清掉，
  退回 `getStaticValue()` = 未收窄的旧值，如 `T[] | nil`）而非读点的 flow 值；
  `Union:get(unknownkey)` 会把这层 nil 计入结果
- 试过（2026-09-28，**不采用**）：
  1. 在 `traceRef` 的动态键分支里改用**基值的 flow 值**（给 `getDynamicKeyValue` 加
     `baseOverride`，并靠 `nodeID[baseNode]` 找基值 id）—— 拿不到：动态键子变量是在
     `getChild` 里**转发到值链上的变量**（`parent` 是 `currentValue/staticValue` 那个变量，
     不在 flow 里），`nodeID` 查不到 ⇒ baseID = nil，行为不变
  2. 给动态键读也登记 `parentMap`（让 walker 走 `deriveFieldValue` 从基值 flow 值派生）——
     需要 coder 侧配合（键不是字面量、且 `parentMap` 值是纯数据才不破坏 worker 边界），
     未做；1 已经 0/0 说明这条路不是必需
- 边界（别改回去）：
  - 只滤**恒假**成员：元素类型自身若含 nil（`(integer|nil)[]`）不受影响
  - 基值恒假（全被滤掉）时不改原样，走原来的「取不到元素」路径
  - 这条**没有测试 harness 的回归钉**：`TEST_DIAGNOSTIC`（feature 侧）与节点级构造都不复现
    （同一形状在 harness 里 `Union:get` 不掺 nil，在目标工程/复现文件里掺）
    ⇒ 回归以 `test/project/repro/array-index-nil.lua` + 目标基线比对为准
- 状态：成立（2026-09-28；目标 270 → 260，移除 10 / 新增 0）

## F23 字段判等收窄的「另一侧」不按补集整块排除（F18 的字段版）

- 断言：`x.field == 值` 的另一侧（`x.field ≠ 值`）SHALL NOT 用 `narrowed` 的补集整块排除成员 ——
  ①「没有该字段」的成员要留下（F18 已定），②「字段是多值（`string` / `any` 一类）、
  去掉这一个字面量后还有别的取值」的成员也要留下；只有「字段恰是该值」（单值且互相可转）
  的成员才在这一侧被排除。
  （真值测试 `if x.field then` 传进来的「比较值」是**字段自己的类型**，按「能否取到该值」
  互补判断 ⇒ 这一条不改变真值测试的行为。）
- 证据：
  - `test/project/repro/or-falsy-drop-member.lua` —— 修前：`if src.type == 'x' then return end`
    之后的 `src` 丢掉「`type` 是多值 `string`」的别名成员 ⇒ `src.onlyA` 误报未定义字段
  - `test/node/narrow.lua`（更新后的两条断言：多值成员 / `any` 成员在另一侧被保留 ——
    去掉修复立刻退回旧的补集结果）
  - 目标工程 `vm/compiler.lua:269`（`containsGenericName(obj.node)`）的实参误报消失
- 代码：`script/node/union.lua` `M:narrowByField`（另一侧的成员判定：`value:isMultiValue()`
  时按 `canEqual` 互补；否则只排除「字段恰是该值」的成员）
- 数字：目标工程 260 → **259**（移除 1 / 新增 0）
- 试过（2026-09-28，**不采用**）：先把真值测试单独按 `TRUTHY`/`FALSY` 标记 gate（那种情况仍互补）——
  真值测试传进来的 `value` 不是标记，而是**字段自己的类型**（探针：`key=uri value=uri kind=union`）
  ⇒ gate 不生效，目标 260 → 260（移除 1 / 新增 1：多出 `parser.guide.lua:488`）；
  改成「比较值是单值时才整块取补集」⇒ 260 → 259（移除 1 / 新增 0）
- 状态：成立（2026-09-28）

## F24 联合体成员缺字段时读值掺 nil（未满足）

- 断言（未满足）：`x` 是联合体、其中**部分成员没有** `field` 时，`x.field` 的读值带 `nil`
  （缺字段的成员按「该键取不到 ⇒ nil」参与并集）。目标工程里这类成员往往只是**注解缺声明**
  （运行期有该字段），于是「读字段传给非可选形参」一族误报
- 证据：
  - `test/project/repro/union-missing-field.lua` —— `reproA`（有 `node: integer`）| `reproB`（无）
    的 `src.node` 读值 = `integer | nil`，传给 `---@param v integer` 报 param-type-mismatch
  - 目标工程 `core/completion/completion.lua:1365`（用户报的这条）的**残留部分**：
    前段 `src` 曾被上一条 `or` 链的假分支收窄成 `never`（F23 已修：现在 `src` = `vm.object`
    = `parser.object | vm.generic`），剩下的误报来自 `vm.generic` **没有 `---@field node`**
    ⇒ `src.node` = `parser.object | nil` ⇒ 形参 `parser.object` 报错
- 代码：`script/node/union.lua` `M:get`（逐成员 `get`，`exists` 为否时仍把该成员的 `r` 并进结果）
- 关系（先看这两条，别重走）：
  - **F3** 是同一处缺陷的**类/实例版**：`Node:narrowByField` 对一个类基值走
    `myValue = self:get(key)` + `if myValue:canCast(value)`；字段声明比比较值宽
    （`parser.object` 的 `type: string` 对 `type == 'getlocal'`）时 `canCast` 为假 ⇒ 返回
    `(NEVER, self)` ⇒ 基值被写成 `never`。当时的决策是**只加「传入 value 已是 never 就不收窄」
    的前置守卫**，不动整体判据（改宽会打破全局真值收窄），F3 因此记为**部分满足**
    （「收窄结果必须与变量自身类型相容」的完整约束仍未立）；F3 的「新增 6 处待分诊」里就含
    `vm/operator.lua:157/158/163` —— 与本条同族
  - **F23**（本轮已修）处理的是 `Union:narrowByField` 的**另一侧**成员分类；
    本条的残留与之无关，是**读值端**的 `M:get`
- 方向（下次入口）：
  ①目标工程注解：`vm.generic` 补 `---@field node ...`（同类缺声明的成员还有多少要先数一遍）
     —— 注意目标工程里 **没有** `---@class doc.type.array` 这类具体类（`doc.type.array` 只是
     `parser/guide.lua` 表里的**运行期 tag 字符串**）⇒ 「`x.type == 字面量` 收窄到子类」
     这条路对 `completion.lua:1365` **不适用**（已核对；别再往这个方向做）
  ②引擎侧：属 F3 那条未立的约束（「收窄/读值结果必须与变量自身类型相容」）——
     要么承认「成员缺字段 ⇒ 该成员给 nil」是注解语义（那 ① 是唯一出路），
     要么按 F3 的方向补完约束（先解决当时被打破的全局真值收窄）
- 状态：未满足（open）
- 2026-09-28 补记：该目标实例（`completion.lua:1365`）已被 **F25**（表值 → 类的缺字段宽限）连带移除；
  本条作为「读值端」的事实仍成立（`M:get` 的行为没变）。

## F25 「表值 → 类」的缺字段不算不匹配（与上游 `checkTableShape = false` 对齐）

- 断言：`x` 是**表**、`x` 与某个类之间**有同名同字段的交集**、但**缺**该类其它必填字段时，
  `x >> 该类` SHALL 为 true（缺字段交给 `missing-fields` 一类专门规则）；交集里的字段类型
  SHALL 照旧比较。字段齐全的、以及与该类毫无交集的表（`{[1] = ...}` 这类索引构造）SHALL 走原判据。
- 背景（上游实测）：目标工程 `Lua.type.checkTableShape` 默认 **false**
  （`script/config/template.lua:432`），`vm.isSubType` 里 `script/vm/type.lua:572-581` 据此
  对「child 是 table、parent 是非基础类型」直接 `return true` ⇒ 上游的
  `param-type-mismatch`/`assign-type-mismatch` **不报**这类形状，只有专门的 `missing-fields`
  （`script/proto/diagnostic.lua:57-70`，group `unbalanced`、Warning、status Any）会报。
  上游的诊断管道**没有**跨诊断的同位置优先级：按位置去重只在**单个诊断内部**
  （`script/core/diagnostics/init.lua:117-129` 的 `mark[result.start]`），禁用按代码名匹配
  （同文件 120 行的 `vm.isDiagDisabledAt(uri, start, name)`）。
- 证据：
  - `test/project/repro/class-literal-shape.lua`（三态：完整 / 缺字段 / 已出现字段类型错）
  - `test/node/cast_type.lua`（`ta`/`tb` 部分字段 ⇒ true；`tc` 无交集 ⇒ false）、
    `test/node/cast_table.lua`（完整 ⇒ true；缺字段 ⇒ true；字段类型错 ⇒ false；数组 ⇒ false）
  - 目标工程：**259 → 220（移除 23 / 新增 0）**，含 `core/completion/completion.lua:1683`、
    `vm/operator.lua:180/210/227/315/343/392/475/520`、`vm/compiler.lua:1304/1318/1439/346/…`
    —— 这些行**目标工程自己就写着** `---@diagnostic disable-next-line: missing-fields`
    （`vm/operator.lua` 8 处、`vm/compiler.lua` 3 处，逐行对得上）⇒ 宽限与目标工程意图一致
- 代码：`script/node/type.lua` `M:onCanBeCast` 的类分支（表值 + 有交集 + 有缺失时才走宽限；
  就地比较，不新建节点；带 `_classCastDepth` 兜底，否则自引用字段会爆栈）
- 试过（2026-09-28，**不采用**）：
  1. 无限制地对所有 table-like 值宽限 ⇒ 259 → **194**，但把 `parser.object[] | parser.object`
     这类联合/数组值也一起放了 ⇒ 丢掉真检查（`containsGenericName(field.extends)` 一族）
  2. 临时拼一张「已出现字段」的表再 `canCast` ⇒ **爆栈**（每次新建节点，cast 缓存命中不了，
     表与类互转的递归不收敛）
  3. 只要求「有缺失」不要求「有交集」 ⇒ `{ [1] = ... }` 这类索引构造的表也放行，
     破 `test/feature/diagnostic-vm.lua`（`objs[1] = g(source); return objs`）
- 状态：成立（2026-09-28；目标 259 → 220，移除 23 / 新增 0）

## F26 以 noreturn 调用结尾的分支不参与合并（`---@noreturn` 注解 + 函数级推断）

- 断言：`if not x then f(...) end` 中 `f` 为 **noreturn**（① 定义处标了 `---@noreturn`，
  或 ② 推断：`f` 自身 flow 的**末位 unit** 是对 noreturn 函数的调用）时，该分支不参与 `if` 之后的合并，
  守卫后的 `x` 不含 nil。判据收严：`funcVar` 取不到、被调用者里没有 function 成员、
  或目标里**有任一**能正常返回 ⇒ SHALL NOT 终止分支（未知函数 / 多目标并集一律不终止）
- 证据：
  - `test/feature/diagnostic/noreturn.lua`（5 例：注解 / 未注解包装 `err`（推断）/ 普通调用 `log` 仍报 /
    `any` 形参做被调用者仍报 / `fun()` 形参同时绑到 `fatal` 与 `ok` 两个实参仍报）
  - `test/node/tracer.lua` 末两例（收窄层：noreturn → `integer`，普通调用 → `integer | nil`）
  - 目标工程：**216 → 199（移除 17 / 新增 0）**，含 `json-edit.lua:405`（原 `return-type-mismatch`，
    实为 `statusPos` 被 `decode_error` 守卫污染出的 `integer | nil`）、`json.lua` / `jsonc.lua` 各 4 条
    `param-type-mismatch`、`parser/lines.lua`、`proto/converter.lua`、`text-merger.lua`、
    `parser/compile.lua:3368`、`tools/lua51.lua:170/204/205/206`
- 代码：
  - 注解：`---@noreturn` **不注册 cat parser**（未注册 subtype 的 cat 是普通
    `LuaParser.Node.Cat`，`script/parser/ast/cats/cat.lua:176-183`；与 `---@async` 同路）
  - `script/vm/coder/function.lua`：`getCatGroup(source)` 里 `cat.subtype == 'noreturn'` → `setNoReturn()`
  - `script/vm/coder/tracer.lua`：`finishTracer(funcKey)` 发射 `{func}:setFlowTracer({tracer})`
    （`startTracer` 时主函数的 `rt.func()` 还没执行，不能在那里发射）
  - `script/node/function.lua`：`ls.node.tailCallNoReturn(units, map)`（walker 与推断**共用**的判定）、
    `Node.Function:isNoReturn()`（记忆 + 求值中再进入返回 false 的环保护）
  - `script/node/tracer.lua` `W:traceIfChild`：`traceBlock` 之后若末位 unit 是 noreturn 调用 → `terminated`
  - meta：`meta/template/basic.lua`、`meta/whimsical/basic.lua` 的 `error` 标 `---@noreturn`
- 试过（**不采用**，别重走）：
  1. `Node.FCall` 的**值位置**在目标全为 noreturn 时返回 `rt.NEVER`：216 → 199 **不变**（移除 0 / 新增 0），
     诊断耗时 9.74s → 10.12s（+3.9%，`value` 是热路径，加一次 `matchedFuncs` 泛型匹配）⇒ 回退
  2. 复用 meta 里既有的 `---@throw`（`meta/whimsical/basic.lua` 已写在 `error` 上，但本仓库**没有**任何
     `throw` 实现）：它有 DSL 形式 `---@throw => args[1].isFalsy`（`assert`），带**条件语义**，
     直接当 noreturn 会把 `assert(v)` 之后的代码误判为不可达 ⇒ 本轮只做无参 `---@noreturn`
  3. 用函数自身 AST 判末位语句（`LuaParser.Node.Function` 继承 `Block`）：Node → AST 没有反向索引
     （`vfile:getNode(ast)` 只是 AST → Node），而 flow 已是同一份信息的现成形态
- 状态：成立（2026-09-29；目标工程 216 → 199，全量 `--test` 绿，本仓库面板 0）

## 连续输入的词法绑定与合并类字段（2026-12-12）

- 断言：旧快照可能只有 AST。词法绑定可在标识符输入后、点号到来前建立，预备阶段不求值、不建立流图。内容整体替换后，旧任务不得绑定新快照。点号立即到达时仍可按需取得绑定。
- 证据：`test/lsp/completion.lua` 检查完整替换、首字符后空闲和连续输入，核对绑定图身份、流状态及候选。`test/vm/cache.lua` 对比合并类补全与完整查询中的同名方法、基类、索引字段及来源，并检查其他文件同名写入和局部遮蔽。
- 代码：`script/scope/document.lua`、`script/vm/ast.lua`、`script/vm/class-field.lua`、`script/vm/field.lua`。

## 判空前赋值与闭包捕获（2026-12-13）

- 断言：局部变量或形参在判空之前赋过值，闭包创建点仍有非空事实，并且之后没有可达写入时，可以继承该事实。循环回边、其他闭包写入及创建后重赋值阻止继承。此扩展仅传递局部绑定的非空事实。
- 证据：`test/vm/narrowing.lua` 的形参读点和 `test/feature/diagnostic-vm.lua` 的闭包字段读取。
- 代码：`script/vm/flow.lua` 的 recordCreationFacts 复用前驱图，按需从写入点反向标记可达位置。
- 状态：成立。

## 不可达诊断

- 断言：同一路径的矛盾事实、确定终止的语句和字面量断言失败可以标灰。注解或普通返回值推断不能单独证明不可达。旧 code-after-break 配置及抑制继续有效。
- 证据：`test/feature/diagnostic-vm.lua` 中的 unreachable-code 用例。
- 代码：`script/vm/flow.lua` 和 `script/feature/diagnostic/providers/unreachable-code.lua`。
- 状态：成立。

## 读点顺序和跨方法写入（2026-12-18）

- `test/vm/narrowing.lua` 中，转换为可空字符串后判真，分支内得到字符串。交换顺序，分支内仍为可空字符串。
- `test/feature/diagnostic-vm.lua` 复核直接写入再读取可空字段、跨调用及条件合流。动态键写入同一表后，另一方法读取不再确定为空。另一类的同名空表仍报判空。
- 同一套件覆盖表中回调的延迟初始化、提前传出、终止守卫与可替换处理器。已有未注解参数只排除一种运行时类型的用例仍报判空。

## 闭包读取重赋值的未注解形参（2026-12-18）

- `test/vm/narrowing.lua` 中，形参先由函数返回的整数覆盖，再根据条件赋值为 2，闭包的读值为 `integer | 2`。若同一个形参仅在条件内重写，或者闭包在重写之前传出，唯一直接调用传入的字符串仍是可达来源。修复前条件重写错误地把入口字符串读成 `nil`。
- `test/feature/diagnostic-vm.lua` 中，将已归一化的形参传给要求数字的函数不报告错误。回调传出后再将形参清空，回调中的实参仍报告 `type-param-mismatch`。
- `script/vm/flow-read.lua` 按每次函数调用登记形参，沿用闭包的初始化证明。保留入口来源时，`script/vm/semantic.lua` 在读点查询形参值。普通局部声明仍需检查控制流回边。

## 闭包保护外层晚写的字段（2026-12-18）

- `test/feature/diagnostic-vm.lua` 中，闭包先判断计时器和移动器再访问，各有一处外层同名写入。修改前共五条缺字段，修改后只保留分支外未保护的读点。比较两侧互换、提前返回和对象别名均可识别。错别字、不同对象、同层提前读取、写入空值、重绑、清空和调用使保护失效的反例仍报告。
- `test/vm/narrowing.lua` 中，回调先传出，外层才把字段赋为 42。判空处读作 `unknown`，真分支读作 `truly`。只放宽诊断时真分支曾误算为 `never`。

## 局部变量之间的直接赋值（2026-12-18）

- 断言：先判空再把源局部变量写入另一个带可空声明的局部变量，写入路径保留非空事实。循环内找不到替代值就退出时，退出路径不参与后续读点的合流。来源可能被清空、写入被绕过、闭包写入来源，以及目标事后被清空时仍保留相应的可空性。
- 证据：`test/vm/narrowing.lua` 的 replacement 与 name，`test/feature/diagnostic-vm.lua` 的 refresh 与 nextRow。
- 代码：`script/vm/flow.lua` 的 addTargetWrite 和 factOnEdge。
- 状态：定向测试通过。

## 前置局部函数与提前注册的闭包（2026-12-18）

- 断言：外层无初值的局部名只定义为一个函数、所有正常出口都经过定义时，互相引用及传给未知函数的回调可以使用后续签名。这是 S19a.7 针对前置局部函数的例外。
- 证据：`test/vm/narrowing.lua` 的 later 在修改前保留声明初值。现在注册前后都得到整数参数和字符串返回。插入直接调用后重新带 nil，撤销后再次排除 nil。`test/feature/hover.lua` 的 decode 悬浮显示参数及返回类型。`test/feature/diagnostic-vm.lua` 对照传错参数、提前执行、同层调用、显式清空、重复定义、提前返回及条件绕过。
- 反例：真实提前调用、局部函数直接执行回调形参、局部迭代器调用表字段、循环体调用取出的函数均仍报告。初值是普通可空数据的回调仍保留提前传出的检查。对实际同步调用回调的外部函数可能漏报。
- 代码：`script/vm/flow-read.lua` 与 `script/vm/flow-call-writes.lua`。沿用同一闭包及声明对应的观察位置，赋值来源仅在符合条件的读点变更。

## 前置局部变量与声明处提示（2026-12-18）

- 断言：`test/vm/narrowing.lua` 的 item 在注册回调后赋值，修改前读作 `nil | string`，修改后读作 `string`。把注册移到赋值之后会撤回提示。赋值为 `false` 时保留该字面量。
- 反例：插入赋值前直接调用、条件赋值或再次清空仍得到 `nil | string`。`test/feature/diagnostic-vm.lua` 中 find 的返回类型本身可空，闭包内读取仍触发判空诊断。直接执行回调的局部函数保留警告。
- 证据：`test/lsp/stdio-restoration.mjs` 的 timer 声明收到一条无标签的 Hint。用两种快速修复分别抑制后，闭包悬浮均保留 `string`。
- 代码：`script/vm/flow-call-writes.lua` 在普通覆盖证明后处理唯一赋值。`script/feature/diagnostic/providers/need-check-nil.lua` 按声明报告。

## S19g 发生过局部转换的闭包捕获（2026-12-19）

- 对 S19e 和 S19f 中排除所有语句式 cast 的旧限制补充实测。`test/vm/narrowing.lua` 的 expectCaptured 验证单独转换、转换后判空、字面量及重载比较、嵌套、同名遮蔽和内层覆盖。创建之前的赋值不妨碍继承，创建之后的注解不回溯。
- 反例：条件转换没有覆盖所有路径、创建后条件清空以及其他闭包写入时，读点保留 `string | nil`。`test/feature/diagnostic-vm.lua` 的 Ability 例子在创建后清空时仍报警。
- 对照：修改前 DM44 `MercSystem.lua` 的两个局部变量在判空并标注 `@cast` 后，闭包中重新带上 `nil`。独立 LSP 实测第 1573、1802 行均显示 `CBaseAbility`，两条 `type-need-check-nil` 消失。
- 代码：`script/vm/flow-read.lua` 收集跨函数捕获，`script/vm/flow.lua` 与 `script/vm/flow-comparison.lua` 从创建点状态继续求解。

## 返回标签、保存结果和谓词的隔离实验（2026-12-19）

- [原型与对照](../../../../docs/v4-guard-20261219.md)用同一个宿主和 `test/include.lua` 的三份声明。原型在直接比较或保存调用结果后，均能区分数字和字符串。配置在 LuaJIT 与 Lua 5.4 间切换，标准库比较候选在 9、8、9 项间变化。对照组对稳定局部保存的标签不能反推。
- 反例包括重绑实参、改写保存的标签、捕获写入、未知标签、宽返回、缺行、开放基类和过大的映射。64 行时保留更具体的类，65 行时原型回退。只列已知子类不能排除其他子类。反引号泛型在空值和未知类名上仍不能保证布尔返回。
- DM44 的 `MonsterActor.lua` 在隔离原型只补方法声明时，第 10 行接收者为 `CBaseUnit_Summon`、第 20 行仍为 `CBaseUnit`。再给包装函数加单向保证后，第 20 行也为子类，失败分支保留基类。撤销后两处恢复。两项字段在子类补充字段声明前仍为 `any`。
- 以上为隔离副本的实验事实。主线未启用新的反推规则。

## DM44 固定字段判空的边界（2026-12-19）

- [首诊复测](../../../../docs/v4-perf-20261219.md)的 741 处 `type-need-check-nil` 中，363 处接收者文本为 `self.m_rootUI`，分布在 51 个文件。68 处为 `self._cfg`，分布在 4 个文件。相同文本可能属于不同类型，未按文本合并来源。
- `CBaseBuff.lua` 第 520 行判空，第 521 行只报告调用 `is_exist` 后的第二次读取。第一个方法接收者未报告。`CBaseUnit_Summon.lua` 第 578 行只报告 `IsValid` 之后的接收者。两处都有未知调用。
- `CharacterSelectionUI.lua` 第 237 行判空，紧接着第 238 行的接收者仍被报告。这个回调开头无条件返回，`unreachable-code` 标出的范围是第 228 至 263 行。这是本轮唯一与不可达区间重叠的判空报告。
- 代码见 `script/feature/diagnostic/providers/need-check-nil.lua`、`script/feature/diagnostic/providers/unreachable-code.lua`。未给方法调用或不可达代码增加豁免。

## 不可达语句的运行时语义诊断（2026-12-24）

- 基线 `0f442d331`。在 [unreachable](../../../../../test/feature/diagnostic/unreachable.lua) 中，无条件返回后的循环内曾报告参数类型、缺少参数和多余参数三条诊断。关闭 `unreachable-code` 后复测，分批推送与最终列表都不再包含这三条。常量假分支里的字段、全局读取、赋值和返回错误也不报告。
- 反例：同一行跳转目标后的调用、嵌套函数入口至终止调用之间的调用、仅与参数注解冲突的分支继续报告。不可达处对常量赋值和未知注解类型仍报告。元编程块中，提前返回前的实参错误仍报告，之后的未定义名称和实参错误不报告。
- 代码：`script/feature/diagnostic/init.lua`、`script/feature/diagnostic/reachability.lua`。状态：成立。

## 不可达语句中的判空（2026-12-19）

- 基线 `8c532f5b7`。在 [nil-field](../../../../../test/feature/diagnostic/nil-field.lua) 的方法里，执行无条件返回后，即使对可空字段先判空再读取，仍然报告该字段需要检查。共享语句可达性后不再报告。关闭 `unreachable-code` 仍不报告。
- `goto` 跳过的可空函数调用不再报告。标签后的可空接收者仍然报告。外层不可达语句内定义的函数仍然报告自己可达的可空访问，内部无条件返回后的读取不报告。
- 同一份 DM44 副本重新检查，前后仅 `CharacterSelectionUI.lua` 第 238 行的 `type-need-check-nil` 消失。悬浮、补全样本和原有不可达区间均未变化。

## 实例字段回退到原型默认值（2026-12-19）

- 基线 `62d6ac5ce`。[字段读点测试](../../../../../test/vm/field-narrow.lua)中，原型初值为 `false`，写入可空的真值、清空、再写入真值，三次读取原先分别为 `false | nil | true`、`nil`、`false | true`。修复后分别为 `false | true`、`false`、`true`。
- 同一套件验证只用类工厂声明、跨文件读取和撤回、另一实例、条件覆盖及第二个返回槽。原型赋值受条件控制、被清空、来源可空或只有普通类声明时，清空后仍读到 `nil`。显式可选的布尔字段仍含 `nil`。
- [判空](../../../../../test/feature/diagnostic/nil-field.lua)与[初始化提示](../../../../../test/feature/diagnostic-vm.lua)分别核对同一个选项写入两个字段。只有无默认值的字段报告。DM44 副本 `y3/tools/log.lua` 第 27 行给原型设置时钟，第 105 行写入可选项，第 135 行的判空警告已撤回。

## 数值标签和重置后的空表读取（2026-12-20）

- 证据见 `test/vm/narrowing.lua` 和 `test/feature/stdlib-text.lua`。输入为可空数字时，整数、浮点和空值三个重载原先不足以证明覆盖。现在按对应标签分别收窄为整数或浮点，去掉浮点重载则保留原类型。代码见 `script/vm/signature-overload.lua`。
- `test/feature/diagnostic-vm.lua` 中给 Bucket 增加独立的重置方法后，整数与可空数字下标两处读取都额外报告判空。`script/vm/field.lua` 核对相同的隐式接收者绑定后，两条撤回，同名字段属于 Empty 时仍报告。DM44 固定副本对应的 `SpawnMonster.lua` 第 279 行与 `RaidComponent.lua` 第 267 行也撤回。

## 表构造式中的前置回调

- 具名回调放在表构造式的字段值中，表直接作为实参时，修复前回调捕获的前置函数仍带 `nil`。修复后，具名字段、索引字段和数组项均采用后续唯一赋值的签名，匿名回调同样生效。错误实参仍报类型不匹配。
- 在键或值表达式中当场调用、局部函数直接调用传入表的具名成员或数组项、注册后又提前显式调用时，仍保留判空检查。
- 实测 utility 的两个构造函数恢复联合声明后，声明、回调内调用和导出三处签名一致。判空警告从两条降至零，两个声明各保留一条 `type-assumed-initialized` 提示。
- 证据：`test/vm/narrowing.lua`、`test/feature/diagnostic-vm.lua`。

## 局部条件变量与判空（2026-12-24）

- 修复前，局部标记保存了其他条件或变量为空的判断。标记为真时提前返回，之后读取仍得到 `string | nil`。循环夹具在分支内两次和合流后一次报告判空。修复后返回值为 `string`，只有合流后的警告保留。非空比较仍保留布尔值 `false`。
- 反例：仅知析取为真或合取为假、条件判断前可能重写标记或来源、循环回边重写、闭包清空来源时仍保留可空类型。进入分支后仅重写标记不撤销原事实，清空来源则重新报警。
- DM44 副本给两份幻翼等级缓存和装备解封缓存补显式可空类型，初始化悬浮均含 `nil`，取反后的循环读取均去掉 `nil`。原工程 `UITooltipHelper.lua` 的 `isFilled` 来自 `runeConfig` 的非空比较，图标和名称两处读取都仅在该标记为真时发生。
- 证据：`test/vm/narrowing.lua`、`test/feature/diagnostic-vm.lua`。实现见 `script/vm/flow.lua` 和 `script/vm/flow-linked.lua`。

## 类型比较保存到局部布尔标记（2026-12-29）

- `test/feature/diagnostic/not-indexable.lua` 以自定义重载区分数值和表。直接比较、保存比较结果后取反两处均无诊断，比较后将来源改写为整数的一处仍报告不可索引。

## 推测方法和字段参与条件判断（2026-12-31）

- 断言：通过推测的事件对象取得 `Unit~`，再用该类的布尔重载判断是否为子类，真分支为 `Hero~`，假分支仍为 `Unit~`。未修复时，仅凭推测就报告赋值不匹配和未定义字段各一条。
- 反例：明确声明的接收者仍按重载收窄并检查字段。独立确定的类型守卫可以把推测值收窄为确定类型。推测的函数不能改变确定实参，推测记录的字段与条件冲突时仍报告同一分支中独立的赋值错误。
- 证据：`test/feature/diagnostic/speculative.lua`。
- 代码：`script/vm/semantic.lua`、`script/vm/flow-comparison.lua`。
- 状态：成立。

## 局部动态键的直接判空（2026-12-31）

- 断言：同一函数按相同的表绑定和键绑定重复读取时，直接判断真值后从 `Entry | false | nil` 保留 `Entry`，直接判断非空后保留 `Entry | false`。先检查缓存再原键返回的例子中，未命中时写入的记录能保留其字段，调用方不再因命中分支报告判空，独立的赋值错误仍报告。
- 反例：读取另一键、换表、同名遮蔽、任一路径经过调用或字段写入、闭包重绑和断言调用均未继承判断。一次赋值中调用前的读取仍排除空值和假值，调用后的读取恢复所有成员。将条件换成其他键后判空诊断恢复，撤回修改后消失。
- 证据：`test/feature/dynamic-index-guard.lua`。
- 代码：`script/vm/flow-index.lua`、`script/vm/flow.lua`。
- 状态：成立。

## 全局可空表合并成员

- 证据：`test/feature/diagnostic/nil-field.lua` 的可空全局声明覆盖表、带方法的表和函数。未保护的访问分别报告一次，判空后方法仍返回布尔值。
- 反例：声明文件中定义方法、可选访问、推测空值、局部遮蔽和重绑环境均不产生这条警告。

## 短路选择中的必真返回值

- 证据：`test/feature/diagnostic-vm.lua` 验证直接调用明确返回字符串、字符串或整数、多返回首项和全部重载必真时，另一分支排除已命中的类型。反向比较和颠倒操作数也生效，表达式之后仍检查原联合。
- 反例：可空、布尔、含假值、未知、推测、泛型、变长返回、仅依靠函数体推断、重载中存在空值和闭包改写均不排除另一种类型。
- 失效：`test/feature/hover/flow.lua` 将跨文件返回声明从字符串切换到可空字符串再恢复，另一分支的悬浮在字符串和原联合间同步切换。

## 连续分支中的双变量判空

- 断言：两个局部绑定按空值状态分成四种组合。连续排除其中三种后，剩余分支里的两个读取都保留确定的状态，非空的布尔假值仍是 `false`。
- 反例：排除对角两种组合时两个绑定都保留可空性。前一分支可以落到下一条语句、变量不同或中间有重写时，不使用原来的组合。
- 证据：`test/vm/narrowing.lua` 覆盖 #2189 的八个读点、返回守卫、左右交换、写入和单侧收窄。原帖最后两个悬浮分别由可空联合收窄为 `true` 和 `false`。
