# Tasks

> 当前优先事项（2026-12-02 用户确认）：把 `test/parser`、`test/coder`、`test/node`、`test/feature` 里的旧测试按此顺序依次迁移到新测试。这四个目录迁移完成之前，不做其他开发或迁移工作，也不推进本清单的其他任务。

## 1. 独立 AST 里程碑

- [x] 1.1 从 Git 基线 `688e8c889` 记录目标工程诊断报告和可重复的性能基线，保存扫描条件与实际结果；对无法测得的指标注明原因。
- [x] 1.2 实现局部声明、整数字面量与读取所需的新 AST 快照；用解析单测检查节点 ID、树结构和独立字节范围。
- [x] 1.3 对照本仓库既有用例分批完成 Lua、LuaCats、语言配置和错误恢复的解析迁移；用 `--test parser.snapshot` 验证语法结构、注解附着、节点字节范围和错误恢复，不要求 VM 求值、worker 发布或 LSP 接入。

## 2. 最小 VM、换代与线程交接

- [x] 2.1 实现最小 VM 绑定与读取；单测从 `local x = 1; return x` 的 AST 取读取 ID，断言 VM 得到 `1`，不经过 worker、文档光标或 LSP。
- [x] 2.2 实现同代复用和两层缓存整代失效；双文件单测先验证同代命中，再只改 B，证明 A 和 B 的旧图与旧值均未复用，且 A 的 AST 不变。
- [x] 2.3 实现快照、薄声明索引和缓存换代的一致发布；用单测覆盖删除、求值期间等待发布、嵌套求值、异常退出与未完成结果不入缓存。
- [x] 2.4 改为 worker 返回 AST 快照；用真实线程往返测试验证节点结构和位置，并用可控顺序测试证明迟到结果不覆盖较新版本或触发换代。

## 3. 旧引擎退役与接入

- [x] 3.1 移除旧 AST 对象表示、Coder、Node 与旧 VM 主链、反向依赖失效机制及专用注册入口；普通启动明确报告新引擎尚未接入，独立快照测试仍通过。保留对外行为用例和可迁移语义用例，不保留兼容层。

3.2 按下列能力迁移既有语义断言。每项用新 VM 单测直接验证源码的绑定、值或类型，不经 LSP，不以旧指令或对象布局为契约。

- [x] 3.2a 绑定与声明：验证局部变量、参数、闭包、分支与循环体的词法绑定；跨文件共享默认 `_ENV` 及全局 `class`、`alias` 声明。断言读取绑定到正确的声明，而不只是索引中存在同名条目。不扩展 `require` 的跨文件声明绑定；保留 VM 内部 `getMainReturn(uri)` 供模块求值使用。
- [x] 3.2b 调用与返回：调用仅消费签名；签名构造期按函数体 `return` 位置推断返回值，但不把未标注形参与返回的关联提升为泛型（`local function f(x, y) return y, x end` 为 `fun(x: any, y: any): (any, any)`，不是 `fun<A, B>(x: A, y: B): (B, A)`）。验证未标注的 `identity` 返回 `any`，显式泛型签名按实参绑定类型，变参与多返回值按签名展开。覆盖签名或返回集合未就绪时不缓存完成结果、就绪后可重试，并区分完整的 `any` 返回。
- [x] 3.2c 基础表语义：用 VM 回归验证普通字段读写、直接字段命中和方法调用。元表行为经泛型签名注释表达（见「泛型签名类型索引返回」，已验收 `T & MT['__index']` 与自引用元表）；用户确认已满足需要，不再另做 `setmetatable` 自动推断或对对象别名的写入传播。
- [ ] 3.2d LuaCats 类型语义：将注解转换成与未标注函数相同的签名抽象；验证类型标注、类、别名、继承、泛型与重载的实际语义。标准库行为注解安排在 LuaCats 接入的最后。
	- [x] LuaCats 重载：对照旧重载与 flow 用例，验收签名匹配、返回槽合并和读点收窄；区分重载集合与普通函数联合，不迁移旧 Node 内部实现。
	- [x] LuaCats 函数签名相容性：迁移旧重载集合对函数类型的覆盖规则；目标签名逐个由源重载匹配，普通函数 union 仍要求每个成员相容。
- [x] 3.2e 控制流与收窄：形成类型收窄的初步流分析方案，不以完整覆盖分支、循环、跳转和提前退出为初版验收条件。

## 4. 最终验证

- [x] 4.1 运行 `bin\lua-language-server.exe --test`，确认当前启用的全量测试通过；语法错误直接用 AST 快照验证，不要求接入语义诊断。处理本仓库问题面板中与本变更有关的 error、warning 和 information，该检查不等于验证新 VM 的语义诊断。
- [x] 4.2 通过 `--test project.snapshot --test-project=<目录> --mem-limit=2` 递归加载目录中的 Lua 文件，直接通过新 AST 与 VM 检查语义、记录加载与求值耗时及 Lua 堆内存。不依赖 LSP 或完整诊断管道；默认夹具断言跨文件返回值。
- [x] 4.3 将实测结论上提为事实台账条目，运行 `--test tools.facts` 校验引用。

## 5. 初版之后

- [x] 5.1 基础求值边界修正：验证 `local x = 1; return x` 读取 `integer` 而非字面量 `1`，后续赋值不改变隐式声明类型；`local x = 1 + 1` 的右侧可折叠为 `2`，而 `local x = 1; local y = x + 1` 不从变量初始化传播常量。回归当前启用的全量测试，不接入流分析或目标工程语义诊断。
- 3.3 文档与 LSP 接入：用跨文件悬浮更新验证端到端换代，再恢复补全、跳转和语法诊断回归。LSP 的语法诊断直接消费 AST 输出，不依赖 VM。恢复补全后再比较编辑后首次补全延迟。
- [x] 5.2 局部控制流扩展：用独立 VM 用例验收循环的初次进入、回边与出口、最近循环的 `break`、词法标签的 `goto`，以及绕过守卫或写入导致的事实失效。不扩展字段和调用收窄。
- [x] 5.3 固定字段判空：验收点号和字面量键的同一性，以及重绑、可能命中的写入和未知调用造成的事实失效；不扩展动态键的收窄事实、别名间传播和调用签名收窄。变量键写入保留字段写入记录，求值期能确定键时按该键参与读取。
- [x] 5.4 稳定局部调用不正常返回：验收未重绑的局部目标及别名、分支和闭包重绑、普通与可选调用；不修改返回值求值，不迁移包装函数推断与标准库行为。
- [x] 5.5 稳定局部调用的真值断言：验收固定形参位置、正常返回后排除 `false` 和 `nil`、真值与非空合流、写入失效与重绑；不做显式类型断言或标准库 `assert` 迁移。
- [x] 5.6 稳定局部调用的显式类型断言：验收 `string | nil` 和 `any` 收窄为 `string`、不相交时保留原类型、正常返回、合流和写入失效；不迁移全局 `assert`。
- [x] 5.7 真假分支收窄：用独立 VM 用例验收局部和固定字段、`any` 在真值侧读作 `truly` 和假值侧读作 `falsy`、`not` 交换两侧、合流和写入失效；不处理短路表达式，声明类型不变。
- [x] 5.8 短路流与操作数结果：独立验收 `and` / `or` 的右侧读点、条件出口、调用失效与值位置合流，以及确定跳过、筛选左值、合并可选右值和单返回槽位。运行全量测试及 `tools.facts`；目标工程语义诊断未启用，基线不可测。
- 流分析完成后再接入语义诊断，恢复语义诊断回归并比较目标工程诊断基线。

## 6. 逐批接入历史测试

- [x] 6.1a AST 首批：旧 `test/parser/ast/` 的 `nil`、`boolean`、`string`、`number`、`comment` 共五组源码，接入 `test/parser/lexical.lua`，验证快照种类、解码值、字节范围及错误恢复。旧字段差异见设计中的迁移记录。
- [x] 6.1b AST 第二批：复核旧局部声明、表和表达式，在 `test/parser/snapshot.lua` 验证节点、恢复和优先级；等价用例不重复注册。
- [x] 6.1c AST 第三批：复核旧语句、块和主块，在 `test/parser/snapshot.lua` 验证子节点顺序、作用域边界对应的语法结构、空主块及 `//` 配置分歧。
- [x] 6.1d AST 第四批：复核旧 LuaCats 和可选链；验收注解结构、可选后缀、源码范围与错误恢复。
- [x] 6.1e AST 第五批：复核旧语法入口和位置接口；在 `test/parser/snapshot-grammar.lua` 验收语法接受、缺损输入恢复与 UTF-8/CRLF 字节范围。
- [x] 6.1f AST 第六批：复核 Lua 5.5 版本语法和旧 `syntax_check` 的词法、语法诊断；绑定及常量写入不归 AST。
	- [x] 补齐 Lua 5.4/5.5 对照，以及 Unicode 名称、无效转义、表分隔符、变参顺序和语句恢复的精确诊断范围。
	- [x] 补齐旧版本语法门控、字面量方法接收者的括号要求，以及词法和缺损语法的代表性错误范围。
- [ ] 6.2 类型系统与基础求值：接入旧 `node` / `coder` 的基础值、字段、类型相容、组合类型、泛型与调用断言；数值 `^` 折叠须同时断言数值和浮点类型，不能只比较数值相等；数字 `toString` 的规范化显示归类型展示，不作为 AST 断言。
	- [x] 数值幂：验证右结合，以及 `-1 ^ 2` 和 `(-1) ^ 2` 的值与浮点种类。
	- [x] 数值折叠边界：按 Lua 实测保留浮点正零、负零、无穷和 NaN；用倒数区分零的符号，整数整除或取模遇到零时保持未完成。
	- [x] 基础值与具体字段首批：对照旧 `node/view`、`node/get` 与 `node/string`，验收原始字面量值、数字键、字符串键、缺失字段与声明类型优先。
	- [x] F24 联合字段缺失成员：沿用旧行为，确定缺少字段的成员贡献 `nil`，显式可选字段也包含 `nil`；未解析的成员或继承关系保持未完成，不猜测注解遗漏。补对应快照回归。
	- [x] 可选链语义：对照旧 `coder/optchain`，对 `?.`、`?[`、`?(`、`?:` 按接收者或函数是否可能为 `nil` 推导缺值分支和多返回槽，迁移支持的 VM 回归；类索引字段读取另列。
	- [x] 类数字索引字段读取：迁移旧 `coder/optchain` 中 `---@field [number] string` 的普通及安全下标读取，覆盖可选接收者。
	- [x] 类索引字段扩展：对照旧行为验收字符串等其他键、动态键与多索引匹配，以及可选索引字段；泛型类字段读取和继承冲突另行确认。
	- [x] 类索引跨继承的具体键优先：父类字面量索引优先于子类宽索引，覆盖数字与字符串键。
	- [x] 类索引跨继承的宽窄匹配：字面量键匹配宽索引时跨继承选择最窄类型，覆盖父类与子类两种声明方向。
	- [x] 泛型类字段读取与继承：对照旧行为，验收泛型实参在具名字段、索引字段、嵌套类型和函数签名中的代入，以及非泛型和泛型子类沿继承链传递实参；同一父类不同实例按不同继承来源处理，保护循环继承，索引匹配复用已确认的跨继承规则；泛型类约束原型复用函数原型匹配。
	- [x] 函数原型匹配：按类索引相同规则处理动态实参和字面量实参；先比较参数个数，再按参数位置从左到右比较宽窄。
	- [x] 固定元组反推的宽索引匹配：多个宽索引同时匹配时，按已确认的最窄匹配规则选择。
	- [x] 注解可选与联合：迁移旧 `coder/common` 的 `number?` 与字面量联合，验收直接注解、别名、展平去重、循环未完成和签名返回的 `false` 字面量。
	- [x] 基础方向性相容：独立验收旧 `node/cast_base` 的基础类型矩阵、字面量、数值宽化和普通联合；`unknown` 按 `any - nil` 参与联合相容，不跳过源联合中的该成员。不接入收窄或调用筛选。
	- [x] 基础交集：验收字面量与宽类型、联合分配，以及 `nil & 1` 得 `never`、`nil & nil` 保留 `nil`；未解析类型不冒充空交集。
	- [x] 独立 `VM.Union`：直接存储成员并用显式 `n` 遍历；保留 `nil`、`false`、展平和去重，回归相容、收窄、字段状态和悬浮显示。
	- [x] 按职责拆分表达式、注解、函数签名和表构造求值；保留统一求值入口、缓存与递归保护。
	- [x] 普通数字展示：迁移历史整数与浮点字面量的规范化显示断言，不改变求值精度和数值种类。
	- [x] 基础调用与返回位置：对照旧 `node/fcall`、`coder/multi-return` 和 `coder/common`，验收固定签名、独立泛型绑定、局部初始化与表字段赋值的末位调用展开，以及表构造保留空槽后的索引。
	- [x] 固定签名的字面量返回：`fun()` 的布尔、整数和字符串返回保留原值，不退化为 `any`。
	- [x] 泛型实参为联合时保留 `VM.Union`：`fun<T>(value: T): T` 返回实际联合及其 `nil` 成员，不以展示文本重建类型；重复绑定按成员比较，不因换序退化为 `any`。
	- [x] 直接 `---@return` 的固定返回槽：保留字面量、可选、联合和交集结果，区分完整的 `nil` 与未解析的联合成员。
	- [x] 非泛型 `fun()` 的固定组合返回：复用基础注解求值，验收可选、联合、括号内交集与未解析成员。
	- [x] 固定形参的基础类型注解：直接 `---@param` 与非泛型 `fun()` 的固定形参共用基础注解识别，验收可选类型的联合结构及 `false` 字面量；不接入调用筛选或形参读点推断。
	- [x] 非泛型 `fun()` 的命名类型：按声明文件解析形参和返回别名，验收调用方同名别名不干扰、换代后结果更新以及移除声明后保持未完成。
	- [x] 参数名可选标记：`---@param item? string` 和 `fun(item?: string)` 的签名保留 `optional` 与原类型，区别于类型后的 `string?`；不改变调用筛选。
	- [x] 泛型实参为类时保留声明身份：`fun<T>(value: T): T` 的返回值仍能读取类字段；同一类的独立实参绑定同一泛型时不退化为 `any`。
	- [x] 共享环境多值赋值：迁移旧 `coder/common` 的多个调用右值用例，验收非末位调用只取首值、末位调用按槽展开，以及全局名、`_ENV` 字段和 Lua 5.5 显式 `global` 声明保留 `false`、`nil` 与缺位补 `nil`。
	- [x] 别名按需展开：普通读取和签名槽位保留绑定到声明的别名引用，默认展示别名名。验收泛型签名 `fun<T>(value: T): (T, Status)` 的第二槽保留 `Status`，调用方同名别名不干扰；收窄、相容性和字段查询按需展开，收窄改变类型时不再沿用原别名。验收换代后不复用旧展开结果，以及无法完成的展开不产出完整类型。
	- [x] 泛型调用按推断、签名实例化、取返回值三步求值：验收独立槽和现有变参绑定，将绑定代入整个签名中的可选、联合、交集，不修改原签名；不从组合形参反推。回归字面量不宽化、`nil` 与 `false` 槽位、别名引用和未完成结果。数组等结构化类型另行验收。
	- [x] 泛型候选合并：宽化仅用于判断候选能否合并；通过后按原值合成联合，验收无约束的 `T` 接收 `42`、`21` 得到 `42 | 21` 而非 `integer`，不区分实参字面量的来源。泛型声明自身的约束用原始候选验证；单候选保留原值，赋值和读点行为不变。
	- [x] 联合与交集形参反推：沿唯一泛型分支提取候选；联合扣除固定分支覆盖的实参成员，交集验证固定分支后保留原值。组合与独立形参共享合并规则，多个泛型分支不猜测。
	- [x] 可选形参反推：`T?` 按 `T | nil` 筛选候选；显式 `nil` 和省略不提供候选，保留 `false` 和其他原值，与独立形参共享合并规则。
	- [x] 注解数组：验收 `T[]` 代入、整数索引保留元素原值、从注解数组（含别名和嵌套形状）反推；普通表字面量另行验收。
	- [x] 普通表字面量反推：验收直接传给 `T[]` 的连续表、稀疏表、混合键和空表。合并正整数键上的元素原值，仅在 `1` 到最大已知正整数键间有空洞时加入 `nil`；不追踪构造后的字段写入。
	- [x] 固定元组反推：验收按位置代入、从注解元组和注解数组提取候选、区分显式 `nil` 与缺槽，同名泛型沿用现有候选约束与合并规则；不处理变长元组。
	- [x] 固定元组下标读取：对照旧元组读取行为，按 Lua 数字键规则读取具体槽及越界位置；动态数字键合并全部槽值但不额外补 `nil`，验收显式 `nil`、别名和可选链。
	- [x] 固定元组反推数组元素：验收 `T[]` 从固定元组及其别名按槽序合成单一候选，保留显式 `nil` 和 `false`，空元组不提供候选，不因可能越界补 `nil`；不改变下标读取规则。
	- [x] 固定回调签名反推：验收形参和返回槽各自按位置反推、缺槽不提供候选、显式 `nil` 保留；同名泛型从多个回调形参槽取交集（无交集得到 `never`），从多个回调返回槽取联合。本批不处理同一泛型的输入输出混合求解、变参或回调自身泛型。
	- [x] 单索引签名反推：验收 `{ [K]: V }` 从单索引注解表、直接表字面量、注解数组和固定元组提取键和值候选并代入签名。固定元组保留字面量下标及显式 `nil`、`false` 槽值，空元组不提供候选，不因越界补 `nil`。
	- [x] 具名记录泛型反推：迁移旧 `{ x: T1, y: T2 }` 字段映射断言；表构造式和注解记录分别提供同名字段候选，实例化后字段值可读。不处理泛型类或混合索引签名。
	- [x] 索引表反推固定元组：迁移 `[T1, T2]` 从 `{ [1]: number, [number]: string }` 反推的断言；字面量索引优先、宽索引兜底，保留显式 `nil`，缺少的槽不提供候选。
	- [x] 单索引表反推数组元素：迁移 `T[]` 从 `{ [integer]: string }` 和 `{ [number]: string }` 反推的断言；显式 `nil` 保留为候选，不处理多索引表。
	- [x] 泛型类单索引字段反推：迁移 `Map<A, B>` 从 `{ [number]: string }` 经 `---@field [K] V` 反推的断言，保留类声明身份、类型参数顺序及显式 `nil`；继承和混合字段另行验收。
	- [x] 多索引表字面量反推：迁移旧表泛型键值匹配用例，包括 `{ [T]: 2 }` 按固定值反推索引；固定键反推值，两侧泛型从剩余键/值集合推断，无固定侧时使用全部集合。不追踪构造后的字段写入。
	- [x] 泛型别名替换与反推：迁移 `ABC<K> = K` 的调用推断；验证带实参的别名按需展开、嵌套别名和数组结构能将候选映射回调用方泛型。不支持约束及默认值。
	- [x] 同名泛型别名按实参数量选择：对照旧泛型别名测试，验收普通别名与不同形参数量的泛型别名共存、展开和调用反推；无匹配或匹配到未支持约束时保持未完成。
	- [x] 普通索引表字段读取：对照旧表读取测试，复用类索引的具体键宽窄匹配和动态键规则；验收直接注解、别名、缺失键及未解析类型。
	- [x] 数字转整数与动态索引读取：验收 `number`、`float` 和整数值字面量可转为 `integer`，非整数值字面量不可转；数组、普通索引表及类的整数索引支持动态 `float` 键，保留既有动态索引读值规则。
	- [x] 普通表动态下标读取：迁移历史普通表动态键读取，合并可能命中的字段值，不因越界补 `nil`；同时验收构造后的字段写入及读点可能值，跨函数调用副作用不在本阶段范围内。
	- [x] 注解记录动态下标读取：合并可能命中的具名字段，不因可能缺键补 `nil`；验收可选字段、联合键、别名和字段状态。
	- [x] 注解记录交集：对照旧记录字段合并，验收不同名、同名及可选字段、别名、联合分配和无法完成的递归；类、数组等其他形状另行验收。
	- [x] 固定元组与记录的交集：迁移旧元组数字槽与具名字段合并行为，验收两侧顺序、动态键、别名和现有泛型反推；涉及组合结果的交集若两侧元组槽不同则保持未完成。
	- [x] 泛型签名类型索引返回：以 `T & MT['__index']` 验收实参绑定、类型索引求值、返回交集字段读取及调用前写入的自引用元表；不增加名称特判或对实参/别名的写入传播。
	- [x] JIT 数字展示（A+）：复数按独立 `imaginary` 类型实现——值携带 `real`/`imag`，展示 `0+12.5i` / `0-1i`，无分量展示 `imaginary`；与 `number` 单向相容（实数可赋给复数，反向不相容）；不参与算术，一元 `-` 取反虚部；联合按两个分量去重。`type-value.lua` 与 `type-compatibility.lua` 已补回归。`LL`/`ULL` 丢弃后缀按普通 `integer`，保留 AST 后缀断言。
	- [ ] JIT 整数缺口：parser 对超界 uint64（`18446744073709551615ULL`）给出 `-1`；cdata 表键按地址哈希，`t[1LL]` 与 `t[1]` 在类型层面不区分。两者需按需另开任务。
- [ ] 6.3 流分析与收窄：接入旧 `node` / `coder` 的收窄、控制流及读点断言，随后验收独立的元编程能力。
	- [x] 局部读点保留字面量：验收初始化、明确重赋值、可达分支合流，以及数值折叠使用当前读点的字面量而非旧初始化值；泛型绑定保留直接实参和局部读点的字面量。
	- [x] 6.3a 迁移语句式 `---@cast`：验证类型替换、`+T`、按同名成员执行 `-T`、分支合流及写入失效。
	- [x] 6.3c `---@cast` 的 `?` 形式：`+?` 与裸 `?` 添加 `nil`，`-?` 移除 `nil`；解析器沿用 `cat-cast-optional`，流分析不再跳过。`narrowing.lua` 新增四条回归，含 `-?, +number` 组合；项目内 `---@cast doc -?` 用法开始生效。
	- [x] 内联 `--[[@as T]]`：沿用旧引擎，仅覆盖当次表达式类型，不修改变量或字段的后续读值；迁移变量、字段及调用实参回归。
	- [x] 6.3b 条件分支的局部写入合流：用普通布尔条件与字段守卫两种分支，验证块外读取合并未执行分支的原值和已执行分支的赋值结果；不复用旧 tracer 的条件反面值回填方案。
	- [x] 6.3c F11 动态字段链收窄：用 VM 验证收窄后的基值影响后续字段和动态索引读取；验收经局部变量及直接链式读取，并保留显式可选元素的 `nil`。
	- [x] 6.3d F17 终止分支与存活分支写入合流：验收 `return`、`goto`、`break`、`continue` 后仅合并可达路径的 guard 和赋值；`continue` 接到最近循环的条件或迭代，覆盖各类循环与嵌套循环。
	- [x] F18 单值判等收窄：局部变量和固定字段与字面量的 `==` / `~=` 按相等侧取交集、不等侧保留宽类型；验收操作数换位、短路合流、cast 与写入失效，不反推字段所属对象或判定路径不可达。
	- [x] 6.3e 短路 OR 的真假读点：验收取反 OR 链中操作数自身测试前保留宽类型，且成立分支读取均收窄为 `false | nil`。
	- [x] 6.3f 字段写入按可达路径收集：互斥分支的写入不串值，分支后的合流保留可达写入；带 `goto` 但确定顺序执行的写入仍按确定写入处理，同类写入在表值构造中保持完整。
	- [x] 6.3g 读点与副作用顺序：同一流点按求值顺序登记读取、调用与写入事件；字段读在副作用之前保留已证明事实，之后失效；可选链跳过的调用不使事实失效。
- [ ] 6.4（不做）功能与集成：接入旧 feature、项目和文件测试，保留独立的 LSP 协议回归；另核对旧工具与配置测试的覆盖归属。从 feature 层起不强制按依赖顺序注册。
	- [x] 绑定阶段 `LOCAL_LIMIT`：恢复函数中同时活跃局部绑定数的回归；VM.Graph 记录编译期诊断节点，AST 错误仍只表示解析错误。
	- [x] 诊断归属回归：核对旧标签可见性、跨局部作用域跳转、显式全局和常量写入诊断分别由绑定或诊断层负责；LSP 消费仍待接入。
	- [x] 6.4a 文件层增量同步：迁移 `test/file` 的增量和重发全文回归，接入独立 `test.file` 套件；只依赖 `ls.file` 的客户端文本与合并逻辑，不经过 LSP 或求值。
	- [x] 6.4b 配置与 scope 归属：迁移配置模板、作用域继承与回退、客户端配置、`.luarc.json`、编译选项和标准库根目录回归，接入 `test.config`；旧 `vm:indexFile` 的 `isLegalName` 断言改由解析器的版本门控与 `unicodeName` 配置承接，补全关键字归属留待 completion 迁移。
	- [x] 6.4c LSP 协议回归：新增 `test/lsp/capability` 保留能力注册与服务器入口的独立回归；hover 继续通过进程内协议用例验证，均不依赖 feature 语义。
	- [x] 工具测试覆盖归属：`test.tools.filewatch` 的 8 个用例本机实测通过（3.35s），因依赖操作系统事件与等待，仍保持默认不注册；归属 `test.tools`，需要稳定环境时再启用。
	- [ ] 6.4d（不做）旧 feature 测试迁移：`test/feature` 的 91 个文件仍绑定旧 harness（`test.scope.rt`、`test.scope.vm:indexFile`）与旧 `param.vm:getNode` / `getVariable`；需先让 definition、implementation、references、completion、diagnostic 接入新 VM，再按 feature 分批迁移。本轮只盘查依赖并记录入口，不迁移用例。

## 7. 旧测试迁移（当前优先）

- [x] 7.1 `test/parser` 迁移到新解析快照测试
	- [x] 7.1a 名称与关键字：`test/parser/guide.lua` 改写为快照版 `test.parser.guide`，按版本、`unicodeName` 和编译选项断言合法名；`LuaJIT` 统一写成 `{ version = 'Lua 5.1', jit = true }`。
	- [x] 7.1b 语法接受语料：`test/parser/grammar.lua` 改写为 `test.parser.grammar`，迁移注释、字符串、数字、表达式、语句和 chunk 语料；残缺输入仍由 `snapshot-grammar` 断言，不重复。
	- [x] 7.1c LuaCats 分组：`---@source` 重复组的注释计数、注解归属和范围断言并入 `test/parser/snapshot.lua`；改前该形状只在旧 `cats.lua` 覆盖。
	- [x] 7.1d `test/parser/syntax_check.lua` 错误矩阵：改为新 harness，用 `test.catch` 去标记后断言 `#errors` 与首个错误码；旧码按新词汇逐例改判（`expected-*`、`invalid-string-escape`、`unfinished-string`、`malformed-number`、`nonstandard-symbol`、`ambiguous-call` 等），不再逐例比对位置（新解析器按词法记号报范围，代表性范围由 `snapshot-grammar` 覆盖）。标签可见性、`goto` 跨局部作用域、重复标签、`SET_CONST`、`LOCAL_LIMIT`、`UNKNOWN_ATTRIBUTE` 已由 `binding-diagnostics` 与 `snapshot-grammar` 覆盖，不重复。
	- [x] 7.1d-1 `\u{XXX}` 边界实测（各版本与 Lua 语义一致）：5.1、5.2、LuaJIT 不支持，报 `unsupported-version-symbol`；5.3 上限 `0x10FFFF`，超出报 `unsupported-version-symbol`（表示需要 5.4）；5.4、5.5 上限 `0x7FFFFFFF`，超出报 `invalid-string-escape`。旧用例 `\u{1FFFFF}` 期望无错成立，不是差异；已补各版本边界回归。
	- [x] 7.1e `test/parser/ast/*` 与 `cats.lua`：旧节点类在新引擎分别对应 `cat-*`、`local(-function)`、`branch`、值包、`vararg-param`、`for-*`、`chunk` 快照节点，节点种类比对无遗漏；旧用例的实质差异按 Lua 语义处理——`a.in` 旧引擎宽容，新解析器报 `keyword-field-name`；`float[*,*]` 已断言数组回退加 `expected-cat-index-type`。本轮补齐旧 `state.lua` 的 `else` 后注释、旧 `cat.lua` 的嵌套泛型 `>>` 两个缺口；`--[[@as]]`、`---@cast`、`?` 项和安全链此前已覆盖。
	- [x] 7.1f `test/parser/performance.lua` 与 `perform/*`：判定为手动性能探针，不属于测试迁移范围，不迁入默认套件；两者仍调用旧 `parser.compile` 与 `ls.fsu`，如需继续使用应另开任务改写为快照 API。
	- [x] 7.1g `test/parser/catch.lua`：`test/catch.lua` 已提供同一 API（`(script, seps)` 返回去标记文本与位置）并增加 `__eq`，旧文件确认为被取代；按仓库约定不删除文件，待统一清理。
- [x] 7.2 `test/coder` 迁移到新测试；旧自定义类型扩展 DSL 无新 VM 等价入口的用例按确认范围不迁。
	- [x] 7.2a 起步：新增 `test/vm/coder`，迁移多返回缺省 `nil`、`---@type` 的 `?` 后缀数组、`any` 值调用的读点不完成断言。
	- [x] 7.2b 覆盖确认：`inline-cast`（`--[[@as T]]` 与普通注释）与 `optchain`（`?.`/`?[`/`?(`/`?:` 及链式）已由 `evaluation.lua` 覆盖；`lua55` 的 `global` 声明与 `_ENV` 重绑已覆盖。
	- [x] 7.2c 已修复：`---@param` 标注的形参在函数体内读取现按声明类型求值。`bindFunction` 记录形参所属函数与序号，`evaluateParameter` 解析函数签名取值，未注解形参仍为 `any`；`narrow-branch` 两例已迁入（其一是「不反推形参类型」，期望改为 `any`）。
	- [x] 7.2d 已修复：`---@type` 按位置绑定多名 `local`（`A, B` 分别绑定第一、第二个变量，单类型只绑定第一个，覆盖右侧推断，循环体内首句同样生效）；`type-annotation` 的多值绑定用例已迁入。
	- [x] 7.2e `test/coder/custom.lua` 依赖旧自定义类型系统（`--[[@@@]]` DSL），新 VM 无等价扩展入口；按用户确认不迁，作为旧引擎专属测试排除。
	- [x] 7.2f 已实现 `$x` 见证类型：`$name` 求值该名字的读取值并转为类型，`$t['x']` 走类型字段查询；注解子树在 `bindBlock` 中补做绑定，使 `castTarget` 生成的读取节点能解析到局部或全局。`type-value.lua` 补局部字段与全局两例。
	- [x] 7.2g `metatable.lua`：可迁用例已迁——别名泛型（`T[]`、`T['__index']`）、`---@type` 作用于全局赋值的多返回与泛型实例化、`---@return` 注解函数；旧文件其余用例直接构造旧 runtime 对象（`rt.variable`/`rt.func`/`rt.field`），属于旧 VM 内部单元测试，无新引擎对应，不迁。
	- [x] 7.2n 已修复：`---@type` 作用于全局赋值目标。`bindBlock` 对 `assign` 的全局目标按位置绑定声明类型（含 `cat-function` 类型），`evaluateEnvironmentField` 优先返回该声明类型。
	- [x] 7.2o 已修复：`---@generic` 声明式签名。`declaredSignature` 收集同注解组的 `cat-generic(s)`，纯泛型名按名字绑定、复合泛型（如 `T[]`）经 `expression` 延迟到实例化；补齐 `signature.uri` 供推断使用。
	- [x] 7.2p 全局赋值多目标槽位：`a, b, c = f(), g()` 的尾调用按显式右值个数偏移取返回位（`position - valueCount + 1`），避免第二个目标取到 `g()` 的第 2 个返回。
	- [x] 7.2q 已修复：`---@alias` 的类型值改用 `expression(1)` 解析，无括号 `fun(): A, B` 吞下逗号得到两个 `cat-return`；`---@type`、`---@param` 等列表位置仍把逗号让给外层，与旧引擎 `parseCatReturnList` 的 `noComma` 一致。`type-value.lua` 断言 alias 签名返回两个槽。
	- [x] 7.2r 已迁 `common.lua`（389 行）：新建 `test/vm/type-value.lua`，迁入别名字面量、可选、联合、数组、tuple、索引、多参数泛型别名、类继承字段读、类声明下的表字面量字段读、嵌套表字段读、局部表赋全局后读字段、多目标多右值不崩溃、async 函数签名的参数/返回/泛型结构、nil 键写入。其余事项：
		- 已修：嵌套全局表写入——`A.B.C = 1` 与 `A[1].C = 1` 记录根名、静态路径与写入位置，读全局根时按路径合成表：字符串键进具名字段，数字键进索引表，混合时读取合并两侧；同根多次写入合并，跨文件嵌套写入按声明索引合并。`type-value.lua` 补六例（含跨文件）。
		- 已修：record 混合具名字段与 `[number]:` 索引——求值端同时保留具名字段与索引表，读取按具名与索引分别求值后合并，视图合并展示；`table<K, V>` 映射语法按单索引表求值。`type-value.lua` 补视图与两种读取。
		- 已修：类与类交集——交集成员返回同时携带两方类声明的类型，视图为 `A & B`，字段读取合并两侧；`type-value.lua` 补视图与两侧字段读取。
		- 更正：`-->` 不是 LuaCats 语法，旧用例里是行内期望标注（Lua 注释）。`common.lua` 两处用例实际依赖的是类型调用 `f(number)`（旧 `catcall`），新引擎未实现，记为缺口。
		- 不迁：类实例整体字段合并（表字面量字段、`self.x`、`---@class` 加全局空表）属旧类模型，新模型按读点求值；整表视图不展开全局来源结构的字段（读字段正常）；`$t['x']` 见证类型见 7.2f。
	- [x] 7.2s `flow.lua`（1227 行）已完整核对：
		- 已迁入 `test/vm/flow.lua`：同块内连续赋值后的读点、`?` 真值分支、字面量 union 的 `==`/`~=`/反向比较、`and`/`or` 结果值、`integer[]` 非字面量键读取、重载多返回第一槽的真值收窄、`any` 接收者点号调用不崩溃。
		- 修复：`readLocalWrites` 漏掉同一流点内、读事件之前的写入，`local value = 10; value = 5; use(value)` 原得 `10`；现先按读事件序号取最近写入，再回溯前驱。
		- 动态键：`t[key] = 1` 后读 `t[other]` 按 CR-007 定案得 `1`，旧模型为 `any`，用例按新语义断言。
		- 已由既有套件覆盖：`integer?`/`not`/`~=` 的真值与等值分支、`goto`/循环/`break`、多条件短路（`narrowing.lua`）。
		- 已修：`x == nil` 对非 nil 类型收窄为 `never`；流事实与值冲突时读点直接给 `never`，不再回退原值。`narrowing.lua` 补 `string` 与 `string?` 两例。
		- 已修：record 与 class 联合的字段字面量比较与字段真值收窄——root 读点登记字段比较与字段真值事实，按成员字段值筛选：`==` 保留字段能容纳该字面量的成员、`~=` 移除字段值确定相等的成员、真值分支排除字段恒假或缺失的成员。record 读 `fields`，class 经 `evaluateTypeField` 查询（该接口补充状态返回值区分缺失与未完成）；无结构化字段的成员保守保留。`narrowing.lua` 补六例。
		- 已修：类型调用 `f(number)`——别名 body 为函数类型时，按形参纯泛型名绑定类型实参并取第一个返回槽；`type-value.lua` 补单返回与多返回两例。
		- 按设计不迁移：调用结果参与收窄（`f(x)` 真值、`f(x) == 1`、`type(x) == 'string'`）依赖形参与返回的类型关联，CR-010 定案不建立该关系；`type` 的标准库注解排在 LuaCats 最后（3.2d）。
		- 缺口（后续阶段）：`_ENV` 重绑的 `$x` 见证（7.2f）；嵌套全局表的数字路径与跨文件合并（见 7.2r）。
		- 不迁：`rt:globalGet` 形态、`op.add<0, 1>` 等旧中间表示。
	- [x] 7.2h `goto-narrow.lua`：5 例全部迁入 `narrowing.lua`（`goto`/`break`/循环内 `goto CONTINUE`/字段守护/`a == b` 守护），全部通过。
	- [x] 7.2i `meta.lua`：`---@narrow` 无类型与带类型两例迁入 `test/vm/coder`；`---@class` 赋字段的类值合并用例按新模型归到字段按读点求值，已由既有字段写入用例覆盖。
	- [x] 7.2j `block.lua`：`do` 块内全局写入、`---@return ... # 描述` 签名保持两例迁入 `test/vm/coder`。
	- [x] 7.2k 已修复：函数体返回推断。无 `---@return` 注解时按函数体内每个 `return` 的位置求值并取并集（跳过嵌套函数，递归函数用 `graph.inferring` 防环）；注解优先。只推断返回位置的值与类型，不建立形参到返回的类型参数关系（`CR-010` 定案）；`block.lua` 的单返回、多返回与分支多返回已迁入。
	- [x] 7.2l 已修复：分支图未共享 `globalWrites` 导致 `if`/`elseif` 内的全局写入在分支后不可见；`VM.Graph` 子图改为共享该表，`block.lua` 的三分支写入用例已迁入。
	- [x] 7.2m 已修复：泛型 `for` 元素类型。绑定期记录循环变量到迭代表达式的映射，求值期取迭代值（调用按值包、直接函数按签名）对应位置的返回类型；`for x, y in next` 与 `for x, y in pairs()` 两例已迁入。
	- [x] 7.2t `multi-return.lua` 已核对：四条用例分别由 `coder.lua` 的「单值右值在多余位置上是 nil」「多个右值按位置对应」「未知函数返回值个数未知」「表上的未知字段当函数调用」覆盖，不重复迁移。
	- [x] 7.3 已核对 `test/node`：全部用例直接构造旧 `rt` 对象（`rt.type`、`rt.alias`、`rt.table():addField`、`rt.TRUE` 等），属于已移除的旧 Node 内部单元测试，无新引擎对应，不迁。语义归属：
		- 类型相容性与函数逆变：`test/vm/type-compatibility.lua`。
		- 泛型推断、重载、多返回值包与调用：`evaluation.lua`、`coder.lua`。
		- 收窄与流：`narrowing.lua`；`truly`/`falsy` 由流事实的真值位表达，不再有节点级 `truthy`/`falsy` 方法。
		- 视图展示：`type-value.lua`、`evaluation.lua`；类实例整体字段合并不迁（见 7.2r）。
		- 自定义类型系统见 7.2e。
	- [ ] 7.4 待迁移：`test/feature`。新 harness 已并入 `test/feature/init.lua`（`ls.scope.create`、`awaitSnapshot` 与 `ls.feature.*`），由 `test.lua` 加载 `test.feature`。
		- [x] 7.4a hover 前置能力（用户确认直接替换旧实现，并去掉 `snapshot` 并行命名）：新实现按能力落到 `script/feature/hover.lua`、`completion.lua`、`definition.lua`，共用 `ls.feature.helper.awaitSnapshot`；旧 `script/feature/hover/`、`script/feature/completion/` 与 `script/feature/definition.lua` 的 provider 实现已删除。hover 按最内层节点（`read`/`name`/`field-name`/`table-name`/`param`/`vararg-param`/`varargs`/`function`）输出 `local x: 1`、`global t.x: 1`、`(field)`、`(method)`、`(parameter)` 条目，并返回 `items` 与 markdown `value`。`VM` 补 `evaluateDeclaration`（局部名、形参、全局赋值目标）、`evaluateFieldWrite`（字段写入目标）与 `viewSignature`（参数与可选标记、泛型 `<T>`、`...: T`、命名与推断返回行）；函数声明名记录在 `graph.functionNames`。vararg：`---@param ... T` 与 `---@vararg T` 进入签名 `variadicType`/`variadicValue`，`...` 表达式按其元素类型求值，`{...}` 得元素数组，`local a, b = ...` 走多值槽位，hover `...` 显示 `...: T`。旧用例改为 `test/feature/hover-legacy/` 保留作对照，新用例在 `test/feature/hover.lua`。
		- 旧 harness 依赖的 `test.scope.rt`、`test.scope.vm:indexFile` 已随旧引擎移除；LSP 协议只负责状态转换，不是前置（见 6.4d）。
		- [x] 7.4b provider 扩展点保留（用户确认）：`ls.feature.provider.hover/completion/definition` 的 `(callback, priority)` 注册与 `Feature.ProviderActions` 恢复；内置 VM 实现作为默认优先级 provider 注册。Param 保留旧字段名，`sources` 由 `LuaParser.Node.Base[]` 改为快照节点 id 数组（内层在前），并新增 `snapshot`/`document`；hover 仍提供 `source`，completion 保留 `scanner`/`inComment`/`inLuaDoc`/`inString` 等字段。`ls.feature.completionUtil` 依赖旧 Node API，暂未恢复，需要时另行讨论。
		- [x] 7.4c completion 字段与可见局部：字段触发时枚举接收者已求出的具名字段与相同词法声明的字段写入，按光标前缀筛选，并阻止可见局部继续混入字段候选；补全集成用例覆盖局部表的多个字段写入。旧字段补全的无前缀、前缀和空格触发场景，以及旧 `word.lua` 的可见局部精确前缀、实参位置、词内前缀、局部遮蔽全局名和表构造上下文场景，迁至新 VM 测试 [completion-vm.lua](../../../test/feature/completion-vm.lua)，由 feature harness 实际加载。本轮再迁入 10 条回归，覆盖未定义接收者无候选、全局字段写入、do 块内局部可见/遮蔽/不泄漏、自身补全、方括号索引、空实参和空行局部候选。旧用例的函数内局部表、嵌套接收者及光标后有 token 三种形态实测均无候选，尚未迁入；表构造直接初始化的局部/全局接收者字段补全实测无候选；嵌套 do 用例预期一个候选、实测返回两个，均暂不迁入。本轮再迁入 6 条：`t.<??>` 后紧跟语句、关键字字段名 `log.in`、嵌套接收者 `x.y.<??>`、`m.f` 方法字段、全局 `io.stdout`/`io.stderr`、形参定义位置只出现外层局部；旧 `t .    <??> b`（光标后有 token）仍无候选，不迁入。
		- [ ] 7.4d definition 用例迁移（进行中）：覆盖词法声明、多目标函数定义、字段/方法写入、表构造与返回槽、标签、共享环境字段及 LuaDoc 类型名/别名名的声明与引用（含泛型、重复声明、裸 `@see` 引用，以及局部变量、普通形参与 vararg 形参的匿名函数类型来源、直接指向匿名函数类型的 alias 来源、函数调用结果按返回槽定位 `---@return fun()` 与 `---@type fun():fun()` 来源、泛型 `for-in` 从状态/控制值推断的循环变量来源、class 匿名表基类型来源、函数 overload 签名位置、`@see` 共享环境字段路径）。旧 `_G.x` 用例已在 7.4d-G 子任务迁入。表值 `__index` 的返回字段与方法跳转已在 7.4d-I 通过通用记录来源迁入；不恢复旧等价变量图、不推断调用对原表的副作用。旧 `luadoc.lua` 不整份加载；已迁入独立类型名与别名名回归，以及 7.4d-C 的类具名成员继承和覆盖回归至 `types.lua`，其余用例留作对照。旧 `require-return.lua` 与 `custom.lua` 依赖 `ls.custom.playground` 及 custom alias 回调，当前新入口没有对应扩展机制；按用户确认保留原文件并暂不加载，待设计通用扩展点。以上暂缓均为用户确认。
		- [x] 7.4d 续：普通表字段别名按读点的对象身份复用字段求值来源。验收未显式初始化的全局嵌套字段读取与定义跳转、通过别名写入后原路径可读可跳转，以及原字段重绑后新旧表的值和来源互不混淆。
		- [x] 7.4d-T 反引号泛型类型名：迁入固定形参从字符串读值解析类型名、调用结果的类成员跳转及普通泛型反例；支持声明式与内联泛型签名，未解析或非字符串不提供候选。不迁模板前后缀、命名空间模板及数组组合；目标工程诊断基线不可测。
		- [x] 7.4d-TA 反引号复合模板：迁入单占位符的前后缀、命名空间、可空和数组组合，保留字符串形参结构；验证类成员正反跳转、具名字段不参与数组推断及无效名称不提供候选。全量测试通过，目标工程语义诊断基线不可测。
		- [x] 7.4d-C 类具名成员来源：求值与定义复用继承选择，验收子类覆盖、回退父类、多父类顺序、显式字段优先、`@type` 实例隔离及未求值成员跳转；保留索引规则。运行 VM 求值、定义、事实台账与全量测试，目标工程诊断基线不可测。
		- [x] 7.4d-I 泛型返回记录的字段来源：从读点写入或构造键采集，经类型索引、记录交集及同型联合保留，固定字段定义查询消费。验收自定义签名、表值及自引用 `__index` 的字段与方法、同字段多来源、嵌套记录及调用隔离。不推断调用副作用。运行定义、VM、事实台账和全量测试；目标工程诊断基线不可测。
		- [x] 7.4d-G 恢复共享全局表的字段来源：区分 `@class` 字段贡献与 `@type` 使用；基础库 meta 用显式 `_ENV` 初值绑定内建表；识别写入点的直接环境别名，值查询与跳转复用写入来源。迁入旧 `_G` 跳转及反向读取、多级别名、遮蔽、重绑、跨文件撤销回归；`inject-field` 不在首批。运行 VM、definition、事实台账及全量测试；外部目标工程基线因新诊断入口未接通不可测。
		- [x] 7.4d-X1 Custom Node：在扩展边界用专用 Node 包装内部值，不改变 VM 的值表示；首批暴露联合、交集和差集，复用 VM 注解类型运算。验收显式 nil、false、嵌套联合、结构化值往返、字段来源保留，以及无法完成的交集在后续运算中仍保持未完成。
		- [x] 7.4d-X2 Custom 别名声明：自定义注释块在所在位置贡献带显式形参的别名声明；与普通别名共用索引、可见性和按实参数量匹配，不增加优先级。验收普通别名与 Custom 同名不同参量、同参量共同入选、替换与撤销；本步不执行求值回调。
		- [ ] 7.4d-X3 Custom 别名求值：只在展开已绑定的别名时按声明分派。用两个形参的 `Union` 验收包装、联合和拆包，同参量普通定义体与 Custom 回调结果按既有规则合并；未完成结果不缓存。执行自定义代码前须落实独立环境：验收注释块与回调可用传入 API 和参数，但不能读写宿主全局变量，也不能经传入对象取得宿主环境或未授权能力。不恢复旧 playground 或特性回调。运行 VM 专项、事实台账与全量测试；目标工程语义诊断入口未接通时记录基线不可测。
		- [ ] 7.4d-X4 模块返回值：待 Custom 语义求值打通后，单独设计模块解析及当前快照顶层返回值查询，保留字段来源并迁入 `test/feature/definition/require-return.lua`，不按函数名特判。字符串参数跳转等特性回调仍暂缓。
		- [x] 泛型 `for-in` 循环变量值：按表达式列表取得迭代器、状态和控制值，调用签名并从返回包选择循环变量槽；泛型绑定复用通用签名调用，不执行函数体或按名称特判。
		- [x] 7.4e references 用例迁移：入口改为 `awaitSnapshot` + 快照节点，内置 provider 覆盖同文件内的局部/形参（含方法 `self` 经 `receiverAliases` 归到接收者）、全局写入与读取、同接收者声明的字段/方法与表构造键，以及匿名函数字面量的调用点（按 `signature.node` 匹配调用表达式）。`test/feature/references` 的 `local`、`field`、`method` 用例全部通过并注册进 feature 套件。本条验收同文件引用；跨文件裸全局引用见 7.4e-G，表成员别名仍暂缓，表构造键在非局部所有者上的归属仍按 `nil` 处理。
		- [x] 7.4e-G 跨文件共享全局引用：按裸名索引各快照的语法候选，再用绑定图筛选默认共享环境。覆盖从声明或读取发起、只读文件、`includeDeclaration`、同名遮蔽、环境隔离、快照替换与撤销；不追踪表成员别名。目标工程语义诊断基线不可测。
		- [x] 7.4f implementation 用例迁移：入口改为 `awaitSnapshot` + 快照节点；内置 provider 覆盖局部/形参（含方法 `self` 归到接收者）的声明与写入位置、全局写入位置、同接收者字段/方法与表构造键的写入位置（表项同时给出函数值初值）；注解侧覆盖类字段在子类中的实现（同名字段写入/表项）与基类名对应的子类声明。`test/feature/implementation` 的 `local`、`field`、`method`、`interface` 用例全部通过并注册。
		- [ ] 7.4g diagnostic 用例迁移（进行中）：入口已改为 `awaitSnapshot` 快照入口（`param` 提供 `ast`/`errors`/`text`），`@diagnostic` 生效范围改读快照 `cat-diagnostic` 注解并按文本行号计算；已迁 45 个 provider：`syntax`、`empty-block`、`trailing-space`、`redundant-return`、`code-after-break`、`unknown-diag-code`、`duplicate-doc-param`、`duplicate-doc-alias`（含 `partial` 属性跳过）、`duplicate-doc-field`（函数字段按重载跳过）、`unused-local`（纯写入不算使用，`_`、`_ENV` 与 `<close>` 跳过，`<close>` 改读名字节点首个 `attribute` 子节点）、`unused-function`（任意引用算使用，`_` 跳过）、`unused-label`（按块链与函数边界解析 `goto` 目标）、`unused-vararg`（按 `graph.varargParameters`/`graph.varargs` 归属函数）、`redefined-local`（按块收集 `local`/`local-function`/形参/循环变量，方法隐式 `self` 参与比较）、`duplicate-index`（命名键、字面量索引与位置项统一按键值比较）、`unknown-cast-variable`（按块链解析显式 `global` 声明，`_ENV` 视为已定义）、`newline-call` 与 `newfield-call`（跳过空白与注释后比较被调用者结尾与实参起始行）、`undefined-doc-name`（基础类型/文件类型/全局类与别名/块级泛型；类基础表达式与 `@field` 类型由其它 provider 负责）、`undefined-doc-class`（基础名解析，泛型形参基础名跳过）、`undefined-doc-param`（按紧邻注解分组比较实参，方法隐式 `self`）、`doc-field-no-class`（`@field` 与 `@class` 同注释分组才算归属）、`circle-doc-class`（文件内类继承环 DFS）、`incomplete-signature-doc` 与 `missing-global-doc`（`@param`/`@return` 与形参、函数体直接 `return` 列表比较，后者只针对未声明局部的全局函数）、`unbalanced-assignments` 与 `redundant-value`（按目标/值序列比较，末尾调用或 `...` 可展开）、`lowercase-global` 与 `global-element`（未声明全局的赋值目标，前者再看首字母与配置白名单，含 meta 根声明查询）、`count-down-loop`（数值 `for` 的字面量起止与正步长）、`close-non-object`（`<close>` 名字缺少对应值）、`discard-returns`（语句位置的调用求值为 `nodiscard` 签名）、`await-in-sync`（最内层函数与 `async` 签名比较，含 `async fun()` 形参上下文的函数字面量）、`global-in-nil-env`（`graph.environments` 指向 `nil` 初始化的环境）、`deprecated`（按注释分组标记声明名，读点命中本地声明或全局名）、`missing-parameter`/`redundant-parameter`（按签名最少/最多实参数量与末位调用展开比较，方法调补隐式 `self`）、`missing-return-value`/`redundant-return-value`（按注解返回槽的必要与最大数量比较函数体直接 `return`）、`undefined-field`（类、注解记录及普通表值的具名点号读取，VM 确认缺失时报告）、`need-check-nil`（读点值显式含 `nil` 成员，`any` 不算）、`assign-type-mismatch`/`param-type-mismatch`/`return-type-mismatch`（按 `ls.vm.canCast` 比较声明目标、实参与返回槽，未判定时跳过）；为支持签名标记，VM 签名新增 `async`/`nodiscard` 并在分组、`async fun()` 类型与实例化中透传，`viewSignature` 输出 `async function`；签名槽位计数抽到 `signature-info.lua`，缺少参数、参数类型与返回值类型诊断改按 VM 求值槽位比较（`VM:evaluateReturns` 展开末位调用，非末位与括号只取一项），VM 签名新增 `variadicReturns`、返回包新增 `variadic` 标记，函数体返回推断遇到变参返回包放弃推断；块嵌套、文本扫描、注解分组、类型判定、全局声明与赋值拆分抽到 `block-scope.lua`、`text.lua`、`annotation-scope.lua`、`doc-type.lua`、`global-scope.lua`、`assignment.lua`；`test/feature/diagnostic-vm.lua` 覆盖 317 例并注册，`TEST_FRAME` 回调追加 `scope` 供用例临时调整配置。已知差异：泛型名按块从声明处向后可见（未按具体类型表达式收窄）、`Map<Undefined>` 一类泛型实参会检查（旧版跳过）、`circle-doc-class` 报告范围为类名而非整条注解、`global-element` 按每次赋值报告（旧版去重逻辑实际未生效）、`deprecated` 暂不覆盖字段/方法与库声明、签名数量诊断对返回数量无法确定或为变参返回的调用保守跳过、`undefined-field` 已按新验收改写旧回归：普通表值的具名点号读取仅在 VM 确认缺失时报告、`need-check-nil` 保守跳过无类型无初始化的局部、类型比较族对剩余未判定关系保守跳过（类字段对基础类型、`table<K,V>` 对数组等旧用例暂不迁移；空表对 `string` 返回槽已按 VM 基础类型相容规则迁入）；`await-in-sync` 已覆盖紧跟函数参数列表或匹配 `end` 的行尾 `---@async`，以及表构造字段、赋值函数字面量和括号局部函数字面量的前置注解，并覆盖局部函数字面量与表构造回调函数体内的异步调用；旧文件 26 条活跃用例已逐项对账；行尾仍只绑定到唯一可判定的函数签名。`global x` 的 `unknown-cast-variable` 用例已迁入；`TEST_FRAME` 在快照前应用 Lua 5.5 配置。Lua 5.5 命名变参按注解恢复元素索引与 n 字段类型；测试可指定关注诊断码并忽略其他码。`undefined-global` 已迁移并注册，读取默认共享环境中的自由名，用绑定图验证全局声明索引候选；已定义的自定义全局读取不报告，未定义读取报告。新增 15 条回归，含局部同名候选、局部环境写入隔离、声明撤销、白名单和诊断禁用；旧用例中的 `print` 改为独立夹具文件声明的 `Consume`。此验收不要求 feature harness 加载标准库或 meta 根；重绑环境中的缺名与真实标准库集成另行验收。`file.lua`/`scope.lua` 的 LSP 侧调度仍绑定旧 vfile，独立处理，不阻塞该 provider 与 feature 用例迁移。
		- D1 类型比较族：已迁入普通 Lua 表值与基础类型不相容、`A - B` 差集返回槽的 VM/feature 回归；类字段、泛型表及类绑定非表值等未判定关系仍待逐条处理。
		- D3 `need-check-nil`：已迁入提前返回守卫与重新赋 `nil` 的点号读取对照、普通下标有无守卫对照、简单 `and` 和判空 `or` 短路（含 `not` 真值守卫）、比较条件循环、泛型迭代器数组元素、闭包内方法接收者判空与 `N[]` 数字索引循环；旧文件 14 条活跃用例已逐项对账。确认并修复旧例误报：数值 `for` 控制表达式均为整数时循环变量为 `integer`，`T[]` 的 `get('integer')` 返回 `T`；固定元组整数查询合并槽位并保留显式 `nil`，`for i = 1, #list` 不再误报。旧文件中 `if false then` 下的探针未迁；闭包写入传播仍待单独验证。可空形参默认值合流已修复：普通赋值的右值可从语法证明非 `nil`、其他可达路径也已排除 `nil` 时，下标读取不报；可空右值仍报。已补 VM 和 feature 正反回归，并同步收窄主规格。
		- 实现现状：hover、completion、definition、references、implementation 已基于新 VM；diagnostic 入口与 45 个 provider 已迁移，仅调度待接。旧 references/implementation 的 harness 已改用 `TEST_FRAME` 与 `ls.feature.references/implementation`，但入口仍走 `ls.scope.findSources`（依赖 `document.ast.nodesMap`，新快照没有该表），因此需先把入口迁到 `ls.feature.helper.awaitSnapshot` 再按能力实现；两套用例尚未注册进 `test/feature/init.lua`。其余旧用例约 9300 行（definition 1939、completion 3855、diagnostic 3489），需按能力重写后再分批迁移。
		- hover 剩余缺口：`---@async` 的 `async function` 展示、`(upvalue)` 判定、命名 vararg `...args` 的 `{ n: integer } & any[]` 视图、`---@return ... T` 的展开行、`---@see` 与字面量专项条目。
		- hover 缺口：声明位置与赋值目标返回 nil；字段读取先命中接收者（`object.value` 得 `table`）；签名展示为 `table`；vararg 形参与 `...` 解构无类型；旧 `items` 多行详情无对应。
		- hover 回归迁移：旧 `hover-legacy/basic.lua` 中负数字面量、位移常量、未注解 vararg 签名、nil 返回值、数组类型/索引、显式 `@return`、参数签名、泛型调用返回及函数类型调用返回共 10 条，迁至 `hover.lua` 并由 feature harness 加载。本轮再迁入 7 条：全局未知字段读取得 `any`、`@param Class` 形参声明与读取、`@param names string[]`、`<close>` 声明与读取、多返回 `---@return A|B` + `---@return C` 的展开行。随后再迁入 4 条：`---@type string[]|boolean`、`---@type fun(...)` 声明显示、`return ...` 的调用结果为 `any`、`---@overload` 函数声明的多条签名。补通用能力后再迁入 6 条：命名返回、`@param x? number` 的可选标记、`---@generic T` 的 `<T>`、`fun():void` 形参的匿名签名、`fun(a, b)` 表字段的方法签名、函数体推导的两行返回，以及类已定义时的 `[ClassA, ClassB]` 元组标注。本轮继续迁入 8 条：`(class)` 注解名与类值条目、类字段合并、普通表/数组展开、`---@class` 无初值局部、`(alias)` 展开、字面量联合、字符串数组、索引表数组与 `table<string, A>` 的函数字段签名。
		- hover 通用能力（本轮）：解析器支持 `---@return <type> <name>`，返回名作为 `cat-entry-name` 子节点；签名视图输出参数可选标记、泛型列表、命名返回和函数体推断的返回行，匿名签名不再注入变量名；紧贴 `for` 的注解组里 `---@param` 按名字作用于循环变量；函数字面量作为字段初值时，其体内的 `self`/接收者字段读取能看到这次写入，字段读值里的函数签名展示为 `function`；注解类型名悬浮按声明显示 `(class)` 或 `(alias) A 展开为 ...` 条目，类字段来自 `---@field`、`---@class X: { ... }` 基表与继承链；hover 对普通表值按字段结构展开（空表 `{}`、单字段单行、多字段多行，数字键在前升序）。`test/parser/cats.lua` 覆盖返回名解析，`test/vm/narrowing.lua` 覆盖自引用写入，`test/feature/hover.lua` 覆盖签名展示、循环变量注解、`self:test()` 与类条目。
		- hover 结果差异（类展示）：带初值的 `---@class` 局部显示类名并在 `(class)` 条目里合并初始化表的字面量字段（类声明字段在前）；无初值的 `---@class` 局部按类类型求值；类条目不含绑定值上的方法/函数写入字段（旧实现合并 `function mt:get` 等写入并区分 private/protected）；别名展开按声明顺序并沿用 `"..."` 引号（旧为 `'...'` 且字面量成员在前）；`---@see` 引用悬浮未实现。
		- hover 新旧表现待确认：表值已按旧格式展开（空表 `{}`、结构与数组字段），嵌套表值仍显示 `table`；未初始化局部旧为 `any`、新为 `nil`；字符串字面量引号由 `'a'` 变为 `"a"`（表内同理）；显式 `table<K,V>` 显示为映射结构；未定义类型名时元组与类名 hover 退化为 `any` 或 nil（旧保留名字）；`x = 1; x = 1.0` 读值显示 `1.0`（旧为 `1`）；overload 配 `local x, y, z = ...` 展开仍未支持（读出 `any`）；`---@class Class` 后 `local x = class()` 读出 `any`（旧为 `Class`）；方法内 `self:test()` 的标签用源码接收者（`(method) self.test`），旧实现用声明路径（`mt.test`）。尚未重写这些旧预期，待确认是否兼容旧显示或记录为差异。
		- completion 只提供可见局部。definition 已拆分词法/语法来源与语义值来源 provider；签名值携带 URI 和 AST 来源节点，泛型实例化保留来源，语义 provider 覆盖内联泛型函数类型、嵌套函数返回、返回的内联泛型签名及直接与嵌套泛型调用返回的函数值来源和返回槽回归后，删除对应旧语法追踪路径。函数类型泛型使用 `fun<T>` 内联写法，不迁移独立 `---@generic` 与 `---@type fun()` 组合。class 匿名表基类型来源及 7.4d 中其他已确认暂缓项仍待后续通用语义能力。
