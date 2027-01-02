# 事实台账：注解诊断

## 元编程内置名称查询（2026-12-31）

- 断言：`lua.type` 传入 VM 已知的内置名称时返回 `Node`。`Node:every` 的回调可以从一个分支返回内置节点，另一个分支返回输入节点。
- 反例：无法解析的类型名仍返回 `Node | nil`。
- 证据：`test/feature/meta-editor.lua`。
- 代码：`meta/metaprogram.lua`、`script/vm/annotation.lua`、`script/vm/basic-types.lua`。
- 状态：定向测试通过。

## 直接函数字面量实参的签名归属（2026-12-30）

- 断言：紧贴函数字面量实参的独立形参注解优先于上下文，包括显式 `any`。缺省位置仍从上下文推断。形参与返回注解交错时，多个返回槽仍按声明顺序检查。外层包装已声明返回值时，只补充内层形参不会丢失该返回值。
- 反例：行尾、隔空行或后接其他实参的注解不附着，内层同名形参不共享外层声明。
- 证据：`test/feature/argument-signature.lua`、`test/feature/diagnostic/class-return.lua`。DM44 服务端抽取的 198 处显式形参声明，修正后悬浮均显示注解类型。
- 代码：`script/parser/expression.lua`、`script/vm/ast.lua`、`script/vm/signature-body.lua`、`script/vm/signature.lua`。
- 状态：定向测试通过。

## 类型导入与文件局部名称

- 断言：库内路径与模块名可以选定文件。按名导入局部类型时保留原始泛型和声明。只写库名、使用命名空间或星号时，不列出文件局部类型。缺失的逐项名称和命名空间成员报告 `cats-undefined-name`。
- 反例：同名文件或未导入的类型不补足指定路径中的缺失声明。限制名称不会使已绑定返回值丢失原类型的成员。
- 证据：`test/project/type-import.lua`、`test/feature/type-import.lua`、`test/lsp/stdio-restoration.mjs`。
- 代码：`script/vm/type-import.lua`、`script/vm/type-visibility.lua`、`script/feature/diagnostic/providers/undefined-doc-name.lua`。
- 状态：已验证。

## 函数签名按槽容忍已确认的泛型实参数量错误（2026-12-27）

- 断言：形参或返回槽中的类、别名拒绝给定实参数量时，声明保留 `cats-type-argument-count`，签名中仅该槽为 `any`，其余槽和独立重载可用于匹配、求值和诊断。回调按内层槽处理。
- 反例：可见泛型同名、接受当前数量的任一声明、允许省略的默认值和未闭合的类型实参列表不触发该恢复。约束不符仍按原有路径处理。
- 证据：`test/vm/signature-arity.lua`、`test/feature/signature-arity.lua`、`test/feature/partial-signature.lua`、`test/lsp/stdio-completion.mjs`。
- 代码：`script/vm/signature-arity.lua`、`script/vm/signature.lua`、`script/parser/cats.lua`、`script/feature/diagnostic/providers/undefined-doc-name.lua`。
- 状态：已验证。

## 续行候选说明与反引号代码（2026-12-26）

- 断言：首行参数说明、候选前的独立文档行和候选行尾的普通说明都保留后续联合成员。带空格和括号的反引号代码完整补全，代码内的参数名不参与类型名检查。
- 反例：首行字面量的 `#` 说明仍对应这个字面量。真实类型调用中的未声明名字仍报告。没有字符串基础类型的别名继续拒绝未列出的字符串。
- 实测：在 `26f253451` 上，LÖVE 和 luvit 放过了错误字符串，LuaSocket 与 TTSLua 拒绝了合法的后续成员。修复后四个调用样例都接受合法值并报告错误值。NodeMCU 的文件模式与驱动强度分别恢复 6 项与 5 项候选。
- 证据：`test/parser/cats.lua`、`test/parser/snapshot.lua`、`test/feature/completion-vm.lua`、`test/feature/diagnostic-vm.lua`。
- 代码：`script/parser/candidates.lua`、`script/parser/cats.lua`、`script/feature/semantic/annotations.lua`。
- 状态：成立。

## 泛型可见范围和嵌套类型名（2026-12-26）

- 断言：同一形参列表的约束可以引用后面的形参。类的字段、重载、方法以及方法内的嵌套函数可引用类泛型。函数签名和函数体内能看到自己的泛型参数。字段、回调和基类实参中的未定义类型名按名称范围报告。
- 反例：相邻类、独立函数、内联函数类型之后的别名不能沿用前一声明的泛型。未定义基类和未定义实参各报告一次，基类名称只报 `cats-undefined-class`。
- 实测：`6484e29d7` 会在 umbrella-unstable 的约束中误报三处 `T`，同时漏掉 luvit 的两个 `discordia.aliases.Embed` 字段引用。修复后前者消失，后者均能定位。hc 的类重载中使用本类参数仍合法。
- 证据：`test/feature/diagnostic-vm.lua`。
- 代码：`script/feature/diagnostic/generic-scope.lua`、`script/feature/diagnostic/doc-type.lua`、`script/feature/diagnostic/providers/undefined-doc-name.lua`、`script/feature/diagnostic/providers/undefined-doc-class.lua`、`script/vm/ast.lua`。
- 状态：成立。

## 别名属性空白与旧默认候选标记（2026-12-26）

- 断言：别名标签和属性列表间可以有水平空白。带空格的局部别名在当前文件遮蔽项目别名，其他文件仍解析到原来的类型。首个与后续联合候选的说明和字面量位置保留。最初只验证默认标记不影响顺序，后续由下述预选行为取代。
- 反例：别名名称之后的括号仍为类型表达式。行内联合分隔符后直接出现右尖括号仍报告缺少类型。字符串中的右尖括号仍是字面量。
- 实测：相对 `89eb9c936`，TTSLua 的 `cats-undefined-name` 减少 242 条，其中 `bool` 191 条、`int` 48 条、`exact` 3 条。NodeMCU ESP8266 与 luvit 的 `syntax-expected-cat-type` 分别减少 3 条和 1 条。
- 证据：`test/parser/cats.lua`、`test/project/type-visibility.lua`、`test/feature/completion-vm.lua`。代码：`script/parser/cats.lua`、`script/parser/init.lua`。

## 形参候选的预选和追加（2026-12-26）

- 断言：续行中的 `>` 使匹配的候选优先，只预选一个。别名嵌套、泛型约束和重载保留对应候选的标记与说明。字符串内的 `+` 排除光标两侧已有的候选，识别转义后的字符，插入范围为空。
- 反例：不匹配前缀的默认项和其他重载的说明不参与补全。行内联合不能使用这两个标记。五个含标记声明包的 122 条诊断无增减。
- 证据：`test/parser/cats.lua`、`test/feature/completion-vm.lua`、`test/feature/stdlib.lua`、`test/lsp/completion.lua`。代码：`script/feature/completion/string.lua`、`script/vm/signature-overload.lua`、`script/vm/annotation.lua`。

## 注解正文和类型节点的边界（2026-12-26）

- 断言：`@name` 与内部类型名节点分开，保留标签名和正文。参数说明中的括号、方括号选项、Markdown 链接和短横线后的普通词组，以及展开返回值后的连续说明单词，不再作为类型名检查。真实缺失的参数类型仍报告在类型名上。
- 反例：带空格的索引、调用、两侧为独立名字的差集和显式展开的类型仍保留对应节点。用户需要消除歧义时可以用 `#` 标出说明。
- 证据：`test/parser/cats.lua`、`test/feature/diagnostic-vm.lua`。修改前，含 `@name` 的最小用例在未定义类型诊断中访问空值。修复后 MoonLoader 的 11 个文件解析错误为 0，诊断正常完成，保留 4 条字段注入和 4 条未定义字段诊断。
- 代码：`script/parser/cats.lua`、`script/feature/diagnostic/providers/undefined-doc-name.lua`。

## LuaCats 诊断前缀和 V3 输入（2026-12-25）

- 断言：`3.19.4` 的 `script/proto/diagnostic.lua` 中，`doc-field-no-class` 是唯一以 `doc-` 开头的诊断。它和另外 12 个 V3 名称都映射到对应的 `cats-` ID。用 `undefined-doc-name` 设为 `Error` 后，未抑制的位置报告 `cats-undefined-name`，等级为 `Error`。
- 反例：`doc-undefined-name` 不能抑制这项诊断，并触发 `unknown-diag-code`。`doc-*` 不匹配内置的 `cats-` ID，仍能匹配 `doc-custom`。`doc-missing-*` 无法覆盖旧分组设置，`cats-missing-*` 可以。
- 证据：`test/feature/diagnostic/compatibility.lua`、`test/config/compatibility.lua`、`test/tools/configuration.lua`。
- 代码：`script/config/compatibility.lua`、`script/config/diagnostic.lua`、`script/feature/diagnostic/define.lua`。

## 注解类型名的数字分段（2026-12-24）

- 断言：`table<Unit, Skill.100332>` 的第二个实参是完整类型名。减去另一个类型时，减号不属于名称。
- 证据：`test/parser/cats.lua` 的泛型和差集快照。修改前泛型断言失败，修改后两项均通过。
- 代码：`script/parser/cats.lua`。

## 基础表与泛型索引表（2026-12-22）

- 断言：关闭全部运行时库时，泛型表仍可跳转到全局工具声明。字符串键、整数值的表读取具名字段得到整数。裸表不跳转到泛型别名。注解传入一个或三个类型实参都报告数量错误。
- 反例：在未加载工具的独立 VM 中，裸表仍能求值，双参数应用无法完成。发布索引别名后得到整数值，把别名的值改为固定布尔类型后得到布尔值，撤回声明后再次无法完成。
- 证据：`test/vm/evaluation.lua`、`test/feature/definition/builtin-tools.lua`、`test/feature/diagnostic-vm.lua`、`test/feature/diagnostic/deprecated-meta.lua`。
- 代码：`meta/template/tools.lua`、`script/vm/annotation.lua`、`script/vm/type-visibility.lua`、`script/feature/diagnostic/providers/undefined-doc-name.lua`。

## 元编程编辑环境中的宿主声明（2026-12-31）

- 断言：类型参数的值提供 `Node` 成员，定义仍在别名头。事件上下文和同名局部变量按当前块绑定，声明快照不发布到项目 VM。别名体的参数诊断按原文字节偏移报告。
- 反例：把 `Node:valueType` 的结果传给 `lua.type` 时，求值未完成可能得到空值。类型查找接受该值并返回空值，不能在构造器用例中额外报实参不兼容。
- 证据：`test/feature/meta-editor.lua`、`test/feature/constructor.lua`、`test/lsp/stdio-restoration.mjs`。
- 代码：`script/metaprogram/library.lua`、`script/metaprogram/editor.lua`、`script/feature/diagnostic/init.lua`。

## 元编程块内的循环声明和标准库调用（2026-12-31）

- 断言：内置 `Partial` 中的循环变量在声明和引用处均为 `Field`，引用跳回循环头。内置 `Slice` 中的整数转换方法具有 Lua 5.5 标准库签名，赋给局部变量后保留可空的整数类型。
- 反例：只用补全可见名字查悬浮会漏掉自身声明和循环变量。沙盒能调用整数转换方法，但没有开放随机数生成方法，局部同名表也不会继承标准库成员。
- 证据：`test/feature/meta-editor.lua`、`test/lsp/stdio-restoration.mjs`。
- 代码：`script/metaprogram/editor.lua`、`script/metaprogram/library.lua`。

## 元编程诊断读取实参（2026-12-22）

- 断言：两个固定实参和不定长末尾调用的数量区间为 2 到正无穷。查询第 10 个位置指向末尾调用，前两个位置仍有各自的值。显式空值有节点，越界没有节点。
- 反例：带括号的末尾变参仅占一个位置。末位可能返回一个或两个值时，第二个位置可以遍历到空值和字符串，第三个位置才越界。
- 证据：`test/feature/meta-calls.lua`、`test/feature/metaprogram.lua`、`test/feature/meta-editor.lua`。
- 代码：`script/metaprogram/calls.lua`、`script/metaprogram/editor.lua`。

## 局部包装后的匿名函数签名（2026-12-22）

- 断言：把带有签名注解的匿名函数交给原样返回形参的局部包装函数后，函数体和调用方都使用显式签名。表构造中的函数字段只写返回注解也会生效。
- 证据：`test/feature/hover/flow.lua`、`test/feature/diagnostic/class-return.lua`。Insiders 中 utility 的 `doctor.lua` 第 735 行两个形参及第 738、741 行的读点由 `any` 变为 `table`。函数返回签名采用显式 `table`，第 737、749 行的局部数组仍保留记录字段。
- 反例：普通回调保留上下文类型，重复泛型来源和重新赋值的包装函数不透传签名，单独标在函数实参上的返回声明不被覆盖。
- 代码：`script/vm/ast.lua`、`script/vm/signature-body.lua`。
- 状态：成立。

## 显式接收者注解与回调（2026-12-18）

- 断言：方法使用 `@param self T` 时，内联回调和唯一读点的命名回调都取得实际接收者类型。点号和冒号调用的返回值保留子类名。冒号调用第二个显式实参的活动下标为 1。
- 反例：未注解接收者或回调有两个读点时，示例回调参数仍为 `any`。显式参数注解优先。原表同名字段为 `false` 时保留该值，写入来源不明时不推断继承方法。
- 证据：`test/vm/function-context.lua`、`test/lsp/stdio-restoration.mjs`。修改前父类调用的命名回调参数是 `any`，修改后为 `Parent`。
- 代码：`script/vm/signature.lua`、`script/vm/signature-overload.lua`、`script/vm/field.lua`、`script/vm/class-field.lua`。
- 状态：成立。

## 泛型别名约束

- 断言：类型和默认值不匹配时，`doc-type-argument-mismatch` 定位到实参或默认值。同名声明先排除不兼容候选，支持带约束的元组反推，字面量保留原值。依赖声明切换后，使用处的警告可撤回。
- 反例：未绑定的类型参数、未定义名称和参数数量错误不产生额外约束警告。禁用运行时库后，模式名补全仍可用。
- 证据：`test/vm/evaluation.lua`、`test/vm/custom-node.lua`、`test/feature/diagnostic-vm.lua`、`test/feature/diagnostic/push.lua`、`test/feature/completion-vm.lua`、`test/feature/definition/builtin-tools.lua`。

## 泛型实参数量（2026-12-18）

- 断言：普通类接收多余实参、泛型类缺少必填实参、别名实参数量不匹配和单实参索引表均在类型名上报告 `doc-type-argument-count`。切换为带默认值的声明后，使用文件的诊断刷新。
- 反例：同名别名允许 1 或 3 个参数时，只传 2 个仍会报警。类内同类运算符简写、可见泛型名、未知类型与未闭合的实参列表不产生该诊断。
- 证据：`test/feature/diagnostic-vm.lua`、`test/feature/diagnostic/push.lua`。修改前首组四个错误均无数量提示。
- 代码：`script/vm/generic.lua`、`script/feature/diagnostic/providers/undefined-doc-name.lua`。
- 状态：成立。

## 类内泛型运算符简写（2026-12-18）

- 断言：类内二元运算符只写同类名时，缺少的必填类型实参从接收者绑定。继承者使用父类绑定的类型实参。
- 反例：不同的类型实参不因简写而匹配。类默认值和显式类型实参优先于接收者。
- 证据：`test/vm/operator.lua`。同一声明分别用字符串和整数实例求值，交叉组合不匹配。
- 代码：`script/vm/operator.lua`。
- 状态：成立。

## 闭包只读遍历外层固定列表（2026-12-31）

- 断言：所有用途均能确定为读取时，跨函数捕获仍可保留纯列表的字面量联合。迭代器工厂和步骤的声明任一改为可写，联合就退回基础类型。恢复只读后重新得到字面量。
- 反例：其他函数中的元素改写、闭包之后的写入、导出、别名和未知调用均阻止复用初始字面量。向只接受两个值的形参传第三个值仍报错。
- 证据：`test/feature/captured-list.lua`、`test/feature/stdlib.lua`。Insiders 在 `1.lua` 复核，表内两项始终为字面量，循环变量与实参由 `string` 变为 `'day' | 'week'`，只消除一条 `type-param-mismatch`。
- 代码：`script/vm/captured-list.lua`、`script/vm/table.lua`。
- 状态：成立。

## 泛型迭代器的状态表（2026-12-18）

- 断言：未注解表在索引表迭代器中保留小表的字符串键名，具名字段的标量值按基础类型合并。数组迭代只接收正整数下标。读点前的删除、替换和新写入改变后一个循环的推断，不影响之前的循环。
- 固定列表：字符串、数字、布尔字面量按出现顺序去重。32 个不同值加重复项保留联合，33 个不同字符串回退到 `string`。单独的 `false` 仍是字面量。只读调用保留联合，动态下标写入、直接追加或经局部别名追加后不沿用早先的联合。
- 实测：ZL1 客户端 `y3/develop/helper/attr.lua` 第 117、121 行悬浮都显示五个属性名的联合。第 121 行参数警告消失，`y3/develop/watcher.lua` 第 11 行新增一条私有字段警告。
- 反例：空表和不确定的分支写入不提供确定的键值类型。显式索引表注解优先。1024 个字符串键整体宽化为 `string`。
- 证据：`test/feature/stdlib.lua`。使用标准库和自定义迭代器，按声明顺序和反序读取循环变量。
- 代码：`script/vm/table.lua`、`script/vm/field.lua`、`script/vm/flow-append.lua`、`script/vm/signature-context.lua`、`script/vm/signature.lua`、`script/vm/signature-overload.lua`。
- 状态：成立。

## 回调表方法的接收者（2026-12-24）

- `test/vm/function-context.lua` 验证点号、冒号和局部别名上的方法定义均取得字段签名中的 Item，冒号方法的首个显式形参取得 integer。捕获同一接收者的闭包沿用 Item，显式 any 和局部遮蔽优先。
- 声明没有显式接收者或有多个签名时，隐式 self 仍指向回调表。跨文件修改签名首参时，读点依次得到 First、Second、回调表、First。普通继承方法仍可读到子类独有字段。
- `test/vm/class-factory.lua` 中工厂绑定的泛型 getter 原先把 self 视为函数表，改后两处读点均为 Second。utility 的 `test/class.lua` 第 827 行不再报告赋值不匹配。
- 代码见 `script/vm/signature-context.lua`、`script/vm/semantic.lua`。状态为成立。

## 直接赋给字段的匿名回调

- 断言：工厂返回的实例上，点号和字符串下标赋值的匿名函数都按位置取得字段声明的形参类型。可选泛型字段的形参使用实际类型参数。跨文件修改或撤回声明后，函数签名和函数体读点同步更新。
- 反例：显式 `any` 和 `boolean` 保持不变。只有旧赋值或有两个不同的函数候选时，未标注的形参仍为 `any`。
- 证据：`test/vm/function-context.lua`。ZL1 的 `game/py_event_subscribe.lua` 第 293、329 行，字段与参数悬浮均显示 `trigger` 为 `table`、`event` 为 `string`，其余两个参数为 `any`。
- 代码：`script/vm/signature-context.lua`、`script/vm/field.lua`。
- 状态：成立。

## 从明确的签名读取未标注形参（2026-12-18）

- 断言：内联回调与唯一读点的命名回调都能从接收方取得参数类型。选择重载时跳过回调，事件名无匹配或多个回调候选无法区分时保留 `any`。显式 `any` 不会被覆盖。可选方法的空值分支不传给形参，跨文件变更或移除声明后，子类的读点和参数声明一起更新。
- 证据：`test/vm/function-context.lua`、`test/lsp/stdio-restoration.mjs`。同一文档中交替查询诊断与悬浮，字段类型、定义位置、补全和诊断随事件名变化。
- 代码：`script/vm/signature-context.lua`、`script/vm/class-field.lua`、`script/vm/signature-overload.lua`。
- 状态：成立。

## 重载实现和调用处的参数类型（2026-12-18）

- 断言：重载实现中未标注的形参按位置取联合。调用两个形参类型顺序相反的重载时，传入两个字符串或两个数字均在第二个实参报告 `type-param-mismatch`。有效调用各自保留原重载的返回类型。
- 证据：`test/vm/function-context.lua`、`test/feature/diagnostic/signature-pack.lua`。修复前两个错误组合均无诊断。
- 代码：`script/vm/signature-context.lua`、`script/feature/diagnostic/providers/param-type-mismatch.lua`。
- 状态：成立。

## 记录类型字段分隔（2026-12-17）

- 断言：记录内的分号、逗号可以混用，末尾允许分号。修复前分号处报告 `syntax-expected-cat-type-delimiter`，后续字段没有进入记录。
- 证据：`test/parser/snapshot.lua` 检查混合分隔的三个字段，`script/parser/cats.lua` 仅在记录节点额外消费分号。

## 函数体内的受约束泛型和重载接收者

- 断言：直接泛型形参在函数体内按约束读取，带重载时读取实现签名。冒号方法的重载显式包含 self 时，普通变参和命名变参均从接收者之后计数，点号声明保留第一个实参。
- 证据：`test/feature/diagnostic-vm.lua` 覆盖表约束下合法传表、错误传整数、显式接收者的缺参边界，以及字符串和整数变参的正反例。修改前表参数分别读成 T 和 nil，冒号重载的第二个变参读成了第一个字符串。
- 代码：`script/vm/signature.lua`、`script/vm/semantic.lua`、`script/feature/diagnostic/signature-info.lua`。
- 状态：成立（2026-12-12）。

## F1 注解按连续注释行分组，`@class` 节点范围只覆盖类名

- 断言：顶层注解通过 `ast.annotationGroups[注解节点]` 关联到注释分组，连续注释行（含无标签的 `---` 文档行）保持同组，空行或代码行断开分组；分组只挂在注解根节点上，其内部子节点没有分组。`---@class` 注解的节点为 `class` 类型，`ast.data` 为类名，范围只有类名的 token；属性、泛型与基础类型是它的子节点（`cat-attributes`、`cat-generics`、基础类型表达式）。`circle-doc-class` 诊断采用 class 节点范围，不延伸到继承类型表达式。`---@alias` 为 `cat-alias`，首子节点是 `cat-entry-name` 名称。注解类型名统一为 `cat-name`，含反引号的模板名保存在 `ast.data` 里。
- 证据：`test/feature/diagnostic-vm.lua`（`doc-field-no-class` 的空行断开与 `---doc` 续行、`undefined-doc-name` 的文件类型、可见泛型形参及泛型实参未定义名精确范围、`undefined-doc-class` 的基础名、`circle-doc-class` 的循环类名精确范围及无环反例）。
- 代码：`script/feature/diagnostic/annotation-scope.lua` 按分组收集注解与末行；`script/feature/diagnostic/doc-type.lua` 提供文件类型表、基础类型收集与定义判定。
- 状态：成立（2026-12-03）；2026-12-05 补测确认 `circle-doc-class` 诊断采用类名范围，不延伸至继承类型表达式。当时泛型可见性按块从声明处向后可见，现已由[按声明检查](#泛型可见范围和嵌套类型名2026-12-26)替代；已定义泛型类型的实参中出现未定义类型名时应报告，基线跳过该实参的行为不沿用。

## F2 函数签名注解的归属按紧贴函数语句上方的分组判定

- 断言：函数的 `@param`/`@return` 注解只有在分组最后一个注解的结束行等于函数起始行减一时才视为该函数的签名注解；分组内有 `---` 文档行仍保持同组，但分组末行与函数之间存在空行或其它注释时不归属。`@param` 的单个注解只有一个 `cat-param-entry`，名称是首子节点 `cat-entry-name`；`@return` 的多个类型是多个 `cat-return-entry`，各对应一个返回值。方法语法声明的函数没有隐式 `self` 形参节点，判定文档参数时需要显式补充。
- 证据：`test/feature/diagnostic-vm.lua`（`undefined-doc-param` 的未定义与已定义对照、方法 `self`、`incomplete-signature-doc` 的缺参数与多返回值）。

2026-12-12 补充：返回语句的唯一表达式为函数字面量时，上方签名注解绑定到该函数。`test/feature/diagnostic-vm.lua` 验证可选返回不再报 `implicit-return`，而必填返回落尾会报 `missing-return`。

调用实参的独立注解组：`@return` 紧贴直接函数字面量实参时按组内顺序声明返回槽，交给同一签名检查。行尾注解、隔空行、先遇到非函数实参都不建立归属；注解也不传入内层回调。`test/feature/diagnostic-vm.lua` 验证这些边界及多槽位的必需返回检查。实现由 `script/parser/expression.lua` 记录归属、`script/vm/ast.lua` 绑定到函数签名，不从调用方类型推定显式注解。
- 代码：`script/feature/diagnostic/providers/undefined-doc-param.lua`、`script/feature/diagnostic/providers/incomplete-signature-doc.lua`；行号比较使用 `script/feature/diagnostic/text.lua` 的 `rowOf`。
- 状态：成立（2026-12-03）。

## F3 行尾 `@async` 按函数边界绑定

- 断言：函数参数列表的 `)` 或匹配的 `end` 后，同一行能唯一确定归属的 `---@async` 写入快照；VM 将标记合并到函数签名和重载签名。非函数块的 `end`、包住函数值的调用或表构造尾部不视为函数边界。
- 证据：`test/parser/snapshot.lua`、`test/feature/diagnostic-vm.lua`（两种行尾写法、同行不同函数、非函数块、重载、同步调用点）。
- 代码：`script/parser/init.lua`、`script/parser/expression.lua`、`script/vm/signature.lua`。
- 状态：成立（2026-12-03）。目标工程的现有扫描入口仅报告语法错误，`await-in-sync` 基线不可测。
- 前置标记：紧贴 `return` 的 `---@async` 可绑定唯一直接返回的函数字面量，函数体中嵌套的同步回调不影响归属。证据：`test/feature/diagnostic-vm.lua`；目标工程 `a58fc7b01` 复扫只移除 5 条 `await-in-sync`。
- 调用标记：紧贴调用或续行方法链的 `---@async` 识别该调用唯一的直接函数字面量参数，标记不传播到内层回调或后续链节。证据：`test/feature/diagnostic-vm.lua`；目标工程再移除 7 条 `await-in-sync`，该码清零。

## F4 泛型签名返回记录的具名字段保留来源

- 断言：表值 `__index` 和自定义类型索引键返回的记录都能跳到字段写入或构造键；同型联合和交集合并来源，嵌套及自引用记录的来源可继续查询，合并不改变原调用的记录。
- 证据：`test/feature/definition/field.lua`、`test/feature/definition/special.lua`、`test/vm/evaluation.lua`。
- 代码：`script/vm/field.lua`、`script/vm/type.lua`、`script/vm/annotation.lua`、`script/vm/union.lua`。
- 状态：成立（2026-12-04）；不包含调用对原表的副作用。

## F5 反引号泛型形参从字符串读值解析类型名

- 断言：固定形参上的单个反引号泛型可从字符串字面量或读点已知的字符串解析类和别名，类返回值的成员可求值并跳转。普通泛型保留字符串；找不到类型名时保留同名不透明类型候选，非字符串实参不提供候选。
- 证据：`test/vm/evaluation.lua`、`test/feature/definition/types.lua`。
- 代码：`script/vm/signature.lua`、`script/vm/annotation.lua`。
- 状态：成立（2026-12-04）；未解析名称的候选按名义类型处理，组合形态见 F6。

## 联合形参中的类名模板（2026-12-22）

- 断言：固定的表分支与反引号模板组成联合时，两种顺序和两种函数签名均保留字符串到类型名的推断。具体类的成员可跳转，布尔实参仍有类型不匹配诊断。
- 反例：传表、传类对象或固定分支已经接受该字符串时，不从该值推断类名。没有其他推断来源时返回槽仍为 `any`。
- 证据：`test/vm/evaluation.lua`、`test/feature/definition/types.lua`、`test/feature/diagnostic-vm.lua`。
- 代码：`script/vm/signature.lua`。
- 状态：成立。

## F6 单占位符类型名模板保留形参结构

- 断言：字面前后缀与字符串实参拼接后可解析类或别名；可空包装和数组保留形参结构。数组中的已知字符串可提供候选，具名字段和类对象不提供候选；未解析名称提供同名不透明类型候选。
- 证据：`test/parser/snapshot.lua`、`test/vm/evaluation.lua`、`test/feature/definition/types.lua`。
- 代码：`script/parser/cats.lua`、`script/vm/signature.lua`。
- 状态：成立（2026-12-04）；未解析名称的候选按名义类型处理；不包含多占位符模板。

## F7 整体 `missing-global-doc` 范围覆盖函数声明

- 断言：全局函数没有签名文档、参数或返回值需要单独报告时，整体缺文档诊断范围从 `function` 关键字延伸至对应的 `end`。
- 证据：`test/feature/diagnostic-vm.lua`（精确标记无注解全局函数声明范围）。
- 代码：`script/feature/diagnostic/providers/missing-global-doc.lua` 使用函数声明节点范围。
- 状态：成立（2026-12-05）；按确认结果兼容旧回归范围。

## Custom 签名转发与接收者

- 自举类库（2026-12-29）：`test/feature/constructor.lua` 直接加载 `script/class.lua`。已知类名和 `Class` 声明的类表都能携带可选初始表，实例保留字段补全、定义与继承的初始化签名。未声明的类名和动态字符串不猜实例。布尔值传给类名或初始表都报参数类型不匹配。

- 断言：`Constructor<T, Method>` 通过通用成员查询和签名变换转发方法的参数，省略接收者，返回目标类型。冒号方法的隐式接收者不占参数槽，点号方法或函数类型可以显式提供首槽 `self`。未知方法或循环引用不生成签名。
- 证据：`test/vm/forward-signature.lua` 验证可选参数、变参、重载、跨文件泛型约束及其替换和撤销。`test/feature/constructor.lua` 使用生成的内置库检查悬浮、签名帮助、参数数量和错误类型位置。
- 代码：`script/vm/annotation.lua` 提供 `lua.member` 和 `lua.signature`。`script/vm/signature.lua` 重建独立返回槽，`script/vm/signature-overload.lua` 处理重载及可调用值。原始调用诊断直接拒绝包裹签名的别名，改为通过 VM 解析后，错误参数会被报告。
- 状态：成立。

## 运算符声明（2026-12-14）

- `test/vm/operator.lua` 验证独立声明、原生计算、原方向优先、反向回退、类内简写、继承、类表调用和泛型返回。仅凭结构可赋值会把普通加法和拼接误判为无关类的运算，操作数必须保留类声明身份。
- `test/feature/diagnostic-vm.lua` 验证未知名称及比较返回类型定位，兼容省略参数的类内声明。
- `test/vm/operator.lua` 验证声明为 number 的操作数也优先执行内建数值规则。无法确定整数或浮点时保留 number，位运算为 integer，普通除法为 float。

## 标准库兼容写法（2026-12-22）

- `test/feature/diagnostic/version.lua` 在 Lua 5.1 和 5.5 双向验证调试库函数和解包函数的回退。直接引用缺失函数得到 `version-mismatch`，同名局部变量、未知拼写和第三方库条件沿用各自的规则。单行禁用未定义字段不会屏蔽版本警告。
- 同一测试验证字段、别名和全局名的存在性判断。要求两项都成立的分支可以安全调用其中一项，只要求一项成立时仍可能缺失。先调用再回退仍报告版本不符。
- `test/feature/diagnostic/deprecated-meta.lua` 对照同一段源码，Lua 5.4 的两处版本警告落在成员名上，Lua 5.5 只在非法实参上报告参数类型不符。

## 标准库与第三方库版本（2026-12-16）

- `test/feature/stdlib.lua` 对照六版生成声明的补全集合、返回值位置、GC 选项及参数诊断。Lua 5.5 切换模式的三个尾参分别报告多余，Lua 5.4 接受这三个参数。
- `test/feature/diagnostic/version.lua` 验证局部变量遮蔽、重赋值、项目补充成员和显式禁用都不会得到无关的内置版本提示。共享文件打开后在两个工作区切换，内置缺失提示与第三方库条件分别按各自配置生效。
- `test/feature/diagnostic/version.lua` 中跨文件全局表方法只查字段定义时漏报。沿用 VM 的完整定义查询后，全局函数、表方法、字符串索引和声明字段均按目标位置判断，更新或撤销条件后不再沿用旧提示。

## 注解语法诊断（2026-12-18）

- `test/feature/diagnostic/push.lua` 中，注解和正文的非法转义使用同一码，分别为 Warning 和 Error。转换目标中缺少右方括号、内联类型中缺少右花括号属于注解错误。未闭合的长注释仍为 Error。
- `test/feature/diagnostic/pull.lua` 中，快速诊断和完整诊断对注解函数参数分隔符和 Lua 缺失表达式给出相同的分级。
- `test/feature/diagnostic-vm.lua` 中，参数逗号或逻辑运算符前的诊断指令不会截断表达式。下一行的未定义全局名被抑制，隔行仍报告。
- 本地标签 `3.19.4` 的 `script/parser/luadoc.lua` 把 `any...` 整体读作无类型的参数名，解析警告为零。`script/vm/function.lua` 只对参数名恰好为 `...` 的情况放开参数上限。使用 `...: any` 才同时得到变参名和类型。

## 类型列表和普通说明（2026-12-18）

- `test/parser/snapshot.lua` 检查类型、泛型、变参、继承、别名和转换列表的最后一项与尾注共存。空白后的方括号键带赋值说明时归入尾注，没有赋值说明时保留索引节点。
- `test/feature/diagnostic-vm.lua` 验证空行隔开的独立类声明不再绑定下一条常量，紧邻类声明的错误赋值仍报告。

## 函数签名文档的分支和可见范围

- 断言：公开和内部签名检查可独立启用。签名缺项按函数和返回位置合并，旧规则与严格规则不会在同一处重复报告。
- 证据：`test/feature/signature-doc.lua` 验证条件分支、循环、内层函数、方法、变参、表构造式、别名和源码抑制。`test/config/compatibility.lua` 验证默认 Warning 和 None。`test/feature/meta-exports.lua` 保留原有导出范围。
- 反例：单独开启公开检查不要求内部表、受限成员和普通匿名回调写文档。完整的返回组不会因分支较短而缺项。旧签名规则不要求为完全没有注解的局部函数补签名。
- 代码：`script/feature/diagnostic/signature-doc.lua`、`script/feature/diagnostic/providers/strict-signature-doc.lua`、`script/metaprogram/exports.lua`。
- 状态：成立。

## 数字候选

- 证据：`test/parser/snapshot.lua`、`test/feature/completion-vm.lua`、`test/feature/diagnostic-vm.lua` 覆盖带符号的十六进制数字、小数与后续联合成员，按值匹配并按原拼写补全。普通十进制整数联合保留原有默认候选规则。
- 代码：`script/parser/cats.lua` 使用运行时代码同一数字扫描入口，原拼写与数值不同时单独保存。

## 同一行的函数签名归属（2027-01-01）

- 断言：同一行书写多层嵌套函数或相邻函数，`cats-undefined-param` 和 `cats-incomplete-signature` 只检查绑定到当前函数的签名。内层函数没有参数注解时不借用外层声明。
- 反例：注解写成内层的形参名、直接函数实参标注不存在的参数、外层漏写第二个参数均仍报告在对应位置。调用无参函数多传参数仍有 `redundant-parameter`。
- 证据：`test/feature/diagnostic-vm.lua` 中 `local function pool(arg)` 及相邻的参数和签名测试。#3001 的单行示例在修复前报参数 `arg` 未定义，将内层函数换行即可消失。
- 代码：`script/feature/diagnostic/annotation-scope.lua`、`script/feature/diagnostic/providers/undefined-doc-param.lua`、`script/feature/diagnostic/signature-doc.lua`。
- 状态：定向测试通过。

## 类的类型参数作为父类（2027-01-02）

- 断言：`Wrapped<T: Base>: Extra, T` 的第二个父类和 `Direct<U>: (U)` 的父类都由当前类声明。实例化后，继承字段仍按实参检查赋值。
- 反例：相邻类引用同名的 T 或 U 时仍报告 `cats-undefined-class`，未知父类的未知实参另报 `cats-undefined-name`。
- 实测：#2645 在 4.0.11-preview 可读取和跳转到父类的整数字段，但报告 T 未定义。修复后该项消失，整数赋给字符串的诊断保留。
- 证据：`test/feature/diagnostic-vm.lua` 中 `Wrapped<T: Base>` 及相邻用例。
- 代码：`script/feature/diagnostic/providers/undefined-doc-class.lua`。
- 状态：已验证。

## 说明中的 Markdown 列表（2027-01-02）

- 断言：字段、参数和返回值的说明续行以短横线加粗体或链接开头时，保留正文，不解析为类型差集。
- 反例：`A` 和 `- B` 分两行书写时仍生成差集节点。多个字段定义不任选一份说明，续行候选的说明不作为返回槽说明。
- 实测：#2389 的带链接列表在 4.0.11-preview 产生两个未定义类型和缺少闭合符的错误。修复后列表可从字段读取处悬浮，原例的五个具名返回值各自保留说明。
- 证据：`test/parser/cats.lua` 和 `test/feature/hover/choices.lua`。
- 代码：`script/parser/cats.lua`、`script/feature/documentation.lua`、`script/feature/hover/choices.lua`、`script/feature/hover/providers.lua`。
- 状态：已验证。

## 形参列表中的注释（2027-01-02）

- 断言：形参列表中以标签开头的注释不截断形参和函数体，函数前的具名参数注解仍约束调用。
- 反例：省略闭括号时不吞掉后面局部声明的注解；重复逗号仍报缺少参数。列表中的标签不按所在位置自动绑定到参数。
- 实测：#2250 的布局在 4.0.11-preview 会令参数在函数体中成为未定义全局。修正后能解析函数体，省略参数名的回调类型仍有独立的注解错误。
- 证据：`test/parser/snapshot-grammar.lua` 和 `test/feature/diagnostic-vm.lua`。
- 代码：`script/parser/init.lua`。
- 状态：已验证。

## 后备表与实例的同名键导航（2027-01-02）

- 断言：匿名调用结果保留两层表时，赋值左侧的记录键仅沿原表查找。读取按当时命中的来源归属。直接局部后备表拥有唯一构造键时，覆盖前经实例读取的引用可与该构造键相互定位。
- 实测：#2380 原例中，4.0.11-preview 从父表键查引用已不包含子表赋值，反向从子表赋值改名却会修改父表的构造键。加入覆盖前的读取后，子表发起的改名包含 4 处，应为 2 处。加入稳定别名后，写入的新值为 2，别名仍读到父表的 1。修复后两边各自的读写和改名一致，别名读取为 2。
- 反例：保留原表初值为假、同一后备表下不同实例、普通调用返回另一张表。只把可确认的同一原表关联到调用结果。
- 证据：`test/feature/rename.lua` 和 `test/vm/signature-writes.lua`，固定字符串下标与点号另经 stdio 对照。
- 状态：已验证。

## 按位组合实参的代码补全（2027-01-02）

- 断言：按位或、按位与、异或右侧仍匹配原实参位置。匹配的反引号代码优先于同名普通局部项，保留其说明。只替换当前操作数的前缀。
- 实测：#1748 在 4.0.11-preview 和修复前主分支都只剩 13 个同名普通变量，移除同名声明后空白位置没有枚举项。修复后 `draw.CreateFont` 的第四个实参在按位或后得到 13 个枚举项，逐字输入 `FONTFLAG_` 后仍保留 13 项且各出现一次。
- 反例：字符串、回调片段、移位计数、加法、逻辑运算、下一参数和嵌套调用不会借用位标志候选。
- 证据：`test/feature/completion-flags.lua` 与 `test/lsp/completion.lua`。
- 状态：已验证。
