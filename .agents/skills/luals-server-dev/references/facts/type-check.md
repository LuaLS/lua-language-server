# 事实台账：type-check 类诊断（assign / param / return 的宽松规则）

格式同 `narrowing.md`：断言 / 证据 / 代码 / 状态。

## 固定元组的访问边界

- 断言：#1081 的定长列表可以用显式固定元组表示。额外字段、确定越界的下标和超过长度上限的追加分别在键或实参上报告。
- 证据：`test/feature/diagnostic-composite-types.lua` 覆盖别名、可选访问、联合、同路径长度加一及自定义追加签名。`test/feature/stdlib.lua` 在六种运行时检查标准库的两种插入签名。
- 反例：可能命中某个元组成员的下标、合法的另一条重载、末项可空而无法确定长度的列表和推断出的普通列表均不会据此报警。
- 代码：`script/vm/field-type.lua`、`script/vm/type.lua`、`script/feature/diagnostic/providers/param-type-mismatch.lua`。
- 状态：成立。

## 显式固定元组的键

- 断言：#2980 的二元组拒绝第三项、额外具名字段和范围外的固定键。交集允许显式声明的额外字段，并核对字段的类型与可选性。
- 证据：`test/feature/diagnostic-composite-types.lua` 覆盖构造式、形参重赋值、返回和局部表写入前后的传参。`test/vm/type-compatibility.lua` 中二元组不能赋给一元组。
- 反例：同元素类型但长度未知的数组不因长度报警。普通数组仍允许附加字段。
- 代码：`script/vm/annotation.lua`、`script/vm/type.lua`、`script/vm/constructor-check.lua`、`script/vm/signature-index.lua`。
- 状态：成立。

## 数组迭代的输入检查

- 断言：仅有字符串索引的字典传给标准库 `ipairs` 会报告参数不匹配。
- 证据：`test/feature/stdlib.lua` 覆盖 Lua 5.1 至 5.5 和 LuaJIT。#1917 的字典使用 `pairs` 时保留字符串键和整数值。
- 反例：含具名字段的列表和空表通过参数检查。覆盖全部整数的宿主索引仅在 Lua 5.3 至 5.5 通过，单个固定数字键不足以满足该要求。
- 代码：`meta/template/basic.lua`。
- 状态：成立。

## 数组与非序列表的相容性

- 断言：数组可以带具名字段。仅含具名字段的非空表、仅有字符串索引的字典和未声明整数索引的普通类不满足数组要求。
- 证据：`test/feature/diagnostic-composite-types.lua`。#1721 的形参重新赋值、返回数组和传入单个实例分别报告赋值、返回值和参数不匹配。#2827 在 Lua 5.1 下报告错误元素及三处错误赋值。#3101 的具名表通过局部变量传递后仍报告赋值不匹配。
- 反例：空表、带名称的数字列表、继承泛型数组的类和声明了整数索引的类均可传入。固定键的条件写入按实际元素检查，未写入的分支不额外加入空值。显式写入可空表达式仍受元素类型约束。
- 代码：`script/vm/type.lua`、`script/vm/constructor-check.lua`、`script/vm/signature-index.lua`、`script/feature/diagnostic/providers/assign-type-mismatch.lua`。
- 状态：成立。

## 类表满足具名类约束

- 断言：泛型约束按类表绑定的声明检查。计算别名能按子类名找到实例，直接返回和类型索引保留类表字段。
- 证据：`test/feature/generic-class-call.lua` 覆盖静态字段、别名与局部类表。传入组件后可跳到实例字段，原表和类型索引得到相同的字段值。双线程 stdio 回放中，`4.0.10-preview` 对直接传入的类表推断为 `any | nil`，修复后与工厂返回值一致。
- 反例：`test/vm/generic-class-argument.lua` 中重绑后的新表和父类实参冲突的类均回退到约束，旧别名仍返回原表。无关类与字符串实参仍有参数诊断。
- 代码：`script/vm/generic-class-call.lua`、`script/vm/signature-binding.lua`、`script/vm/signature-instance.lua`。
- 状态：成立。

## 从原始类表提取泛型父类实参

- 断言：泛型类形参可从原始类表、稳定别名或静态字段上的类表读取父类实参，与传入显式实例一致。其他实参已独立确定类型时，明确冲突仍指向该类表实参。
- 证据：`test/vm/generic-class-argument.lua` 覆盖多层继承、联合、布尔假值与重绑。`test/feature/generic-class-call.lua` 核对可空的组件实例、字段定义、参数诊断和反引号模板。双线程 stdio 回放中，原来显示 `any | nil` 的直接类表调用得到 `transform.PositionInstance | nil`，判空后字段能跳到声明。
- 反例：混有普通表的联合、重绑后的新表和无关类均不提取该父类的实参。仅接收类型名字符串的模板仍拒绝类表。
- 代码：`script/vm/signature-inference.lua`、`script/vm/generic-class-call.lua`。
- 状态：成立。

## 运算符的关联读点（2027-01-01）

- 断言：整数或字符串的稳定局部变量与自身比较、同次调用的两个整数或两个字符串比较，均无运算警告。括号、逆序、条件过滤不丢失关联。
- 证据：`test/feature/diagnostic/operations.lua` 覆盖同一绑定、遮蔽、两次独立调用、不同宽度的返回组、组内联合、重赋值、闭包改写和两种宽松开关。
- 反例：一组返回整数和字符串，另一组反过来时，所有真实组合都非法。即使开启宽松联合检查也会报警。无类型约束的闭包改写可能使读点类型未知，不能据此要求报警。
- 代码：`script/vm/operation-check.lua`、`script/vm/signature-pack.lua`。
- 状态：成立（2027-01-01）。

## 标准库缩写类型名（2027-01-01）

- 断言：六组共 27 个标准库类型按全大写缩写声明，旧预览版拼法不可见。
- 证据：`test/feature/stdlib.lua` 核对 Lua 5.1 至 5.5 和 LuaJIT 各版本的实际声明，含 `Lua.GCControl` 的文件局部性、`Lua.GCParam` 的版本限制和 JIT 模块入口。`test/feature/definition/builtin-tools.lua` 验证禁用运行时库时 `Lua.UTF8Results` 仍可求值并定位到工具声明。
- 状态：成立（2027-01-01）。

## 可选形参与默认值（2027-01-01）

- 断言：具名整数形参在名字后加问号、类型后加问号、类型后写默认值时，均允许省略和显式空值。函数入口仍可空，赋值或保护后按读点收窄。默认文本不参与类型推断或检查。
- 证据：`test/feature/parameter-default.lua` 的三个形参未保护时各有一条运算错误，传入三个不相容的字符串时各有一条实参错误。回调的两处可选参数同样报告运算错误。`test/vm/function-context.lua` 验证未绑定泛型回调的输入仍为 `any`。
- 反例：`test/feature/diagnostic/nil-signature.lua` 在严格类检查下对右侧直接构造的表保留构造宽限，错误字段、不相容的左侧类型和引用已有记录仍各报告一次。可选链结果判真时只确认稳定的根对象非空，判假、重写根、重写结果和其他真值兜底均不沿用。
- 代码：`script/parser/parameter-default.lua`、`script/vm/signature-declaration.lua`、`script/vm/signature-context.lua`、`script/vm/flow-build.lua`、`script/vm/constructor-check.lua`。
- 状态：成立（2027-01-01）。

## 标准库格式检查的标签名（2027-01-01）

- 断言：`Lua.Format` 和 `Lua.Pack` 按完整名称匹配，自定义函数可用标签参数指定格式串形参，包含格式串不在首位的情形。
- 反例：旧名、无前缀名称和 `MyLib.` 前缀下的同名标签均不触发内置检查。未标注的同名函数不触发检查。
- 证据：`test/feature/meta-format.lua`、`test/feature/meta-calls.lua`、`test/parser/snapshot.lua`。
- 代码：`meta/template/string.lua`、`meta/template/format.lua`、`script/metaprogram/tag.lua`。
- 状态：成立。下文历史基线沿用当时的标签名。

## 元表与运算元方法（2027-01-01）

- 断言：只设置 `__add` 也能让两个表相加。两张表首项分别为 1、2，元方法返回两项之和时得到 3，读取实例自身的 `__add` 仍为空。声明优先，右侧提供方法时不翻转参数。
- 反例：缺少减法、加法字段为假值、只在后备表中提供加法，均不支持对应运算。元表有保护值 `false` 时，公开查询返回假值，调试库仍能查到真实元表。
- 证据：`test/vm/metatable.lua`、`test/feature/hover/stdlib.lua`。
- 代码：`script/vm/metamethod.lua`、`script/vm/operation-check.lua`、`script/vm/fallback.lua`、`meta/template/tools-lua.lua`。
- 状态：成立。

## 调用目标和运算符（2027-01-01）

- 断言：省略括号的字符串调用定位到被调用者。运算符定位跳过中间的空白和注释。运行时允许的隐式数值转换可被显式返回 `never` 的运算符声明禁止，原生数值运算仍成立。
- 反例：`nil~` 不会触发运算警告。`integer?~` 与布尔值相加仍报错。启用 `weakNilCheck` 会跳过可空联合的空值，直接对空值运算仍报错。动态注册表返回的普通表可能另有调用元方法，缺少签名不能证明它不可调用。
- 证据：`test/feature/diagnostic/operations.lua`、`test/config/compatibility.lua`。`test/feature/diagnostic-vm.lua` 另验证两项文档诊断按返回组最大宽度计数，字符串字面量 `spread` 只占一项。
- 代码：`script/vm/operation-check.lua`、`script/vm/operator.lua`、`script/feature/diagnostic/providers/operations.lua`、`script/feature/diagnostic/annotation-scope.lua`。
- 状态：成立。

## 遍历未定字段得到的字典键（2026-12-31）

- 断言：用已声明的迭代器遍历宽泛对象的字段后，首项键的来源未能求值时，按该键读取已声明的数组或字典仍能提供带推测标记的元素。判真后可以调用成员方法，原有的独立赋值错误仍然报告。
- 反例：首项键明确为字符串或泛型键受字符串约束时，不能据此从整数字典取到成员。跨函数读取、不同循环槽位、未定义的迭代器、未知调用产生的输入及重绑输入均不能提供该提示。
- 证据：`test/feature/speculative-index.lua`。ZL1 和 DM44 客户端的云端单位同步代码原来只能在悬浮预览中显示单位类型，内层调用结果均为 `any`。经实际迭代器声明复核后，两个返回值分别为 `(Cloud.Buff?)~` 与 `(Cloud.Skill?)~`。
- 代码：`script/vm/speculative-receiver.lua`、`script/vm/field.lua`。

## 空表兜底的编辑提示和诊断（2026-12-31）

- 断言：可空数组或字典以空表兜底时，直接传参和仅使用一次的局部量可为泛型调用与遍历提供元素提示。悬浮保留原容器联合、推测标记和显式空值。
- 反例：非空或变量兜底、显式标注、重绑、额外读写、跨函数使用、不可确定的迭代状态和多个容器来源均不取此提示。悬浮前后保留同一条确定的赋值错误，推测字段不引入错误。
- 证据：`test/feature/empty-default.lua`、`test/feature/speculative-nullable.lua`。
- 代码：`script/vm/speculative-default.lua`、`script/vm/signature-binding.lua`、`script/vm/table.lua`。
- 状态：定向测试通过。

## 空值约束与单返回重载

- 断言：显式 `nil` 槽位接收空值，传入数字、布尔假值或返回字符串分别报告参数或返回类型不匹配。其他签名可以接受合法输入。
- 断言：关闭数字转整数时，整数、浮点和空值三条重载接受普通数字与可空数字。仅接受整数的签名仍拒绝普通数字及小数，含未覆盖字符串的联合也会报错。
- 断言：实现的单个返回值可由多条固定单返回签名分别覆盖，含别名、空值、布尔和宽数值。缺少覆盖的分支、存在多返回重载或可变返回时仍报错。
- 证据：`test/feature/diagnostic/nil-signature.lua`。标准库结果和收窄见 `test/feature/stdlib-text.lua`。
- 代码：`script/feature/diagnostic/signature-info.lua`、`script/feature/diagnostic/providers/param-type-mismatch.lua`、`script/feature/diagnostic/providers/return-type-mismatch.lua`。
- 状态：成立。

## 同键字典的值类型不匹配

- 断言：显式声明的字符串值字典数组传给同键的整数值字典数组时，报告 `type-param-mismatch`。赋值和返回同样报告不匹配。两种字典注解、键别名、换序的联合键和外层字典不影响比较。
- 反例：整数值可传给数字值目标，动态值沿用原有宽松规则。两边另有具名字段时，相容的索引值不能掩盖具名字段类型错误，反之亦然。
- 证据：`test/feature/diagnostic/closed-table.lua`。
- 代码：`script/vm/type.lua`。
- 状态：成立。

## 交集形参的裸泛型与依赖侧

- 断言：形参是 `A & Input<A>` 或交换两侧时，可从实参得到 `A` 并检查依赖侧。独立绑定优先且与参数顺序无关，显式上界继续检查。接收者已绑定的值类型可检查普通表里的稀疏键。
- 反例：`A & B`、`A & A`、未知类型或递归别名不提供这种推断证据。局部表的前后改写只影响各自可达的调用点。
- 证据：`test/vm/intersection-input.lua`、`test/feature/diagnostic/intersection-input.lua`。
- 代码：`script/vm/signature.lua`、`script/vm/signature-inference.lua`、`script/vm/field.lua`。
- 状态：成立。

## 解包字段的类型检查

- 断言：按名称从声明表取值，既有目标不接受该类型时报告 `type-assign-mismatch`，类上缺少对应字段时报告 `type-undefined-field`。
- 反例：两个字段共用一个可空或不可索引的来源时，只在右侧报告一次 `type-need-check-nil` 或 `type-not-indexable`。
- 证据：`test/feature/unpack.lua`、`test/vm/evaluation.lua`。
- 代码：`script/parser/unpack.lua`、`script/vm/semantic.lua`、`script/feature/diagnostic/providers/need-check-nil.lua`、`script/feature/diagnostic/providers/not-indexable.lua`。
- 状态：成立。

## 可选链按配置排除短路分支

- 断言：`falsy` 模式的可选字段、下标和方法访问排除 `false`。下标表达式中的接收者已经判真。连续普通访问不检查前一步已短路的分支。
- 反例：普通索引、括号后的普通索引和对字段实际返回的假值继续普通索引仍报告错误。`boolean` 的真值分支也不能忽略。
- 证据：`test/feature/diagnostic/not-indexable.lua`、`test/feature/optional-call.lua`。
- 代码：`script/vm/optional-chain.lua`、`script/vm/flow.lua`、`script/feature/diagnostic/providers/not-indexable.lua`。
- 状态：成立。

## 不可索引的接收者与不确定的类表别名（2026-12-28）

- 断言：在默认短路模式下，接收者为数组、布尔假值和空值的联合时，直接下标和可选下标都报告 `type-not-indexable`。普通下标另有判空提示。别名、方法、赋值目标以及数字、线程、函数接收者均参与检查。
- 反例：排除布尔假值和空值后可正常访问。基础类型扩展、普通字符串、用户数据、未知来源和不可达位置不因本规则报告。读取已写入的共享字段无需分析相邻字段所在文件的流图。
- 证据：`test/feature/diagnostic/not-indexable.lua`、`test/feature/diagnostic-vm.lua`、`test/config/compatibility.lua`。
- 代码：`script/feature/diagnostic/providers/not-indexable.lua`、`script/vm/field-key.lua`。

## 类表的固定数字键与布尔键（2026-12-27）

- 断言：非精确类直接绑定的表初始化项和固定下标写入可提供数字或布尔键的值及来源。构造式字段的类型声明在实例读取和写入检查中生效，显式同键类字段或索引声明优先。
- 反例：数字与同文字符串、布尔假值与同文字符串是不同的键。类表重绑后的新写入不能归入原类。显式泛型父类的同一字段在不同实例上独立替换。
- 证据：`test/vm/table-annotations.lua`、`test/feature/class-index.lua`。含继承、补全、跨文件修改和重新发布，以及错误的整数、字符串写入位置。
- 代码：`script/vm/field-key.lua`、`script/vm/declarations.lua`、`script/vm/ast.lua`、`script/vm/class-initializer.lua`、`script/vm/class-field.lua`、`script/vm/field.lua`。
- 状态：成立。

## 受约束泛型从回调形参确定子类（2026-12-27）

- 断言：形参只从回调输入得到一个满足基类约束的子类时，可用该子类检查直接回调和记录字段。一个类有多份声明仍能提供唯一类型。接收者和独立的明确输入优先，独立输入为动态类型时仍检查声明约束。
- 反例：无关类、字符串、不同子类的交集或未能唯一确定的联合不构成单一子类证据。传入基类对象时，不能用只接受子类的回调覆盖该输入。其他回调形参和返回值中的明确冲突仍报告。
- 证据：`test/feature/callback-subclass.lua` 核对错误位置、两种实参顺序、接收者、别名、重载、转发、动态输入、泛型基类和多处声明。`test/vm/callback-subclass.lua` 核对返回值、更新声明、联合分支和记录字段改写。
- 代码：`script/vm/signature.lua`、`script/vm/signature-inference.lua`、`script/vm/signature-index.lua`、`script/vm/annotation.lua`。

## 全局工厂初始化的类与继承字段比较（2026-12-27）

- `test/vm/global-factory.lua` 核对稳定共享全局绑定的直接读取、局部别名、显式环境访问和跨文件调用。定义前的顶层读取没有后续函数，函数体内延迟读取可见。重发、撤回、多来源、私有环境、重绑及释放缓存后重新查询均有断言。实参冲突的泛型父类、无关类和更具体子类保留工厂的实际类型。
- `test/vm/type-compatibility.lua` 在子类独有的字段省略泛型实参时，普通赋值和严格子类型检查仍能验证父类。覆盖同名字段为错误类型、可选或只读，以及固定数字键类型冲突，均不相容。
- `test/feature/diagnostic/class-return.lua` 保留缺泛型实参、父类值赋给子类和方法实参类型错误，无连带的注入或继承误报。`test/feature/constructor-fields.lua` 在跨文件工厂结果上验证签名、内层属性候选与声明位置。

## 合并指向同一字段的类型错误（2026-12-27）

- `test/feature/diagnostic-vm.lua` 对照重复重载、联合分支、回调数组和返回值。相同字段与类型恢复最内层值的范围，字段或返回类型冲突时保留整表范围，第三个重复候选不能覆盖冲突。
- `test/feature/diagnostic/forwarded-callback.lua` 使用标准库的保护调用复查嵌套记录、数组元素和进一步转发。正确实参仍不报告。`test/vm/type-value.lua` 核对混合联合的不同顺序与单项变化。

## 缺少泛型声明时保留签名和重载（2026-12-27）

- `test/feature/diagnostic-vm.lua` 同时验证缺少声明的名称及确定冲突的实参。没有可见声明时，同名类型的实参差异不足以证明冲突，异名和确定的基础类型仍能检出。
- `test/vm/meta-overload.lua` 验证一个重载缺少参数化类型的声明时仍能查询整组并匹配两种调用。`test/vm/generic-defaults.lua` 核对跨文件发布、局部可见性、别名切换、移除声明、嵌套类型、字面量及错误的参数数量。

## 内联变参的单项类型和显式展开（2026-12-27）

- `test/feature/diagnostic/forwarded-callback.lua` 核对按单项传完整数组或元组、展开二维数组、比较器及回调数组。固定元组前后可有其他形参，联合分支不能交叉，各类错误落在错误值或缺参调用上。
- `test/feature/forwarded-signature.lua` 覆盖多层包装中重复元素的类型、已绑定泛型的元组项和联合分支。`test/vm/signature-pack.lua` 对照递归函数别名及无有效目标的循环，后者仍返回不完整。

## 关联实参的重载和转发检查（2026-12-27）

- `test/feature/diagnostic/forwarded-callback.lua` 验证同源返回值必须整组匹配重载。直接使用、分别绑定、嵌套转发、保存后调用都能拒绝交叉组合，包含布尔和空值。独立来源的普通联合不据此报告，显式元组联合沿用其整组限制。
- 同一文件核对 `pcall`、`xpcall`、同名外层泛型及多层转发中未绑定和带约束泛型的区别。`test/feature/forwarded-signature.lua` 验证签名帮助保留目标参数、泛型作用域和多条路径的返回类型。

## 变参与泛型类实参的独立检查（2026-12-27）

- `test/feature/diagnostic/forwarded-callback.lua` 核对直接和转发调用中多个比较器分别报错。可选、别名、继承、重叠联合和未知类型均有反例。多个独立值不能给出一致类型时不据此报错。
- 同一测试核对固定比较器配合普通变参、数组变参和不定长返回值。零到多个字符串不能单独证明比较器冲突，确定的字符串前缀与括号取单值能确定冲突。普通回调变参逐个检查。
- `test/vm/generic-class-argument.lua` 核对两种参数顺序下，诊断新增的约束不改变原有泛型返回类型。

## 普通变参的完整类型与泛型约束（2026-12-27）

- `test/feature/forwarded-signature.lua` 验证可选变参允许零个值，直接调用、返回的包装函数及一次和两次转发都在错误的数组实参上报告 `type-param-mismatch`，前一个正确数组不报。联合、受约束的回调、数组和无约束泛型一起检查。
- 外层布尔泛型与目标的数字泛型同名时，目标的两个数字通过，后续字符串报错。没有约束的变参允许混合值。活动参数标签及说明分别验证，`@vararg` 也保留数组元素类型。

## 多次使用的原样返回回调（2026-12-27）

- 断言：已证明的原样返回关系可以在各次回调输入已知时独立实例化。返回类型明确冲突时报告在回调实参上。
- 证据：`test/vm/generic-callback.lua` 覆盖不同输入、交换返回槽、原样转交、回调串联和可选输入。`test/vm/callback-union.lua` 对照经转发的多组实参。`test/feature/diagnostic/signature-pack.lua` 核对固定和推导出的返回约束。
- 反例：缺少必要输入、循环依赖、不同分支给出的回调输入互相冲突时，不借用单一候选推断。显式宽类型保留，多处使用的回调定义仍没有单一参数上下文。
- 实测：Penlight 的 60 个正确赋值均通过，60 个错误赋值从检出 28 个增至 60 个。
- 代码：`script/vm/signature-callback.lua`、`script/vm/signature-context.lua`、`script/vm/signature.lua`、`script/vm/signature-overload.lua`、`script/vm/signature-forward.lua`。
- 状态：已验证。

## 转发调用中的泛型类实参和重载检查（2026-12-26）

- 断言：转发后的泛型类冲突在类实参处报告，包装前缀不能当作内层输入。同一回调的多个可行重载分别检查，保留参数关联。
- 证据：`test/feature/diagnostic/forwarded-callback.lua` 对照保护调用、带接收者的方法、多个转发层级、相容联合、未知值、只有默认值以及跨文件声明替换和恢复，按起止位置断言。重载互换参数类型时交叉组合仍须拒绝。
- 实测：Umbrella 的 180 个错误包装调用从无报告变为命中 190 个错误实参，42 条多余参数误报消失。另有 220 个构造错误调用恢复报告。1122 个首返回值悬浮与基线一致。
- 代码：`script/vm/signature-forward.lua`、`script/vm/signature.lua`、`script/vm/signature-overload.lua`。
- 状态：已验证。

## 继承重载的补全开销（2026-12-26）

- 断言：同一声明位置的重载仍可能使用不同的类类型实参。同一次重载筛选可复用已确定的顶层类比较，严格和宽松结果分别保存。
- 证据：`test/vm/type-compatibility.lua` 中 `Handler<string>` 和 `Handler<integer>` 的重载都来自同一字段声明，两种比较均不相容。使用不同泛型实参的标签及其派生类能分别选中对应的重载。
- 实测：Luvit 34 组事件名补全各请求两次，总耗时由 30277 毫秒降为 916 毫秒，候选统计一致。
- 代码：`script/vm/signature-overload.lua`、`script/vm/type.lua`。
- 状态：已验证。

## 同一重载集合的相容性检查（2026-12-26）

- 断言：逐条检查重载时可优先验证同一位置的同一签名。包含未实例化泛型的集合即使与自身比较，仍可能得到未知。
- 证据：`test/vm/type-compatibility.lua` 对严格和宽松比较分别核对相同集合、共享条目、顺序颠倒、覆盖不全和未决泛型。
- 实测：相同的 45 个 Luvit 保护调用，两轮打开文件后的诊断耗时从 2080、2115 毫秒降为 519、522 毫秒，错误实参位置全部保留。
- 代码：`script/vm/signature-overload.lua`。
- 状态：已验证。

## 转发继承的函数字段（2026-12-26）

- 断言：完整转发函数字段或用元编程复制形参后，命中子类事件仍按子类约束检查回调，不能用父类同名事件放过错误实参。
- 证据：`test/vm/signature-forward.lua` 覆盖直接调用、一次和两次包装的返回值与回调参数。`test/feature/diagnostic/forwarded-callback.lua` 核对完整转发和省略接收者时的错误位置。
- 反例：子类未指定的事件仍使用父类通用签名。替换返回类型的元编程签名仍返回指定类型。
- 实测：三个包的 481 个包装调用均通过，换成布尔值后 481 个错误实参均被报告。
- 代码：`script/vm/signature.lua`。
- 状态：已验证。

## 泛型类实参的独立检查（2026-12-26）

- 断言：普通实参能独立确定函数泛型时，类实例或其父类对应的类型实参若与之确定不相容，`type-param-mismatch` 指向该类实参。交换顺序不影响检查。调用结果仍按全部输入合并。
- 证据：`test/feature/diagnostic/signature-pack.lua` 覆盖别名、继承、数组、可空形参、多个比较器、联合分支和重载。`test/vm/generic-class-argument.lua` 核对正反顺序下的返回值。
- 反例：省略普通实参时不拿泛型默认值代替独立依据。类型未知、类型实参仍有交集或有重载可以接受时不追加诊断。联合中的每个实例按自身的整组类型实参检查。
- 实测：Umbrella 的 15 个比较器调用和 3 个数值转换调用共恢复 19 处错误定位，21 个合法调用通过。
- 代码：`script/vm/signature.lua`、`script/vm/signature-inference.lua`。
- 状态：已验证。

## 继承事件与混合索引记录（2026-12-26）

- 断言：同一混合记录与自身相容。调整索引和字段顺序后仍然等价。继承这类字段的派生类可作为基类事件的接收者。
- 证据：`test/vm/type-compatibility.lua` 覆盖单索引、多索引、可空值、字段变更和索引值变更。`test/vm/callback-overload.lua` 核对事件回调形参的声明和读取。
- 反例：混合记录与仅有必需具名字段的记录仍返回未知，不能只看同名字段就跳过其余索引。
- 实测：Luvit 的 Stream 两个错误事件恢复回调参数类型和事件补全。Luvit 与两个 NodeMCU 包的 481 个错误回调实参均在对应布尔值处报告类型不匹配。
- 代码：`script/vm/type.lua`。
- 状态：已验证。

## 显式重载的泛型类接收者（2026-12-26）

- 断言：方法重载和函数类型注解的首参显式标注泛型类时，后续实参不能覆盖接收者的已知类型实参。该位置仍按显式形参计数。
- 证据：`test/vm/signature-forward.lua` 核对父类、异文件别名、类型注解、两种元素类型和转发调用；`test/feature/diagnostic/signature-pack.lua` 核对后续实参的错误位置。
- 实测：HC 的 `remove` 三种参数数量与三种调用形式均恢复检查，十二处漏报全部消除。原有合法调用全部通过。
- 反例：非方法的普通函数类型即使首参名为 `self`，仍按普通实参合并候选。
- 代码：`script/vm/signature-overload.lua`。
- 状态：已验证。

## 显式接收者与方法重载（2026-12-26）

- 断言：已标注接收者的冒号方法通过点号、保存的函数和包装函数调用时均检查显式传入的首参。泛型容器的键和值按接收者绑定，重载只用其中一项时也能推断。
- 证据：`test/feature/diagnostic/signature-pack.lua` 核对错传接收者、后续形参、重载作用域及原型与实例不同的反例。`test/vm/signature-forward.lua` 验证异文件重载、转发、同名泛型和两种键值顺序。
- 反例：显式 `any` 和无约束泛型仍可接收布尔值。显式列出接收者的重载不继承主签名的首参限制。
- 实测：六个声明包的十五组方法中，四十二处错误接收者从只报十四处变为全部报告，六十次合法调用无误报。
- 代码：`script/vm/signature.lua`、`script/vm/signature-overload.lua`、`script/vm/signature-pack.lua`、`script/feature/diagnostic/providers/param-type-mismatch.lua`。
- 状态：已验证。

## 泛型类作为普通实参（2026-12-26）

- 断言：从泛型类、其子类及全部成员都匹配的联合实参按位置取得类型。普通形参和回调使用本次调用的候选，声明发生变化后按新父类重新绑定。
- 证据：`test/vm/generic-class-argument.lua` 覆盖空类、约束、默认实参、反序别名、继承、联合、嵌套类型、回调和跨文件重新发布。`test/feature/diagnostic/signature-pack.lua` 对照构造及复制后不同元素类型的参数诊断。
- 代码：`script/vm/generic.lua`、`script/vm/signature-inference.lua`、`script/vm/signature.lua`。
- 状态：已验证。只有同名字段的其他类不能提供类型实参，现有索引表的键值推断仍然生效。

## 包装后的泛型函数和重载（2026-12-26）

- 断言：返回函数复用唯一回调的完整无约束参数包和返回包时，后续调用保留泛型、重载和方法接收者。错误参数报在该次调用的对应位置。
- 证据：`test/vm/signature-forward.lua` 覆盖泛型、原样返回形参、交换返回值、嵌套包装、接收者及未确定的关系。`test/feature/diagnostic/signature-pack.lua` 加载六种运行时的标准库声明，并核对自定义包装器的错误参数和错误接收者。
- 代码：`script/vm/signature-forward.lua`、`script/vm/signature-pack.lua`、`script/vm/signature.lua`。
- 状态：已验证。多个来源、交换两个包、受约束的包和内层遮蔽不会直接沿用源签名。

## 泛型函数作为回调实参（2026-12-26）

- 断言：给定外层的具体调用输入，传入的显式泛型函数和重载能提供实例化后的返回值。可选输入包含空值，约束冲突报在回调实参处。
- 证据：`test/vm/generic-callback.lua` 覆盖迭代器状态与控制值、末尾调用展开、别名作用域、参数顺序、重载和回调之间的依赖。`test/feature/diagnostic/signature-pack.lua` 对照固定签名、可空回调、可选输入、类型上界及返回槽不相容的诊断位置。
- 代码：`script/vm/signature-callback.lua`、`script/vm/signature-context.lua`、`script/vm/signature.lua`、`script/vm/vm.lua`、`script/feature/diagnostic/providers/param-type-mismatch.lua`。
- 状态：已验证。没有可用输入、只有循环依赖或存在多个无法区分的回调分支时，不假定其中某个实例。

## 转发回调的输入与返回约束（2026-12-26）

- 断言：回调形参共享显式泛型包时，转发输入要同时满足外层包约束和所选回调的形参。回调返回值按实际选中的签名检查。
- 证据：`test/vm/signature-forward.lua` 对照普通值、具体回调、形参包展开和投影、可空输入、重载筛选、同名内层包及点号与冒号调用。`test/feature/diagnostic/signature-pack.lua` 核对输入报在转发实参、输出报在回调位置，覆盖后续槽位、数组约束和未选中的重载。后者还直接加载六种运行时的标准库声明，复核保护调用与协程包装后的参数名、类型和诊断。
- 代码：`script/vm/signature-forward.lua`、`script/vm/signature-pack.lua`、`script/vm/signature-inference.lua`、`script/vm/signature-context.lua`、`script/vm/signature.lua`、`script/vm/signature-overload.lua`、`script/feature/diagnostic/providers/param-type-mismatch.lua`。
- 状态：已验证。宽函数、显式 `any` 与仍有歧义的重载不提供确定的转发输入。

## 泛型分支与迭代器（2026-12-26）

- 断言：同一实参同时匹配裸泛型和返回该泛型的具体函数时，按具体函数确定形参和返回值。数组与嵌套数组同理。上游回调产生的类型满足下游的输入约束时能够保留。
- 证据：`test/vm/callback-union.lua` 对照二维数组、可选泛型、三分支换序、回调联合、末尾实参展开与缺位。明确接受数字的回调接收整数迭代器，输出仍为整数。`test/vm/function-context.lua` 核对别名和局部函数。`test/vm/iterator-union.lua` 核对逐成员调用、状态表、终止分支、空值别名及布尔假值。
- 反例：两个同等的裸泛型不任选其一。显式 `any` 和具有不同输入的多个回调不提供上下文。不相容的具体回调可按普通泛型值传递，返回的是函数本身。含非函数的迭代器联合不能只取可调用部分。
- 代码：`script/vm/signature.lua`、`script/vm/signature-inference.lua`、`script/vm/signature-context.lua`、`script/vm/signature-overload.lua`。
- 状态：成立。

## 多个重载提供相同的回调输入（2026-12-26）

- 断言：其他实参无法排除主签名或重载时，各候选能独立给出同一形参列表即可获得回调输入。回调的参数名与结果不影响该列表。
- 证据：`test/vm/callback-overload.lua` 对比内联函数与单一使用点的局部函数、主签名中的联合、两个显式重载和顺序相反的联合成员。luastg-flux 的 `ListBox` 在三至六个实参下，回调索引的声明与读取均为整数。此前五、六个实参下均为 `any`。
- 反例：更换任一形参类型、可选标记、变参或用宽函数、`any` 替代具体函数，保留 `any`。
- 代码：`script/vm/signature-context.lua`、`script/vm/type.lua`。
- 状态：成立。

## 多回调、泛型初值与字面量合并（2026-12-26）

- 断言：两个共享同一泛型的回调分别原样返回形参时，查询形参和检查实参都能完成。两个回调都计算整数和时，形参声明和读取均为整数。回调串联时，前一个回调可确定的返回值能传给后一个。
- 证据：`test/vm/function-context.lua` 的 `combine` 修改前栈溢出，仅拦截重入时读点退回 `any`。修改后同一文件的 `chain` 在两个回调都执行运算时也返回整数。`test/feature/diagnostic/signature-pack.lua` 检查合法调用没有报错以及返回字符串的错误回调范围。
- 证据：`test/vm/evaluation.lua` 对照同类字面量联合、整数数组与字面量数组的两种顺序以及不相容的元素。原有的单参回调用例继续返回 `42`。给 `fold` 增加初值重载后，省略初值仍可检查返回值，传入初值 `0` 时求和结果为整数，给泛型加字面量约束后仍能拒绝其他值。
- 反例：只依据参数数量筛选会忽略其他实参只能匹配较长签名的情况。另一个回调的形参无法独立确定时不能缓存临时的宽类型。
- 代码：`script/vm/signature-context.lua`、`script/vm/signature-callback.lua`、`script/vm/signature-inference.lua`、`script/vm/signature-overload.lua`、`script/vm/signature.lua`、`script/feature/diagnostic/signature-info.lua`。
- 状态：定向与全量测试通过。

## 泛型父类与局部数组传参（2026-12-26）

- 断言：使用自身作父类类型实参的子类可以继承方法。显式泛型类接收者决定方法的键、值和返回类型，错误参数不会放宽接收者已确定的类型。
- 证据：`test/feature/hover.lua` 与 `test/feature/completion-vm.lua` 覆盖递归约束，另有父类实参过多的悬浮反例。`test/feature/diagnostic/class-return.lua` 覆盖点号和冒号调用、继承、跨实例调用及参数与赋值错误的范围。
- 证据：`test/vm/evaluation.lua` 中未注解局部数组的第二项在构造后写入，原先推断为 `any`，现在得到两个数字字面量的联合。`test/vm/signature-body.lua` 覆盖一维、二维和迭代器工厂的联合形参。
- 反例：动态下标、未知调用、可修改参数、行别名逃逸和闭包写入不能沿用原始元素。把标量元素传出、只读调用和调用后写入不撤销已知候选。闭包只改写子表字段时仍保留外层字典键。
- 代码：`script/vm/generic.lua`、`script/vm/class-field.lua`、`script/vm/signature.lua`、`script/vm/signature-inference.lua`、`script/vm/signature-index.lua`、`script/vm/signature-context.lua`、`script/vm/flow-append.lua`、`script/vm/table.lua`。
- 状态：定向测试与全量测试通过。

## 方法链与复合泛型的调用结果（2026-12-26）

- 断言：方法直接返回 `self` 时，链式调用能检查子类方法的实参。局部字典、原样返回形参的回调和可区分的泛型联合均能向返回槽提供类型候选。
- 证据：`test/feature/diagnostic-composite-types.lua` 核对点号、冒号两处错误实参和三处错误赋值的位置。`test/feature/completion-vm.lua` 核对普通和重载方法之后的子类字段与继承方法。
- 证据：`test/vm/function-context.lua` 核对回调原样返回第一个或第二个形参，以及字符串重载与回调共存。`test/vm/signature-body.lua` 对照直接传表和局部传表、固定键覆写、布尔假值、显式索引类型和联合分支顺序。
- 反例：动态键与闭包写入不能只依据表初值推断。二维数组同时匹配一维和二维泛型分支时不选定其中一个。多个回调形参互不相容时仍保留未知类型。
- 代码：`script/vm/signature.lua`、`script/vm/signature-index.lua`、`script/vm/field.lua`、`script/vm/signature-context.lua`、`script/vm/signature-inference.lua`。
- 状态：定向测试和全量测试通过。

## 数组、复合泛型与枚举实参（2026-12-26）

- 断言：已知标量不能传给数组、写入数组字段或作为数组返回。复合泛型形参拒绝错误的回调、索引表和元素类型。二维表的直接构造式提供内层元素候选。枚举成员为抽象数字时仍拒绝字符串和布尔值。
- 反例：普通泛型的数组约束展开后检查元素，显式泛型包的数组约束仍逐项要求数组。向无显式类型的局部列表追加新字面量不会反向限制已有元素。带约束的裸泛型仍比较原约束。递归枚举悬浮保留名称，普通数字成员和显式数组类型的实参继续通过。
- 证据：`test/feature/diagnostic-composite-types.lua` 核对诊断位置，`test/vm/type-compatibility.lua`、`test/vm/evaluation.lua` 和 `test/vm/type-value.lua` 分别核对相容性、多行元素合并和枚举联合。原有 `test/feature/diagnostic-vm.lua` 的变参转发与 `test/feature/hover.lua` 的递归枚举通过。
- 代码：`script/vm/type.lua`、`script/vm/signature.lua`、`script/vm/table.lua`、`script/vm/annotation.lua` 与 `script/feature/diagnostic/signature-info.lua`。

## 父类工厂返回值与局部子类读取（2026-12-26）

- 断言：返回父类的普通工厂初始化显式子类时，局部绑定的稳定读取保留子类方法、定义和补全。直接调用工厂仍返回父类。
- 反例：父类值赋给子类仍报告 `type-assign-mismatch`。工厂返回无关类、更具体的子类、泛型实参不相容的父类或绑定被重新赋值时，读取保留实际结果。
- 实测：`a9fdec158` 把 Penlight 的 `OrderedMap.set` 和 `OrderedMap.iter` 判为未定义。修复后两条消失，当时保留了初始化处的赋值诊断。
- 复核（2027-01-02）：#2468 和 #2978 在 `57a386fd4` 用父类工厂直接初始化局部子类时均报告 `type-assign-mismatch`，去掉 `@overload` 仍报告。修复后两者均通过，泛型父类的实参相容时也通过。普通 `@type`、后续赋值、现有父类表和实例、返回可空父类、无关类或泛型实参冲突的调用仍报告。
- 证据：`test/vm/global-class.lua`、`test/feature/diagnostic/class-return.lua`。
- 代码：`script/vm/semantic.lua`、`script/vm/class-initializer.lua`、`script/feature/diagnostic/providers/assign-type-mismatch.lua`。

## 方法体内接收者的泛型约束（2026-12-26）

- 断言：冒号方法的 `self` 标注为受 `Parent` 约束的 `T` 时，声明和读点都求为 `Parent`。传给要求 `Parent` 的形参或直接返回给 `T` 均通过。子类调用时返回值仍为 `Child`。
- 反例：同样的签名返回整数仍报告 `type-return-mismatch`。
- 实测：修复前声明读取保留未绑定的名字 `T`，在传参和返回时各多报一条。luvit 的 `core.lua` 中 `Object:extend` 返回接收者的诊断消失。
- 证据：`test/vm/function-context.lua`、`test/feature/diagnostic/class-return.lua`。
- 代码：`script/vm/semantic.lua`、`script/vm/signature.lua`。

## 原生类声明表与类型消息（2026-12-26）

- 断言：显式 `@meta` 文件可以把绑定原生类的空表传给 `setmetatable`、接受 `table` 的函数和接受可空表别名的函数。已有类表不符合目标类型时，传参、赋值和返回值诊断均显示参与比较的类名。
- 反例：要求整数字段的记录拒绝缺少该字段的声明表。原生实例和方法的隐式接收者仍不能传给表参数，普通空表不能传给原生类参数。
- 实测：修复前，三处传入声明表的调用都报错。Skynet 的 `stm.lua` 中两端均显示 `table` 的参数错误消失。
- 证据：`test/feature/diagnostic/class-return.lua`、`test/feature/diagnostic-vm.lua`。
- 代码：`script/vm/constructor-check.lua`、`script/vm/type.lua`、`script/feature/diagnostic/assignment.lua`。

## 全局根表的写入约束（2026-12-26）

- 断言：第一次合法写入后，全局记录的可选整数字段和整数字典仍拒绝字符串，带 `never` 兜底的记录仍拒绝额外键。跨文件读取别名记录可以看到已写入的值、补充的字段及未写入的可选类型。
- 反例：整表替换后不沿用旧声明。只标注 `table` 的全局空表可以连续添加方法和普通字段，使用自身旧值补默认空表时也一样。另一文件为同名表提供类和方法时，新增方法的写入状态为未知。
- 实测：`bb1854d44` 漏报三处写入错误。FicsIt Networks 原有 60 条 `type-inject-field`。只处理单来源根表后还剩同名库的 `log`，调整多来源合并后 60 条均消失，仅余 `FINMicrocontroller` 类型未定义。
- 证据：`test/feature/diagnostic/closed-table.lua`、`test/vm/global-class.lua`。
- 代码：`script/vm/environment-field.lua`、`script/vm/field.lua`。

## 全局子表的显式写入类型（2026-12-26）

- 断言：全局表成员赋值上的 `@type` 为子表提供写入约束。可选整数字段可以连续写入不同整数或清空，写入函数或字符串会在赋值右侧报告 `type-assign-mismatch`。数组和字典在已有写入后仍按元素类型检查。
- 反例：开放记录补写的字段不会变成新的声明。将子表整体替换为无注解的空表后，旧记录的字段约束不再适用。跨文件更改或移除注解会更新同一写入点的期望类型。
- 实测：`74858958e` 对可选整数字段写入函数时漏报。只读取子表声明后，先写 1 再写 2 以及更改额外字段的类型均误报。将补写的值与声明分开后，读取仍保留已写入的 4、新增布尔成员和未写入的可选字符串类型，后续整数写入按声明通过。
- 证据：`test/feature/diagnostic/closed-table.lua`、`test/vm/global-class.lua`。
- 代码：`script/vm/environment-field.lua` 的 `sharedMemberValue` 读取赋值目标的类型，`descendFieldTree` 与 `withBaseWrites` 通过 `exportRecord` 保留后续读值。写入检查沿用 `script/vm/field.lua` 的 `getFieldExpectedValue`。

## 多层字段使用自身旧值补默认值（2026-12-25）

- 断言：同一次赋值的右侧使用 `or`，左操作数和赋值目标的根名称、绑定、词法环境与完整固定键路径一致时，该处缺失字段的命中状态为未知。求值仍允许读到初始化前的空值。
- 证据：`test/feature/diagnostic-vm.lua` 中点号、等价的字符串下标和含数字下标的多级路径不再报告未定义字段。不同根、不同中间字段、末级字段拼错、动态下标和没有默认值的直接读取仍报告。
- 实测：DM44 服务端 `gamePlay2/manager/ItemMonitorManager.lua` 第 20 行赋值右侧的 `records` 悬浮为 `nil`，第 87 行为 `{}`。七个独立用例由四条警告降到三条，仅消除嵌套字段补默认值的误报。
- 代码：`script/vm/field.lua` 的 `readsOwnFallback` 先按末级键筛选同一赋值，再用 `fieldPathRoot` 和 `fieldPathsEqual` 比较两侧路径。
- 状态：成立。

## 推测空值短写与初始化假定（2026-12-24）

- 断言：`test/vm/speculative.lua` 中，`string?~` 不能传给整数参数，`(string?)~` 可以。显式 `nil` 合流后仍为确定空值。`test/feature/partial-signature.lua` 确认普通参数、变参和返回值在悬浮与签名提示中使用同一短写。
- 证据：`test/vm/narrowing.lua` 和 `test/feature/diagnostic/speculative.lua` 中，单纯相互引用的函数都为 `function`。赋值前执行会报告 `type-need-check-nil`。只提前注册的回调读到 `function?~`，声明处仍有 `type-assumed-initialized`。当赋值本身返回可空值时保留确定空值。
- 反例：`test/vm/field-narrow.lua` 中，隐式写入的 `Dog | nil` 在同一方法内仍然可空，其他方法和外部读取的联合成员为 `Dog` 与 `nil~`。显式可空字段在外部仍有 `nil`。原本写入 `string?~` 时没有额外初始化提示。
- 代码：`script/parser/cats.lua`、`script/vm/annotation.lua`、`script/vm/flow-call-writes.lua`、`script/vm/semantic.lua`、`script/vm/class-initializer.lua`、`script/vm/value.lua`、`script/vm/signature.lua`、`script/feature/hover/preview.lua`。下方往期记录的长写法保留当时的输出。

## 泛型数组首项的返回类型（2026-12-24）

- 断言：`test/vm/nonempty-array.lua` 直接加载表库模板。标准库和用户函数通过 `A[1]` 取首项，长度未确认时为元素类型与 `nil~` 的联合，确认非空后为元素类型。显式可写调用会使原有证明失效。
- 反例：两个同类型实参互换位置时，只有被判长的实参保留证明。用户数组别名和数组联合都能携带推测空值。只读元组保留首项，可写元组使用元素联合。普通泛型复制数组的元素类型没有增加空值。
- 诊断：`test/feature/diagnostic-vm.lua` 中的 Queue 调用从三条警告变为一条。长度未知和可写调用后均可传入整数数组，字符串数组传给整数数组参数仍然报告类型不相容。
- 代码：`script/vm/signature-index.lua`、`script/vm/signature.lua`、`meta/template/table.lua`。下方 2026-12-18 的非空数组实参与重载记录为历史行为。

## 形参写入与读点收窄（2026-12-24）

- 断言：`test/vm/speculative.lua` 验证普通调用和只读调用保留字段判空，显式可写形参撤销旧证明。局部别名、重载、变参、隐式接收者、跨文件撤回和重新断言均有用例。`test/vm/narrowing.lua` 对照了字符串字面量。
- 反例：`test/vm/speculative.lua` 中，显式可写调用后按旧的真假字段或字符串字段筛选整个对象都会漏掉联合成员。再次判断字符串字段后，能选到不同的成员。
- 反例：`test/vm/nonempty-array.lua` 使用表库模板，确认无关方法不影响取队首，第二次读取为 `integer | nil~`。显式可空元素与普通整数位置保留 `nil`。改变读点不修改原数组类型。
- 诊断：`test/feature/diagnostic-vm.lua` 验证普通表已有字段时也允许调用补充新字段，显式记录和只读参数保留检查。把只读形参转交给明确可写位置时报告类型警告。`test/feature/hover.lua` 验证展开才展示属性。
- 代码：`script/vm/flow-mutation.lua`、`script/vm/signature-context.lua`、`script/vm/semantic.lua`、`meta/template/table.lua`。

## 回调捕获同次调用的空表

- `test/vm/evaluation.lua` 验证无参匿名回调和唯一使用的局部回调读取可写空表的缺失字段时为 `unknown` 和 `any`。只读参数、精确写入其他字段和回调内清空仍为 `missing` 和 `nil`，已有数字字段仍为 `42`。
- `test/feature/diagnostic-vm.lua` 验证同次调用区分只读和可写参数，方法重载按字面量选择。另一张表、同名局部变量、带类型的记录、非空表、回调内重绑和多次使用的回调仍报告缺失字段。跨文件切换只读标记时，回调内及调用后的悬浮同步从 `nil` 变为 `any` 再恢复为 `nil`。

## 存入外部容器的局部表

- `test/vm/evaluation.lua` 中，未注解请求存入外层容器后，直接读取、闭包读取和唯一调用的形参读取缺失字段均得到 `unknown` 和 `any`。已有字段从 `false` 更新为 `true` 后仍为 `true`，显式清空的字段为 `missing` 和 `nil`。
- 同一套件中，保存前调用、互斥分支直接读取、只存入同函数局部表、遮蔽和重绑仍为 `missing`。移除保存语句后重新发布同一文件也恢复缺失状态。`test/feature/diagnostic-vm.lua` 验证保存前的读取、显式记录和具名类仍报告 `type-undefined-field`。

## 自举项目的严格检查

- `script/vm/generic.lua` 和 `script/vm/signature-overload.lua` 将类声明绑定到局部表后再返回，导出值悬浮分别为 `VM.AnnotationHelpers` 和 `VM.SignatureOverloadAPI`。原先在直接返回的表前声明类，严格检查下共 7 处接收变量缺少类身份。补全计划在建表处标注后，另两处传参通过。
- `script/vm/flow.lua` 的 `point.facts` 缺失时用空表兜底，`pairs` 的键悬浮为 `any`，数字分支为 `number`。改为有记录时才遍历，键分别为 `VM.FlowSubject` 和 `integer`。闭包创建和合并用例见 `test/vm/flow.lua`。
- `test/feature/hover/types.lua` 冷启动时曾在重复读取译文处报告可空字符串。字典值显式允许缺项，复用断言后的局部值，悬浮为 `string`。
- `script/luals.lua` 加载 `tools.locale` 时，Insiders 的首项为根目录的翻译整理脚本 `tools/locale.lua`，`ls.locale` 已为 `any`。独立 CLI 的首项为 `script/tools/locale.lua`，得到 `Locale.API`。在相同上层路径 `["?.lua", "?/init.lua"]` 下，仅将继承标记 `...` 放到项目路径末尾，就能使副本中的 `ls.locale.get` 恢复函数签名，首个定义为 `script/tools/locale.lua`。保留 `test/config/init.lua` 对函数的两次替换和恢复，恢复赋值仍是第二个定义。
- `test/project/require-path.lua` 加入客户端默认路径后，原先根目录同名文件排在首位。按配置项回退后，严格和宽松模式都按项目路径顺序查找，补全首项一致。Insiders 保留仓库原有 `.luarc.json`，`test/feature/hover/types.lua` 的 `ls.locale.get` 恢复参数签名和字符串返回值，首个定义为 `script/tools/locale.lua` 第 65 行。

## ZL1 类配置字典与列格式缓存（2026-12-23）

- 断言：`y3/tools/class.lua` 的 `getConfig` 接受字符串或宽泛表。表分支读取 `__name` 得到 any，合流后键仍为 `string | table`。配置字典的键声明为 string，返回处多出 nil。类工厂的声明基类为 `Class.Object`。
- 对照：对原文件与仅修改第 75 行参数类型的单文件副本执行 `luals check`，原文件 1 条返回不匹配。保留 string 分支、分别将表分支换成 `Class.Object`、`Class.Base` 或只有字符串字段 `__name` 的结构，均为 0 条。
- 对照：`y3/tools/serialization.lua` 的 `ColumnFormats` 在循环内填充。读取键为 7 个字符串的联合，结果包含 nil。原文件 3 条判空警告。只给缓存声明字符串索引、值含字符串字段 `spec` 与可空字符串整数槽位后，单文件检查 0 条。未改变循环或解码逻辑。
- 范围：见[新增警告分类](../../../../docs/diagnostic-history.md#zl1-表身份修复后的-14-条新增警告)。单文件对照未覆盖外部调用方。
- 两端同步后复查：`getConfig` 第 79 行的 `__name` 和第 91 行的键均为 string。两个解码分支的数字索引仍允许 nil，格式表本身不再含 nil。Insiders 只移除 8 条对应警告。
- 云端计时器单文件对照：原版 `timer.lua` 第 302 行报告 1 条 `type-need-check-nil`。在临时副本中改为直接遍历已摘下的队列，或只声明临时数组元素为 `CloudTimer`，均消除这 1 条。独立加载缺少宿主声明，三个副本均另有 13 条未定义全局警告。
- 客户端 `y3.proxy.new` 按第一个实参返回泛型 T，`anyGetter` 的返回类型为 any。`ui.lua` 第 47 行直接传入空表，`ui_prefab.lua` 第 41 行索引得到 nil。247 个 Lua 文件的副本只给 `M.comp_id` 加字符串到字符串的映射声明，检查结果 99 → 98，仅该处参数不匹配消失。
- 客户端原文件补注解后，`ui_prefab.lua` 第 41 行悬浮显示字符串映射。Insiders 问题面板仅移除该条警告，同会话全量诊断为 98 条 Warning 和 7 条 Hint。
- `develop/helper/attr.lua` 第 114 行的五个字符串字面量在第 117 行迭代时拓宽为 `string`。客户端副本只给 `attrTypes` 声明 `y3.Const.UnitAttrType[]`，98 → 97，仅第 121 行参数不匹配消失。把第二项改为 `基础加成X` 后，数组初始化处报告 `type-assign-mismatch`，指出第 2 项的实际值。

## 普通表与类的赋值相容性（2026-12-23）

- 断言：已有普通表与 shape 来源默认可以按字段满足普通表类。严格模式要求类身份，目标为 shape 时仍按字段检查。
- 证据：`test/feature/diagnostic/class-return.lua` 在两种模式下比较传参、数组写入、嵌套返回及首次登记。分步写入后，默认模式只接受已补齐且类型正确的那次传参。`test/feature/diagnostic/closed-table.lua` 对照同一张表的多次登记。
- 反例：无关普通类、泛型实参冲突、必填字段缺失、整数键字典缺少具名字段和普通表传给原生对象仍有诊断。`test/vm/type-compatibility.lua` 证明允许按字段赋值不会改变严格子类型关系。
- 代码：`script/feature/diagnostic/init.lua`、`script/vm/type.lua`、`script/vm/constructor-check.lua`。
- 状态：`Lua.type.strictClassCheck` 默认关闭。下文早期记录的类身份限制以当时的检查模式为准。

## 可用整数索引读取的宿主对象（2026-12-23）

- 断言：整数键必须能赋给类声明的索引键类型。泛型数组的元素可以来自继承的索引，迭代器返回的元素不含结束标志 `nil`。
- 证据：`test/feature/stdlib.lua` 检查六种运行时的生成声明、参数诊断与循环读点，另见 [ZL1 云端玩家序列](../../../../docs/diagnostic-history.md#zl1-云端玩家序列2026-12-23)。
- 反例：单个固定数字下标和字符串索引不足以支持任意整数键。以 `userdata` 为基础的类即使有整数索引，仍不能传给 `rawget`。
- 代码：`meta/template/basic.lua`、`script/vm/class-field.lua`、`script/vm/type.lua`、`script/vm/signature.lua`。
- 状态：仅 Lua 5.3 至 5.5 的标准库签名接受这类对象。

## 分支内整表传参（2026-12-24）

- 断言：同一函数内直接传递未注解且未重绑的局部表时，实参只使用该路径上可达的字段写入。
- 证据：`test/feature/diagnostic-vm.lua` 中，`27359c6f1` 报告五条参数不匹配，改后只保留提前传入、传给另一分支的接口、合流后缺少必填字段三条。方法调用和带括号的实参都覆盖。
- 反例：`test/feature/hover/flow.lua` 中，分支内只显示公共字段和当前分支已经写入的必填字段。合流以后两个分支各自新增的字段均为可选。
- 代码：`script/vm/flow.lua` 和 `script/vm/flow-append.lua` 在已有实参遍历中登记整表读点，复用字段写入分析。
- 状态：成立。

## 局部表作为调用实参（2026-12-23）

- `test/vm/function-context.lua` 核对唯一直接调用之前的新增、覆盖及调用后的写入。形参入口获得前两项，原本只读到构造器初值。
- `test/feature/diagnostic-vm.lua` 核对用实参提供代理字段，拼错字段仍然报告。未注解的空表传给可写数组形参后，常量与循环下标均允许未知元素。调用前、只读形参、未解析调用及显式清空保留判空。
- `test/vm/signature-writes.lua` 核对撤回追加注解后首个元素恢复为空。只凭一次传参就允许任意数字键会破坏此用例。

## 只读形参写入与签名展开（2026-12-22）

- 断言：只读形参的字段、动态键、方法、局部别名、闭包和 `@writes` 目标均报告 `type-assign-mismatch`。变参拆给多个局部变量时按返回位置匹配，只有第二个参数只读时只报告第二处写入。固定形参和变参的只读、延迟属性在悬浮第 2 级出现。
- 反例：新表、子表、遮蔽、传给未知函数、作为写入的值、只读与可写混合重载不报。只读字段与只读形参重叠时只报一次。普通签名不多出展开层级。
- 证据：`test/feature/diagnostic-vm.lua`、`test/feature/partial-signature.lua`、`test/feature/hover.lua`。
- 代码：`script/feature/diagnostic/readonly-parameter.lua`、`script/vm/signature-context.lua`、`script/vm/signature.lua`、`script/feature/hover/providers.lua`。

## 空表实参的只读属性（2026-12-22）

- 断言：未注解局部空表传给递归函数和变参闭包后，缺失字段不再报告。只读参数和声明精确写入的参数仍检查其他字段。跨文件去掉只读标记后缺失字段从 `nil` 变为 `any`，恢复标记后回到 `nil`。
- 反例：调用前、互斥分支、局部遮蔽、显式清空和带类型的记录保留警告。连续 65 次只读调用后仍警告，再传给可写形参时放宽。
- 证据：`test/feature/diagnostic-vm.lua`、`test/feature/partial-signature.lua`、`test/feature/stdlib.lua`、`test/vm/evaluation.lua`。
- 代码：`script/vm/flow-append.lua`、`script/vm/signature-context.lua`、`script/vm/field.lua`。

## 按名称登记的实例（2026-12-31）

- 断言：同名公开方法由登记表及字面量键区分类，链式调用得到 `string~` 或 `integer~`。局部变量在判空前显示 `(Page?)~`，判真后显示 `Page~`。工厂、继承和显式类绑定一致时仍能选中该类。
- 反例：没有后续用途、动态键、取名方法明确返回数字、私有类或方法、同名独立声明、重赋值和额外写入不据此猜测。编辑器查询前后诊断一致，按推测导航不增加跨对象引用或重命名位置。
- 证据：`test/feature/speculative-registry.lua`。
- 代码：`script/vm/speculative-registry.lua`、`script/vm/speculative-receiver.lua`、`script/vm/speculative-candidates.lua`。
- 状态：成立。

## 未定下标的元素提示（2026-12-31）

- 断言：用 `any` 形参的具名字段或其稳定局部副本按键读取已声明的数组和字典，元素提示为 `(Row?)~`。字段和方法分别提示 `integer~` 和 `string~`。替换和撤回外部声明后字段提示随之改变。悬浮、补全、签名和跳转前后都只报告独立的赋值错误，推测调用不参与方法改名。
- 反例：已知整数键保持 `Row`，明确不匹配的字符串键保持 `nil`。未知调用、捕获改写、重绑、跨函数读键、缺失字段名和多种容器的联合均不能由此取得成员结果。
- 证据：`test/feature/speculative-index.lua`。
- 代码：`script/vm/field.lua`、`script/vm/speculative-receiver.lua`。
- 状态：成立。

## 可空接收者的成员提示（2026-12-31）

- 断言：可空对象在判空前读取公开字段和调用方法分别得到 `string~`、`boolean~`。可选调用仍返回 `boolean | nil`，判空后恢复 `string`、`boolean`。普通局部读取的两条 `type-need-check-nil` 在悬浮、补全、签名与定义查询前后一致。
- 反例：只有空值、同时含假值或其他类、读取私有和缺失字段时不推测。修改父类方法的返回值后结果随之更新，移除声明后撤回。
- 传播：推测键、数组、元组、记录、字典和泛型类的投影保留 `~`。两种实参顺序下的相同确定候选均优先，固定的整数返回槽与迭代序号不受影响。空缓存按推测键读取仍为空值，判空填充后可读取实际元素。
- 证据：`test/feature/speculative-nullable.lua`。
- 代码：`script/vm/field.lua`、`script/vm/speculative-receiver.lua`、`script/vm/signature-binding.lua`。
- 状态：成立。

## 链式调用的首个返回值（2026-12-31）

- 断言：宽泛返回值上的唯一公开方法使本次调用得到 `Basket~`，方法结果显示 `string~`。另一次独立调用和点号读取仍为 `any`。联合中的 `false`、`nil` 和第二个返回值 `integer` 完整保留。
- 反例：确定的返回类仍按自己的方法求值。显式 `unknown`、无绑定的泛型和私有方法不提供推测。另一个文件增加同名方法后撤回结果，撤销声明后恢复。错误实参不因查询推测方法而新增类型诊断。
- 证据：`test/feature/speculative-chain.lua`。
- 代码：`script/vm/speculative-receiver.lua`、`script/vm/signature-context.lua`、`script/vm/signature-instance.lua`。
- 状态：成立。

## 外部回调签名与形参用法（2026-12-31）

- 断言：嵌套表、表实参、字段赋值与返回值中的回调，其形参在外部签名为 `any` 时通过方法得到 `Basket~`，沿公开字段的方法调用得到 `Account~`。确认目标表字段或外层返回值没有声明时也可推测。两个类都提供 `get` 时，独立读取 `serial` 能将候选缩小到继承该方法的 `Special~`。
- 反例：直接标注的 `any`、函数类型别名、具体的回调类型、`unknown`、冲突签名及未绑定泛型保留原结果。仅有字段读取、判型保护、重绑、显式转换和别名改写字段不能提供上述证据。悬浮、补全与定义跳转后，诊断不采用推测结果。
- 证据：`test/feature/speculative-member.lua`、`test/feature/diagnostic/speculative.lua`。
- 代码：`script/vm/constructor-callback.lua`、`script/vm/field-type.lua`、`script/vm/signature-context.lua`、`script/vm/speculative-use.lua`、`script/vm/speculative-candidates.lua`。
- 状态：成立。

## 从方法调用推测用户类（2026-12-22）

- 断言：未注解形参只调用 `getAbility`，唯一可见候选为 `Unit` 时，悬浮显示 `Unit~`。重复调用同一个方法保留结果。`Player` 也提供同名方法时，单方法读点回退为 `any`，同时调用 `getOwner` 的读点仍显示 `Unit~`。补全包含其他方法，参数提示保留声明的类型，方法返回的字符串显示为 `string~`。传入错误类型时，只有显式声明为 `Unit` 的对照函数报告 `type-param-mismatch`。
- 证据：`test/vm/speculative-class.lua`、`test/feature/diagnostic/speculative.lua`。
- 可选链：推测接收者的可空方法返回值经过可选索引后，求值和悬浮均显示 `integer[]~ | nil~`，显式声明接收者时为 `integer[] | nil`。只有后者继续索引时报告 `type-need-check-nil`。可选调用同样保留短路空值的标记。
- 反例：两个类同时匹配、私有方法、只有 `@field` 声明均不推测用户类。局部类所在文件得到 `Unit~`，其他文件得到 `any`，交换查询顺序结果不变。两个方法名各有 33 个写入点时放弃推测且未绑定额外来源文件。只有一个名字超限时仍能通过另一个名字找到符合的类。
- 代码：`script/vm/speculative-use.lua`、`script/vm/speculative-candidates.lua`、`script/vm/declaration-archive.lua`、`script/vm/vm.lua`、`script/vm/union.lua`、`script/vm/field.lua`、`script/vm/signature.lua`、`script/feature/hover/preview.lua`。
- 状态：成立。

## 未注解数组的推测空值（2026-12-24）

- `test/vm/speculative.lua` 中，循环给空表填入 42，之后按固定正整数或动态整数读取，结果为 `42 | nil~`。判空后两条路径分别为 `nil` 和 `42`。同一下标已经确定写入时只得到 42。
- 构造时显式给出的空槽和可达的空值写入保留 `nil`。已有确定值的字面量表不因循环更新而增加空值。非正整数、非整数和字符串字段不采用此规则。
- `test/feature/diagnostic/speculative.lua` 确认下标访问、传参和悬浮。已知的错误元素类型仍触发参数不匹配，条件删除后仍触发判空警告。
- 代码见 `script/vm/field.lua` 的 `evaluateRawField`，只处理读取时推断的缺失值。状态为成立。

## 推测类型与可空检查（2026-12-22）

- 断言：未注解形参仅通过方法名推测出基础类型时，方法补全与签名提示可用，回调形参和返回值带 `~`。单独的 `nil~` 不引起传参不匹配，已知的非空成员照常检查。显式判空后，空值分支恢复确定的 `nil`。
- 证据：`test/parser/cats.lua`、`test/vm/speculative.lua`、`test/feature/diagnostic/speculative.lua`、`test/feature/stdlib-text.lua`。
- Insiders 的 utility 会话中，`test/aes.lua` 第 7、8 行的 `s` 和 `b` 均显示 `string~`，第 8 行的转换返回 `integer | nil~`，原参数警告消失。
- 反例：显式注解和已有的共同实参类型优先。两个基础类型有同名方法时不猜。可达的明确空值写入恢复检查，已经退出的写入不参与合流。撤回方法声明后读点恢复 `any`。
- 代码：`script/vm/speculative.lua`、`script/vm/signature-context.lua`、`script/vm/union.lua`、`meta/template/tools-lua.lua`。
- 状态：成立。

## 推断数组的返回检查（2026-12-22）

- 断言：追加的记录构造式能够按数组元素的类检查字段。声明的返回元素类型与单次写入的联合有交集时保留不确定结果。
- 反例：记录的已知字段类型不符，或独立的两次追加中一次明确不符，仍报告返回值不匹配。取出的记录不能直接当作未声明的类实例赋值。
- 证据：`test/feature/diagnostic/class-return.lua`、`test/vm/nonempty-array.lua`。非空性仍在取走元素后失效。
- 代码：`script/vm/type.lua`、`script/vm/array-builder.lua`。
- 状态：成立。

## 表类构造与原生对象（2026-12-22）

- 证据：`test/feature/diagnostic/class-return.lua` 覆盖显式继承表的类及子类、表构造、首次登记、宽泛表和工厂返回。修改前将大数类显式标为表会在第 147、229、237 行报错，修改后原声明与显式继承表的副本均无警告。
- 反例：元数据中用于声明方法的空表不构成原生实例。`@type` 初始化、随后对同一变量赋表以及给原生类形参传表仍报错。星号结尾的别名与其目标类型相容。
- 实测：本机 lua-debug 的 Lua 5.1 至 5.5 和 LuaJIT 2.1 均将标准输出识别为 `userdata`。LuaJIT 的 FFI 命名空间、字符串缓冲区也是 `userdata`。缓冲区可作为 `put`、`putf` 格式参数和文件写入的数据，直接用于 `set` 和 `encode` 失败。见 `test/feature/stdlib.lua` 和 `test/feature/stdlib-io.lua`。
- 边界：LuaJIT 的函数原型是单个内部 `proto` 值。保留 `Lua.JITProto` 名字并用 `unknown` 表达其基础类型，不新增内核标签。跟踪编号使用整数别名。参见 [LuaJIT 的实现](https://github.com/LuaJIT/LuaJIT/blob/v2.1/src/lib_jit.c)与[缓冲区文档](https://luajit.org/ext_buffer.html)。

## 宽泛 userdata 与原生类

- 断言：显式 `userdata` 与从 `any` 收窄得到的 `userdata` 可赋给或传给以它为基础类型的类，包含沿父类继承的情形。
- 证据：`test/vm/type-compatibility.lua` 的 CurrentId 随父类变化重新判定。严格子类型判断仍为假。`test/feature/diagnostic/class-return.lua` 的 Object 接受宽泛来源。
- 反例：同一原生父类下的 Stream 不能传给 Object。普通类不接受宽泛 `userdata`，原生类仍不接受 `lightuserdata` 和普通表。
- 代码：`script/vm/type.lua`、`script/vm/class-identity.lua`。
- 状态：成立。见 [ZL1 容器复测](../../../../docs/diagnostic-history.md#zl1-的-python-容器)。

## 宽泛表与普通类（2026-12-22）

- 证据：`test/feature/diagnostic/class-return.lua` 中未注解参数在表判断前后均能赋给 Player。显式 table 和 any 收窄后的表也能传入或赋值。Item、已有记录和元组仍报告不匹配，宽泛表不能赋给整数派生类。
- 证据：`test/vm/type-compatibility.lua` 中宽泛表能赋给 Mutable，严格子类型结果为 false。数组和字典仍不能赋给 Mutable。
- 代码：`script/vm/type.lua` 在普通相容性检查中区分宽泛表与结构已知的表，不要求追踪宽泛表来自注解还是类型判断。

## 局部表首次赋给具体类（2026-12-22）

- 证据：`test/feature/diagnostic/class-return.lua` 覆盖先写字段再登记、部分字段、空表、无关字段、数字下标、覆盖写入和重复登记。显式 `shape` 的错误字段、泛型父类实参冲突、无关类、闭包、别名及重新赋值仍有诊断。传参检查未用掉首次赋值的宽限。
- 证据：`test/feature/diagnostic/closed-table.lua` 中同一局部表先写进整数键字典，再写进同类型元素的数组，只有第二次报告。两次使用 any 键时仍跳过。此结果更新下方 2026-12-19 的容器写入记录。
- 实测：utility 的 `class.lua` 第 138 行创建表，第 358 行登记。设置元表放在登记前后都能通过。副本将第 143 行的 `__name` 写成数字后，诊断范围指向数字，字段期望类型为 string。在登记前改用 `@cast` 的对照副本漏掉了同一错误。
- 代码：`script/vm/constructor-check.lua` 识别直接构造和声明归属，`script/vm/field.lua` 按读点汇总固定键及确定写入的位置，`script/vm/type.lua` 复用构造字段检查。首次赋值记录只属于本轮赋值诊断。

## 子类实现基类可选方法（2026-12-19）

- `f009d1a2c` 的 DM44 固定副本，`CBaseUnit.lua` 第 83 行将 `GetFirstCounterAttackTarget` 声明为可选函数，`CBaseUnit_Hero.lua` 第 479 行实现该方法。第 551 行的 `self` 悬浮为 `CBaseUnit_Hero`，方法却仍为 `function | nil`。
- 修复后独立 CLI 会话完成 1,170 份诊断。`CBaseUnit_Hero.lua` 第 551 行和 `AFKManager.lua` 第 1147 行的接收者均为 `CBaseUnit_Hero`，方法悬浮均为 `function`。`CBaseUnit.lua` 第 1144 行仍为 `function | nil`。逐项比对只少了前两处判空。
- `test/feature/diagnostic/nil-field.lua` 覆盖字段名可选、函数类型可空、隔代继承、兄弟类、条件定义、私有方法和清空。`test/vm/narrowing.lua` 跨文件撤回子类实现后重新可空，子类方法返回的 `string | nil` 未被收窄。代码见 `script/vm/class-field.lua` 和 `script/vm/class-overload.lua`。

## 记录字段里的别名（2026-12-19）

- `test/feature/diagnostic/closed-table.lua` 中，options 字段引用带 `never` 兜底的别名。修复前，直接构造的额外键、已有表中的额外键、可选字段中的错误值、传参和返回值共五处均未报告。修复后，赋值分别定位到 typo、saved 和错误的字符串，传参和返回值指向内层错误值。合法值和省略可选字段均通过。联合别名作为目标和来源时也能报告不匹配。
- `test/vm/type-compatibility.lua` 覆盖二叉递归记录、子节点改变泛型实参、循环别名、重复比较和写访问器。相同的递归记录相容，递归字段之后的非递归字段冲突以及子节点实参不相容均能检出。相互引用且无实际定义的两个别名保持未确定。
- `script/vm/type.lua` 的字段比较和访问器反向比较经 compareTypes 展开别名。递归路径记录展开前的来源、目标和严格模式，退出时移除当前类型对。嵌套别名展开和联合分支共用每次比较的步数限制。此前的嵌套别名漏报已修复。

## 赋值诊断的值和键范围（2026-12-19）

- 证据：`test/feature/diagnostic/closed-table.lua` 按起止位置截取源码。数组、字典、记录、类字段上的容器和多重赋值都指向各自的右值。局部普通表写入有类约束的数组和字典时均标在 entry 上。直接构造和后续写入的禁止键定位到键名或方括号内的表达式，多个禁止键选择源码中的首个。相同表中已声明字段的错误定位到值。
- 证据：`test/feature/diagnostic-vm.lua` 覆盖变量声明与重赋值、函数表达式、访问器、只读字段、嵌套值、元组和不确定的联合分支。`test/feature/diagnostic/compatibility.lua` 校验旧诊断码的等级和抑制配置，未被抑制的诊断范围为右侧数字。
- 反例：在 `2b130e34d` 的原版引擎和本轮引擎中，外层 options 字段引用别名，别名包含可选的整数 timeout 和任意键 never 兜底时，直接构造内层表并写入额外键 typo 没有诊断。把别名替换为相同的内联记录后，原版标在内层表，本轮标在 typo。前一种写法的漏报仍待核对。

## 已有普通表写入有类约束的容器（2026-12-19）

- 证据：`test/feature/diagnostic/closed-table.lua` 中同一个局部普通表写进整数键字典与数组，目标元素均为未标记 shape 的命名类。整数键产生两处不匹配；改为 any 键时均跳过。直接使用字段相容的表构造式时均通过。
- 实测：DM44 原工程的 Insiders 会话中 `SummonSkinSystem.lua` 第 625 行的 `newUnitId` 悬浮为 any，`entries` 为整数键字典，下一行 `orderedEntries` 为同一元素类型的数组。固定副本对应第 626、627 行。两个容器的检查须在相同键类型下比较。
- 代码：`script/vm/field.lua` 的 `declaredEntry` 仅对能确定命中的键提供写入类型。保留现有规则。

## 普通记录与公开结构（2026-12-19）

- 证据：`test/vm/type-compatibility.lua` 和 `test/feature/diagnostic/closed-table.lua` 交叉验证字段可选、显式可空及包含 nil 的联合。三种声明均接受省略和显式 nil，仍报告其他必填项缺失和非空错误类型。仅声明 any 的字段不自动可选。
- 证据：同一组测试中，普通公开方法及继承方法能满足记录和 shape；私有方法、非公开声明、错误签名和已有的可选成员类型冲突不能通过。读取与写入的可见性分别检查。
- 实测：DM44 清理副本的独立 stdio LSP 按相同 1170 份报告比较。警告从 46 降到 41，消失的 5 条参数诊断分别是 ElkTowerTracker 一处、Debug 三处和 EvilsoulPopupUI 第 97 行的 self。该行的另一实参仍单独检查。
- 代码：`script/vm/annotation.lua`、`script/vm/class-field.lua`、`script/vm/type.lua`。按目标成员查询来源，并在同一轮比较内复用单个成员。非 shape 命名类间的继承约束不变。

## 连续访问中的可空接收者（2026-12-19）

- 证据：`a8122ebcf` 的本仓 stdio LSP。记录形参的字段 item 可选，值为有整数字段 id 的 Item。悬浮 `o.item` 得到 `Item | nil`。直接返回 `o.item.id` 无诊断，先保存 `local item = o.item` 再返回 `item.id` 则在 item 上报告 `type-need-check-nil`。换成类的可选字段、元素可空的数组和字典、显式返回 `Item?` 的调用结果也有相同差异。
- 对照：同一方法中把声明为 Item 的普通字段清空，随后保存到局部变量，隐式 self 上的读取悬浮为 `nil`，普通 Owner 形参上的读取仍为 Item。重新写入 Item 后两者均为 Item。DM44 的 `y3/ui_framework/base/BasePanel.lua` 第 238、243 行在销毁时主动清空非空字段，清空本身与随后访问须分开核对。
- 代码：`script/feature/diagnostic/providers/need-check-nil.lua` 只检查具有局部绑定的直接读取。旧基线 `688e8c889` 的同名提供器也限定局部变量。`test/feature/diagnostic-vm.lua` 的既有局部判空回归不能证明连续访问受到检查。
- 状态：已复现。字段读值和诊断覆盖范围是两个独立问题，尚未扩大诊断范围。
- 后续验证：`test/feature/diagnostic/nil-field.lua` 覆盖局部根、隐式 self、固定数字和字符串键、点号及冒号调用、判空、重绑、调用失效和可选链。`test/feature/diagnostic-vm.lua` 区分闭包内对可变方法重新判空与仅在回调注册前检查。流图登记以局部为接收者的普通方法读取，方法可以消费点号判空的事实。
- 首次扩大后实测：同一 DM44 清理副本的 757 条判空警告中，363 处 `self.m_rootUI` 悬浮为 `UI | nil | any`，68 处 `self._cfg` 为 `table | nil`。UIBase 初始化分支调用声明返回 UI? 的方法，另一分支使用无注解形参。CBaseUnit 直接把 _cfg 声明为 table?。显式的 nil 与仅有 any 分开处理。

## 显式表类型的写入检查（2026-12-19）

- 证据：`a8122ebcf` 的本仓 stdio LSP。分别把局部变量、函数参数和类的 entries 字段声明为 `integer[]`、`table<integer, integer>` 或 `table<string, integer>`。在类型相符的固定下标和参数下标写入字符串，均未得到 `type-assign-mismatch`。向记录 `{ x: integer }` 的 x 写入字符串同样漏报。
- 对照：类上显式声明的整数成员及带 `[any]: never` 兜底记录中的具名整数成员都能报告字符串写入。类的普通整数成员直接清空未报错。字典元素声明为 Entry 时，整个元素写成数字未报错，先读取元素再把其中的整数字段写成字符串会报错。
- 代码：`script/vm/field.lua` 的 `getFieldExpectedValue` 在通用路径返回期望值和完成状态。`script/feature/diagnostic/providers/assign-type-mismatch.lua` 对没有独立目标注解的字段仅在只读或返回了写入方向的分支检查。
- 状态：未满足（open）。数组、字典和普通记录的明确非空值类型不匹配未报告。清空和动态键的边界需单独核对。
- 后续验证：`test/feature/diagnostic/closed-table.lua` 覆盖数组、字典、记录、类字段上的容器、已声明的局部变量和不确定键。对相容键的错误写入从 0 条恢复到预期的 9 条。连续删除、动态与倒序清空、可空元素和字典删除均未报警。将整数或空值写进整数容器合法，字符串或空值仍报告字符串分支。

## 记录的额外键与诊断严格度（2026-12-15）

- 普通记录显式声明任意键的 `never` 兜底时，已声明的字段按自身类型检查，确定存在的额外键不能传给该记录。普通开放表不据此推定出额外键，删除额外键不会报告写入错误。
- `test/feature/diagnostic/closed-table.lua` 覆盖点号与固定下标、直接构造和已保存的表、传参、返回值，以及同一文件打开、关闭、再打开数字宽限后的参数悬浮。弱联合与弱空值分别验证。
- `script/vm/type.lua` 的 `canAssign` 接收当前文件的比较设置。诊断不改写签名或缓存中的字段类型。以上用例通过。

## 合并类的递归结构比较（2026-12-12）

- 断言：同一 VM 同一代的非泛型类按有序声明列表识别递归回边，不能仅按类名判断。回边之外的字段仍须逐项检查。同一文件的单轮参数类型诊断可复用完整展开的非泛型类字段，泛型实例保留独立身份。每次比较结束都要清理递归标记，不复用上一次的兼容性结论。
- 证据：`test/vm/type-compatibility.lua` 的 RecursiveRecord 分两份快照声明，回调参数递归引用自身，另一处声明的字段类型一致时通过、冲突时拒绝。复用同一比较上下文依次检查相符、冲突、相符的实参，结果为真、假、真。项目内的 VM.Graph 分布在 ast.lua 和 binding-diagnostics.lua。
- 代码：`script/vm/type.lua` 的 comparisonKey 与 comparisonFields。供字段查找使用的声明位置索引按 AST 快照弱缓存，保留可见性和重载顺序，见 `script/vm/class-field.lua`。
- 状态：成立。只在顶层缓存同类转换成功结果的实验未改善耗时，未保留。

## 可选形参接受显式 nil

- 断言：名字带 `?` 的形参接受显式 `nil` 及与声明类型相容的可空联合；不接受与声明不相容的非 `nil` 实参，必填形参的检查不变。
- 证据：`test/feature/diagnostic-vm.lua` 的可选 `string` 形参回归；改前 4 条、改后恰为 2 条预期诊断。当前项目只切换此修复的对照为 2012 → 1405 条。
- 代码：`script/feature/diagnostic/providers/param-type-mismatch.lua` 按签名槽的 `optional` 标记接受 `nil`，联合仍按原有逐成员规则检查。
- 状态：成立（2026-12-11）。

2026-12-11 补充：可空联合通过别名传入时也遵守这一规则。整值未被接受时，先展开实参别名，再检查各联合成员。`test/feature/diagnostic-vm.lua` 验证 `string | nil` 的别名不报，`integer | nil` 的别名仍在实参位置报错。

## 递归类函数字段的比较终止

- 断言：递归类通过函数参数再次引用自身时，参数诊断能够完成，不因重建签名无限展开。
- 证据：`test/feature/diagnostic-vm.lua` 的递归类参数回归；真实工作区诊断完整运行通过。
- 代码：`script/vm/type.lua` 与 `script/vm/signature-overload.lua` 共用比较访问集与深度，单一非泛型类按声明身份识别循环。
- 状态：成立（2026-12-11）；全量启用测试通过，不代表工作区所有类型诊断均已准确。

## 冒号调用按声明形式映射接收者参数

- 断言：冒号调用的显式实参不含接收者；若函数由点号字段声明，签名首参是显式接收者，诊断实参需偏移一位。若声明本身使用冒号语法，签名不含隐式接收者，实参索引不偏移。
- 证据：`test/feature/diagnostic-vm.lua` 覆盖点号声明后冒号调用的接收者/第二参宽窄对照、参数足够、缺少或多余实参；同文件已有冒号声明带显式 `self` 的反例，偏移必须保留原位。
- 代码：`script/feature/diagnostic/signature-info.lua` 按签名函数节点的声明形式映射槽位，并按 AST 快照缓存；参数类型、缺参及多参检查共用结果。
- 状态：成立（2026-12-11）；当前项目 `missing-parameter` 168 → 0，精确范围回归仍报告真实缺参。

## 安全操作无需单独判空

- 断言：安全字段、下标、方法和函数调用的接收者或被调用值允许为 `nil`。普通字段读取仍报告同一可空值。
- 证据：`test/feature/diagnostic-vm.lua`；修前五条，修后只保留普通字段读取上的一条。
- 代码：`script/feature/diagnostic/providers/need-check-nil.lua` 仅检查普通操作节点。
- 状态：成立（2026-12-11）。

## 实参检查保留泛型变参约束与完整布尔覆盖

- 断言：普通泛型变参按类型约束检查，而不是按泛型名字当作名义类型比较。整值不匹配时，布尔实参的真假两值均须有重载接受；标准库 `assert` 的约束使用 `truly`。
- 证据：`test/feature/diagnostic-vm.lua` 验证数字变参通过、字符串仍报错；`test/feature/diagnostic/deprecated-meta.lua` 验证标准库生成签名接受可空字符串和布尔值。
- 代码：`script/vm/signature.lua` 共享固定/变参槽查询；`script/feature/diagnostic/providers/param-type-mismatch.lua` 在别名展开后检查联合及布尔成员。
- 状态：成立（2026-12-11）。

## VM 的数字转换与类型包含

- 断言：`number`、`float` 和整数值字面量能转到 `integer`，非整数值字面量不能；类型包含关系仍区分 `number` 与 `integer`，交集、索引宽窄和重载保留原有规则。数组及整数索引表可用动态数字键读取，不因越界补 `nil`。
- 证据：`test/vm/type-compatibility.lua`、`test/vm/evaluation.lua`；`test/feature/diagnostic-vm.lua` 验证 `tonumber(v) or 0` 可传给 `boolean|integer|nil` 参数且不报告。修改前 `number` 转 `integer` 为 false，动态 `number` 读取数组未完成。
- 代码：`script/vm/type.lua` 分别判断转换与类型包含；`script/vm/annotation.lua`、`script/vm/signature.lua` 和 `script/vm/signature-overload.lua` 使用包含关系；`script/vm/field.lua` 处理数组与索引字段读取。
- 状态：成立。目标工程语义诊断入口未恢复，基线不可测。

## 联合别名差集（2026-12-22）

- 断言：别名包含空值、假值、字符串和表时，减去空值保留假值。嵌套泛型别名与普通成员联合后可继续求差，全部移除返回 `never`。
- 反例：没有成员被移除时保留原别名。解码回调排除空值不影响解码函数本身的可空返回值。
- 证据：`test/vm/type-compatibility.lua`、`test/feature/type-guard.lua`。utility 序列化测试第 454 和 476 行的 `v` 为 `number | string | boolean | table`。
- 代码：`script/vm/annotation.lua`。

## 类型差集按包含关系移除成员

- 断言：`float - integer` 保守保留 `float`；`(number | string) - number` 保留 `string`。
- 证据：`test/vm/type-compatibility.lua`。改用严格包含关系前，浮点反例得到 `never`。
- 代码：`script/vm/annotation.lua` 的 `cat-subtract` 分支调用 `ls.vm.isSubtype`。
- 状态：成立。

## 动态值真值收窄后的赋值相容性

- 断言：从 `any` 或 `unknown` 收窄得到的 `truly` 保留其动态来源的赋值相容性，但不能转为纯 `nil` 或 `false`；不改变严格子类型关系，不放宽显式 `truly`，也不跳过联合中的其他成员。
- 证据：`test/vm/type-compatibility.lua` 的正反例、`test/feature/diagnostic-vm.lua` 的动态局部守卫与显式 `truly` 参数对照。
- 代码：`script/vm/flow.lua` 记录真值来源，`script/vm/type.lua` 保留成员来源并按原类型规则检查相容性。
- 状态：成立。

## T1 `X | any` 等价于 any（三条类型检查必须同规则）

- 断言：实参 / 返回值 / 被赋值表达式的类型里**含 `any` 成员**（或本身是 `any`）时，
  assign / param / return 三条检查 SHALL 一律宽松放行；判定 SHALL 是同一份实现。
- 依据（本仓库自己的语义）：`any` 是赋值的顶类型，`X | any` 语义上就是 `any`；
  仓库在 assign 检查里早已这么定（见下「代码」的既有注释）。
- 证据：
  - `test/feature/diagnostic-vm.lua` 中 `AnyMemberNode` / `NoAnyMemberNode` 参数对照（含 `any` 的整数索引值传给 `string` 不报，对照组精确标记实参）
  - `test/feature/diagnostic-vm.lua` 中 `AnyMemberNode` / `NoAnyMemberNode` 返回值对照（含 `any` 不报、不含 `any` 报）
  - 最小复现（发现时的对照实验）：同一 `Node|any` 字段 —— **赋给** `string` 不报、
    **传给** `string` 参数报 ⇒ 引擎内部不一致
- 代码：`script/feature/diagnostic/define.lua` 的 `hasAnyMember`（唯一实现）；
  `assign-type-mismatch.lua`（原规则，现改用共享实现）、`param-type-mismatch.lua` 的 `canAssign`、
  `return-type-mismatch.lua` 的返回值循环各调用一次
- 数字：目标工程 **154 → 130（移除 24 / 新增 0）**；其中分步为
  **仅 param 放宽 154 → 133（移除 21）**、再加 **return 154 → 130（移除 24）**
  （24 里含上一轮 F2 依赖边的 5 条：`compile.lua:3365(x2)/3375/3411/3417`）
- 试过但未采用：
  - 把 `Runtime` 的 `ANY.truthy` preset 从 `TRUTHY` 改成 `ANY`：只改消息文字
    （`parser.object | truthy` → `parser.object | any`），**误报仍在**（拦路成员是具体类），
    且属全局语义改动 ⇒ 回退
  - union 生成时吸收 `any`（`T|any` → `any`）：语义等价但影响 narrowing / 展示 / 缓存，未实测
  - 在 `Union.__getter.truthy/falsy` 里让 `any`/`unknown` 成员保持自身（想连「守卫后」的读取一起修）：
    实测 **154 → 129（移除 32 / 新增 7）**，新增的 7 条全是目标工程 `script/json-edit.lua` 的
    `t.v[k]` 一族 `need-check-nil` —— 保留 `any` 会让它**含 nil**，破坏「守卫已排除 nil」这条收窄，
    净变差 ⇒ 回退
- 已知未覆盖（下一步入口）：**联合里的 `any` 成员经过真值/假值收窄后**会被换成 `truthy`/`falsy` 标记
  （`X | any` → `X | truthy`），此时 `hasAnyMember` 判不出来、检查照旧报。
  要覆盖它得让「收窄保留宽松成员」且**不把 nil 放回来**（例如收窄结果取 `truthy` 的成员集合、
  但把 `any` 换成一个"非 nil 的未知"类型），目前没有这样的类型 ⇒ 留给后续轮次。
- 状态：成立（2026-10-08，change `any-member-relaxation`；未覆盖场景见上）

## T2 目标工程 `param-type-mismatch` 88 条的家族分诊

分诊时点：`tmp/scan-154.txt`（改前基线）。按消息形状分组：

| 家族（实参类型） | 条数 | 判定 |
| --- | --- | --- |
| 含 `any` 成员（`any \| nil`、`parser.object \| any`、`parser.object \| truthy` 等） | 16 | **引擎不一致** ⇒ 本轮按 T1 放宽后消失 |
| `parser.object[] \| parser.object`（`extends` 一族） | 21 | **目标侧注解**（已清，见 T3） |
| 裸 `parser.object` / `parser.object \| nil` / `parser.object[]` | 约 20 | 目标侧注解偏松：`parser.object` 声明了 `---@field node parser.object`、`---@field [integer] parser.object\|any` 这类「一把抓」类型，调用点直接当具体类型用；按目标自己的注解判定**成立**，不硬改引擎迎合 |
| `uri \| nil` / `false \| uri \| nil` | 约 9 | 目标侧：`furi.decode(scp.uri)` 前未判空（`files.lua:948` 一族） |
| 其它（`{ [string]: vm.node } \| nil`、`op.*` 怪物类型等） | 约 24 | 逐条看；多数是目标侧注解与实际推断不一致（含 operator 类型参与推断） |

- 状态：T1 那一族已落地；其余家族的判定与「不硬改引擎迎合目标侧注解」的结论记在此处（2026-10-08）。
- 后续入口（若继续清）：T3 之外，`uri | nil`（约 9 条）、`parser.object` 一把抓（约 20 条）。

## T3 目标侧 `extends` 一族（21 条）：声明改成单节点 + 三处内联 cast

- 背景：`parser.object` 的 `extends` 字段在目标工程里被声明成 `parser.object[]|parser.object`
  （`script/parser/guide.lua`），于是所有「把 `X.extends` 当单个节点用」的调用点都按**联合**判：
  `vm.compileNode(X.extends)`、`containsGenericName(field.extends)`、`vm.getGeneric(set.extends)` 等，
  共 21 条 `param-type-mismatch` / `assign-type-mismatch`。
- 语义核查（目标工程自己的代码）：`extends` 只在 `doc.class`（类继承名单）里被当**列表**
  （`luadoc.lua` 的 `result.extends[#result.extends+1] = extend`）；其余（`doc.alias` / `doc.type.field` /
  `doc.type.function` 的 arg / `@operator`）都是**单个类型节点**，目标自己在 `vm/operator.lua` 也有
  「`extends` 运行时均为单个类型节点」的注释。列表消费方用 `ipairs(set.extends)`，而 `parser.object`
  本身声明了 `---@field [integer] parser.object|any`，索引/遍历不受影响。
- 实验（1 行声明改法）：
  - 改 `parser.object`（单节点）⇒ 移除 21 / **新增 1**（`compiler.lua:346` 的返回表字面量：
    `extends = vm.cloneObject(...)` 产出 `vm.object`（含 `vm.generic`），装不进 `parser.object` 字段）
  - 改 `vm.object`（别名 `parser.object|vm.generic`）⇒ **移除 18 / 新增 0** ⇒ 采用
- 落地（目标工程，3 文件 6 行）：
  - `script/parser/guide.lua`：`---@field extends parser.object[]|parser.object` → `vm.object`
  - `script/vm/compiler.lua`（2 处）+ `script/vm/sign.lua`（1 处）：`X.extends--[[@as parser.object]]`
    —— 内联 cast 是**注释**，零运行时影响；目标工程自己也在用这个惯用法（`core/completion/completion.lua`）
- 数字：目标工程 **130 → 109（移除 21 / 新增 0）**；基线存 `tmp/scan-109.txt`
- 状态：成立（2026-10-08）

## T4 目标侧 `uri | nil` 一族（9 条）：folder 作用域用子类给出必有的 uri

- 背景：`script/workspace/scope.lua` 的 `---@field uri? uri` 是给 override / fallback 作用域用的
  （它们确实没有 uri），但 `scope.folders` / `workspace.folders` 里全是 **folder** 作用域
  （只有 `scope.createFolder` 会建、且必然设 uri）⇒ `for _, scp in ipairs(scope.folders)` 里
  `scp.uri` 一律带 nil，9 条 `param-type-mismatch`（`furi.decode(scp.uri)` / `ws.isReady(scp.uri)` 一族）。
- 落地（目标工程 2 文件 12 行）：
  - 新增 `---@class scope.folder: scope` + `---@field uri uri`（注释写明只有 override/fallback 没有 uri）
  - `m.folders`（含 `workspace.m.folders`）改 `scope.folder[]`；`createFolder` 返回 `scope.folder`
    （函数尾 `return scope--[[@as scope.folder]]` —— 内联 cast 对 **return** 检查有效）
  - 顺带修正两处被暴露出来的注解不符（都零运行影响）：`scope._links` 声明 `table<uri, boolean>`
    → `table<uri, true>`（实际只写 `true`/nil）；`mt:eachLink` 的返回 `fun(): uri` → `next` 的真实形状
    `fun(t: table<uri, true>, i?: uri): uri?`（该方法在目标里没有调用方）
- 实验数字（逐步）：只加子类 ⇒ 109 → 106（移除 6 / **新增 3**：`createScope 'folder'` 赋值与两处注解不符）
  ⇒ 补掉那 3 条后 **109 → 103（移除 6 / 新增 0）**，基线存 `tmp/scan-104.txt`（内容即 103 条）
- 残留（**属引擎侧，另轮**）：5 条全是 F4「值位置 `and`/`or` 的右操作数拿不到左侧收窄」——
  `libUri and furi.decode(libUri)`、`uri and ('%08x'):format(...)`、`A and B` 形式；
  修法方向见 `narrowing.md` F4（把左侧真值收窄传给右操作数）。
- 状态：成立（2026-10-08）

## T5 数组传递给整数索引泛型表不得因目标包装被拒绝

- 断言：T[] 到 table<integer, V> 应遵循解析后结构表的元素兼容规则；元素不兼容仍失败。
- 语义依据：本仓库 T[] 等价整数索引表；目标 utility.lua:713 的 any[] 调用 revertMap(table<K,V>) 合法。
- 旧引擎证据（Git `e9e6ab8fc`）：test/feature/diagnostic/param-type-mismatch.lua 首 3 例（any[] 兼容、number[] → string 值失败、非整数键域失败）；test/node/cast_table.lua（裸整数索引结构正负向）；test/node/call.lua（泛型别名目标正负向）。
- 根因：Array 到裸 Table 已可转换；泛型实例 Node.Call 只有 onCanCast，没有目标侧 onCanBeCast，结构转换链未展开目标。
- 代码：script/node/call.lua 的 onCanBeCast，复杂实例委托 other:canCast(self.value)，非复杂未定义类型不新增放宽。
- 数字：98 → 97（移除 utility.lua:713 一条 / 新增 0）；全量 --test 绿、求值溢出 0。
- 试过未采用：无失败实现方案；不改 Array 或 Table 转换、不在 provider 特判、不修改目标注解。
- 状态：成立（2026-10-10，change array-index-table-cast）

## T6 新 VM 诊断只对封闭结构与可判定比较报告类型问题

### 固定字符串下标（2027-01-02）

- 复现：#1964 在 `2b22bbc78` 中，类、精确类、记录、普通表上点号缺失访问报告 `type-undefined-field`，同名字符串下标未报告。两种写入均能触发 `type-inject-field`。
- 断言：`test/feature/diagnostic-vm.lua` 按字符串字面量的完整范围核对诊断，含括号、长字符串、转义、嵌套字段和非标识符键。`test/feature/diagnostic/version.lua` 核对内置库版本提示与保护条件。
- 反例：动态键、数值和布尔下标、可选访问、已有字段、字符串字典、同路径默认值、稍后定义的全局方法均不新增诊断。
- 代码：`script/vm/field.lua`、`script/feature/diagnostic/providers/undefined-field.lua`。

### 初版对照（2026-12-05）

- 断言：`undefined-field` 对类（`abstract.classes`）、注解记录（`abstract.fields`）以及普通表值的具名字段读取都检查，三者均以 `getFieldStatus` 为 `missing` 才报；`---@param t table`、`table<string, integer>` 一类注解表、动态键写入、非表基值、普通表上的方法读取与方括号键读取仍按不可判定跳过。`need-check-nil` 对读点值显式包含 `nil` 成员时报告；`any` 不算（2026-12-06 用户确认继续保持此规则），无类型且无初始化的局部按 flow 求得 `nil` 并报告；无初始来源且值未能判定的形参、变参和循环变量不视为 `nil`。`assign-type-mismatch` 只比较声明了 `---@type`/`---@class` 的目标，实际值为 `nil` 或求值未完成时跳过；`param-type-mismatch` 比较实参值与签名槽位期望类型，重载任一接受即通过，变参槽位复用末位条目；`return-type-mismatch` 跳过调用与 `...` 返回表达式。所有比较使用 `ls.vm.canCast`，无法判定（返回 `nil`）时不报告。
- 证据：`test/feature/diagnostic-vm.lua`（普通表：字面量命中 `t.foo` 不报、缺失 `t.bar`／空字面量／`timeout` 拼错 `timout`／函数返回表／数组字面量／经别名读取／写 `bar` 后读 `baz`／全局表／嵌套 `t.a.c` 与 `t.zz.a`／读点早于写入均报且带 `<?...?>` 范围标记；`t.bar = 1` 后读取、条件写入、`---@param t table`、`t[k] = 1`、`t:m()`、`t['bar']`、`table<string, integer>` 均不报；`t.a, t.b = 1` 时 `t.b` 报；类字段命中/缺失、显式 nil 与 `any` 对照（包括 any 接收者读取不报告）、无类型未初始化局部的精确接收者范围回归，以及赋值与参数/返回的不匹配与兼容）。
- 代码：`script/feature/diagnostic/providers/undefined-field.lua`、`need-check-nil.lua`、`assign-type-mismatch.lua`、`param-type-mismatch.lua`、`return-type-mismatch.lua`；槽位期望类型见 `signature-info.lua` 的 `expectedOf`。`undefined-field` 的写入目标排除按 `assign` 目标序列与函数声明目标收集，`isCheckable` 按 `kind == 'field'` 区分字段与方法，普通表分支只接受无元表的裸表值。
- 边界：普通表值与类值对已知基础标量类型可判定不相容；类值到 `function` 目标仍可能返回未判定。具名记录结构比较见 T17。普通表的跨函数字段写入（`local function g() t.bar = 1 end; g(); print(t.bar)`）VM 仍视为缺失，属已知限制，用例未固化。
- 状态：成立（2026-12-05；普通表与类值的基础类型比较由 `test/vm/type-compatibility.lua` 和 `test/feature/diagnostic-vm.lua` 验证；跨函数写入限制见边界）。D3 判空规则于 2026-12-06 更新并通过 `feature.diagnostic-vm`。

## T7 `need-check-nil` 按局部变量的读取位置判断

- 断言：可空形参通过提前返回的判空守卫后，第一次点号读取不报；显式重新赋 `nil` 后，第二次点号读取报告一次，范围覆盖接收者。无类型且无初始化的局部在读点求得 `nil` 时也报告；无初始来源且不能判定求值的形参、变参和循环变量不能误当作 `nil`。
- 证据：`test/feature/diagnostic-vm.lua` 的可空记录形参对照及无类型未初始化局部回归。
- 代码：`script/feature/diagnostic/providers/need-check-nil.lua` 消费 `VM:evaluate` 的读点值，并排除无初始来源且无法判定的参数和循环变量；`script/vm/semantic.lua` 在读点应用流分析结果。
- 状态：成立（2026-12-06）；更新 provider 处理 flow 已求得的局部 `nil`，通过 `feature.diagnostic-vm` 与 `tools.facts`，未跑外部基线。

## T8 普通下标与短路守卫的判空诊断

- 断言：普通下标与点号共享 `field` 节点；可空数组形参直接取下标时报，提前返回守卫后不报。简单 `and` 与判空 `or` 的右侧点号访问不报；以 `not` 检查可空记录的守卫也适用，`or` 右侧与提前退出后的字段读取均不报。
- 证据：`test/feature/diagnostic-vm.lua` 的五条回归。另曾实测把提前返回换成分支内给可空数组形参赋非空默认值，合流读取仍误报一条；修复见 T9。
- 代码：`script/parser/expression.lua` 的 `fieldAccess` 为普通下标生成 `field`；`script/vm/semantic.lua` 的 `evaluateInitializer` 优先读取形参类型，早于 `graph.valueReads` 的合流路径。
- 状态：五条回归通过（2026-12-03）；真值守卫用例只验证读取位置，不依赖闭包写入传播。

## T9 判空分支写入非空默认值

- 断言：可空数组形参用表字面量补默认值后，合流下标读取不报；可空右值仍报。布尔形参赋 `false` 也能排除 `nil`，但之后用可空值覆盖会撤销该事实。
- 证据：`test/feature/diagnostic-vm.lua`、`test/vm/narrowing.lua`。修改前表字面量默认值用例误报一条。
- 代码：`script/vm/flow.lua` 为普通赋值中语法可证非空的右值建立新事实，沿可达边合流；诊断 provider 不变。
- 状态：成立（2026-12-03）；未跑外部基线。

## T10 判空守卫后的分支与闭包读取

- 断言：提前返回守卫后的同类型 `@cast`、连续条件提前返回后的字段读取，以及闭包内对可空外层局部进行判空后的字段读取或方法调用，均不报 `need-check-nil`。
- 证据：`test/feature/diagnostic-vm.lua` 的四条回归。
- 代码：`script/feature/diagnostic/providers/need-check-nil.lua` 读取 VM 已收窄的接收者类型。
- 状态：成立（2026-12-03）；仅迁测试，未跑外部基线。

## T11 动态键删除与多返回值判空

- 断言：给非空表的动态键写 `nil`，随后读取该键不报接收者可空；仅判定同一次调用的另一个返回值，不会消除对可空接收者的告警。对接收者本身判空后，再判断另一返回值不会让告警重新出现。
- 证据：`test/feature/diagnostic-vm.lua` 的动态键删除与多返回值正反用例。
- 状态：成立（2026-12-03）；仅迁测试，未跑外部基线。

## T12 比较分支与泛型迭代器的判空诊断

- 断言：字符串解析循环在 `>` 比较分支与循环退出后不产生伪 `need-check-nil`；泛型 `for-in` 迭代器从 `V[]` 形参返回元素 `V` 时，具名字段读取不应因循环变量误含 `nil` 而报告判空。
- 证据：`test/feature/diagnostic-vm.lua` 的比较条件循环与泛型迭代器两条例子。
- 旧引擎证据（Git `e9e6ab8fc`）：`test/feature/diagnostic/need-check-nil.lua` 中启用的同形用例。
- 代码：`script/vm/semantic.lua` 的循环变量求值消费 `VM.Graph.loopVariables` 与迭代器返回槽；`script/feature/diagnostic/providers/need-check-nil.lua` 仅在读点值显式包含 `nil` 时报告。
- 边界：旧文件中 `if false then` 下的行尾探针不属于当前启用回归；闭包写入与闭包内判空是不同能力，本事实不证明闭包赋值传播。
- 状态：成立（2026-12-03）；仅迁移两条测试，诊断套件和全量测试通过，未跑外部基线。

## T13 数值循环变量与整数索引求值

- 2026-12-18 补充：本机 Lua 5.3、5.4、5.5 以 1 起步、上界 2.5、默认步长时，运行时 `math.type` 均为 `integer`。Lua 5.4 的浮点初值或浮点步长得到 `float`。此三版仅按初值和步长判断整数循环。旧版继续检查上界。见 `test/vm/evaluation.lua` 的分版本与未知步长用例，以及 `test/feature/diagnostic-vm.lua` 的正向、反向和浮点步长实参检查。

- 断言：数值 `for` 的控制表达式均为整数时，循环变量求值为 `integer`；因此 `for i = 1, #list` 中读取注解数组 `T[]` 的 `list[i]` 得到 `T`，不应因循环变量缺少 VM 值而误报 `need-check-nil`。整数键读取固定元组时合并全部槽位并保留显式 `nil`：`[T, nil, T]` 与 `[T, T, nil]` 得到 `T | nil`，`[T, T]` 得到 `T`。
- 证据：`test/vm/evaluation.lua` 的数组循环变量与三种元组读取回归；`test/feature/diagnostic-vm.lua` 的 `N[]` 数字索引循环回归。
- 代码：`script/vm/ast.lua` 记录数值循环控制表达式；`script/vm/signature-overload.lua` 按控制值类型求循环变量；`script/vm/field.lua` 按数组元素或元组槽位响应整数索引。
- 状态：成立（2026-12-03）；`vm.evaluation` 与 `feature.diagnostic-vm` 定向测试通过，未跑外部基线。

## T14 Lua 5.5 命名变参包的元素与长度类型

- 断言：Lua 5.5 的命名变参 `...args` 在 `---@param ... T` 或 `---@vararg T` 下，整数索引读取为 `T`，`args.n` 读取为 `integer`。
- 证据：`test/feature/diagnostic-vm.lua` 的命名变参错配、兼容、长度字段与 `---@vararg` 用例；测试在首次快照前切换到 Lua 5.5，并只断言关注的诊断码。
- 代码：`script/vm/ast.lua` 将命名变参名关联到所属函数；`script/vm/semantic.lua` 构造整数索引表并添加 `n: integer` 字段；`script/vm/signature.lua` 求变参元素类型；`script/vm/field.lua` 求字段值。

### T14a 命名变参的读取计作使用

- 断言：读取命名变参（包括在闭包中读取）不会报 `unused-vararg`；单独覆盖变参绑定、读取同名的另一个局部都不算使用。
- 证据：`test/feature/diagnostic-vm.lua` 中 Lua 5.5 的变参闭包读取和只写加遮蔽用例。
- 代码：`script/feature/diagnostic/providers/unused-vararg.lua` 按绑定图确认读点绑定到命名变参，并排除直接赋值目标。
- 状态：成立。
- 状态：成立（2026-12-03）；`feature.diagnostic-vm` 与全量测试通过，未跑外部基线。

## T15 LuaCats `-` 类型差集参与签名相容性

- 断言：类型注解 `A - B` 从 A 的联合成员中排除可确认能转为 B 的成员；`any`、`unknown` 与未判定成员保留。`number - nil` 等价于 `number`，可用于返回签名的类型比较。
- 证据：`test/vm/type-compatibility.lua` 覆盖 `number - nil`、联合成员差集、`any` 保留及函数类型签名；`test/parser/snapshot.lua` 覆盖差集语法；`test/feature/diagnostic-vm.lua` 覆盖 `number - nil` 返回 `1` 不报、返回 `'str'` 报错。
- 代码：`script/vm/annotation.lua` 求值 `cat-subtract`；`script/vm/signature.lua` 将差集节点作为可求值的固定签名类型。

2026-12-12 补充：旧连字符类型名不改变差集 AST。连续名称至少一段未定义、各段不是可见泛型且完整名称有可见声明时，普通类型求值和未定义名称诊断共享兼容回退。紧凑差集的各操作数均有声明、运算符周围有空白或完整名称没有声明时不回退。`test/vm/evaluation.lua` 验证旧别名的数组、可选后缀、元素读取以及同名别名不会覆盖内建差集；`test/feature/diagnostic-vm.lua` 验证真实未定义名称仍报。外部目标最后一条语法报告和九条同族名称报告消失。
- 状态：成立（2026-12-04）；原 `~` 拼写已统一改为 `-`，VM 类型相容性、解析与诊断定向测试通过，未跑外部基线。

## T16 数组与整数索引表之间的类型相容

- 断言：数组源值转为 `table<integer, V>` 时，整数索引必须能转入目标键类型，数组元素必须能转入目标值类型；有明确整数索引的单索引表转为数组时，索引和值也必须与目标元素类型相容。任一明确不相容返回 `false`，可判定兼容返回 `true`，未判定保持 `nil`。
- 证据：`test/vm/type-compatibility.lua` 覆盖数组元素与键域冲突、兼容、未判定元素，以及整数索引表到数组的元素冲突/兼容；同时验证 `table<any, number>` 与 `number[]` 双向兼容。`test/feature/diagnostic-vm.lua` 覆盖数组传给 `table<integer, string>` 和 `table<integer, string>` 传给 `number[]` 的 `param-type-mismatch`。
- 代码：`script/vm/type.lua` 的 `canCast` 分别比较数组源到索引表目标、索引表源到数组目标；诊断 provider 继续消费 `ls.vm.canCast`，不加专属判断。
- 边界：本事实不涵盖未知键域与多索引表的全部组合，也不扩展类字段的复合结构比较。
- 状态：成立（2026-12-05）；`vm.type-compatibility` 与 `feature.diagnostic-vm` 定向测试通过，未跑外部基线。

## T17 已知具名记录按结构宽相容

- 断言：`ls.vm.canCast` 对完整具名记录按字段结构比较：源值包含目标必需字段且字段值可相容才接受；源可选字段不能满足目标必需字段；目标可选字段可以缺席；多余源字段允许。含宽动态字符串键的普通表构造值若未静态提供目标必需字段，返回 `false`；索引键域无法覆盖目标必需字段时也返回 `false`；宽字符串索引表不能保证必需具名字段存在，同样返回 `false`。`any` 动态键及未知源形状返回 `nil`；已知缺失或类型冲突返回 `false`。
- 证据：`test/vm/type-compatibility.lua` 覆盖表字面量、嵌套记录、额外字段、必需/可选字段、字段类型冲突、动态键、数值与字符串索引表及注解 `table` 未知形状，并断言严格子类型结果；`table<string, integer>`、`table<string, string>` 及包含宽字符串键的多索引表对必需记录均返回 `false`，`any` 动态键、可选目标及已有必需字段混合索引仍为 `nil`。`test/feature/diagnostic-vm.lua` 验证字符串索引表在赋值、实参和返回值处报告类型不匹配；可选目标和 `any` 动态键不报告。
- 代码：`script/vm/type.lua` 的 `canCast` 在基础类型比较前消费记录字段结构，识别动态字符串键、索引键域与宽字符串索引不能保证必需字段；诊断继续通过 `ls.vm.canCast` 查询，不在 provider 特判。
- 边界：`any` 动态键保留未判定；类字段及记录与元组等其他复合形状仍需逐项确认；数组元素记录按本事实的字段规则递归比较。未来允许字符串索引表转换的选项尚未设计。
- 状态：成立（2026-12-08 更新字符串索引表规则）；目标工程语义诊断入口尚未恢复，基线不可测。

### T17a 可空表达式可初始化可选字段

- 断言：目标字段标记为可选时，源表达式的 `nil` 成员可表示字段缺席；非 `nil` 成员仍须匹配字段类型。目标必需字段的检查不变。
- 证据：`test/feature/diagnostic-vm.lua` 的可选整数字段接受可空整数、拒绝可空字符串，既有的必需整数字段反例仍报告。改前可空整数用例误报一条。
- 历史依据：`688e8c889` 的 `script/node/field.lua` 在可选字段的值类型中包含 `nil`；表相容比较消费此类型。
- 状态：成立；当前工作区诊断 125 → 122 条，明细无新增。

## T18 类、数组与元组的历史结构相容及返回读点物化

- 断言：类目标接受真正的空表（包括字段赋 `nil` 后的空表）；非空记录可在至少一个目标字段重叠且重叠值相容时按历史规则宽限缺失字段，但非空无交集记录不兼容，数字槽表不能当作空表。数组到数组比较元素，固定元组按槽位比较；数组到固定元组逐槽检查元素，固定元组到数组要求每个槽都相容。返回类型诊断在返回读点物化确定的表写入，并保留调用签名的联合与 `nil` 成员；条件或未知形状保持未完成，不报告。
- 证据：`test/vm/type-compatibility.lua` 覆盖类空表、nil 写入后空表、部分重叠、无交集、数字槽、字段冲突、数组、元组和调用返回写入；`test/feature/diagnostic-vm.lua` 覆盖数组槽与具名记录分别由调用签名产生联合值时的 `return-type-mismatch`。
- 代码：`script/vm/type.lua` 比较记录、类、数组与元组形状；`script/vm/field.lua` 在显式启用的返回形状求值中区分确定字段与 nilable 值；`script/vm/ast.lua` 记录读点字段作用域；`script/feature/diagnostic/providers/return-type-mismatch.lua` 消费物化结果并只对完整比较报告。
- 边界：本事实不涵盖跨函数调用副作用、动态或条件字段写入，也不把未完成比较判成不兼容。
- 状态：成立（2026-12-04）；`vm.type-compatibility` 与 `feature.diagnostic-vm` 定向测试通过，未跑外部基线。

## T19 类值与基础类型的明确相容结果

- 断言：`ls.vm.canCast` 对类值到已知基础标量类型、已知非表值到类目标返回 `false`；类值到 `table`、`any` 或 `unknown` 返回 `true`；无确定签名时到 `function` 保留未判定并跳过诊断。调用处有确定签名时见[可调用表的实参检查](#可调用表的实参检查)。源联合含 `any` 成员时整体按 `any` 放行，即使其他成员不相容。
- 证据：`test/vm/type-compatibility.lua` 覆盖类值到 `string`/`table`、数值到类目标及 `类 | any` 到 `string`；`test/feature/diagnostic-vm.lua` 覆盖无 `any` 的类字段返回报错、含 `any` 的对照不报、类标注目标绑定数值时报错、类整数索引字段传给 `string` 形参时报错，以及未知/其他类名字面量和字符串传给类形参时报错。
- 代码：`script/vm/type.lua` 的 `canCast` 对源类与基础目标给出明确结果，并在比较源联合前吸收 `any` 成员；诊断 provider 继续共用 `ls.vm.canCast`。
- 边界：类值到 `function` 返回 `nil` 是已确认的保守边界；本事实不扩展类与其他复合目标的比较。
- 状态：成立（2026-12-05）；`vm.type-compatibility` 与 `feature.diagnostic-vm` 定向测试通过，未跑外部基线。

## T20 参数诊断中的泛型约束与迭代器元素类型

- 断言：参数诊断对尚未实例化的泛型形参只使用显式约束比较实参；无约束或约束求值未完成时，不将泛型名当作具体类型。泛型 `for-in` 通过迭代器签名推断元素类型，元素可选字段传给必填形参时在字段实参处报告 `param-type-mismatch`。内联函数类型的多返回槽需括号包住，避免后续槽位被解析为外层返回。
- 证据：`test/feature/diagnostic-vm.lua` 覆盖 `Item[]` 传给 `T:table` 不误报、`T:table` 拒绝数值、`T: false` 拒绝 `true`、无约束 `T` 接受数值、`item.uri` 精确范围报错，以及 `pairs(table | nil)` 仅在外层参数处报告；迁移回归将内联迭代器签名写为 `: (K, V)`。`test/vm/evaluation.lua` 断言迭代元素为 `Item`、可选字段为 `Uri | nil`，并验证正确分组的 `pairs` 签名求得循环变量。
- 代码：`script/feature/diagnostic/providers/param-type-mismatch.lua` 从泛型签名约束求期望类型；`script/vm/signature-overload.lua` 按迭代器返回签名求循环变量，`script/vm/field.lua` 保留可选字段的 `nil`。
- 生成标准库验证：`test/feature/diagnostic/deprecated-meta.lua` 直接加载 `meta/template/basic.lua` 生成的签名，检查 `pairs`、`ipairs` 的键值类型及错型反例。可选控制参数的初始 `nil` 不参与泛型绑定；可空映射回退到空表时不把键误推为 `nil`。
- 状态：成立（2026-12-05）；`vm.evaluation` 与 `feature.diagnostic-vm` 定向测试通过。

## T21 重载诊断按联合成员覆盖

- 断言：若无单个重载接受整个联合实参，则逐成员检查；每个成员至少被一个重载接受时不报告 `param-type-mismatch`，存在未覆盖成员时报告。先复用整联合 `canCast`，保留含 `any` 联合的顶类型语义。
- 证据：`test/feature/diagnostic-vm.lua` 验证 `1 | 2` 分别被 `1` 与 `2` 重载覆盖时不报、`1 | 3` 有未覆盖成员时报告；同套件还覆盖类值联合 `any` 的放行。
- 代码：`script/feature/diagnostic/providers/param-type-mismatch.lua` 先检查整联合，再将未覆盖联合分配到重载集合逐成员匹配。
- 状态：成立（2026-12-05）；`feature.diagnostic-vm` 定向测试通过。

## T22 泛型约束从部分兼容联合恢复绑定

- 断言：泛型实参联合中有成员不满足显式约束时，推导绑定过滤不相容成员；兼容成员仍参与绑定。参数诊断继续使用原始实参联合，不能因推导恢复而把不相容成员视为合法。
- 证据：`test/vm/evaluation.lua` 验证 `table<string, integer> | nil` 传给 `T:table` 后 `T` 保留具名索引和值类型，并覆盖受约束变参；同文件验证 `T:number` 从 `42` 与 `[21, false]` 推导为 `42 | 21`。`test/feature/diagnostic-vm.lua` 验证 `pairs(table | nil)` 仍报告参数不匹配。
- 代码：`script/vm/signature.lua` 的 `constrainedCandidate` 只从约束比较明确不相容的联合成员中恢复绑定候选；诊断 provider 仍求值原始实参。
- 状态：成立（2026-12-05）；`vm.evaluation`、`feature.diagnostic-vm` 与 `tools.facts` 定向测试通过。

## T23 跨函数表写入不推导数组元素类型

- 断言：普通空表不能根据兄弟函数或闭包中的 `#t + 1` 写入推导数组元素类型；反向循环中的索引读取不因这些跨函数写入而变成已知元素。显式标注为 `T[]` 后，整数索引仍求得 `T`。
- 证据：`test/feature/diagnostic-vm.lua` 对未标注的线程表断言读取处报告 `param-type-mismatch`，并对显式 `thread[]` 的同形逆序遍历断言不报告；`test/vm/evaluation.lua` 断言数组经具名表字段读取仍为 `thread`。
- 代码：`script/vm/field.lua` 的 `relevantFieldWrites` 仅收集读点可达写入及当前读作用域的祖先作用域写入；数组整数索引类型由注解数组值提供。
- 状态：成立（2026-12-05）；`vm.evaluation` 与 `feature.diagnostic-vm` 定向测试通过。

## T24 共享环境表中的函数声明参与字段求值

- 断言：默认共享环境中的嵌套函数声明（如 `function io.open(...) end`）同时作为根表字段写入记录；读取共享全局表时，合并可见的嵌套字段后可取得函数签名。`string?` 返回值经 nil 守卫后可传给 `string` 形参；未守卫可空值及错误数字实参仍报告 `param-type-mismatch`。
- 证据：`test/feature/diagnostic-vm.lua` 通过 `--!include` 声明最小 `io.open`、`package.searchpath` 签名和 `package.path` 字段，断言两个调用求值为函数签名，并精确核对守卫、未守卫及错误实参诊断。
- 代码：`script/vm/ast.lua` 将默认共享环境下的嵌套函数声明登记为根名与字段路径；`script/vm/field.lua` 在读点可见范围内将其合并进共享环境表。
- 状态：成立（2026-12-05）；`feature.diagnostic-vm` 定向测试通过。不覆盖真实标准库 meta 模板的类字段绑定。

## T25 元表对象的嵌套数字字段赋值诊断

- 断言：自引用 `__index` 元表上的数字字段和嵌套数字字段赋给 `string` 声明时，保留具体数字值并报告 `assign-type-mismatch`；显式泛型签名的嵌套字段求值仍返回具体值。
- 证据：`test/feature/diagnostic-vm.lua` 以直接字段和嵌套字段正例精确标记局部名；`test/vm/evaluation.lua` 验证显式泛型 `T & MT['__index']` 下 `object.nested.inherited` 为 `8`。
- 代码：`script/feature/diagnostic/providers/assign-type-mismatch.lua` 的局部声明赋值改用 `feature.diagnostic.assignment.split`，与赋值和多返回槽共用右值切分。
- 状态：成立（2026-12-05）；`feature.diagnostic-vm` 与 `vm.evaluation` 定向测试通过。元表实现仍通过签名表达，不添加名称特判或固定 `setmetatable` 分派。

## T26 嵌套记录、元组和数组赋值冲突

- 断言：嵌套具名记录、固定元组槽位和数组元素与声明目标存在明确冲突时，`assign-type-mismatch` 报告；兼容结构继续按共享相容规则判定。
- 证据：`test/feature/diagnostic-vm.lua` 精确覆盖嵌套记录中的数字赋给字符串、元组的坏槽位及数组混合元素。
- 代码：`script/feature/diagnostic/providers/assign-type-mismatch.lua` 复用局部和全局赋值切分后调用 `ls.vm.canCast`；复合结构判定由 `script/vm/type.lua` 及注解求值提供。
- 状态：成立（2026-12-05）；定向诊断套件通过。

## T27 泛型映射表参数保留结构并推导键

- 断言：泛型函数体内 `table<K, V>` 形参保留索引结构；未绑定泛型按 `any` 代入，显式约束按约束类型代入。数组实参传给该泛型参数时，调用推导将 `K` 绑定为 `integer`，并按元素类型推导 `V`。
- 证据：`test/vm/evaluation.lua` 验证函数体形参的索引键和值类型、`K: integer` 约束，以及 `inferKey(number[])` 返回 `integer`；`test/feature/diagnostic-vm.lua` 验证数组实参传给 `table<K, number>` 和 `table<K, number>` 形参传给数组参数均不报告 `param-type-mismatch`；`test/vm/type-compatibility.lua` 验证 `table<any, number>` 与 `number[]` 双向兼容。
- 代码：`script/vm/signature.lua` 的 `evaluateParameter` 以泛型绑定重新求值复合形参表达式；`Inference:inferCompoundArgument` 将 `table<K, V>` 拆成键和值节点，数组实参以 `integer` 和元素类型分别提供候选，再由 `addCandidate` 绑定泛型。
- 状态：成立（2026-12-06）；`vm.evaluation`、`vm.type-compatibility` 与 `feature.diagnostic-vm` 定向测试通过。

## T28 空表注解与缺字段

- 断言：空表注解求为没有已声明字段的记录，读取具名缺失字段得到 `nil` 并报告 `undefined-field`；宽泛 `table` 的缺字段保持未知、不报告该诊断。
- 证据：`test/vm/evaluation.lua` 的空记录及缺字段读取；`test/feature/diagnostic-vm.lua` 的空记录与宽泛表正反例。
- 代码：`script/vm/annotation.lua` 识别空记录；`script/vm/field.lua` 与 `script/feature/diagnostic/providers/undefined-field.lua` 使用现有记录字段规则。
- 状态：成立（2026-12-06）；目标工程语义诊断入口尚未恢复，基线不可测。

## 同一执行路径内重复定义方法（2026-12-13）

- 断言：同一文件内直接接收者的同名方法未读即被覆盖，对两处定义报告。先读取再包装、普通字段连续赋值、互斥分支、重绑、跨文件和元文件均不报告。
- 证据：`test/feature/diagnostic-vm.lua` 的 duplicate-set-field 定向用例。
- 代码：`script/feature/diagnostic/providers/duplicate-set-field.lua`。
- 状态：成立。只在能直接确定接收者和字段名时检查。

## 比较和动态下标的计算预算（2026-12-17）

- 在 5,000 个目标成员中仅最后一项匹配，比较返回未确定。复用同一个比较上下文再查首项，返回相容。已有决定性反例时仍可返回不相容。
- 1,024 项数组的动态整数下标读取未完成。交换查询顺序后，首尾固定下标仍分别读出整数和字符串。
- 证据见 `test/vm/budget.lua`、`test/feature/diagnostic/compatibility.lua`。代码见 `script/vm/type.lua`、`script/vm/field.lua`。

## 日期表的数值字段（2026-12-18）

- 断言：日期表输出的八个数值字段均为整数，不从输入参数引入字符串。格式化日期文本仍为字符串。
- 证据：本机 Lua 5.1 至 5.5、LuaJIT 2.1 及项目自带的 Lua 5.4，分别在三个时间戳上取本地和 UTC 日期表。每个运行时的 48 个结果均为数值且无小数部分，提供 `math.type` 的运行时均返回 `integer`。六个年月日时分秒字段全部传数字字符串时，七个运行时均能调用 `os.time`。
- 代码与回归：`meta/template/os.lua` 的 `Lua.OSDate` 与 `Lua.OSDateParam`，`test/feature/stdlib.lua` 的六版本返回值检查。修改前第一个年份检查得到 `integer | string`。

## 泛型返回约束与异步回调别名（2026-12-18）

- 断言：函数体内声明返回未实例化的泛型参数时按显式约束检查。表复制可以返回目标表，闭包包装可以返回新函数。数字和 nil 不满足表约束。调用处保留原来的泛型推导结果。
- 证据：`test/feature/diagnostic-vm.lua` 的 copy、wrap 用例检查四处错误范围。OnEvent 用例直接在回调中调用异步函数，并在嵌套同步函数中重复调用，只有后者报告 await-in-sync。
- 代码：`script/feature/diagnostic/signature-info.lua` 的 expectedSlot 为参数和返回值提供约束。`script/vm/signature.lua` 的 isAsyncCallback 展开类型别名。
- 状态：定向测试通过。修复前表参数与数字均被判为不匹配，使用异步别名的用例多报一条。

## DM44 客户端隔离对照（2026-12-18）

- 版本 `95fa794f2`，按 DM44 客户端的 Lua 5.4 配置运行快照诊断。以下为待复核现象，未修改判断规则。
- `y3/tools/serialization.lua` 单文件复现 16 条 decode 判空。只在第 917 行的局部声明前补函数类型后为 0。简单前置声明与单个递归函数的对照没有复现。
- `MercSystem.lua` 两处局部变量判空后在闭包内调用方法。最小对照中，外层判空后直接捕获不会报告，在判空分支补同类型的显式转换后，只有闭包内的读取报告可空。
- `MallMgr.lua` 的可空整数参数在空分支用条件选择表达式赋 0 或 1，返回时仍被判为可空。最小对照改成赋整数常量后通过。
- 可空回调作为上值，缺失时调用 error 终止，继续调用仍报告可空。最小对照改用提前返回或先存入局部变量后通过。对可空表字段做 type 比较后，传给字典参数仍含 nil，改为直接判字段真值后通过。
- 全局变量通过真值检查后传给要求表的函数，后续有给该全局赋表的语句，分支内实参仍被判为 nil。另一个最小对照中，类通过冒号定义方法后，将实例传给只要求该同名函数的记录参数仍报告类型不匹配。

## 非空数组实参与重载（2026-12-18）

- [VM 用例](../../../../../test/vm/nonempty-array.lua)直接加载工具类型与表库模板。修改前，整型数组在非空分支和循环体首次取队首都得到可空整数。修改后首次得到整数，连续第二次、位置 2 和普通整数位置仍可空。允许空洞的元素保留 nil，false 元素不丢失。
- 局部数组、固定路径和未注解队列使用相同的长度判断。任一可达前驱缺少证明、重绑路径、别名写入下标、调用和闭包边界均会阻断原证明。未注解队列的结果对照显式 nil 成员，避免把 any 的宽松可空性当成显式 nil。
- [参数诊断](../../../../../test/feature/diagnostic-vm.lua)使用自定义 Queue 别名。只接受非空数组的函数，在未检查时和第一次调用后各报告一次，长度大于零后首次传入不报告。非空字符串数组传给整数数组参数仍报告元素不相容。

## 回调表在前置声明赋值前被遍历（2026-12-18）

- 在 `3ff24de10` 的 DM44 单文件对照中，`serialization.lua` 第 917 行前置声明 `decode`，第 1226 行以 `decodeMethods` 作为迭代器状态，把回调逐项写入 `decodeByte`，第 1263 行才为 `decode` 赋值。16 条 `type-need-check-nil` 中有 13 条在回调表内，3 条在这些回调使用的 `decodeRowArray` 内。只把函数定义及其注解移到 `decodeByte` 创建后、首个循环前，结果为 0 条。
- `script/vm/flow-read.lua` 的 `collectClosureReadProofs` 把局部回调表的读取记为可能的调用或传出位置。对照最小用例，赋值前用标准迭代器搬运回调、直接调用回调、由自定义迭代器立即调用回调，三者均报告。Lua 5.4.8 和 5.5 运行时只有后两者尝试调用空值。前置声明加非可空函数类型后三者均不再报告，后两者运行仍失败。
- 反例见 `test/feature/diagnostic-vm.lua` 中的 `methods.start` 与 `Consume(methods)`。仅凭函数最终有定义或循环体只搬运回调，无法排除初始化前已执行回调。

## 短路兜底保留唯一的派生类

- [表达式读点](../../../../../test/vm/narrowing.lua)中，可空 `PlayerId` 用零兜底后仍为 `PlayerId`，可空 `ResourceKey` 用空字符串兜底后仍为 `ResourceKey`。可达的显式局部常量和括号内的负数符合相同规则。启用 LuaJIT 扩展时，`||` 与 `or` 一致，`??` 保留原联合。
- 左侧同时可能为 `PlayerId` 和 `ItemId` 时仍保留两个类及零。普通变量、运算结果及不同基础类型的兜底不能构造该类。[传参反例](../../../../../test/feature/diagnostic-vm.lua)中，同级类和普通变量仍不匹配。
- [逻辑表达式求值](../../../../../script/vm/expression.lua)复用左右操作数的求值结果，仅在两条路径均可达时检查[字面量来源](../../../../../script/vm/constructor-check.lua)。

## 字符串派生类的构造来源

- [诊断用例](../../../../../test/feature/diagnostic-vm.lua)中，空字符串、中文、长字符串及其直接初始化的显式局部常量能构造间接继承 `string` 的 `ResourceKey`。可空的资源键用空字符串兜底也通过。普通变量、拼接结果、经变量初始化的常量、同级类和整数仍报告不匹配。
- [重载用例](../../../../../test/vm/narrowing.lua)同时声明字符串和整数派生类形参。直接传字符串、字符串常量或仅能返回空字符串的短路表达式得到 `boolean`，直接传整数得到 `number`。[构造检查](../../../../../script/vm/constructor-check.lua)和[候选筛选](../../../../../script/vm/signature-overload.lua)共用字面量的基础类型。

## 整数派生类的短路兜底

- [诊断用例](../../../../../test/feature/diagnostic-vm.lua)中，可空的 `PlayerId` 用整数、括号内的负数、十六进制整数或直接初始化的 `<const>` 整数兜底均通过。左侧为可空的同级类或普通整数时仍报告不匹配。右侧为普通变量、浮点数或加法表达式时也报告不匹配。
- 即使普通变量 `saved` 的值为零，`saved or 0` 也不能传给 `PlayerId` 形参。[构造检查](../../../../../script/vm/constructor-check.lua)区分左侧真值和可达的右侧。[重载用例](../../../../../test/vm/narrowing.lua)中，左侧为 `nil` 或可空的 `PlayerId` 时，用零兜底都能选中返回 `boolean` 的候选。

## 整数派生类和表构造式的错误位置（2026-12-19）

- [赋值、传参和返回值](../../../../../test/feature/diagnostic-vm.lua)中，`PlayerId` 经 `EntityId` 继承 `integer`。直接写出的十进制整数、十六进制整数和负整数通过。浮点字面量、普通整数形参、保存整数的局部变量和同级的 `ItemId` 仍报告不匹配。[重载用例](../../../../../test/vm/narrowing.lua)在字符串和 `PlayerId` 两个候选中传入整数字面量，结果为 `boolean`。
- 可选的 `data` 字段内传错 `key` 时，诊断依次列出 `Wrapped`、`data` 和 `key`，范围只含最内层的变量。两个重载分别拒绝 `key` 和 `time` 时，范围仍是整个表。稀疏数组先写下标 300 再写下标 1，两个值均错误时定位到前者。
- [局部常量回归](../../../../../test/feature/diagnostic-vm.lua)中，`<const>` 的直接整数初值在赋值、传参、返回值、表字段和闭包读取时通过，显式标注 `integer` 也通过。普通同名局部变量、另一变量的别名、加法结果、浮点初值和标为 `ItemId` 的常量仍报告。[重载测试](../../../../../test/vm/narrowing.lua)中，修改前常量调用得到 `string | boolean`，修改后与直接传入字面量一样得到 `boolean`。

## 函数中读取稍后初始化的共享全局名（2026-12-19）

- [全局读点](../../../../../test/vm/global-preference.lua)中，交换读取函数与初始化函数的定义顺序，两者都能得到 42。较早的函数读取可跳到稍后的唯一直接赋值。发布其他文件的冲突赋值后取到 false，撤回后恢复 42。顶层提前读取、右侧自引用、显式可空类型、多写点、局部遮蔽、已有环境别名写入和私有环境分别保留原值。
- [参数诊断](../../../../../test/feature/diagnostic-vm.lua)中，同一函数先检查并传出全局对象，再写入表，调用两次不再报告参数不匹配。跨函数读取稍后赋值的表也通过，顶层提前传参和函数内传入稍后赋值的整数仍报告。
- 独立的多文件 LSP 对照中，类的初始化方法曾给字段赋 nil，另一文件只给一个具名全局实例的该字段写入表。读取该实例和同类另一实例均显示 nil。移除初始化方法后，前者显示含 id 的表，后者显示 any。恢复初始化方法后两者再次显示 nil。

## 回调签名和字面量重载的提示（2026-12-19）

- `test/feature/diagnostic-vm.lua` 中 convert 要求整数和字符串两个参数，目标回调只接收一个整数。改前传参消息的两侧均为 function。改后传参、返回及表构造式内的回调字段均显示两侧的参数名、类型和布尔返回值，范围均指向 convert。
- `test/feature/diagnostic-vm.lua` 和 DM44 清理副本的 stdio LSP 对照中，mover.lua 第 196 行的可空回调赋值报告两边的参数名与类型，保留目标的可空分支。
- y3/util/object.lua 第 63 行把普通 string 传给只有字面量重载的参数。消息列出 218 个不同选项的总数及 3 个示例。已知合法名称和明确提供普通字符串后备签名的用例不报告。

## 类型索引中的空类型键（2026-12-19）

- `test/vm/type-value.lua` 的 Labels 显式为 `nil` 和字符串标签分配不同结果。修正前，传入空值时直接泛型索引得到空值，修正后得到声明的字符串。单索引、别名、含数字和空值的联合均命中对应分支。
- 只声明数字索引时空键仍缺失。普通 Lua 表表达式以空值为下标时不会读到注解里的标签。`test/vm/evaluation.lua` 中非法空键构造依然无法完成求值。
- `script/vm/annotation.lua` 在类型索引处复用 `script/vm/type.lua` 的精确索引选择。此项只涉及从类型推导结果。

## 二进制格式项（2026-12-19）

- 旧的变参约束会误报多余实参。按 `$Pack` 对应格式项检查转换后，数值字符串、可转为整数的浮点数、可补齐的短字符串及未使用的尾参均通过。确定越界、不可转换、缺参、零字节和错误对齐均可定位。未知长度的末尾展开不妨碍前面已确定的错误。
- 反例：同一整数项在不同数值配置下可能有不同结果。长十六进制整数可能回绕，接近整数的小数可能在单精度下舍入。候选有可行分支时不报打包错误。
- 证据：`test/feature/meta-format.lua`、`test/feature/stdlib.lua`、`test/vm/type-value.lua`。代码：`meta/template/string.lua`、`meta/template/format.lua`、`script/metaprogram/calls.lua`、`script/metaprogram/node.lua`。

## 格式化参数与未求出的返回位置（2026-12-20）

- 基线 `23995662c`。`$Format` 原先只报缺参。格式串为两个不同字面量的联合时，使用其中一项检查还会误报缺参。改后仅在格式串确定且实参的所有候选都不能转换时标记实参。
- 实测六种运行时。Lua 5.1 不接受用 `%s` 输出布尔值。Lua 5.3 起整数格式拒绝 1.5，`%q` 接受布尔值和空值。LuaJIT 接受用 `%q` 输出表及用数字格式处理二进制数字串。
- 初版在 `script/tools/json.lua`、`script/tools/jsonc.lua`、`script/tools/json-edit.lua` 中各误报一次。`find_line` 从循环里返回行列，实参计数能得到两个位置，类型尚未求出时默认签名只给首项 `any`。第二项原先按缺值补空。修复后保留未完成状态，显式空值及非末尾零返回调用仍报告。
- 证据：`test/feature/meta-format.lua`。代码：`meta/template/format.lua`、`script/metaprogram/node.lua`、`script/metaprogram/calls.lua`。

## 字面量联合与派生类的显式转换（2026-12-30）

- 断言：整数常量映射的结果可显式转换为可选的整数子类，整数子类可显式转换为整数常量联合别名。字符串常量联合与字符串子类也能重叠。语句式转换只需存在相交成员。
- 反例：字符串与小数的联合不能转为整数子类。键值均不重叠的整数联合、字符串子类与整数联合仍报告不相交。整数常量联合不能直接传给整数子类形参。
- 证据：`test/feature/diagnostic-vm.lua`。

## 工厂返回的普通表与固定数字键

- `test/feature/diagnostic/class-return.lua` 中，工厂可以返回有整数字段 `id` 的局部表、`shape` 实例或仅知为 `table` 的参数。前两者直接传入或赋给同一普通类仍报错。错误字段、无关普通类、已有的嵌套普通表及基础类型派生类仍有诊断。可选返回槽允许空值，必填槽拒绝同一可空值。
- `shape` 子类继承的泛型父类实参不匹配时，按类身份和泛型实参拒绝。若先开放结构比较，两个没有字段的泛型实例会误判为相容。
- 固定数字键的正反例覆盖元组、局部表、直接构造、元表回退、泛型继承、可选项以及数字键与字符串键混用。直接构造时错误值的诊断落在具体表达式上。已有对象缺少必填项时有诊断，局部类变量分步补齐仍通过。
- 同一测试的反向比较将数字字段类赋给元组。第二项为整数时可以赋给整数槽，不能赋给字符串槽，可选的第三项不能满足必填布尔槽。

## 实例字段的末尾追加（2026-12-31）

- 同一实例空表通过本表的长度加一追加类实例后，跨文件的稳定别名显示推测数组，泛型提取的元素保留推测标记。按未定局部变量加一读取保留推测空值，先悬浮再诊断也不会用该元素约束写入。
- 另一个表的长度、固定键混写、接收者重绑和递归值不能证明数组。泛型调用看不到当前方法稍后的追加。显式数组声明仍优先。
- 证据：`test/feature/instance-array.lua`。
- 代码：`script/vm/instance-field.lua`、`script/vm/class-table.lua`。

## 回调调用点与配置表联合（2026-12-31）

- 配置表或函数二选一时，表内回调能取得带推测标记的成员类型。闭包里唯一一次直接调用传入类实例后，使用方可以从回调形参跳到对应方法。先悬浮再切换诊断求值，形参仍为 `any`，返回编辑器求值后仍能得到类提示。
- 明确标注、多个调用、捕获改写、递归、跨文件不可见的局部类，以及多个表分支中的回调声明冲突都不会引入该推测。
- 证据：`test/feature/speculative-callback-call.lua`。
- 代码：`script/vm/ast.lua`、`script/vm/constructor-callback.lua`、`script/vm/signature-context.lua`。

## 实例字典的分组列表（2026-12-31）

- 实例方法为同一个键建表并在末尾追加后，跨文件按键读取的列表仍可空，数组泛型、排序回调和双层遍历得到推测元素。追加局部记录时保留记录内的类方法及定义位置。
- 键被遮蔽、改写、闭包捕获改写，或使用其他列表的长度、通过重绑的别名追加时，泛型没有取得该元素。移除可靠写入后旧提示消失。
- 证据：`test/feature/instance-bucket.lua`。
- 代码：`script/vm/instance-bucket.lua`、`script/vm/instance-field.lua`、`script/vm/signature-binding.lua`。

## 从写入契约提取实例数组元素（2026-12-31）

- 直接传入实例字段和传入稳定别名都能按选中签名的数组效果取出元素。插入位置参数和重载换位不会把下标误当成元素。只追加的实例列表跨文件读零或负数会放弃推测，按任意整数写入的字典仍能读这两个键。
- 声明换成普通函数或被撤回后旧元素提示消失。还未执行的同方法写入、闭包内调用、被改写的别名、重载冲突和自引用都不会给出元素提示。独立声明的数组元素仍按原类型显示。
- 证据：`test/feature/instance-call-array.lua`。
- 代码：`script/vm/signature-writes.lua`、`script/vm/array-builder.lua`、`script/vm/class-table.lua`、`script/vm/instance-field.lua`。

## 重载字面量与函数类型别名

- `test/feature/diagnostic-vm.lua` 同时检查 `weakUnionCheck` 的两个取值。已知玩家类型时，法力值字段名自身报错，期望值包含生命值字段。实参为玩家和法师的联合时，只有默认设置拒绝只支持玩家的名字。中间有一个合法整数实参仍定位到名字。
- 同步函数中调用声明为普通和泛型异步函数别名的两个局部函数，各产生一处 `await-in-sync`。`test/feature/hover.lua` 同时检查具体化的返回值和异步标记。
- `test/feature/stdlib.lua` 中，LuaJIT 的 `ffi.C` 和 `ffi.load` 所得命名空间均保留 `userdata`，两个未声明符号均显示为 `any`。

## 直接调用结果判空与循环起点

- 证据：`test/feature/diagnostic/nil-field.lua` 的 Registry 与 MaybeRunner 用例覆盖方法返回值、括号、下标和连续调用。明确可空结果在普通后缀处报告，未知值、推测可空和可选后缀不报告。括号结束短路后恢复检查。
- 证据：`test/feature/diagnostic-vm.lua` 中起点为负的局部值和一元负号均不提示倒序。重赋为 2 后和长度表达式仍提示。
- 反例：`test/tools/platform.lua` 模拟架构查询无法启动、没有输出及空行。`make/detect_platform.lua` 使用宿主架构回退，有输出时仍优先使用查询结果。
- 代码：`script/feature/diagnostic/providers/need-check-nil.lua`、`script/feature/diagnostic/providers/count-down-loop.lua`。

## 精确类的构造式

- 证据：`test/feature/diagnostic/closed-table.lua` 的 Options 与 Either 用例分别覆盖赋值、参数、返回、嵌套字段和可区分的联合。整数索引不能接收额外字符串键，继承字段和普通类仍接受。
- 代码：`script/vm/constructor-check.lua` 根据原始表键位置检查显式声明。`script/vm/type.lua` 在每个联合候选内检查，包括无法枚举出完整记录的索引类。

## 必填具名字段的空值写入

- 证据：`test/feature/diagnostic/closed-table.lua` 的 ScoreBase 和行内记录各报告两处，点号赋空与字符串下标赋空值局部引用均定位到右侧。
- 反例：同一接收者的可选、可空字段与字典索引可清空，数组和普通字典可删除元素，声明占位和未注解字段不新增诊断。类声明中的索引和具名字段共用查询出口，只有具名声明提供必填依据。

## 可调用表的实参检查

- 证据：`test/feature/diagnostic/class-return.lua` 中的 Factory 在普通函数、匹配的函数签名和函数别名处通过，参数或返回类型不匹配时分别定位到实参。cmd 在直接调用和转发时均检查字面量。Test 在独立设置元表后提供成员补全与单参数签名，设置前和清除后仍报告不可调用。
- 反例：`test/vm/metatable.lua` 验证只在原表放置同名字段、由元表的后备层提供该字段、遮蔽设置函数、条件移除和重绑都不能提供确定签名。显式调用声明优先于元方法。
- 代码：`script/vm/signature-overload.lua` 按读点查询签名，`script/vm/metamethod.lua` 处理隐含接收者，`script/vm/signature-writes.lua` 核实实际写入。

## 返回键的索引函数

- 证据：`test/vm/metatable.lua` 中的 identity 同时保留原表的 false、调用结果 11 和真实元表。缺失的 name 返回同名字符串，整数 9 和布尔键 false 分别返回自身。替换索引函数后读取 name 返回 7。冒号方法显式声明的键泛型也能返回具体键。
- 反例：原始读取缺失键得到 nil，显式返回 string 时保留 string。`test/feature/diagnostic/intersection-input.lua` 中同一个记录里的 count 类型冲突仍定位在 bad。
- 对照：`test/vm/intersection-input.lua` 在两种交集顺序下保留普通工厂的两个返回槽。`test/feature/hover/stdlib.lua` 保留从独立整数索引反推键形参的结果，去掉函数索引重载时该形参退化为 any。

## 声明数组的元素写入实参

- 断言：数组元素写入效果绑定唯一的泛型实参时，按目标数组的元素类型检查该值。位置重载不能靠省略必填写入值接收不相容的整数，联合拆分后也一样。
- 反例：另一条同长度重载允许该值时不报错。无写入效果的泛型、未标注的初始列表和追加列表、推测数组不从现有元素获得硬约束。
- 证据：`test/feature/diagnostic-composite-types.lua` 对照直接写入、带位置的重载、别名、继承数组的类、显式约束和联合。#2095 的标准库示例在值处得到 `type-param-mismatch`，后续读取仍是字符串。

## 共享环境初始化类表的写入约束

- 实测：#1781 的布尔字段经裸名和共享环境名写入字符串时已有两条警告，紧接着通过局部别名写入字符串会漏报。先写入合法值再写错时，直接写入也能漏报。别名单独初始化时若类字段只标在 `@field` 上也会漏报。
- 断言：从稳定局部别名及唯一的共享环境初始化位置恢复类声明后，三次错误写入分别报告 `type-assign-mismatch`。跨文件把字段从布尔改成字符串后诊断消失，改回布尔后恢复。
- 反例：普通初值允许改写。别名绑定到新表、局部同名环境、共享环境直接写入多个表时不从旧来源恢复约束。
- 证据：`test/feature/diagnostic/closed-table.lua`，查询位于 `script/vm/field-type.lua` 和 `script/vm/global-source.lua`。

## 通过冒号调用字段中的可调用表

- 实测：#2576 通过冒号调用只有一个表参数的类重载时，签名帮助已显示空参数列表。诊断却漏掉多传的表，且在省略该表时误报缺参。
- 断言：隐藏元表的调用对象后，冒号左侧的对象占用对外签名第一槽。类重载、类调用运算符和实际元表三种来源合计两处缺参、三处多传、三处类型错误，均核对诊断文本范围。
- 反例：点号调用不消耗首槽。只把调用声明的签名副本标为已绑定，不修改普通函数字段和被引用的原函数。
- 证据：`test/feature/constructor.lua`、`script/feature/diagnostic/signature-info.lua`、`script/vm/signature-overload.lua`。

## 字段通过见证类型引用具名函数（2027-01-01）

- 断言：类字段引用具名函数时，冒号调用自动提供第一个形参。丢弃结果时仍检查见证函数的 `@nodiscard`。
- 证据：#2434 跨文件声明在 4.0.11-preview 中无论是否接收结果都会误报缺少参数。修复后只有丢弃结果的一处报告 `discard-returns`。点号调用以及后续参数的缺失、多余和不匹配见 `test/feature/diagnostic/discard-returns.lua`。
- 边界：函数表达式另行赋值不经过具名函数声明，回放仍可复现缺参，未据此改动匿名函数和纯函数类型的规则。
- 代码：`script/feature/diagnostic/signature-info.lua`。
- 状态：具名函数成立。

## 确定字符串的拼接（2027-01-02）

- 断言：两个确定的字符串可保留拼接值，自定义加载函数可通过泛型得到精确模块名并跳转到返回表字段。将 `...` 拼成前缀时无法仅凭文件位置确定它的值，显式收窄前缀后可以继续拼接。
- 反例：宽泛字符串、多候选联合、数字参与和长度超过 4096 字节时保留宽泛结果。求出字符串值不改变派生类构造要求，`ResourceKey` 仍拒绝拼接表达式和用拼接结果初始化的常量。
- 证据：`test/vm/evaluation.lua`、`test/feature/definition/init.lua` 和 `test/feature/diagnostic-vm.lua`。

## 封闭表与精确类的索引值

- 断言：写入合法枚举键时，索引值仍须符合声明。普通表的 `never` 兜底和精确类均覆盖直接构造式的赋值、传参和返回值。封闭表也检查保存的表中确定存在的字段。
- 证据：#3295 在 `b2f107623` 上改用封闭表后可以发现非法键，却漏报枚举成员对应的数字值。修复后，两种严格声明均能报告构造式中错误的数字。继承泛型索引中的内层错误定位到该值，见 `test/feature/diagnostic/closed-table.lua`。
- 反例：普通表仍可有额外键。声明键的范围不要求所有键都存在。具名字段优先于宽泛索引。精确类继承数组时，零和负数仍不属于数组下标。
- 代码：`script/vm/constructor-check.lua`、`script/vm/field-type.lua`、`script/vm/type.lua`。

## 记录同时声明索引和具名字段

- 断言：普通表传给含索引的行内记录时，缺少必填具名字段或传入错误类型都能触发类型诊断。显式字段优先于宽泛索引。
- 证据：#2283 在 `1f54a543f` 只检查已提供的索引值。修复后，赋值、实参和返回值都保留具名字段检查，先写入再传参使用读点处的内容，见 `test/feature/diagnostic/closed-table.lua`。
- 反例：可选字段可以省略。只有字面量索引而没有具名字段时，现有规则仍只检查提供的键。
- 代码：`script/vm/constructor-check.lua`、`script/vm/type.lua`。
- 自举：`script/vm/signature-function.lua` 的显示占位表没有返回包必需的 `n`，只在求值成功时追加尾包，失败时直接把占位表记为单个结果。

### 类索引的访问方向

- 断言：`@field (get)` 与 `@field (set)` 可分别声明同一索引的读写类型。读取声明不参与写入类型的联合，仅有读取声明的字段仍是已声明字段。
- 证据：#1930 在 `5f1b94583` 对相同字符串索引的读取返回类和整数的联合，点号读取退为 `any`。`test/feature/class-index.lua` 检查两种键、继承、固定键读写跳转及只读诊断的数量。
- 反例：普通字典仍允许写空值删除元素。宽泛只读索引不阻止删除更具体的普通索引。真正缺失的固定键仍有新增字段诊断。
- 代码：`script/vm/class-field.lua`、`script/vm/field-type.lua`、`script/vm/field.lua`。

### 禁止丢弃返回值的原因

- 断言：`@nodiscard` 的单行原因跟随声明签名。显式重载和见证函数可携带原因，泛型代入后仍可见。
- 证据：#3173 在 `377ae2cff` 只有通用文案。`test/feature/diagnostic/discard-returns.lua` 对照字符串和整数两个声明、无参读取和带参写入，并按调用位置核对完整消息。
- 反例：实参为 `any` 且匹配的两个签名原因不一致时保留通用文案。未标记的写入签名和使用结果的调用不新增诊断。
- 代码：`script/feature/diagnostic/providers/discard-returns.lua`、`script/vm/signature-declaration.lua`、`script/vm/signature-overload.lua`、`script/vm/signature-instance.lua`。

### 可空局部变量的确定非空初值

- 证据：#1457 在 `00bef67c9` 中，直接用表构造式初始化可空类变量后读字段会报告 `type-need-check-nil`，拆成声明和赋值则不报告。
- 断言：`test/vm/narrowing.lua` 中，仍只来自初值的读取排除空值，保留其他联合成员。布尔假值与括号内构造式也能证明非空。`test/feature/diagnostic/nil-field.lua` 中，条件写空前不报告，写空后仍报告一次。
- 反例：可能经闭包改写、显式转换、初值不兼容或另一条赋值可达时不借用初始化的非空证明。重新赋空后读取仍为 `nil`。
- 代码：`script/vm/semantic-local.lua`。
