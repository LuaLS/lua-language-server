# 设计备忘与未决记录

## 设计结论备忘

- LuaCats 的 `...X` 与 Lua 5.5 的 `...name` 是**两层**含义，保持现状、不做统一：
  - LuaCats（注解层）：`... X` = 不定长元素类型；`...X` = 隐式泛型 pack 绑定（`cats/param.lua`）；
    `---@return ...R` = 解包多值。X 是**类型名**（泛型），描述的是"值"，本身不产生表。
  - Lua 5.5（语法层）：`function f(...args)` 里 `args` 是**变量**，绑定一张 pack 表（整数键 + `n`），
    由 coder 自动补 `{ n: integer }`（`script/vm/coder/function.lua`）。
- "返回一张带 `n` 的表"（如 `table.pack`）用表类型表达即可：`T & { n: integer }`
  （`test/node/pack.lua` 已钉住 `intersection{tuple, {n}}` 的行为）。因此 `table.pack` 的元声明无需改动。
- **旧版内联 `fun` 的返回值边界**（`parser/ast/cats/function.lua`，已由[当前设计](v4-design.md#内联函数的返回值边界)替代）：默认把 `,` 让给上一层，**自己要多返回值就加括号**。
  1. **spread 只能是最后一项**：裸 `...`（原先会退化成名为 `...` 的普通返回值）与 `:...R` 都让返回值列表就地结束，
     其后的 `,` 归外层。语义上 `return ...` 之后不可能再有返回值，这条不需要上下文判断。
  2. **列表项的类型值里，无括号返回值列表只取一项**：形参/返回值/表字段的类型值走 `parseCatListValue`
     （`Ast.catInListValue`）→ `parseCatReturnList(noComma)`；`fun(): (a, b)` 这类**带括号**的仍然是贪婪的
     （括号即显式终点，这就是「要多返回值就加括号」）。
  3. **逗号还给外层**：`, ` 之后解析不出返回值时恢复 `lexer.ci`，不静默吞掉分隔符。
  不受影响的既有写法：`---@type fun(): boolean, number` 保持贪婪（`---@type` 的项不走 `parseCatListValue`，
  由 `test/coder/metatable.lua` 钉住）；多行续行 `---@type fun<...>(a: T1, ...: T2)` + `---, desc: string`
  也不受影响（顶层 fun 不在列表项位置，由 `test/parser/ast/cat.lua` 钉住；具名返回值在 `fun` 返回列表里合法）。

## 旧 Node.Type 规则清单

对照基线：本仓库 `688e8c889`。以下是旧引擎行为，不是新 VM 的验收条款。从 `script/node/type.lua` 的入口出发，只追到决定结果的类型注册、继承遍历和表合并；未重跑旧引擎。

| 入口 | 旧规则 |
| --- | --- |
| 名称与注册 | 同一 runtime 的 `rt.type(name)` 复用类型节点。节点分别保存同名 class 和 alias 的声明列表；注册按追加顺序，移除最后一项后清空对应列表，增删均使相关缓存失效。普通注解名经 `rt.type`，已绑定的局部符号或泛型走自己的绑定；可选名并入 `nil`。 |
| 原型选择 | `getProtos` 按泛型形参数量筛选；无实参保留所有零形参原型及登记顺序。有实参还检查约束，再用 `getBestMatchs` 选最匹配的原型。`isClassLike` / `isAliasLike` 判的是登记列表是否存在，不是筛选后是否还有原型。 |
| 类型取值 | 基本类型的 `value` 保留自身。`extendsValue` 先放 `NEVER` 作为再入保护；无 class 和 alias 时保留名义节点，不直接退成 `any`。有 class 时只走类分支；否则将各别名调用结果取联合。旧联合可以保留中间别名的名字，不要求展示时全部展开。 |
| 类的直接字段 | 按原型登记顺序合并各 class 的声明字段。读取值另计入绑定变量字段，但只采纳字面量键，不把动态键写入传播到所有同类变量。 |
| 类的继承 | 按各原型及其声明顺序收集所有直接基类；广度优先展开具名类型和类型调用，用节点身份去重展开，避免继承环死循环。基类可以是类、泛型类型调用或结构表；继承表还会收录基类的绑定变量字段。 |
| 字段冲突 | 读取值的合并顺序是直接字段、绑定变量字段、继承字段。`Node.Table` 默认保留前项；两个字段都能找到表值时才递归合并子字段，普通同键字段不取联合。任一输入表为开放表，合并结果仍开放。 |
| 字段查询与可见性 | `get` 对 `any`、`unknown` 和 `truly` 返回 `any` 且标记存在；没有可展开值的名义类型返回 `never` 且标记不存在，其余委托给展开值。可见性单独查，先查自身，再在继承来源选最宽松的显式标注；无标注不压过显式标注，显式 `public` 最宽松。 |
| 期望类型 | `expectValue` 与读取值不同：class 分支只取合并后的自身声明字段，不从读取值继承绑定变量字段或继承表；alias 分支联合各原型的值。具体转换入口有独立规则，不能用这个 getter 推断所有赋值或传参结果。 |
| 转换 | 目标侧先尝试自定义规则，再处理 class，最后才走 alias。匹配类名的字符串字面量可作为该类；表实参同时具有部分同名字段且缺少其他字段时，只比较交集内的字段类型，其他情况照常比较。自引用比较有 32 层相容兜底。来源侧先处理 alias，再检查同名类型、传递继承和结构值。 |
| 真值与相等收窄 | `truthy` 和 `falsy` 会先检查 alias 分支再通过 `value` 推导；纯类为真，基本类型的默认 `falsy` 为 `never`。`narrowEqual` 单独处理真/假标记、`any` 和 `unknown`，比较值为多值类型时保留两侧；余下按同一节点、字面量/联合和值转换求交集。 |
| 泛型调用与显示 | `Node.Type:call` 是类型层调用，按实参序列缓存 `Node.Call`，不是执行 Lua 函数。默认显示类型名，可配置显示名；展开值可以独立显示结构或联合。 |

### 历史验收证据

- `test/node/view_type.lua`：未声明名称保留自身，多基类字段可见、自身字段压过基类字段、同名别名取联合、联合保留中间别名名、结构表作为基类、互相继承仍能读到两边字段。
- `test/node/alias-ring.lua`：互相引用的别名不被认成表，不会在真值求值中无限递归；旧返回是 `truthy = A`、`falsy = never`。新 VM 已有的「环返回未完成」与它不是同一个结果协议。
- `test/node/cast_table.lua` 和 `test/node/cast_type.lua`：部分字段相容的前提是已写的同名字段相容；不把缺字段与类型不匹配混为一谈。

### 对新设计的约束

- 已确认：命名类型求值合并同名 class 的字段和继承；没有 class 时联合同名 alias；两者同名只取 class。类和别名分别合并，类的同键字段不能套用别名的联合规则。
- 以上优先级适用于本轮命名类型结果。旧实现的部分消费入口先判断 alias，虽然后续还会读取可能已经选择 class 的 `value`，不能据此把「class 优先」或「alias 优先」推广到所有入口。
- 已确认：跨文件的同名 class 声明按文件名排序；普通同键字段发生类型冲突时取排序后的第一项，不取联合。旧版的前项来自登记与继承顺序；新规则要求对同一组声明以任意顺序发布，得到相同的读值。不同目录下文件同名时的次级排序留待设计细化。
- 开放表、推断字段、可见性、泛型实例化、转换和收窄是历史对照，不因记录而进入当前实施范围。涉及它们时再对照对应入口和测试。

## 旧结构与组合类型注解

对照基线：本仓库 `688e8c889`。本节只记录旧源码与已有测试的行为，不是实现规范或兼容性承诺；新 VM 遇到相关需求时单独讨论。未重跑旧用例。

| 类型或操作 | 旧行为 |
| --- | --- |
| 结构表与字段 | 注解结构表由 `cattable` 构造，各字段分别携带键、类型和可选标记。字面量键先查精确键，不命中再匹配可接受该键的类型键；字面量读取不匹配动态写入记录。`any` / `unknown` 键可得到现有值的联合，动态键读取走独立的 `unknownkey` 分支，不传播其他动态写入的值。源码入口为 `script/vm/coder/cat.lua`、`script/node/table.lua`。 |
| 普通表合并 | `mergeTables` 接受显式同键处理函数。默认同键保留较早的字段，只有两边都能找到结构表值时才递归合并子字段；不是同键字段取联合。任一输入表为开放表，合并结果仍开放。源码入口为 `script/node/runtime.lua`、`script/node/table.lua`。 |
| 结构表转换 | 一般按目标键逐项比较读取类型；表类型入口对空源表有相容特例。遇到联合走成员比较，不把联合的字段先拼成一个表再比较；普通表与类类型各有独立的转换入口。源码入口为 `script/node/table.lua`。 |
| 联合 `A \| B` | 展平嵌套联合、按节点去重、丢弃 `never`；可以保留具名类型节点。`true` 与 `false` 合成 `boolean`，已有 `boolean` 时去掉重复覆盖的布尔字面量。旧实现会滤去求值占位，成员全是占位时回退 `any`。源码入口为 `script/node/union.lua`。 |
| 联合读字段与转换 | 每个成员都参与读取，其读值再取联合；任一成员命中即可标记存在，这不保证所有成员都有该字段。转入联合通常匹配任一成员，转出联合检查所有成员，但旧实现跳过 `unknown` 成员。源码入口为 `script/node/union.lua`。 |
| 交集 `A & B` | 构造时拉平、按节点去重。求值会对不含泛型的联合分配交集，并剔除算成 `never` 的分支；兼容字面量保留为更具体的结果，不兼容的基本类型可化简为 `never`。旧实现跳过参与化简的 `nil`，例如 `nil & 1` 得到 `1`，不是按通常集合语义取交。源码入口为 `script/node/intersection.lua`。 |
| 交集字段 | 合并各结构表的不同键，显式用交集函数处理同键值。tuple 在这条路径按整数键投影成表；若还剩其他约束，就保留交集节点，查询时将其他可读成员命中的同键值继续相交。这里不走普通表合并的前项优先。源码入口为 `script/node/intersection.lua`。 |
| 数组 `T[]` 与 tuple | 数组以一个元素类型描述正整数索引。tuple 是一张有序位置表：构造保留各位置的类型，读键委托给内部 `List:select`。数组转 tuple 时按旧特例比较元素类型与各槽位而不检查长度；tuple 转数组则通过列表比较元素。源码入口为 `script/node/array.lua`、`script/node/tuple.lua`。 |
| 多值列表与 pack | 列表描述参数或返回槽位，不等于运行时的一张 tuple 表。它保存最小、最大项数；越过有限最大项返回 `nil` 且不命中，超过最小项通常把 `nil` 并入槽位；无界单元素列表有不加 `nil` 的旧特例。旧泛型 pack 可以绑定为 tuple；返回 `T` 是一个值，`...T` 才展开成多个槽位。源码入口为 `script/node/list.lua`、`script/node/pack.lua`、`script/node/spread.lua`。 |

### 历史用例

- `test/node/view_intersection.lua`：不同字段的表相交后两边字段都在；`number & 1` 得 `1`，`number & string` 得 `never`，`nil & 1` 得 `1`，未展开的具名约束可保留。
- `test/node/intersection.lua`：覆盖重复约束化简、保留多成员交集和单结构结果。
- `test/node/pack.lua`：覆盖 `true` 与 `false` 的联合归并、泛型 pack 到 tuple、tuple 展开回多值、tuple 与带 `n` 的表相交，以及不定长返回的槽位选择。
- `test/node/cast_table.lua`：结构表与类的部分字段相容测试；不把这条类转换特例当成所有结构表的合并规则。

## 旧 VM 的其他行为

对照基线仍为 `688e8c889`。以下是旧实现和测试的参考记录，不是新 VM 的验收要求。路径均指该提交；未重跑旧用例。

### 变量、表达式与控制流

- **全局名先经过词法环境**：文件入口把隐式环境变量的写入值设为 `rt.VAR_G`。解析器已给普通名字绑定局部声明时，coder 取该局部的键；有 `source.env` 则取对应环境的同名子字段；两者都没有才直接查 runtime 全局。旧测试先给全局 `x` 赋 `1`，再声明 `local _ENV = { x = 2 }`，前后读取分别得 `1` 和 `2`；另有 `local _ENV = nil` 后读取 `print` 报 `global-in-nil-env` 的测试。前一用例验证词法重绑，不等于测试同一 `_ENV` 变量的流式重赋值。源码：`script/vm/coder/block.lua`、`script/vm/coder/coder.lua`；历史证据：`test/coder/flow.lua`；新诊断回归：`test/feature/diagnostic-vm.lua`。
- **变量读取有多级回退**：旧 `Node.Variable.value` 先找动态键读值或当前读值，再依次回退到期望类型、猜测值、`any`。当前值查询中，若本文件对某全局的写入仍待生效，不用全局聚合值作当前值兜底，避免把自己的后续写入读回来。变量再入时，求值上下文内返回不缓存的占位。源码：`script/node/variable.lua`。
- **赋值不只是替换一个值**：`compileAssign` 同时处理字段登记、注解绑定与写入值。普通表字面量赋值在这条路径不写 `assignValue`，`_ENV` 是例外；匹配到注解时还把变量设为右值的期望类型来源，赋值记录仍保留原右值。要分别对照变量读取、全局环境和字段登记，不能用这一个入口概括所有赋值。源码：`script/vm/coder/state.lua`。
- **逻辑运算保留操作数类型**：`a and b` 左侧为假时取左侧的假值部分，否则取 `b`；`a or b` 左侧为真时取左侧的真值部分，否则取 `b`。旧 coder 用三元节点表达这个选择，而不是一律返回 `boolean`。源码：`script/vm/coder/exp.lua`。
- **字面量折叠与普通运算分开**：旧二元 coder 可直接折叠两个数值字面量或两个字符串字面量的拼接；其他有映射的运算交给 `op.*` 类型调用。它检查的是操作数的源码节点类别，不是先追变量再判断拿到了什么字面量。源码：`script/vm/coder/exp.lua`。
- **不落入后继语句的分支不能污染读值**：旧测试中，`if not x then goto SKIP end` 后、标签前的顺序路径可以把 `x` 收窄为非 `nil`。相同原则还覆盖字段守卫和循环里的 `goto continue`。历史证据：`test/coder/goto-narrow.lua`；不意味着新 VM 要复刻旧的控制流表示。
- **安全访问和调用会带上缺值分支**：标记为可选的字段或调用读值并入 `nil`；普通访问不因此变成可选。源码：`script/node/variable.lua`、`script/node/fcall.lua`、`script/vm/coder/exp.lua`。历史证据：`test/coder/optchain.lua` 的安全字段、调用和索引对照。

### 函数调用与多值

- **重载、函数联合、函数可赋值是三个入口**：调用候选用实参匹配，旧调用节点会对选中的原型建立泛型映射，再处理其返回。重载转换可选择相容签名，函数联合不能套这一规则。函数类型相互转换时参数逆变，即源函数必须能接收调用者按目标签名传来的参数。源码：`script/node/fcall.lua`、`script/node/function.lua`；历史证据：`test/node/overload.lua`、`test/node/function-variance.lua`。
- **选第几个返回值是单独的操作**：旧 coder 用 `rt.select` 表达槽位选择。已知定长返回缺槽时，测试结果是 `nil`；它不是第一个返回值的重复，也不等同于未知函数调用的回退。历史证据见 Git 提交 `3450753ff` 的 `test/coder/multi-return.lua`；新用例见 `test/vm/coder.lua`。
- **表达式断言不自动改写原变量类型**：旧内联 cast 用例中，带断言的表达式结果是 `string`，另一次读原值仍为 `string | nil`；这与作用于后续控制流的变量收窄是不同测试入口。历史证据见 Git 提交 `84529a120` 的 `test/coder/inline-cast.lua`；新回归见 `test/vm/evaluation.lua`。
- **泛型结果可以再取字段**：旧用例用 `---@alias f<T> T['__index']` 对泛型实参取字段，`f<{ __index: 1 }>` 解析为 `1`。这是普通类型索引能力的例子，不代表所有 `setmetatable` 实参都能推断出 `__index`；失败的例子见下方未决记录。历史证据：`test/coder/metatable.lua`。

### 表构造与字段登记

- **隐式整数键只按无键项编号**：旧解析器从 `1` 开始给无键表达式项补整数键，`name = value` 和 `[key] = value` 不消耗编号。历史用例把 `x`、`y`、`['abc']`、`[10]` 与无键项混写，无键项仍落在 `[1]`。源码：`script/parser/ast/table.lua`；历史证据：`test/coder/common.lua`。
- **仅含一个无键 `...` 的构造器有专门分支**：旧 coder 生成 `rt.array(rt.select(varargs, 1))`；普通表字面量则创建 `rt.table()`、标记 `dynamic`，再逐个登记有值的字段。这个特例不推广到混合字段的构造器；开放标记让 `hasDynamicKey()` 成立，不等于缺失的具名字段读取会返回 `any`。源码：`script/vm/coder/exp.lua`、`script/node/table.lua`。
- **计算键要先有可用的求值节点**：旧字段 coder 会先编译作为键的调用、一元或二元表达式，再引用对应的键；方括号键另有 `bracketKey` 标记。历史用例验证这些表达式写在构造器里能完成索引，不断言所有计算键都能推到一个精确字面量。源码：`script/vm/coder/exp.lua`；历史证据：`test/coder/block.lua`。
- **可选字段的值与字段存在标记是两回事**：创建 `Node.Field` 时，可选字段直接把 `nil` 并入字段值；结构表查中精确键仍返回存在标记。没有匹配字段则走表的缺字段路径，两种情况可能都读出 `nil`，但不是同一种命中结果。源码：`script/node/field.lua`、`script/node/table.lua`。

### 字段写入与读取时序

- **赋值记录与读点取值分开**：普通赋值登记带左值位置和所属语句结束位置的 `Node.Field`；变量有 `masterVariable` 时，赋值记录转到主变量。增加或撤回记录会触发缓存失效。`hasAssign()` 查是否有赋值记录，`isDefined()` 还接受只有类型注入的变量；两者都不等同于某个读点已经看到一次写入。源码：`script/vm/coder/state.lua`、`script/node/variable.lua`。
- **环境子字段的同文件写入不能提前充当读值兜底**：`hasPendingLocalAssign` 只看与读点同 URI 的记录；至少有一项同文件写入，且这些写入的语句结束位置均不早于读点，才判为全部未生效。缺少结束位置或已有较早写入都会让这个判断失败。`getGuessValue` 在环境子字段且全部未生效时跳过等价值和父字段值兜底。这不是通用的跨文件写入顺序，也不负责替代流分析。源码：`script/node/variable.lua`。
- **调用结果上的后续字段写可通过交集补回**：当当前值是调用结果的 `select`，旧 `.value` 把主变量的 `childsValue` 与原结果相交。猜测值另有类似分支，但要求主变量有 `assignValue`，且原结果是 `select` 或 `table`。这不同于普通表合并的前项优先，也不同于联合读字段时把缺失成员的 `nil` 带进结果。源码：`script/node/variable.lua`。

### 并行赋值与右值展开

- **赋值列表先在 AST 层分配槽位**：普通赋值和局部声明共用 `convertValuesToSelect`。直接出现的调用或 `...` 都先包装成取第 1 槽的节点；只有最后一个右值符合这个条件且左侧仍缺槽时，才从同一个表达式取第 2 槽及以后。括号表达式本身不是 `call` 或 `varargs`，不会触发这条展开规则；不能由此推断其他语境的括号处理。源码：`script/parser/ast/state/state.lua`、`script/parser/ast/state/local.lua`。
- **多个槽位指向同一右值，不为每个槽复制一次调用**：取槽节点引用原表达式，旧 coder 在第 1 槽编译它，后续槽位引用同一个键，再各自生成 `rt.select`。普通赋值先编译目标表达式和全部右值，再逐槽发出赋值登记；这个顺序是旧生成逻辑，不是交换赋值精度的测试证据。源码：`script/vm/coder/exp.lua`、`script/vm/coder/state.lua`。
- **补位与取槽失败是不同入口**：普通赋值缺右值时写 `rt.NIL`；局部声明已有至少一个初始化表达式但缺位时也补 `rt.NIL`，完全没有初始化式则不提供右值给 `compileAssign`。尾项未知调用仍会生成取槽节点，历史用例中 `any` 函数和未知表字段调用的各槽均得到 `any`，不会当作语法列表缺位一律补 `nil`。源码：`script/vm/coder/state.lua`；历史证据见 Git 提交 `3450753ff` 的 `test/coder/multi-return.lua`。

### 方法接收者与参数期望类型

- **冒号定义的隐式 `self` 绑定到接收者**：解析器给冒号方法定义生成带 `isSelf` 的形参。旧 coder 将其标为类似 `self` 的变量，并在可取得接收者时把接收者设为 `masterVariable`。历史用例中，`function m:init()` 里的 `self.x = 1` 和 `self.y = 2` 会进入 `m` 绑定的类结构，方法签名显示为 `fun(self: A)`。源码：`script/parser/ast/state/function.lua`、`script/vm/coder/var.lua`；历史证据：`test/coder/common.lua`。
- **显式形参名 `self` 不是无条件绑定**：旧 `looksLikeSelf` 除了处理隐式形参，还识别 `obj.field = function(self, ...)` 形态中的首个、没有匹配 `@param` 的 `self`，接收者取该字段的父值。有匹配的参数注解时不走这条启发式。源码：`script/vm/coder/coder.lua`。
- **调用参数列表与期望类型下标分开**：调用 AST 只存源码显式传入的表达式；旧调用 coder 以此构造 `rt.fcall` 的实参，却在每个显式实参连接 `paramOf` 时，为冒号方法访问把签名下标加一。这个偏移属于期望类型路径，不能据此断言 `rt.fcall` 收到了自动插入的接收者。源码：`script/parser/ast/call.lua`、`script/vm/coder/exp.lua`。
- **实参的期望类型不是已经选中的重载结果**：`ParamOf:getExpectValue` 可从函数变量、主变量及等价值枚举签名，把同一个槽位的声明类型取联合；遇到泛型用其约束，跳过 `any`，没有候选则返回 `nil`。普通 `ParamOf.value` 另按 `getParam` 读槽位，找不到时返回 `unknown`。源码：`script/node/param_of.lua`。

### 循环变量与迭代

- **数值 `for` 的边界表达式与索引变量分别编码**：基线把 `for i = ...` 标记为 `loop`，局部变量走普通 `rt.variable` 创建；block coder 编译起始值、上限和步长，但没有在这里从它们推出或写入 `i` 的类型。Lua 5.5 下首个循环变量另有 `isForConst` 标记，用于解析器的赋值检查，不是 `integer` 类型标记。源码：`script/parser/ast/state/for.lua`、`script/parser/ast/state/local.lua`、`script/vm/coder/block.lua`、`script/vm/coder/var.lua`。
- **泛型 `for` 复用函数调用和多值选择**：先把 `in` 后的表达式组成列表，取前三槽作为迭代器、状态和初始控制值，再建模为 `iterator(state, control)`，依次把返回槽写入循环变量。这个入口不按 `pairs` 或 `ipairs` 名称分派，也没有在写槽位时单独删掉第一项的 `nil`；Lua 5.4 及以上解析器计入第四个隐式局部名额，但它不作为迭代器实参传入。源码：`script/parser/ast/state/for.lua`、`script/vm/coder/block.lua`。
- **循环体内的退出守卫能影响后续读值**：历史用例中，`s: string | nil` 经 `if not s then break end` 后，循环体内可继续执行的路径读到 `string`；跳到体末标签的 `goto` 守卫也有同样的断言。用例没有断言退出循环后的类型。历史证据：`test/coder/goto-narrow.lua`。
- **迭代元素推断依赖签名和实参绑定**：旧 `ipairs` 退化用例记录了传参后进入循环、在嵌套分支里读元素字段时的异常结果，不能把迭代调用模型理解为对 `T[]` 总能稳定推出 `T`。复现和背景见下方「已知未决」。

### 类型收窄与减法

- **真假两侧分别求值**：旧 `Node.Narrow` 把真值、按类型匹配、字段判别、相等和调用关联分别交给各自的求值入口，`otherSide()` 切换到同一次判断的另一侧。旧真值测试中 `0` 保持为真，`boolean` 分成 `true` 和 `false`；`any` 的假侧是 `false | nil`，而 `unknown` 的假侧是 `false`。后者是旧类型模型的特例，不是 Lua 运行时规则。源码：`script/node/narrow.lua`；历史证据：`test/node/truthy.lua`。
- **按类型匹配与按值判等不同**：联合的普通匹配可按成员是否能转换到目标拆成两份。判等时，比较值自身若是多值类型，则两侧保留原类型；拿单一字面量比较时，相等侧可变成该字面量，不等侧仍可保留宽类型。例如 `string` 与 `'doc.field'` 比较，两侧分别为 `'doc.field'` 和 `string`，不是把 `string` 整块删掉。源码：`script/node/union.lua`；历史证据：`test/node/narrow.lua`。
- **字段判别筛选的是整个基值成员**：例如 `{ type: string }` 与 `type == 'x'` 比较，基值在两侧都能保留，不把字段改写成 `'x'`；字段恰为 `'x'` 的成员则不进不等侧。旧测试还验证了缺少判别字段的成员可以留在不等侧，以及字段为 `any` 的成员可同时出现在两侧。比较单值时不能简单取相等侧的补集。源码：`script/node/node.lua`、`script/node/union.lua`；历史证据：`test/node/narrow.lua`。
- **调用关联可以跨参数和返回槽位**：旧 `Node.Narrow` 记录要推断的槽位、用于判定的目标槽位以及匹配方式。已知候选值时逐个试函数原型，布尔候选拆成 `true`、`false` 检查，并可先从当前槽位推断泛型再检查目标槽位。当前值为 `any` 或 `unknown` 时另走从目标反推的路径。这是旧节点能力，不等于所有普通调用都会触发收窄。源码：`script/node/narrow.lua`。
- **类型表达式减法不等于判等的不等侧**：旧 `Node.Subtract` 先化简两侧，再按左侧成员能否转换到右侧做整项移除；泛型、`any`、`unknown` 有保留特例，移空返回 `never`。这里只记录 `catsubtract` 类型表达式，不套用到 `---@cast` 指令。源码：`script/vm/coder/cat.lua`、`script/node/subtract.lua`。

### 泛型绑定与签名来源

- **绑定以泛型节点为键，不以名称为键**：旧 `Node.Generic:inferGeneric` 对同一节点保留第一次绑定，不会因为在另一个槽位再次命中而自动取联合；替换时没有映射就保留原泛型。历史测试还用两个名字相同的泛型分别匹配表的键和值，两份绑定互不覆盖。源码：`script/node/generic.lua`；历史证据：`test/node/infer_generic.lua`。
- **结构匹配可以先形成候选再绑定**：`T[]` 匹配空结构表不绑定 `T`；匹配 `{ [integer]: string }` 可以绑定 `string`；匹配 `[number, string]` 可以绑定 `number | string`。反过来，用 `[T1, T2]` 匹配实际值时按槽位读；匹配结构表还能让精确整数键与宽索引键给出不同结果。这与在多个参数位置反复匹配同一个 `T` 不是同一种联合。历史证据：`test/node/infer_generic.lua`。
- **函数调用从参数列表推断泛型**：旧 `makeGenericMap` 用形参列表匹配实参列表。在有限形参列表的匹配中，遇到第一个不存在的实参槽位，尝试用 `unknown` 匹配该槽的形参，然后停止。形参列表中的不定长尾部另可把剩余实参收成 pack；已绑定且约束为 `truly` 或 `falsy` 的泛型另有收窄步骤。源码：`script/node/function.lua`、`script/node/list.lua`。
- **形参可选性同时影响类型和项数**：旧 `paramsPack` 对可选参数并入 `nil`，下限按非可选参数的数量计，固定上限是声明的槽位数；有可变尾参时上限改为无界。源码：`script/node/function.lua`。
- **注解返回与函数体推断是二选一**：有显式返回定义时，旧 `returnsPack` 只从定义构造，带可选标记的返回值并入 `nil`；没有显式定义时，才对 coder 收集的各条 `return` 按槽位取联合，缺项的 `nil` 可以进入结果。没有任何返回槽位时用空列表。这是旧 VM 的行为，不改变新 VM 当前只消费签名、不读函数体的边界。源码：`script/node/function.lua`、`script/vm/coder/state.lua`。

### 基础类型与签名转换

- **转换有方向，不是判等**：`source:canCast(target)` 会先把直接传入的 Lua 字面量变成节点；同一节点直接通过。其余先问来源侧的 `onCanCast`，没有放行才问目标侧的 `onCanBeCast`。旧缓存按有序节点对记录转换结果；同一对重入时命中的是求值中的占位，旧实现暂时放行，达到递归深度上限也放行。这两项是旧递归护栏，不是已经证明相容。源码：`script/node/node.lua`。
- **`any`、`unknown`、`never`、`nil` 不能套同一条规则**：历史矩阵中，`any` 与 `nil` 双向相容，`unknown` 与 `nil` 双向不相容，但 `unknown` 与数值字面量 `1` 双向相容。`never` 作来源时能转到该矩阵的其他类型；作目标时，矩阵中的 `any`、`unknown` 和 `nil` 都不能转入。历史证据：`test/node/cast_base.lua`。
- **字面量匹配值，宽类型不能倒推成某个值**：`1` 和 `1.0` 双向相容，均可转 `integer`；`1.1` 只能转到更宽的 `number`，不能转 `integer`。宽类型 `number` 不能转 `integer`，`integer` 也不能转成单独的 `1`；相同字符串内容不因引号样式不同而失配。源码：`script/node/value.lua`；历史证据：`test/node/cast_base.lua`。
- **目标的每条签名都要被来源覆盖**：单签名比较把目标参数列表转向来源参数列表（逆变），把来源返回列表转向目标返回列表（协变）。有重载时，每条目标签名至少需要一条相容的来源签名；带重载的占位主签名不计入候选。旧测试中 `fun(number): integer` 可转成 `fun(integer): number`，反向不行。这是函数值转换，不是实参调用时选重载。源码：`script/node/function.lua`；历史证据：`test/node/function-variance.lua`、`test/node/overload.lua`。

### 类型索引与模板

- **类型索引区分字段值和期望类型**：普通 LuaCats `T[K]` 生成 `rt.index`，求值委托给 `T:get(K)`，索引节点自身不保留 `get` 的存在标记；带 `onlyExpect` 的内部索引则调用 `getExpect`。泛型替换同时处理表头和键；若替换需要新建索引，旧代码没有传递 `onlyExpect`，不能假定这个标记总能保留。源码：`script/vm/coder/cat.lua`、`script/node/index.lua`。
- **索引也可以从值反推键**：旧 `Index:inferGeneric` 用传入类型调用表头的 `keyOf`，再拿所得键匹配索引位置的泛型。这和先有 `K` 再求 `T[K]` 方向相反，能反推出什么取决于表头的 `keyOf`。源码：`script/node/index.lua`；历史证据：`test/node/infer_generic.lua`。
- **正向模板以字面量构造类型名**：旧 `Node.Template` 拼接固定片段和泛型绑定里的字面量，再以拼出的名字取 `rt.type`，不是搜索现有名称，也不是返回同内容的字符串字面量。有多个可展开的字面量时取组合所得类型的联合；没有拼出任何名称时返回 `unknown`。历史节点测试中，`X1 | X2` 和 `Y1 | Y2` 生成四种 `xyzX?.Y?.xyz` 名称；这里不据此确认对应源码写法都已接入。源码：`script/node/template.lua`；历史证据：`test/node/generic.lua`。
- **反向模板从实参字面量构造泛型绑定**：旧 `Node.OddTemplate` 在推断时把实参字面量填进模板，用生成的名义类型绑定占位泛型，例如 `abc.` 加 `"X"` 绑定为 `abc.X`。相反，已有绑定时做泛型替换会直接返回首个可用映射，不重新拼接前缀；历史测试中的已有绑定为字符串字面量 `"X"` 时，结果仍为 `"X"`。源码：`script/node/odd_template.lua`；历史证据：`test/node/infer_generic.lua`、`test/node/generic.lua`。

### 自定义别名与元编程

- **定义期和求值期分开**：旧 `catblock` 在 coder 运行时通过 `playground.env` 提供注解块的环境。`alias:define` 当场声明类型参数或设置固定类型值；`onValue` 注册的是别名求值回调。回调按位置和参数名读取类型实参，缺项补 `never`。这走的是类型别名求值，不是执行普通 Lua 函数体。源码：`script/vm/coder/cat.lua`、`script/custom/alias.lua`。
- **联合实参由回调决定是否分发**：同样传入 `10 | 20`，直接用 `c.array(c.args[1])` 得到 `(10 | 20)[]`；显式对每个成员构造数组则得到 `10[] | 20[]`。不是每次类型调用都自动展开联合。历史证据：`test/coder/custom.lua`。
- **回调结果可以随依赖变化重新求值**：历史用例中，回调读取 `XXX.x`，`XXX` 未声明时结果为 `never`，分别登记值为 `123` 或 `345` 的别名后读到对应字面量，撤回又回到 `never`。依赖工作区文件集合的自定义别名还可用 `resetCacheOnScopeChanged` 声明该依赖。源码：`script/custom/context.lua`、`script/custom/alias.lua`；历史证据：`test/node/custom.lua`。
- **撤回定义不等于删除名义类型**：coder 持有 playground，playground 持有自定义别名；历史测试释放 playground 后，`Test` 的展开值从 `1` 回到名义类型 `Test`。为 hover、补全和跳转注册的回调另有独立入口，不改变别名的值求解。源码：`script/vm/coder/cat.lua`、`script/custom/playground.lua`、`script/custom/alias.lua`；历史证据：`test/node/custom.lua`。

### 文件与缓存

- **按 URI 保留文件对象，按文档版本和 runtime 世代判断是否重索引**：同步索引在旧版本已覆盖当前文档且世代一致时跳过；需要更新时，先生成新 coder，释放旧 coder，再运行新 coder。异步入口可等待正在做的索引；等待期间被更高版本取代的请求可以跳过。源码：`script/vm/vm.lua`、`script/vm/virtual_file.lua`。
- **索引的撤回挂在 coder 生命周期上**：旧中间代码把已登记的清理动作逆序绑定到 coder；赋值登记与变量、类之间的关联有对应的撤回动作。删除文件走文件对象的销毁路径，重索引则释放旧 coder。基线虽然仍有 `VM.Contribute`，其 `commit` 和 `revert` 的实际登记代码已停用，不能把它当成运行中的撤回入口。源码：`script/vm/virtual_file.lua`、`script/vm/coder/coder.lua`、`script/vm/coder/state.lua`、`script/vm/contribute.lua`。
- **全局定义位置不只靠文件内偏移区分**：旧目录用例在第三个文件查询 `foo` 的定义，先索引 A，只返回 A；再索引 B，返回 A 和 B。即使 A、B 中两个定义位于相同偏移，或者改走异步索引，也要保留两个 URI。这里验证的是定义位置更新，不是断言 `foo` 的类型如何合并。历史证据：`test/project/global-cache.lua`、`test/project/global-cache2.lua`。
- **文件顶层返回值是单独的查询入口**：根块编入 `@main` 函数记录顶层 `return`，虚拟文件通过 `getMainReturn` 取结果；旧模块用例通过 scope 查询命中文件的顶层返回，而不是从全局声明表找模块值。源码：`script/vm/coder/block.lua`、`script/vm/virtual_file.lua`；历史证据：`test/project/require.lua`。
- **节点依赖用于定向失效**：读其他节点时可通过 `addRef` 登记弱引用依赖，`flushCache` 将节点交给 runtime 收集；实际清理也会清转换缓存。旧测试验证增删表字段、改类以及改函数后，已查询过的派生结果可以更新。源码：`script/node/ref_module.lua`、`script/node/runtime.lua`；历史证据：`test/node/flush.lua`。
- **求值期间缓存身份稳定**：旧 runtime 每个协程维持求值上下文栈，嵌套求值压入独立上下文，退出后恢复外层。缓存锁归零才应用待处理的失效，异常也会清理上下文。历史证据：`test/node/eval-context.lua`，包括求值内读到旧缓存、退出后读到新值。与新VM 的嵌套复用、整代失效不是同一种机制。
- **模块路径搜索与模块结果分开**：默认 `scope:searchFiles('a.b')` 可同时列出 `a/b.lua` 与 `a/b/init.lua`，分别标记 `?.lua` 和 `?/init.lua`；`pathStrict` 会限制根下子目录的后缀匹配。模块结果另经泛型签名及 `Module<T>` 自定义 alias 求值，历史用例可以让同一套调用机制从模块名字面量取得结果。历史证据：`test/project/require-path.lua`、`test/project/require.lua`。
- **模块缓存对候选集合的变化敏感**：旧用例先在工作区未加载完整时通过 `?/init.lua` 得到 `log/init.lua`；根目录的 `log.lua` 加入后，应重新解析到优先的 `?.lua` 结果，不继续用旧命中。历史证据：`test/project/require-cache.lua`。

### 调用候选与返回合并

- **求返回值时的候选回退，不代表实参合法**：`FCall` 枚举函数并排除占位原型；多候选时尝试按实参列表相容性筛选，有至少一个相容项才使用筛选结果，否则保留原候选。单一候选不做这轮筛选。旧排名在至少有一项未超过形参上限时优先这组，否则仍比较超限项；再按声明参数数与实参数的距离、逐槽类型具体程度排序。具体程度使用方向性转换，`any` 较宽。比较无法区分所有候选时可能保留多项，不保证总选唯一签名。源码：`script/node/fcall.lua`、`script/node/runtime-helper.lua`。
- **候选确定后才实例化签名并合并返回**：选中的签名先按实参绑定泛型，仍无绑定的泛型优先用默认类型，再用约束。多个已选签名的返回值按相同槽位取联合，缺项补 `nil`。无可用函数原型时结果为 `any`，取任意槽也沿用该回退；可选链调用则在取每个返回槽时都并入 `nil`。不定长尾部另有合并分支，不可按固定返回项数解释。源码：`script/node/fcall.lua`；历史证据：`test/coder/multi-return.lua`、`test/node/pack.lua`。

### 注解登记与版本特例

- **注解被编译或登记，不等于已改变读值**：`@narrow` 的类型被编译并进入注解组，函数 coder 再将相邻的声明登记为参数名与收窄类型；不能把登记本身当成所有调用点都会收窄的证据。此基线的语句 `@cast` coder 只编译各项类型，不在该入口发出变量写入；它不是内联 cast，也不等同于类型表达式减法。`@see` 与 `@diagnostic` 可进入注解组但不产生求值节点；后者保留组末位置，仍可能影响相邻判断。源码：`script/vm/coder/cat.lua`、`script/vm/coder/function.lua`。
- **Lua 5.5 的显式全局声明与环境仍有关联**：`global` 带初始化值时由 coder 在相应环境子字段登记写入。历史用例中，内层重绑 `_ENV` 后读 `x` 取内层字段，离开后又读外层值；该内层环境声明的 `y` 没有出现在共享 runtime 全局中。命名可变参数 `...args` 走专门的表建模，旧局部变量 coder 给它整数索引和 `n: integer` 字段；该表不等同于注解里的泛型 pack。源码：`script/vm/coder/state.lua`、`script/vm/coder/var.lua`；历史证据：`test/coder/lua55.lua`。

### 类型展示与编译边界

- **展示文本不决定语义**：节点可按值、键、变量、参数或列表来显示；显示器可省略表或函数细节，或者按外部/子类视角筛掉部分字段。这不等于字段不参与类型读取。深度或循环护栏可把显示截成 `...`；列表也会省略中间项。例如历史测试里的长列表显示 `1, 2, 3, 4, ...(+3)..., 8, 9, 10`，但末值仍能读到 `10`。字符串引号可保留原样，转换比较则按字面量内容。源码：`script/node/view.lua`、`script/node/table.lua`；历史证据：`test/node/view.lua`、`test/node/vararg.lua`。
- **旧异步编译只跨线程传中间结果**：worker 用文本、URI 和编译选项生成中间代码与错误；调用侧加载代码，再由文件所属 scope 运行 coder，构建并登记语义节点。不跨线程传旧 AST 或 Node 对象，也不把这条历史流程当成新VM 的设计要求。源码：`script/vm/coder/coder-worker.lua`、`script/vm/coder/coder.lua`、`script/vm/virtual_file.lua`。

### 历史备忘范围

以上按旧 VM 的可观察行为整理：声明和类型运算、变量和字段、函数和多值、控制流、扩展机制，以及文件和缓存。证据分为基线源码路径与历史测试断言；没有重跑基线，也没有逐条迁移 LSP 诊断、补全和跳转用例。文中的旧回退、实现护栏和已知限制均不自动成为新 VM 的要求；与新设计有实质差异时，回到相应入口和用例单独讨论。

## 新 VM：内置类型与收窄（用户已确认）

以下是新 VM 的设定，不是当前实现的验收结果。历史实现只作参考，冲突时以本节为准。

| 类型 | 设定 |
| --- | --- |
| `any` | 表示任何类型，可以任意转换。 |
| `unknown` | 类似 `any`，但不包括 `nil`。 |
| `truly` | 类似 `any`，但不包括 `nil` 和 `false`。 |
| `falsy` | `false \| nil`。 |
| `never` | 不表示任何可能的值，即空类型。 |

- **表读取：值与命中分开。** 读不存在的键得到 `nil`。内部读表接口宜返回 `(值, 是否有定义)`：以字符串键读 `{ [integer]: string }` 是 `(nil, false)`；读 `{ [integer]: string, [string]: nil }` 是 `(nil, true)`。这里的第二项是字段或索引声明是否命中，不是求值是否完成，也不是运行时表里是否储存了非 `nil` 的值。区分两种结果是已确认的目的，其他用途不作推定。
- **分支收窄不拆开放类型的补集。** `if` 中若把 `any`、`unknown` 或 `truly` 收窄到 `string`，正向分支读 `string`，另一侧仍分别是原来的 `any`、`unknown` 或 `truly`，不枚举剩余类型。
- **无写入、无提前返回时可直接恢复。** `if` 的各分支都没有写入被收窄的绑定，且都没有因 `return` 退出时，重新汇流可直接使用 `if` 前的类型，不必实际合并分支结果。如果存在写入或有分支返回，不能使用这条捷径；具体汇流行为另行讨论。

历史对照（`688e8c889`）：`script/node/runtime.lua` 的 `fillPresets` 已使用 `unknown` 和 `truly`（内部槽名 `TRUTHY`），并将 `falsy` 注册为 `FALSE | NIL`。旧 `any` 转换回调排除了目标 `never`，旧 `truly` 的回调则检查另一侧是否有可能为真；不把这些旧转换判据带成新规则。`script/node/table.lua` 的 `get` 已将值和 `exists` 分开，缺失返回 `NIL, false`，命中字段则随值返回 `true`。

## 已知未决

- **整数相容性与数值范围（2026-12-14，备忘，未定案）**

  2026-12-17 复核。下文是 12 月 14 日的状态。当前诊断已读取整数转换开关，[回归](../../test/feature/diagnostic/closed-table.lua#L65)覆盖未知数字传参和切换开关时悬浮不变。其余数值边界仍按原备忘保留。

  V3 的 `script/vm/type.lua` 在关闭 `Lua.type.castNumberToInteger` 后仍检查具体数值能否精确转为整数。V4 的 [类型比较](../../script/vm/type.lua) 已用 `math.tointeger` 判断已知数字，允许 `1.0`，拒绝 `1.5`。当前 `canCast` 也放行值未知的 `number` 和 `float`。配置模板保留了这个开关，V4 的比较逻辑尚未读取它。可对照 [相容性测试](../../test/vm/type-compatibility.lua) 和 [诊断测试](../../test/feature/diagnostic-vm.lua) 中的 `tonumber(v) or 0` 用例。

  后续评估让开关只控制无法确定具体值的数字。已知值在两种设置下都按能否精确表示为整数检查。检查时保留原始数值种类，Lua 函数可通过 `math.type` 区分 `1.0` 和 `1`。按[目标 Lua 的转换规则](https://www.lua.org/manual/5.4/manual.html#3.4.3)考虑整数范围，核对宿主与目标整数位宽、Lua 版本、无穷、NaN、常量折叠和联合类型。开关不应意外改变子类型、索引选择、重载排序或其他工作区的缓存结果。

  先评估复用内核已有的整数相容性判断。若确有接口需要区分只收原生整数与接受可精确转换的数字，再讨论 `IntegerLike`。若只做调用点诊断，可用 `IntegerLike` 作为 `number` 的别名，`Int8` 作为 `integer` 的别名。按展开前的形参类型声明查询实参，由内核检查基础类型，元编程检查附加约束。以下仅演示单个已知数值的检查，查询函数名为示意，尚未实现。

  ```lua
  for arg in argsOfType('IntegerLike') do
      local n = arg:viewLiteral()
      if type(n) == 'number' and math.tointeger(n) == nil then
          push(arg, '该值无法精确转换为整数')
      end
  end

  for arg in argsOfType('Int8') do
      local n = arg:viewLiteral()
      if type(n) == 'number' and math.tointeger(n) and (n < -128 or n > 127) then
          push(arg, '超出有符号 8 位整数范围')
      end
  end
  ```

  实际规则需考虑通过 `each()` 检查多个候选，避免把未知值当成越界或重复报告内核已拒绝的小数。验收可对照 `-129`、`-128`、`127.0`、`128` 与 `1.5`。这类诊断附加的数值范围只在调用点生效。若赋值、返回、重载选择和流收窄也需要范围语义，再评估通用类型约束。

- **从重载的 `never` 分支反推实参（2026-12-13，评估记录）**：用本仓库宿主和进程内 VM，将 `meta/template/basic.lua` 中 `assert` 的两个重载绑定到局部函数，单独切换 `@narrow v`。不加收窄注解时，输入 `string?`、`boolean`、`nil` 的首返回值分别为 `string`、`true`、`never`，独立调用后读回原变量仍是 `string | nil`、`boolean`、`nil`。加普通真值收窄后，前两项读回 `string`、`true`。赋值右侧调用尚未提供相同的调用后收窄。另用局部标记变量验证分支合流，失败分支先改写标记再传入 `nil`，两个重载无论是否带普通收窄注解都保留这次写入，当时换成显式不返回的调用才排除。提交 `afa1a2d4d` 后，改用 `@return never` 的稳定局部调用也能排除此路径。可参照 `test/vm/evaluation.lua` 的真值泛型重载和 `test/vm/narrowing.lua` 的局部收窄用例。
  若以后泛化，只有在重载筛选后能证明某组实参不可能正常返回时，才能从后继路径排除该组合。不能直接减去失败重载的形参域，尤其是成功分支接受字符串、失败分支以 `any` 兜底时。多参数还需保留组合关系。保留普通 `@narrow`，不增加断言专用属性。

- **禁止新增字段（2026-12-13，备忘，未定案）**：旧 V4 基线 `688e8c889` 的 `script/node/view.lua:14` 在 `Node.Viewer.Options` 的可选具名字段之后声明 `---@field [any] never`。同版 `main.lua:6` 还手写了 `never` 类。思路是先匹配已声明的字段，剩余键落到值类型为空的索引签名，拒绝额外写入。现版已有空类型 `never` 和 `exact` 类。后续比较普通表与类的需求，区分只允许声明过的键和初始化后禁止增加新键。评估可选字段首次赋值、动态键、写入 `nil`、读取缺失键和诊断定位，尤其要避免兜底索引把所有未声明字段都解释成已存在。此备忘不改变现有 `exact` 或索引签名语义。

  2026-12-15 已确认[普通表显式限制额外写入](./v4-design.md#普通表显式限制额外写入)。普通表默认开放，可用 `never` 兜底索引拒绝额外写入，具名字段优先。已确认兜底索引也参与整表相容性检查。赋值、传参或返回已有表时，只有确定存在被禁止的额外字段时才据此报告，来源无需证明没有其他字段。动态键、写入 `nil` 和缺失字段读取另行核对。

- **元编程（2026-12-14 已确认方向）**：注释块中的元编程代码使用独立 Scope，纯元编程文件也沿用该语法。具名块按类型、可选属性、静态名称和可选参数书写。诊断 ID 可含连字符，解析时直接收集。诊断 ID 重复时在各声明处警告，按稳定顺序只启用一个注册。单个回调可多次调用 `push` 提交该 ID 的诊断。名称后的参数可跨行，允许字面量、表构造、基本运算和可见常量，单个表构造器可省略圆括号。宿主先收集声明，再求值常量，最后注册入口。常量变动按块更新受影响的注册。正文作为唯一回调按需运行。入口环境直接提供本次调用的输入、查询接口、`push` 和块内的 `cache`，无需传递 `ctx`。保留已有 `@@@ alias` 写法。Plugin 是显式加载入口。共享函数和常量支持文件级 `(local)` 属性，沿用类型名的文件与 Root 可见性规则。同一可见层内重名时在各声明处警告，按稳定顺序取首项，保持引用可用。共享函数体中的函数与常量名按定义文件解析，缓存归调用入口。共享函数环境不提供 `push`，需要时由调用者显式传参。`@@@const` 块按赋值顺序独立求值，初始化只引用本块已定义的名字。导出的常量供共享函数和 provider 直接读取，局部变量不导出。各块隔离可写状态，不提供全局数据贡献接口。宿主调度采用定制 Lua 运行时中独立于调试钩子的 `Interrupt`，尽量让耗时回调及时让出，并终止超出累计执行预算的调用。块出现语法错误、初始化失败或被删除时立即撤回其全部贡献。运行期回调异常时丢弃出错回调本次的结果，原地清空所属块的整张 `cache`，保留注册并在元编程源码处报告。热更新和慢执行诊断备忘见 [OpenSpec 设计](../../openspec/changes/rewrite-ast-vm/design.md#统一元编程环境2026-12-15首轮实现)。

- **泛型 for 的循环变量在部分时机退回「列表值」**（`facts/returns.md` F3，2026-09-28 新记）：
  `for _, ret in ipairs(returns)` 里，若循环**前**用形参注解比实参宽的调用过同一个表
  （`countList(returns)`，形参 `Obj[] | nil`），循环体内**嵌套 if** 里的 `ret` 会解析成列表值本身
  ⇒ `ret.start` 误报未定义字段。复现：`test/project/repro/ipairs-narrow-field.lua`；
  同族 = 目标工程 `missing-return-value.lua:30/31`、`parser/compile.lua:3451`。
  入口在编码器的循环变量建模（`for` 的 `select(fcall(iterator, {state, ctrl}), i)`）：
  元素类型靠「`ipairs` 调用时泛型 V 的绑定」，泛型绑定一退化（参数是 `truthy` 之类标记）就
  部分路径退回 state。与 `narrowing.md` F19 的「读到未收窄值」重叠，但成因在循环变量本身。
- **`setmetatable` 的 `MT['__index']` 泛型未绑定**（`facts/classes.md` F2，2026-09-28 新记）：
  `setmetatable(t, { __index = X })` 的值恒为 `T & (any | nil)`（`MT` 拿到的是约束 `table|nil`），
  `__index` 的类完全没进返回值。后果：目标工程测试期望报错的
  `---@class B` + `setmetatable({}, {__index = A})`（A 与 B 无继承）在默认配置下不报。
  要先解决「返回位置上按已绑定泛型取字段」。

- **`for` 控制变量的非 nil 收窄带来 1 处新报**（目标工程 `script/library.lua:323`）：
  `local f, err = load(...)` + `if not f then return nil end` + `xpcall(f, ...)` 报
  「Cannot assign `function | nil` to parameter `async fun()`」——`f` 的守卫收窄在这个文件里失效了，
  而该函数里唯一的 `for` 在**后面**（`for k, v in pairs(env)`）。探针（单独复刻这个函数、`tmp/probe-for3`）
  不复现，怀疑是**执行顺序/缓存**层面的敏感（walker 在同一次 flow 里对同一 stack 的写入顺序变化，
  使某处取值退化成 PROVISIONAL → 回退到注解值）。下轮：在目标文件上下文里定位（先看 param-type-mismatch
  provider 对实参取值的来源：是读节点快照还是 `Variable.value` 的实时兜底）。
- **开放表读任意键仍不产生「不可判定」值（已试过，本轮回滚）**：把 `Table:get` 的 miss 在
  `self.dynamic` 时改成 `ANY, true`，目标工程能从 449 直接降到 397（p-t-m −21、assign −18、need-check-nil −8），
  但会**压过更精确的来源**：`t = setmetatable({}, {__index = function() return 42 end})` 的 `t.anything`
  本来由 `T & {[any]: V}` 推出 `42`，加了 ANY 后变成 ANY（`test/feature/diagnostic/undefined-field.lua`
  的假绿断言立刻挂）。根因是 `Union:get` 的 `v | ANY = ANY`、`Intersection:get` 的 `result & partValue`
  都让 ANY 支配。要拿这 −52 得先定「开放表的不可判定值如何参与组合」（不能支配、只能在整条链都取不到值时兜底），
  或是只在表达式键（`unknownkey`）路径上兜底——后者试过（`typeName == 'unknownkey' and self.dynamic`），
  目标 446 但 `script/pub/pub.lua:149` 多 1 条，且 `Chunk[#Chunk]` 一族只修掉一部分（值不是从 `Table:get` 取的）。
  参考：`queue[i].x`、`m.taskMap[id].name`、`Chunk[#Chunk].type` 都属这一族。
- **闭包里守卫收窄外层变量（upvalue）不生效**（目标工程 429 → 428，need-check-nil 57 → 56）：
  ```lua
  ---@type timer?
  local delayTimer
  local function f()
      if delayTimer then delayTimer:restart() end   -- 曾误报 need-check-nil
  end
  ```
  机制：闭包里的 tracer 是新的一层，`getValue(id)` → `getUpvalue(id)` 只在「外层创建点快照值已排除 nil」时才采纳
  （带 nil 的 flow 值被故意拒，含糊值用在闭包里会引入误报）→ 收窄没有基值 → `traceByValue` 直接 return；
  读值退回注解 `timer?` → 报 need-check-nil。
  修法（`script/node/tracer.lua`，落在新的收窄路径上）：`traceByValue` 在基值为空时退回**节点注解值**
  （`getExpectValue()`）作为收窄基值；注解值本身不会比读值更含糊，所以写进分支收窄栈是净收益。
  **`any`/`unknown` 必须排除**：对 `any` 收窄得到的是 `truthy`/`falsy` 标记，写进栈会盖住读值——实测不排除时
  目标从 429 涨到 456（修 2 处、新增 29 处，典型表现 `source.declare`「字段突然不存在」、实参变成 `false | nil`）。
  回归测试：`test/feature/diagnostic/need-check-nil.lua`（`if x then x:m()` / `if not x then return end; x:m()` /
  无注解变量不做收窄三条）。复现探针：`tmp/probe-upval`（3 处 → 0）、`tmp/probe-upval4`（各类守卫形状 0 报）。
- **`parentMap` 收窄回传链把垃圾值写回含糊基变量**（目标工程 428 → 418，undefined-field 59 → 53、
  need-check-nil 56 → 52，无新增）：
  `if src.type == 'getfield' and src.field then ... elseif src.type == 'getmethod' ...` 这类**字段条件**收窄后，
  `traceByValue` 会沿 `parentMap` 一路把结果回传给基变量（`narrowByField`）。基值为 `any`/`unknown`（或
  含 any 的 union / `select` 这类含糊值）时，回传的只是垃圾值（成员被全部过滤成 `never`/`false | nil`），
  而**下一个 `elseif` 分支的基线就是上一分支的 `otherSide`**，于是 `src` 被这个垃圾值盖住 →
  `src.type`「未定义字段」+ `src` need-check-nil（`core/diagnostics/undefined-field.lua:47`、
  `inject-field.lua:103`、`document-symbol.lua:72/75`、`jump-source.lua:42`、`provider/diagnostic.lua:349` 共 10 处）。
  修法：回传前看 `pvalue:finalValue()`，`any`/`unknown` 就不回传（也不继续往上回传）。
  与上一条的关系：入口的 `any` 拦截（不对含糊值做收窄）+ 这里的回传拦截，缺一条都会让目标涨 18~28 处。
  回归测试：`test/feature/diagnostic/undefined-field.lua`（含糊基值的 `if/elseif` 链不报 + 有类型支撑的
  union 仍按字段收窄、`x.bv` 仍报 undefined-field 两条）。
- **守卫收窄后字段读取仍按注解算 nil**（本轮勘查，未落地；目标工程里是大簇）：
  ```lua
  ---@return table?, string?, boolean?, string?
  local function query(a, b) end

  local function f(a, b)
      local t, k, isarray, lastpath = query(a, b)
      if not t then error(k) return end
      if isarray then
          return t.v[k]        -- 误报 need-check-nil
      end
  end
  ```
  复现：`tmp/probe-guard3`（3 处）；`tmp/probe-guard2`（同形状、少两个局部、无中间 if）0 处。
  定位手段（临时插桩，已移除）：① `Coder:finishTracer` 里按 id dump flow；② need-check-nil provider 里打印
  `vfile:getNode(var)` 的 kind/view 与 tracer/cv/sv 标志；③ `W:traceTruthy`/`W:traceByValue`/`W:traceVar` 打印收窄过程。
  结论：**收窄本身是对的**——flow 里守卫是 `{'return', {'condition', {'not', {'ref','t@7:11',...}}}, ...}`，
  `traceByValue` 算出 `narrowed=table / otherSide=nil`（revert 后 otherSide 即非 nil 部分），
  `traceIf` 把 terminated 分支的 otherSide 写回外层 stack（`W:getValue('t@7:11')` 确实是 `table`）。
  问题在**读值路径**：`t.v[k]` 的基变量 `t` 在 flow 里没有独立 ref（只有字段 id `t@7:11.v[unknown]`），
  于是基变量读值只能落到 `Variable.value` → `getExpectValue()` = 注解 `table | nil`；
  字段 `t.v` 同理走 `parentExpectValue` → `(table | nil):get('v')` = `any | nil`。
  provider 取的是 `vfile:getNode(var)`（= `map[key].value`，不触发 walker）→ 拿到注解值 → `mayBeNil` 命中 → 报。
  下轮修法（二选一）：① 让「基变量/字段的节点值」在基变量已被 flow 收窄时按 flow 值派生
  （把 `tracer.deriveFieldValue` 的规则用到 provider 走的 `Variable:getExpect`/`getChild`/`childsValue` 这条路上）；
  ② 让 coder 为「字段链的基变量」也发一个 ref，使 `VirtualFile:getNode` 能拿到收窄后的 currentValue。
  补充观测（下一轮少走弯路）：`W:traceRef` 里打印 `getValue('t@7:11')` 的结果显示，**读点所在 stack 链上拿到的仍是注解值
  `table | nil`**（不是在分支内被盖掉，而是守卫合并写入的值没在链上），而 `if isarray` 的 else 分支读到的是 `never`
  （`traceIf` 合并时把「某分支没记这个 id」当成 nil 参与 union，`rt.union` 退化）。曾试过在 `traceIf` 合并里用
  「合并前的值」补齐缺失分支 → 这条 probe 仍不复位，且 `test.feature.diagnostic` 多出 1 条 `return-type-mismatch`，已回滚。
  目标工程里这一族：`json-edit.lua` 的 `t.v[k]`（10 处）。
  另：`parser/compile.lua` 的 `child.*`（~20 处）除本族外还叠加了**无 `---@return` 的函数返回值推断成 `nil`**的问题：
  `parseExp()` 的返回值推断出来 view = `nil`（只有 `return nil` 那条被算进去），于是 `if child then` 的收窄结果是 `never`，
  后续 `child.start` / `child.parent = rtn` 全部命中 `mayBeNil` 的注解值。这条要单独查返回值推断（`select` + 多 return）。
- 只在目标工程上下文里出现、单独复刻不复现的候选（本轮试过、无果，需要进程内调试）：
  `main.lua:41`（`if key then _G[key:upper()...]`）、`cpp.lua:247`（`if not transition then break end` 之后）、
  `completion.lua:270`（`lines[firstRow]` 得 `integer | nil`）、`provider/diagnostic.lua:349`（`diag.code`）。
  探针：`tmp/probe-args`、`tmp/probe-break`、`tmp/probe-goto`、`tmp/probe-break2` 均无复现。
- **`need-check-nil` 68 处（目标工程）的分类与已定位根因**：按被报变量的初值形态统计
  （临时在 provider 里打印 `var.loc.id` / 初值 kind / 收窄后 view）：
  `select`（`local a, b = f()` 这类多返回值）**36** / 无初值 **20** / `field`（`x = t.k`）11 / `binary` 1。
  这轮定位到的两条，② 已修（见上），① 仍待做：
  ① **「不返回」的分支没被当成终止**（对应「无初值」那一大桶）：
  ```lua
  local f, err
  if name then f, err = loadfile(name) else f, err = loadfile() end
  if not f then error(err, 2) end
  return f()          -- 这里被报 need-check-nil
  ```
  （目标工程 `tools/lua51.lua:161-167`）。我们只认「以 `return` 结尾的分支」是终止的，
  `error()` 不算，于是 `f` 合并出 `nil`。目标工程里 `if not x then` + 换行 `error(` 的写法有 **12** 处。
  修法：支持 `---@noreturn` —— parser 不用动（未知 subtype 的 cat 只是没有 value）；
  coder 给函数发 `setNoReturn()`（`cat.subtype == 'noreturn'`，参考 `async` 的处理，
  但要放在 `#source.childs > 0` 之外，meta 里的 `function error(message) end` 是空体）；
  `Node.Function` 存标记；tracer 在 `traceCallNarrow` 拿到 callee 后把**当前 stack** 标成 terminated，
  并让 `traceIfChild` 里的 `stack.terminated` 与 AST 判定取或（否则会被覆盖）。
  **坑**：这条要靠 meta 给 `error` 打注解才吃得到目标工程那 12 处，而运行期读的是
  `meta/Lua 5.x auto utf-8/*.lua` 这些**生成产物**（源在 `meta/template/basic.lua`），
  改模板不即时生效（要维护者跑 meta 生成）——所以先在测试里用自定义 `---@noreturn` 函数验证功能。
  ② **`---@type T?` + 多返回值初值的局部，guard 收窄在某个读点没生效**（已修，见上一条「字段读取的
  收窄值要跟基变量的 flow 值走」）：`main.lua:41` 的 `---@type string? local key, tail = v:match '...'`，
  后面 `if key then _G[key:upper():gsub('-', '_')] = getValue(value) end`，被报时打印出来的收窄值仍是
  `string | nil`。（当时排除过的复现路径：换 `---@param v string`、去掉/保留 `ipairs` 循环与分支赋值、
  换普通表达式、去掉 `---@type`——都不复现；根因在字段读取的取值来源，不在这些写法。）
- **`---@cast` 在这个分支里还没有实现**（目标工程 `vm/node.lua:351` 的误报挂在它上面）：
  - `parser/ast/cats/cast.lua` 的 `parseCatStateCastItem` 里 `local exp = self:parseCatExp()` 是**影子变量**，
    外层的 `exp` 永远是 nil，所以 `item.type` 拿不到类型（`---@cast x T` 解析出来没有 `T`）；
  - `vm/coder/cat.lua` 的 `catstatecast` / `catstatecastitem` provider 只编译了类型、**不产生任何收窄**
    （源码里写着 TODO）。
  于是 `---@cast c -vm.global` 这类写法对求值毫无影响，只能靠前后条件的收窄链「碰运气」。
  要做的话：先修上面的影子变量，再给 coder 发一条按位置的收窄指令（`+T` 取交集、`-T` 取 otherSide、
  `?` 并入/去掉 nil，参考 `Narrow:narrowEqual` 的 narrowed/otherSide），tracer 侧对**当时的** flow 值
  应用（不能写死成静态值），最后补 `test/node/tracer.lua` 与 `test/feature/diagnostic/` 用例。
- **`---@cast` 已实现（按位置的收窄）；`vm/node.lua:351` 现在卡在「值被物化成表」**：
  - 已落地：parser 影子变量、coder 的 `compileToPrelude` + `{'cast', ...}` flow 指令、
    tracer 的 `W:traceCast`（断言 / `+T` / `-T` 按同名去掉 / `?`）。
  - 已修：**else 分支里的 `---@cast`** —— `parser/ast/state/if.lua` 的 `parseIfChildElse` 原本
    先 `skipSpace` 再 `blockStart`，`else` 后、首条语句前的注解被算进**外层 block**（编译时 tracer
    节点栈 `nodes=0`，指令落在 if 之外、又被分支收窄覆盖）。改成先 `blockStart` 即可。
    钉住：`test/parser/ast/state.lua`（注解必须挂在 else 分支下）、
    `test/parser/ast/cat.lua`（cast item 的 `type` 不再是 nil）。
  - 仍待做（351 的真正卡点）：else 分支里 `c` 的值是**物化出来的表**（字段里全是 vm.global 的成员），
    不是类/别名联合 —— `removeMemberByName` 取不到名字，回退 `rt.subtract(table, type vm.global)`
    也减不掉（我们的「表 → 类」cast 偏严，见下面「表 cast 偏严」条目）→ `removeObject(c)` 仍报。
    下轮从「分支合并为什么把类联合物化成表」查起（`narrowByField` / `mergeTables` 那条链）。
  - 形参（flow 里没有 `var`）目前只支持不带 op 的断言：试过把变量声明节点也编译到前导区来兜底，
    会 `No such key`（它的值引用在别处、更晚才赋值），已回滚。
- **`and`/`or` 节点的子节点不止两个：操作数自己的 ref 夹在中间**（已修，目标 491 → 470）：
  coder 的 `and`/`or` 节点里，**右操作数**会把自己的 ref 和平铺在同一个节点里
  （`{'or', 左, 右的 ref…, 右}`），而 walker 原本只走 `exp[2]`（左）与 `exp[3]`（右）→
  写在条件里的调用（`if not x or isAlias(x, uri) then`）其参数 ref 落在中间、**永远不被走** →
  参数节点拿不到 `currentValue` → provider 退回注解值 → 报 `Cannot assign string | nil to parameter string`。
  改法（`script/node/tracer.lua` 的 `traceAnd`/`traceOr`）：把 `exp[3..#exp-1]` 的中间 ref 在
  **右操作数自己的 stack**（seed 之后）里 `traceUnit` 走一遍（只读，不做 truthy 收窄）。
  注意**不要**顺手把 `right` 改成 `exp[#exp]`：那样会让 `traceCallTruthy` 作用到真正的调用上，
  目标工程多修 4 处但**新增 16 处**（`workspace.lua` 的 `scp and util.loadFile(...scp.uri...)`
  一族），得不偿失，已回退。
  回归测试：`test/feature/diagnostic/param-type-mismatch.lua`（形状必须带前面那条 `==` 守卫：
  `if childName == 'any' then return true end` 再 `if not childName or isAlias(childName, uri)`；
  只写纯 `not x or f(x)` 不复现）。
  效果：param-type-mismatch −17、need-check-nil −3、return-type-mismatch −1；无新增。
  目标工程命中：`vm/type.lua:466`、`workspace/require-path.lua:190`、`provider.lua:1565` 一族。
  走过的弯路：只在 walker 里给参数节点补 `setCurrentValue` —— 拿不到 id，代码根本走不到，无效。
- **`assign-type-mismatch` 65 处（目标工程）= 表字面量缺「已声明的非可选字段」**：
  `parser/compile.lua:2263` 一族的 `node = getfield` 等，值是分批构造的局部表（`{ dot=..., field=...,
  node=..., type='getfield' }`），而 `parser.object` 声明了一批必填字段。属目标工程注解/写法偏松，
  不是本仓库误报（我们只保留「非可选字段必须齐全」这一条要求），不要为它放宽 cast。
- **`need-check-nil` 里 `compile.lua` 的 `local child = parseExp(); if child then ... child.start` 一族**：
  看着像守卫收窄没生效，但同形状的最小探针（单返回 / 多返回 / `---@type` 三种写法，见 `tmp/q27`）
  都不复现，需要在目标文件上下文里继续缩小（先查 `parseExp` 的返回注解与调用点）。
- **`Table:get` 的 valueMap 分支返回字段记录**（已按「provider 侧展开」修掉，目标 470 → 457，13 处）：
  `valueMap` 存的是 `Node.Field`（字段记录），字面量键读命中它时会**直接返回字段节点**，而其他分支
  返回的是 `field.value`；纯值消费方（读 `xx.field` 的 provider）拿到字段节点就判「字段不存在」
  → 目标工程 `completion.lua:1909`（`func.args`）、`code-action.lua:522`、`duplicate-set-field.lua:88`
  一族（就是 `list[#list+1] = x` 后读 `list[1].field` 的形状）。
  试过直接改 `Table:get` 返回 `field.value`：目标同样到 457，但 `test/feature/definition` 挂 ——
  `t.x` 的**定义**要靠这个字段记录的 location（调用栈：`feature/definition.lua:81` 的
  `findCustomDefinitionAliasFromNode` → `rt:getExpectValue` → `Variable:getExpect` → `Table:get`），
  定义侧与读值侧对 `get` 的期望相反。
  最终做法：在 **`feature/diagnostic/providers/undefined-field.lua`** 里加 `unwrapFieldValue`
  （沿 `field.value` 展开、union 逐成员处理），只影响这一个 provider，0 新增。
  遗留的语义问题：字段读取的 `get` 该返回值还是字段记录要统一定下来（定完 definition 侧改走
  `fieldMap`/`valueMap`，`Table:get` 再统一返回值）。这个形状在测试 harness 里不复现，回归以目标扫描为准。
- **`local child = parseExp(); if child then child.start …` 一族（`need-check-nil`，compile.lua ~5 处）**：
  在目标工程里给 `child@3033:11` 打断点式日志，tracer 走出来的读值是 `never` 和一个 `select`（view `nil`），
  但 provider 仍报 need-check-nil（说明它读到的不是 tracer 的值）。用标注过的返回（`---@return A?`）、
  无注解单返回/多返回（`tmp/q29`、`tmp/q30`）都**不复现** —— 目标工程的 `parseExp` 无返回注解且返回值
  极其庞杂，得在目标文件上下文里继续缩小（下一步：在 need-check-nil provider 里打 `var` 的 alias 与
  `getCurrentValue`/expect/guess 三段来源）。
- **开放表还差「动态/表达式键读取」**：`setDynamic` + provider 出口 + `mergeTables` 传播只覆盖
  「字面量字段读」；`queue[i].x` 这类**表达式键读取**仍被当成 `nil`（`nextTask = queue[i]` 之后
  `nextTask.removed` 报未定义字段、`nextTask.id` 报 need-check-nil）。
  这是我自己的语义结论（开放表 = 任意键都可能存在、值不可判定），不是拿别的实现当判据。
  已试过在 `Table:get` 里给 `self.dynamic` 返回 `ANY, true`（两处：空表提前返回 + 未命中字段），
  结果：① 表达式键读取走的是 `Variable:getChild` 那条路，**根本不经过 `Table:get`**（加打印验证命中 0 次），
  所以对 `queue[i]` 无效；② 反倒把 `---@type string local s = t.anything`（`setmetatable{__index=函数}`）
  这类**故意用 `__index` 函数返回值**的解析压成 ANY，打破 `test/feature/diagnostic/undefined-field.lua`
  里那条「防止退化为 unknown 的假绿」的断言，目标工程还多出 2 条 `any | nil` 的 param-type-mismatch。
  已回滚这两处，只保留 `mergeTables` 传播。下轮要从 `Variable:getChild`/索引读取那条路入手，
  并把 `__index` 的处理排在开放表兜底之前。

- **收窄可以传进闭包了**：外层 block 走到闭包创建点时，把当前收窄快照推给内层 tracer
  （coder 侧在父 flow 插 `seed` 入口 + `setParent`；walker 侧 `getValue` 查不到时查这份快照，
  必要时先触发外层 walk），并让闭包继承外层"已可见变量"集合（upvalue 读取才会挂 tracer）。
  典型修复：`script/config/loader.lua:75` 的 `pcall(function() load(buf, ...) end)`。
  目标工程扫描 792 → 722（param-type-mismatch −18、undefined-field −18、need-check-nil −34）。
- **闭包收窄带来的一族新报**：闭包内读外层变量改成走 flow 后，某些变量的 flow 值
  （分支合并出来的宽 union，常含 `nil`）比原来的注解/赋值推断更宽，于是新报
  （目标工程里 18 条，主要是 `json/jsonc/json-edit` 的 `string_sub(statusBuf, statusPos, ...)`）。
  该族是「闭包收窄可以传进闭包」这次改动引入的（改动前后本仓库自扫对比可见），属我们新增；
  收敛方向：让「外层 flow 值本身带 nil」的变量不挂 tracer（试过两种跳过策略，反而更多，已回滚）。
- **表 cast 偏严（仅剩非可选字段）**：`Table:onCanBeCast` 会遍历期望类型的全部键，
  非可选字段在字面量里缺失时我们报 `assign-type-mismatch`。
  可选字段（`b?`）已按语义放行；剩下的偏严暂不处理，等再遇到同类误报时评估是否放宽
  （放宽需同步更新 `test/node/cast_table.lua` 的严格断言）。
- **`redundant-parameter` 没算末位实参的多返回值展开**：`callArgs = #args`，
  所以 `converter.position(guide.rowColOf(x))`（`rowColOf` 返回 2 值、`position` 收 2 个）
  可能被报「expects a maximum of 1 argument(s)」。`missing-parameter` 已改成按展开计数
  （`#args - 1 + 末位调用的 returns.min`），但 `redundant-parameter` 还没跟；不跟只是漏报（假阴性），
  不会误报，暂不动。
- **`?` 后缀只在部分类型表达式上生效**：目前只有 `catid`（`integer?`）和 `catarray`（`integer[]?`）
  会并入 nil，其余类型表达式仍然丢掉 `?`（探针实测）：`(integer)?` → `integer`、`fun()?` → `fun()`、
  `{ x: integer }?` → `{ x: integer }`、`integer[integer]?` → `nil`（顺带暴露 `catindex` 的值本身也可疑）。
  根因是 `coder/cat.lua` 各 provider 自己拼 `{key} = ...`，没法在 `Coder:compile` 里统一补
  （中间码的 key 只能写一次，二次赋值会报 `Key already exists`）；要修得逐个 provider 处理
  （多语句的 `cattable`/`catfunction` 还得先写临时 key）。目标工程没有用到这些写法，先只修已验证的
  `catarray`，其余等遇到真实误报再说。
- **`redundant-return-value` 取错了返回值**：`local max = funcNode:getReturnCount()` 拿到的是
  `min`（该函数返回 `min, max or nil`）；目标工程现存的 1 处（`script/locale-loader.lua:16`，
  闭包 + `setmetatable` 折叠）还叠加了 `returnsPack` 缓存/空列表的问题，单独改成 `max` 不够，
  需要一起看。
