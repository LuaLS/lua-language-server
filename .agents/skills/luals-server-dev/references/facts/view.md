# 事实台账：视图渲染（`script/node/view.lua` / `Node.*:onView`）

格式：断言（可判定的一句话）/ 证据（测试或目标工程坐标）/ 代码 / 状态。
状态取值：成立 / 未满足(open) / 已废弃。

## 字面量候选的悬浮说明

- 断言：参数、变参、返回槽和变长返回槽按声明逐组展示字面量，未写注释时也展示。类型或变量悬浮使用各自的别名和枚举来源。
- 证据：`test/feature/hover/choices.lua` 验证跨文件更新、复用说明、键枚举和 256 项列表。`test/lsp/hover.lua` 验证展开后收起恢复原有结果。双线程 stdio 回放 #3258 的 7 个位置均保留 4.0.10 的签名并显示了说明，两组用例诊断相同。
- 反例：方括号字段的键节点不含左括号，向前查注释需用完整字段。行尾的参数说明不归最后一个字面量。推断出的单个常量不生成声明候选。
- 代码：`script/feature/hover/choices.lua`、`script/feature/documentation.lua`、`script/vm/enum-keys.lua`。
- 状态：成立。

## 循环体和分支末尾的补全（2027-01-01）

- 断言：循环体和条件分支末尾的局部名在词尾仍能补全。空行连续输入 `l`、`e` 与新快照都提供 `legacy`。泛型和数值循环都能补全循环变量。
- 反例：循环头和块外仍使用外层绑定，分支局部名不进入后续条件或其他分支。循环体内再次声明同名局部变量后，查询返回新声明。
- 证据：`test/feature/completion-vm.lua`、`test/lsp/completion.lua`。原样 stdio 回放中，词尾补全从 19 项变为 20 项，新增 `legacy`，原有 `legacyBoundary` 保留。
- 代码：`script/vm/ast.lua`。
- 状态：成立（2027-01-01）。

## 库路径展开（2027-01-01）

- 断言：`workspace.library` 的环境变量、主目录和工作区变量先展开再合并。普通相对路径按配置目录解析，命名工作区按客户端显示名匹配。
- 证据：`test/config/init.lua` 覆盖两种环境变量、主目录、根目录分隔符、拆分项目继承、去重和移除。`test/project/addons.lua` 核对挂载目录、命名库来源、忽略规则和 Addon 路径限制。`test/lsp/capability.lua` 在移除、重新添加和重命名目标工作区后分别更新一次引用方，无关名称变化不触发重载。
- 反例：变量未定义、名称缺失或重名时跳过该库。未处理分隔符时，文件系统根拼接 `/lib` 曾错误地挂载根目录本身。`workspace.shared` 不扩展工作区变量。
- 代码：`script/config/library-path.lua`、`script/config/config.lua`、`script/language-server/language-server.lua` 和 `script/language-server/capability/workspace/did-change-configuration.lua`。
- 状态：成立（2027-01-01）。

## 符号搜索和目录过滤（2027-01-01）

- 断言：文件大纲与工作区符号使用相同的静态名称和选择范围。空查询最多 200 项，非空最多 1,000 项，优先保留完整名称匹配。文件大纲不截断。
- 证据：`test/lsp/stdio-restoration.mjs` 的 symbols 场景覆盖完整大纲、结果截断、取消和编辑。自举工程双线程 stdio 回放中，空串从 75,125 项、14,969,560 字节降到 200 项、36,601 字节，首次 1,534 → 5 ms，重复 1,067 → 4 ms。查询 `a` 从 31,424 项、6,325,227 字节降到 1,000 项、194,027 字节，488 → 376 ms。含传输与本地解析，不含编辑器渲染。
- 取舍：空查询不再预热所有符号。同序列中接着查询 `M.symbols` 和 `ls.vm.createType`，分别从 24、34 ms 变为 65、102 ms。另一次回放预热后为 44、35 ms。测量为单次样本。
- 编辑器复核：Insiders 工作区搜索找到 `relatedMessages.REDEFINED_LABEL`，原始 LSP 文件大纲对应子项的选择范围与搜索结果相同。VS Code 桥接的文件符号命令只展示了五个顶层项，未操作快速选择框。
- 反例：动态键不拼接路径，含点号的单个字符串键不拆层。`test/config/init.lua` 和 `test/project/ignore.lua` 验证默认列表仅含 `.vscode` 和 `CVS`，自定义列表可让 `CVS` 参与扫描。两种情况下扫描器均排除 `.git`、`.svn` 和 `.hg`，保留 `.github`。
- 代码：`script/feature/outline.lua`、`script/language-server/capability/language-features/outline.lua`、`script/config/template.lua`、`script/scope/load.lua`。
- 状态：成立。

## 无参调用和循环头的补全（2026-12-31）

- 断言：只有确定无参的调用在左括号自动触发时不提供候选。完整循环头的分隔符位置只提供 `do`，已有结束符时保留普通关键字。
- 证据：`test/feature/completion-trigger.lua`、`test/feature/completion-vm.lua`、`test/lsp/completion.lua`。隔离工作区回放 32 个 stdio 请求，四处无参调用自动触发从 67 项降到 0 项，手动仍有 67 项。两类 `for` 和 `while` 只缺分隔符时输入 `d` 从 8 项降到 1 项。18 个编辑位置各查两次，立即查询和同步后查询的候选标签一致。
- 编辑器复核：Insiders 测试工作区 `1.lua` 第 11 行的泛型循环已有块体和 `end`。在第 39、40 列请求补全，重启前分别有 11 项、6 项，重启后均只返回普通关键字 `do`。工作区发布 35 份诊断后，问题面板未新增错误、警告或信息。
- 反例：点号调用仍需填写接收者。混合重载、可选参数、变参、未知目标或分组括号保留名称补全。条件或迭代表达式内的 `d` 仍能匹配变量。缩进较浅的 `end` 需要核对是否属于外层块。
- 代码：`script/feature/completion/empty-call.lua`、`script/feature/completion/keyword.lua`。
- 状态：成立。

## 嵌套表构造式的字段补全与定义跳转（2026-12-27）

- `test/feature/constructor-fields.lua` 的赋值、实参和返回表沿静态字段、数组位置、固定索引或可空字段定位到同一个 `name` 声明。字段的显式类型优先。两个等价记录给出两处定义，动态键和冲突类型不生成属性或定义。
- 未闭合表的空格与换行仍能补全。已写入的字符串键不再出现。可选标记只出现在标签中。更换、撤回和恢复外部文件后，候选及定义来源同步刷新。
- `test/feature/completion-vm.lua` 核对数组形参中的记录元素会提供字段，数组本身和仅有实参空位时没有元素字段。

## 包装调用和变参中的候选说明与回调输入（2026-12-27）

- 断言：跨文件保存回调后，形参的预选标记、候选说明、代码和组合标记仍按声明生效。声明更新后预选项可改变。
- 证据：`test/feature/completion-forward.lua` 覆盖普通变参、包装函数、二次包装、泛型数组展开和声明更新。
- 反例：变参接收数组本身时，不在字符串实参位置提供数组元素候选。
- 代码：`script/vm/signature-pack.lua`、`script/vm/signature-overload.lua`。

## 复合参数类型的行尾说明（2026-12-27）

- 断言：签名帮助能读取复合类型的行尾说明，保留正文中的 `#` 和已有说明前缀。
- 证据：`test/feature/forwarded-signature.lua` 覆盖多返回回调、嵌套回调、联合类型、单个默认候选、多项续行、跨文件转发和多行记录。
- 反例：字面量中的 `#` 无说明作用，末尾续行候选的注释不得替代参数首行的说明。
- 实测：从本地声明抽取 325 行，在 975 个签名帮助位置核对。恢复 771 处说明，另 204 处保留原文。
- 代码：`script/feature/documentation.lua`。
- 状态：已验证。

## 转发调用的签名帮助（2026-12-26）

- 断言：转发位置沿用直调的光标回退和未绑定泛型展示。按声明作用域渲染各自的类型文本、泛型约束和参数说明。
- 证据：`test/feature/forwarded-signature.lua` 覆盖保护调用、同一包装器的多层调用、方法、显式空值与假值、默认值、长短重载、编辑中的事件名、跨文件约束修改及恢复。
- 反例：外层与内层有同名形参，只有内层有说明。外层不得借用该说明。两个文件可以在同一个节点编号上具有完全不同的类型表达式。
- 实测：224 个构造转发位置和 145 个取自 4 包的转发位置均与直调的活动参数及完整参数文本一致。
- 代码：`script/feature/calls.lua`、`script/vm/signature-forward.lua`、`script/vm/signature-overload.lua`、`script/vm/signature.lua`。
- 状态：已验证。

## 未填实参的泛型签名帮助（2026-12-26）

- 断言：空调用和尾逗号处的签名帮助保留未绑定泛型，其他实参和类实例已提供的绑定仍可见。
- 证据：`test/feature/partial-signature.lua` 核对同名重复输入、独立输入、显式空值、假值、依赖默认值、联合数组、回调内层同名泛型，以及空调用的实际返回值。
- 反例：显式传入空值时该槽显示空值，真实缺参调用的普通返回值仍为空值。回调形参名、记录键与同名字符串字面量保持原文。
- 代码：`script/feature/calls.lua`、`script/feature/documentation.lua`、`script/vm/signature.lua`。
- 状态：已验证。

## 复合形参的签名展示（2026-12-26）

- 断言：固定形参与变参保留结构类型和具体泛型实参，外层类型相同、实参不同的两个重载仍分别展示并能独立选中。
- 证据：`test/feature/partial-signature.lua` 核对嵌套别名、可选数组、记录、索引、函数类型、变参及两个返回值相同的重载。
- 实测：Umbrella 的 49 处形参恢复完整类型实参。
- 代码：`script/vm/signature.lua`。
- 状态：已验证。

## 显式接收者与方法重载（2026-12-26）

- 断言：点号调用和取出的方法显示显式接收者，保留调用实例的泛型实参。冒号调用只显示余下的普通形参。
- 证据：`test/feature/partial-signature.lua` 核对直接调用、函数别名、包装器、子类、显式 `any` 和泛型容器的标签及活动参数。未标注接收者的点号调用保留原行为。
- 实测：`vector<string>` 和 `HashSet<string>` 通过点号调用、保存方法和包装器三条路径均显示字符串类型实参。
- 代码：`script/vm/signature.lua`、`script/vm/signature-overload.lua`、`script/vm/signature-pack.lua`。
- 状态：已验证。

## 泛型签名展示（2026-12-26）

- 断言：同一声明的多个实参序列实例化出相同的签名时，调用处展示具体签名。未绑定的复合泛型保留原有结构和约束。
- 证据：`test/feature/partial-signature.lua` 对照两组尾部返回、空值、布尔假值、方法调用和多行注解。`test/feature/completion-vm.lua` 核对含数组、泛型约束以及带井号的字面量。Penlight 七个模块的 74 个泛型静态函数均能取得签名悬浮和补全详情，所有悬浮签名首行都出现在对应详情中。
- 反例：返回值不同的两个实例不能选取其中一个。回调形参展示相同但返回项不同的声明仍保留完整的泛型表达式。说明和续行前缀不出现在类型文本中。
- 代码：`script/feature/helper.lua`、`script/feature/documentation.lua`、`script/vm/signature.lua`。
- 状态：成立。

## 可空回调与可空返回值（2026-12-26）

- 断言：类型不匹配消息展示有返回值的可空回调时，回调本身的空值选项在整个签名的括号外。
- 证据：`test/feature/diagnostic-vm.lua` 核对赋值、实参、返回值和嵌套字段。luanti-full-api 的 `definitions/ItemDefinition.lua` 第 182、196 行仍报告两条回调不相容，范围和诊断码不变。
- 反例：无返回项的可空回调以及不可空但返回可空值的回调均不加这对括号。
- 代码：`script/feature/diagnostic/assignment.lua`。
- 状态：成立。

## 多个声明文件扩展同一个事件函数（2026-12-26）

- 断言：在显式元数据文件间，同一共享静态路径和相同主签名的函数各自带有重载时，补全、签名帮助、悬浮与定义查询能同时使用各来源。
- 证据：`test/feature/meta-overload.lua` 对照两个事件的回调类型、活动签名、候选次数和两处函数名。Garry’s Mod 与 DarkRP 两个事件声明文件共同加载后，410 个重载产生 408 个不同候选，841 个回调形参的悬浮与声明一致。
- 反例：`test/vm/meta-extension.lua` 验证可选性、接收者、泛型约束、收窄条件、返回值、局部类型和显式重载来源。第三份冲突声明阻止合并，撤回后恢复。非空父表的冲突仍保留。
- 代码：`script/vm/meta-function.lua`、`script/vm/environment-field.lua`。
- 状态：成立。

## 编辑枚举参数和重复签名（2026-12-26）

- 断言：部分输入没有完整匹配时，签名帮助仍可使用光标前后的已知实参。已有字面量明确了模式时保留该模式。相同展示项只显示一次，文档不同的同形签名仍能逐项查看。
- 证据：`test/feature/partial-signature.lua` 核对空串、字符串前缀、未闭合字符串、相同参数数量和长短重载、冒号调用、完整模式与错误的另一参数，以及合并后的活动位置和参数说明。实际 stdio 的文本标签与 UTF-16 范围标签在中文及非 BMP 字符后都定位到第二个形参。
- 实测：RavenscriptIDEA 的 75 个调用运算符样本在去重前有 169 项，去重后有 103 项。LÖVE 的 `newFont` 在输入第二或第三个形参的部分枚举值时，活动签名与补全一致。
- 代码：`script/feature/calls.lua`、`script/vm/signature-overload.lua`。
- 状态：成立。

## 单值别名的重载与无名形参（2026-12-26）

- 断言：单值别名作为模式参数时，与直接传入同一个字面量选择相同的重载。调用运算符的无名形参在签名和参数标签里均只显示类型。
- 证据：`test/vm/evaluation.lua` 中两层字符串别名及布尔假值别名都选中具体重载，两个可能值的别名未被当成第一个值。`test/vm/function-context.lua` 的事件回调从 `any` 恢复为整数。`test/feature/diagnostic/signature-pack.lua` 验证活动签名及无名形参的完整高亮标签。
- 代码：`script/vm/signature-literal.lua`、`script/vm/signature.lua`。
- 状态：定向与全量测试通过。

## 局部别名与工厂返回值的成员补全

- 断言：局部变量经赋值或函数返回值指向同一张普通表时，点号和冒号补全保留其他名字对该表追加的可见成员。
- 证据：`test/vm/return-fields.lua` 中普通字段求值在修复前就能得到方法签名和数值，补全枚举却缺少两者。修复后保留签名、来源和最新数值，排除已删除成员、后续写入和重绑后的其他表。`test/lsp/completion.lua` 覆盖连续输入和重新解析。`test/vm/cache.lua` 验证稳定类声明补全仍可跳过流图构建。
- 代码：`script/vm/field.lua`。
- 状态：成立。

## 调用结果的成员补全（2026-12-25）

- 断言：在调用后输入点号或冒号，接收者为调用结果。直接查看函数成员时也不枚举签名内部字段。
- 证据：`test/feature/completion-vm.lua` 中无参调用修复前列出 `genericPacks`、`parameters` 等字段，修复后仅得到 `id` 和 `next`。带参数、方法、嵌套、链式和无括号调用结果一致；冒号补全只得到 `run`。
- 代码：`script/feature/completion/metadata.lua`、`script/vm/field.lua`。
- 状态：成立。

## 记录中的数字键（2026-12-25）

- 断言：记录字段名可以是数字，展示时用方括号区别于相同文本的字符串键。
- 证据：`test/vm/type-value.lua` 同时构造数字键和同文本字符串键，分别验证普通记录和带索引签名的记录。
- 代码：`script/vm/value.lua`。
- 状态：成立。

## 元编程生成的实例方法（2026-12-23）

- 断言：函数别名字段参与方法补全，冒号片段省略接收者。带类后备的实例悬浮保留类名，按实例合并具名字段和公开成员。
- 证据：`test/feature/completion-vm.lua`、`test/feature/hover.lua`。使用 [Discussion 3522](https://github.com/LuaLS/lua-language-server/discussions/3522) 的日志等级场景，经 stdio LSP 验证，两个实例分别提供四个和两个方法。补全详情和参数提示都保留变参。
- 反例：空列表和仅知数组类型的等级参数不会产生具体方法。实例的同名字段不改变类声明，也不能让私有字段出现在预览中。
- 代码：`script/feature/completion/metadata.lua`、`script/feature/hover/providers.lua`、`script/vm/class-field.lua`、`script/vm/field.lua`。
- 状态：成立。

## 模块返回类与条件字段（2026-12-23）

- 断言：工厂类型不明时，直接返回的稳定局部变量仍向导入方提供其显式公开类和方法。模块表及子表的具名条件写入不丢失已知字段和定义位置。
- 证据：在 `8f34a77bc` 上用原配置及 247 份 Lua 源文件独立复现。只把测试的 `_G.Class` 赋值换成局部绑定，44 处导入恢复类名。它们都有直接绑定的类声明，变量没有重绑，文件末尾返回该变量。仅在一个返回点显式断言已声明的类，也能恢复对应的导出类型和方法签名。见[模块导入对照](../../../../docs/diagnostic-history.md#模块导入对照2026-12-23)。
- 反例：修复前只将另一份引用相同函数的全局赋值局部化，或只将加载包装函数局部化，计时器仍为 `any`。修复后重新绑定的变量不沿用原类，三个无顶层返回的文件仍为 `any`。
- 代码：`script/vm/global-preference.lua`、`script/vm/semantic.lua`、`script/vm/field.lua`、`test/feature/definition/init.lua`。
- 状态：成立。保留原全局模拟，在 ZL1 的 68 处导入中恢复 44 个类和一个匿名表。仅编辑被导入文件的回归用例验证了嵌套字段更新。

## 追加数组中的元素删除（2026-12-23）

- 断言：对局部追加数组的数字或动态下标直接赋空值，不会使已有追加点失效。只有删除的局部空表没有元素类型。
- 证据：`test/feature/hover/flow.lua` 验证直接追加与签名追加、数字下标与循环下标、带括号的空值。`test/feature/diagnostic-vm.lua` 中两次字符串传参通过，传给整数形参仍定位到对应读点。
- 反例：`test/vm/nonempty-array.lua` 在长度判断后删除首项，指定位置取出的类型仍含空值。具名字段、其他动态写入和显式注解保留原先的处理。
- 代码：`script/vm/flow-append.lua`。
- 状态：已在 [ZL1 控制台](../../../../docs/diagnostic-history.md#控制台补全列表删除元素2026-12-23)验证。

## 跨闭包追加与重置（2026-12-24）

- 断言：`test/feature/hover/flow.lua` 验证追加记录和插入字符串的闭包与读取、清空闭包分离时，元素类型仍可用。两个闭包写入不同元素时，第三个闭包读取到联合。同一闭包首次追加之前仍为空表。
- 反例：非空重绑、别名写入、混合字段不使用数组推断。`test/vm/worker.lua` 连续编辑末尾函数，混合写入撤回后，未编辑过的追加函数也必须重新参与推断。`test/vm/nonempty-array.lua` 验证闭包中能推断出元素，不沿用外层的非空证明。
- 代码：`script/vm/flow-append.lua`、`script/vm/array-builder.lua`、`script/vm/semantic.lua`、`script/vm/flow-reuse.lua`。

## 元素写入类型为 never

- 断言：写入表达式在当前调用中展开为 `never` 时，保留原来的下标、后续泛型实参和迭代元素。只有实际可能写入的调用才会因该效果触发只读参数诊断。
- 证据：`test/vm/signature-writes.lua` 验证空表、已有元素、别名与标准库迭代。修复前只跳过合并时，首项保留整数 1，但泛型读取为 `any`，迭代退为 `integer`。修复后三者均为字面量 1。`test/feature/hover/flow.lua` 复查别名调用。`test/feature/diagnostic-vm.lua` 对照两种重载、非空来源和同一次调用的字段写入。
- 反例：显式写入 `nil` 仍贡献空值。只跳过本次确定没有元素的写入，后续插入照常推断。

## 初始非空数组的写入与读点

- 断言：连续纯数组在首个可达写入前保留原下标字面量。插入字符串后，原整数下标和新增下标都能读取整数与字符串的联合。标量来源复用不影响两次追加之间的读点，记录保留可查字段。
- 证据：`test/vm/signature-writes.lua` 覆盖直接追加、标准库迭代、签名撤回、多个返回值、重置与混合表。`test/feature/hover/flow.lua` 覆盖声明、互斥分支、闭包与单值迭代器。`test/vm/worker.lua` 覆盖编辑撤回。`test/feature/diagnostic-vm.lua` 覆盖初始项或追加项与声明返回值冲突。
- 反例：下标有空洞或存在具名字段时，保留原表。显式数组类型不随插入值扩大。元素写入不能保证数组非空或确定插入位置。

## 追加数组的声明与读点（2026-12-22）

- 断言：未注解的局部空表在声明处预览整个构造过程，读取只合并可达的追加点。记录中未知的成员显示为 `any`，位置型表保留元组下标。
- 证据：`test/feature/hover/flow.lua`、`test/vm/signature-writes.lua`。Insiders 的 utility 会话中，`doctor.lua` 第 737 行由空表变为 `{ new: any, old: any }[]`，第 743、749 行与第 735 行的函数返回值一致。
- 反例：首次追加之前读取仍为空表，互斥分支中的局部读取各自保留自己的元素类型。带普通字段、其他动态键写入或显式注解的表不覆盖原有类型。
- 代码：`script/vm/flow-append.lua`、`script/vm/array-builder.lua`、`script/feature/hover/providers.lua`。
- 状态：成立。

## 联合类型的悬浮去重（2026-12-22）

- 断言：不同来源的四个空表与空值一起返回时，字段悬浮中只出现一次空表和一次空值。预览上限为一时，重复的空表不会触发额外展开。
- 反例：两个表的首个字段相同，其余字段不同。字段上限为一时首屏只显示一项，展开后分别显示两个表，不能在 VM 中提前丢弃成员。
- 证据：`test/feature/hover.lua`、`test/lsp/hover.lua`。Insiders 的 utility 会话中，`doctor.lua` 第 513 行的 `root.info` 原来显示四个空表，加入断言后原语句移至第 514 行，两处悬浮均只显示一个空表。断言后的可空警告仍存在。
- 代码：`script/feature/hover/preview.lua`。

## 保存调用结果后的双向悬浮（2026-12-22）

- 断言：在比较处悬浮结果变量可查看条件成立时原实参的类型。在分支内悬浮原实参可查看判断所用的变量和行号。
- 反例：类型显示无变化或原实参被同名变量遮蔽时，比较处不追加说明。编辑后增加结果变量的第二次写入，两个方向的说明均撤回。
- 证据：`test/feature/type-guard.lua`。Insiders 的 utility 会话中，`doctor.lua` 第 169 行的 `tp` 提示 `obj` 收窄为 `function`，第 170 行的 `obj` 指回第 169 行的 `tp`。
- 代码：`script/feature/hover/linked.lua`、`script/vm/semantic.lua`。

## 赋值目标与间接收窄说明（2026-12-22）

- 断言：`test/feature/hover/flow.lua` 验证局部变量和形参在赋值左侧展示写入值，交换时右侧和左侧下标仍显示原值。多返回值按位置取值，缺位显示 `nil`。
- 反例：嵌套分支的可见变量查询曾漏掉分支内局部声明，导致条件处无提示。修复后第 78 行提示关联变量及新类型，第 79 行指回第 78 行。重复判断时不猜行号，同名遮蔽和类型没有变化时不追加无关说明。编辑后出现第二次赋值时，说明和收窄一起撤回。
- 证据：Insiders 的 utility 会话中，`doctor.lua` 第 72 行落笔处由 `nil` 改为 `any`，与第 73 行读取一致。第 78、79 行均经同一会话的 CLI 悬浮核对。
- 代码：`script/feature/hover/providers.lua`、`script/vm/ast.lua`。

## 返回表的声明与读取预览（2026-12-22）

- 断言：局部普通表只在循环内写入动态键时，构造处显示 `{}`，函数返回处和接收变量的声明与读取都显示 `table`。固定下标保留已知值，部分出口才写入的字段标为可选。
- 证据：`test/feature/hover.lua` 覆盖动态键、固定下标、空表、分支提前返回、调用方覆盖与清除、反向查询声明和读点。
- 实测：Insiders 的 utility 会话中，`test/shared-table.lua` 第 455 行为 `{}`，第 459、461、462、490 行均为 `table`。
- 代码：`script/vm/field.lua`、`script/feature/hover/providers.lua`。
- 状态：成立。

## 普通表的部分字段预览（2026-12-22）

- 断言：普通表能列举出部分字段时，保留固定键及当前读点的覆盖结果。条件写入的字段可显示为可选，已清空的键不再出现。仅有未知键时显示 `table`，确定为空时显示 `{}`。
- 证据：`test/feature/hover.lua` 验证全局别名、局部表、嵌套成员、稀疏数字键、自引用和未解析的构造式。悬浮前后原表保持不变，条件写入的严格整表求值仍返回未完成。
- 实测：utility 的 `class.lua` 第 358 行，Insiders 中的 `class` 从 `any` 变为含八个字段的表。第 158 行的 `keyMap` 显示 `table`，第 138 行新建的 `class` 显示 `{}`。
- 代码：`script/vm/field.lua`、`script/vm/table.lua`、`script/feature/hover/preview.lua`、`script/feature/hover/providers.lua`。
- 状态：成立。

## 外部生成的标准库悬浮

- 断言：工作区外的标准库路径无法直接取到配置。跳转并打开生成的 `string.lua` 后，原先请求 `match` 声明返回空。使用所属工作区的悬浮配置后返回函数签名、描述和正确的函数名范围。显式关闭悬浮仍有效。
- 证据：`test/lsp/stdio-completion.mjs`、`test/feature/hover.lua`。
- 代码：`script/feature/hover.lua`、`script/feature/hover/providers.lua`。
- 状态：成立。把标准库作为普通配置挂载还会在 utility 面板带出三条生成文件诊断，已撤回该做法。

## 按位置显示返回值

- 断言：悬浮与签名帮助把固定元组展开为独立的返回行。展开联合时保留整组，多值分支带 `...`，单值分支只显示类型，包括 `nil`、`false` 或元组本身。单组内显式 `false` 和 `nil` 占位，后续命名项继续编号。未实例化的泛型显示 `...T`，数组尾部按元素显示，带冒号的元组整体重复。
- 证据：`test/feature/hover.lua`、`test/feature/hover/stdlib.lua`。
- 代码：`script/vm/signature.lua`、`script/vm/signature-pack.lua`。
- 状态：成立。

## 同一输入序列中的字段补全（2026-12-19）

- 断言：同一有效补全视图、接收者和触发符可以复用成员来源。旧名称必须是绑定图中的读点，不能是写入目标。词内位置变化时按最新文本确定前缀与整个词尾，数字键需要连同点号一起替换。
- 反例：复用语义快照仍会为每次输入枚举全部成员。直接复用候选则会保留旧范围和已消费的详情。把名称替换都当作读取会沿用被删除的赋值和函数声明。仅按当前文档版本复用会错过其他文件对类的修改。
- 证据：`test/lsp/completion.lua` 覆盖原词替换、表构造内的读取、UTF-16、数字键过滤、冒号调用、切换接收者、赋值与方法声明、延迟解析和其他文件变更。实测见[连续输入的成员列表](../../../../docs/v4-parallel-diagnostics-20261219.md#连续输入的成员列表)。
- 代码：`script/scope/completion-view.lua` 确认读点，`script/feature/completion.lua` 在视图内保存成员来源，`script/language-server/capability/language-features/completion-resolve.lua` 拒绝未经验证的替换。

## 枚举声明名与元组签名（2026-12-18）

- 断言：两种枚举的声明名悬浮显示 `(enum)`，类型仍按键或值取联合。固定元组形参显示各槽类型并占一个位置。唯一普通函数声明中的元组求值失败时，可用原文提示并标记 `-- unresolved`，不改变调用求值。
- 证据：`test/feature/hover.lua` 覆盖普通别名和没有表的枚举声明，`test/vm/type-value.lua` 核对两种联合。`test/feature/partial-signature.lua` 核对活动参数、嵌套元组、重赋值、多处定义和提示前后的求值结果。`test/lsp/stdio-completion.mjs` 核对名称范围和增量修改后标记的消失与恢复。
- 代码：`script/feature/hover.lua`、`script/feature/hover/providers.lua`、`script/feature/calls.lua`、`script/vm/signature.lua`。
- 状态：成立。

## Lua 字符串的非法 UTF-8 字节（2026-12-18）

- 断言：字符串变量悬浮、类字段和枚举候选中的非法字节以三位十进制 Lua 转义显示。正常中文和表情保持原文。原有的反斜杠和引号先按字面量规则转义，避免把新增的转义再次转义。字符串值和字段查找仍使用原始字节。
- 证据：`test/vm/evaluation.lua` 把两种引号下的显示结果重新解析，覆盖孤立续字节、截断序列、代理项、越界编码、紧随数字和已有反斜杠。`test/lsp/stdio-completion.mjs` 严格解码每条响应，核对变量和类字段悬浮、枚举候选、已有引号内的插入文本及字段过滤文本。修复前严格解码报 `ERR_ENCODING_INVALID_ENCODED_DATA`。
- 代码：`script/utility.lua`、`script/vm/value.lua`、`script/feature/hover/providers.lua`、`script/feature/completion.lua`、`script/feature/completion/string.lua`。
- 状态：成立。

## 源码节点的原文和字符串范围（2026-12-14）

- 断言：解码值中的字节区间可映射回字面量原文。转义产生多个字节时，选中其中一部分也覆盖整个原始转义。变量实参保留调用处的变量名及范围。
- 证据：`test/feature/source-node.lua` 覆盖十进制、十六进制、Unicode 转义、连续空白转义、长字符串、未闭合输入和越界。中文和 emoji 后的转义占位符在 UTF-8 和 UTF-16 下分别定位到第 17 和第 13 列（零基）。`test/feature/definition/init.lua` 验证变量读点和字符串值可以分别取得。
- 代码：`script/parser/lexer.lua` 复用单次转义解码，`script/feature/source-node.lua` 按需构造范围映射，`script/feature/helper.lua` 向 Custom Alias 回调提供源码节点。
- 状态：成立。

## VM hover 的普通表结构展开

- 断言：悬浮普通表值时按字段结构展示：空表 `{}`，单个字段单行 `{ a: true }`，多个字段多行且每行 `key: value,`；数字键排在字符串键之前并升序，标识符形态的字符串键不加方括号。嵌套表值仍显示 `table`，字符串沿用 `"..."` 引号。
- 证据：`test/feature/hover.lua` 的空表、三字段记录、单字段记录与数字键数组用例。
- 代码：`script/feature/hover.lua` 的 `viewTableStructure` 与 `viewType`。
- 状态：成立（2026-12-03）。

## V1 位置环被跳过时，字段在视图里显示成 `...`（诊断消息会藏住真正失败的那个字段）（未满足）

- 断言（未满足）：表类型的视图在渲染字段时，若某个 `field.location` 已被访问过
  （`checkSkip` 判环），该字段被整条跳过、只在末尾补一个 `...`。于是诊断消息里的实参类型
  看起来像「少了这些字段」，而真实的失败原因（某个字段的值类型）被 `...` 遮住，误导定位。
  应当：让 `...` 只表示「开放结构 / 未知键」，或者至少不让**已存在**的字段因判环而消失
- 证据：目标工程 `script/json-edit.lua:405` 的 `return-type-mismatch` 消息
  （消息里显示 `{ d: ..., v: any, ... }`，看似缺 `s`/`f`，但插桩 `Node.Table:onCanBeCast` 显示
  失败键是 **`f`**：`act` = `statusPos` 那串带 `nil` 的并集、`exp = integer`；
  合并本身没错，插桩 `Node.Table:addChilds` 打出的合并键集 `{d,s,v,f}` 是齐全的）
- 代码：`script/node/table.lua:727-746`（`checkSkip`：`field.location` 重复即 `skipped = true`）、
  `:811-813`（`skipped` → `kv[#kv+1] = '...'`）
- 试过：无（本轮只定位，未改视图——改它会牵动大量 view 断言，需单独一轮基线比对）
- 状态：未满足（open，2026-09-29 记；与 `narrowing.md` F26 同一轮发现）

## 交互查询的候选声明和部分返回值（2026-12-13）

- 断言：常规求值失败时，悬浮和签名帮助可以展示共享全局表静态路径上的唯一候选函数，标记为 `[candidate]`。多个来源冲突时放弃。显式 `any`、无返回值与未知返回槽分开展示。中间槽未知时保留其后的位置，尾部调用结果未知时保留前缀。
- 证据：`test/feature/partial-signature.lua` 对照查询前后的原签名、调用结果与诊断，并替换跨文件来源验证冲突和恢复。另见 `test/feature/hover.lua` 的 wrap。
- 代码：`script/vm/ast.lua` 的 getCandidateSignature 和 `script/vm/signature.lua` 的 signatureForDisplay。占位只进入展示副本。
- 状态：成立。

## 函数头范围与补全详情（2026-12-18）

- 断言：函数体的控制关键字不展示函数签名。可解析 Markdown 的客户端能在输入成员前缀后查看签名、文档和类字段。相同声明的重复签名折叠。当时参数类型不同的重载仍分别列出，后续按标签和插入内容合并，见下文。
- 证据：`test/feature/hover.lua`、`test/lsp/completion.lua`、`test/feature/completion-vm.lua`。在 DM44 的 Insiders 窗口输入成员前缀，确认候选右侧类型、函数中文说明、接受补全和随后的参数提示。CLI 对同一会话的控制关键字查询无悬浮结果。
- 代码：`script/feature/hover.lua`、`script/feature/documentation.lua`、`script/feature/completion/metadata.lua`、`script/language-server/capability/language-features/completion-resolve.lua`。
- 状态：定向测试和编辑器复查通过。

## 说明段落与类调用签名（2026-12-19）

- `test/feature/hover/class-call.lua` 区分工厂原型、实例、交集函数、调用操作符和继承重载。工厂实例不再展示返回实例的构造重载。真正可调用的实例仍有签名。相同标签和说明只显示一次。
- DM44 清理副本 stdio LSP 对照了 ApiManager2.lua 的 198、199 行和 bezier_trajectory.lua 的 252 行。LOCAL_PLAYER 的类型为 Player，预览不再列出私有的 LOCAL_PLAYER，原型仍有构造签名。Markdown 在说明文字与分隔线之间留空行，单行和多行说明都不会成为 Setext 标题。纯文本没有新增 Markdown 分隔线。

## 保存原型方法再包装（2026-12-19）

- 基线 `e50f2b141`。[类工厂](../../../../../test/vm/class-factory.lua)跨文件保存点调用的期望返回值为整数，修改前为 `any`。[字段跳转](../../../../../test/feature/definition/field.lua)在保存处原先指向本文件稍后才定义的函数。修改后保存点跳至原实现，覆盖后跳至新实现。
- 同一 VM 中替换原实现的返回注解，外层返回值从整数变为布尔值。无注解的包装参数保留自己的名称及 `any`。显式使用 `@type $old` 后恢复原参数名和字符串类型。固定字符串下标、连续覆盖、反向文件名顺序和延迟执行的读取均已覆盖。
- DM44 副本中 `game2/ts_lib/lualib_extend/particle.lua` 第 4 行的 `create`，CLI 跳转从本文件第 7 行改为 `y3/object/runtime_object/particle.lua` 第 70 行。原函数和保存的函数均有 `Particle.Param.Create` 参数，包装函数的参数仍为 `any`。三者都返回 `Particle`。技能第 111 行仍跳至包装函数，第 118 行的粒子字段从可空类型变为 `Particle`。

## 悬浮层级与补全预览（2026-12-21）

- [悬浮协议用例](../../../../../test/lsp/hover.lua)使用倒序表。在第 1 级，20 个字段的 `maxLevel` 为 1，21 个字段的 `maxLevel` 为 2。第 2 级显示全部 21 个，回到第 1 级时重新省略最后一个。未携带级别时正文与第 1 级一致。
- 联合中有 12 个非空成员和空值。默认显示 10 个非空成员，字符串 `"nil"` 占一个位置，空值另行保留。数组成员限制为 1 时，原先仍显示三个数字，调整后首屏保留第一个数字和空值，下一档显示全部。
- [重载补全](../../../../../test/feature/completion-vm.lua)中两条重载与实现的形参数量相同。初次实现只显示两行注解。通过绑定图关联回函数声明后，配置预览一行时另显示完整的单行函数。
- 在 VS Code Insiders 的 server 窗口，用 Operator 查询 `script/feature/calls.lua` 的 `semicolonHints` 形参。`LuaParser.Ast` 有 22 个字段，用户显式设置 `Lua.hover.previewFields` 为 10，实机显示前 10 个和 `...(+12)`。更新 V4 扩展清单并重载后，`lua.getConfig` 返回的联合预览上限由 5 变为 10。生成清单中的字段默认值为 20。

## 补全详情与单词回退（2026-12-21）

- 断言：全局索引中的名字不一定有可见的全局声明。DM44 的 `forceY3AbilityId` 是参数，`y3AbilityID` 是局部变量。修复前在 `global_main.lua` 输入 `y3` 会得到两个没有类型和详情的字段，以及显示为 `table` 的 `y3`。复测仅返回类型为 `Y3` 的 `y3`。没有语义候选时，`forceY3Abil` 能跨文件补出 `forceY3AbilityId`，种类为 `Text`。
- 证据：`test/lsp/completion.lua`、`test/feature/completion-vm.lua`、`test/feature/definition/init.lua`、`test/lsp/stdio-completion.mjs`。DM44 按原工程的点号模块名规则，在内存中打开 `global_main.lua`，依次请求补全、选中候选、查询 Hover。`y3` 的 76 个成员均有类型。`config` 为 `Config`，`const` 为 `y3.Const`。这两个字段、全局 `y3` 和赋值左侧 `debug` 的 Markdown 详情与同处悬浮逐字相同。把分隔符改成斜杠时，点号模块名无法解析，当时显示 `Lua.Module`，后续回退规则见下文。
- 性能：同一台 Windows x64 机器单次对照，启动约 4.5 秒后首次列出 76 个成员，改前 316 毫秒、改后 299 毫秒，均超过 100 毫秒。后续同类查询约 15 至 28 毫秒。首次跨文件单词查询从构建全量词表时的 258 毫秒降到按前缀收集时的 66 毫秒，再查约 13 毫秒。以上为单次观测，不作稳定加速比。
- 代码：`script/feature/completion.lua`、`script/feature/completion/metadata.lua`、`script/feature/hover/providers.lua`、`script/scope/word-index.lua`。
- 状态：定向测试与真实协议复测通过。冷启动期间首次列出所有成员的延迟仍需关注。

## 同一函数的重载补全去重（2026-12-21）

- 证据：在 DM44 客户端 `global_main.lua` 第 64 行第 1 列用 CLI 模拟输入 `y3.game:event`。合并前后共 229 项和 16 项，原有 16 种标签均保留。`event(event, callback)` 从 184 项降为 1 项。继续输入左括号和单引号后，仍得到 218 个事件名。
- 反例：单独的字段声明不会经过实现方法的调用片段生成路径。`test/lsp/completion.lua` 同时声明字面量重载和同名方法，验证普通候选、详情和参数位置。`test/feature/completion-vm.lua` 验证不同参数列表、插入片段、继承重载、点号和冒号两种调用。
- 状态：成立。

## 切换补全候选与模拟输入（2026-12-21）

- 证据：DM44 客户端在 `global_main.lua` 内存文档请求 `y3.`，保留同一批 76 项。修复前首项有详情，停顿 400 毫秒后切换到 `area`、`await` 或回到 `ability` 都丢失详情。修复后这几项和 `aes` 均返回对应类型和 Markdown。`test/lsp/completion.lua` 与 `test/lsp/stdio-completion.mjs` 覆盖手动发布和空闲发布。
- 反例：模拟查询仅复制其他文件的 AST 时，能列出 `y3` 的字段，但模块返回类型显示为 `any`。同步只读快照的版本状态后，`test/tools/session.mjs` 中的跨文件模块恢复类名和函数文档。
- 复测：在 Insiders 的 DM44 会话原文件第 64 行第 1 列临时输入 `y3.game.`，得到 357 项。`--item clear_table` 返回标签、完整签名和中文说明。`y3.config.` 得到 10 项，临时查询前后的文件哈希与原位置悬浮内容均相同。
- 状态：成立。

## 全局名首批补全详情（2026-12-21）

- 证据：DM44 客户端在 `global_main.lua` 内存文档输入 `y`，首批列表含 161 项，`y3` 的类型标签为 `Y3`。输入 `3` 后用原候选立即请求详情，修复前首次缺少类型和文档，删除重输后正常。停顿 400 毫秒再取原候选也能复现。
- 复测：`test/lsp/completion.lua` 控制快照发布位置，覆盖同一词内继续输入、转入成员访问、跨文件声明更新和撤回。`test/lsp/stdio-completion.mjs` 用悬浮触发快照发布，原候选的 Markdown 与悬浮逐字相同，关闭文件后原候选失效。
- 反例：首批标签存在不能证明选中时仍能取到详情。DM44 中在列表返回前后输入第二个字符，立即选中和停顿后选中均得到 `Y3` 及类字段。
- 状态：成立。

## 类字段预览中的透明别名（2026-12-21）

- 证据：在 DM44 客户端的 Insiders 会话中，对 `global_main.lua` 第 60 行第 5 列请求悬浮，`Y3` 的字段列表中 `ability`、`aes`、`area` 等仍显示 `Lua.Module` 及模块名。同一行第 9 列单独查询 `config` 已得到 `Config` 和类字段。
- 代码：`script/feature/hover/providers.lua` 的 `appendClass` 和 `script/feature/hover/preview.lua` 的 `compact`。上一轮验证了候选详情与悬浮正文一致，未逐项校验类预览内的字段类型。
- 复测：`test/lsp/hover.lua` 覆盖可见字段、普通别名、透明泛型和递归记录。DM44 客户端使用同一份 `global_main.lua` 内存文本，启动 4.5 秒后查 `y3`。首屏 20 项中模块别名由 19 项降到 2 项，展开后由 71 项降到 4 项。`ability`、`aes`、`config` 在悬浮与补全正文中分别为 `Ability`、`AES`、`Config`。`damage_instance`、`force`、`heal_instance`、`json` 单独悬浮时也没有解析出导出类型，仍保留模块名。
- 耗时：本机一次改前首屏 28 毫秒，改后两次为 99、105 毫秒。首次展开全部字段约 213、258 毫秒，回到首屏约 5 毫秒。只在截取后按可见字段展开。这些数值是协议请求抽样，不代表延迟上限。
- 状态：成立。

## 透明别名无法展开（2026-12-21）

- 证据：`test/vm/type-value.lua`、`test/feature/definition/init.lua`、`test/lsp/hover.lua`。禁用自定义求值、未返回类型或别名相互引用时，透明别名显示 `any`。类型跳转仍可找到原声明。模块补上返回值后，同一调用处由 `any` 恢复为 `ExportContract`。
- 反例：明确的 `nil` 和 `false`、普通别名、可展开记录的递归边界以及未实例化签名中的 `Lua.Module<T>` 均保留原有显示。语义展开失败时仍返回未完成。
- 复测：DM44 客户端同一份 `global_main.lua` 内存文本中，`y3` 首屏和展开后的 `Lua.Module` 数量分别由 2 和 4 降到 0。`damage_instance`、`force`、`heal_instance`、`json` 的字段预览、单独悬浮、补全标签和详情都显示 `any`。`ability`、`aes` 和 `config` 仍分别显示 `Ability`、`AES` 和 `Config`。
- 状态：成立。

## 函数补全与签名帮助（2026-12-21）

- 断言：函数补全的列表类型和详情标题不包含返回值，正文保留悬浮中的完整签名。签名帮助高亮完整形参，保留参数说明。
- 证据：在 DM44 客户端工作区通过 stdio 查询 `GameAPI.api_get_collider_collision_category`，改前列表为 `→ integer`，改后为 `function`，详情标题止于右括号，正文和悬浮内容一致，均保留整数返回值。
- 证据：`y3/object/editable_object/unit.lua` 第 335 行的 `create_unit` 在调用第三个参数时，原标签为 `point`。支持偏移的客户端收到 `[66, 78)`，对应 `point: Point`，活动参数仍为 2，参数说明为“点”。
- 代码：`script/feature/completion/metadata.lua`、`script/vm/signature.lua`、`script/feature/calls.lua`、`script/language-server/capability/language-features/calls.lua`。
- 状态：成立。

## 字面量重载的签名帮助（2026-12-21）

- 证据：在 DM44 客户端工作区以 stdio 查询 `y3.game:event`。改前 218 个重载只有 11 种签名文本，改后有 218 种。“物品-获得”“游戏-初始化”“游戏-结束”分别选中各自的声明，光标移到第二个实参时高亮 `callback: function`。
- 反例：`test/feature/partial-signature.lua` 中宽签名仍显示 `string` 和 `boolean`，字面量签名保留 `false` 和 `0`。`test/lsp/completion.lua` 中同名方法仍只补全一项。
- 代码：`script/feature/calls.lua`、`test/lsp/stdio-restoration.mjs`。
- 状态：成立。

## DM44 大量成员与事件重载的查询耗时（2026-12-21）

- 基线：`780c6f465`，DM44 客户端工作区，stdio，编辑器声明支持延迟解析和 UTF-16 参数标签。在 `global_main.lua` 内存文本上等待索引后串行请求，计时从发出请求到收到并解析 JSON。
- 证据：`y3.game:event` 有 218 个重载。一次签名请求中匹配约 2 ms，渲染约 54 ms。临时副本复用连续注释中只有注解的判定后，签名请求从约 62 ms 降至 10 ms，选中事件方法的详情从约 104 ms 降至 7 ms。
- 证据：`GameAPI` 由 7 份 meta 文件共同声明。临时副本在收集类字段写入之前按前缀过滤。静态查询 `api_get_collider_col` 的 2 项从约 374 ms 降至 13 ms。模拟编辑后停顿 320 ms 再查 `api_get` 的 74 项从约 570 ms 降至 24 ms。忽略补全批次数据后，14 组静态响应和 12 组编辑响应一致，覆盖退格和切换前缀。
- 反例：只输入点号时仍需返回 6259 项，JSON 约 2.5 MB。模拟编辑的首次请求原版 834 ms，临时版 887 ms。前缀过滤未改善这一步。
- 点号首补全：索引完成后模拟输入点号，3 个独立进程首轮为 834–851 ms。另一次细分实测 856 ms，字段名枚举约 150 ms，字段来源查询约 213 ms，写入值求值约 207 ms，其他字段处理约 98 ms，候选及 LSP 封装约 73 ms，JSON 编码约 92 ms，剩余收发、客户端解析等约 23 ms。不含编辑器绘制。
- 来源：`py.GameAPI` 的 7 个生成文件之外还有 4 处声明。`script/vm/class-field.lua` 中 `findWrites` 在取字段值阶段调用 `getClassFieldWrites` 共 68,816 次（6,256 × 11），其中 6,257 次有匹配。实际调用 `evaluateFieldWrite` 6,256 次。重复请求中写入求值可缩短到约 12–15 ms，来源查询次数仍相同。
- 状态：仅为临时副本的实测结果，未接入主线。

## 合并类补全的写入索引与函数列表（2026-12-21）

- 条件：DM44 客户端工作区，同一宿主以 stdio 启动 9 个独立进程，按三种版本交错串行运行。基线为 `e101d02d4`。在 `global_main.lua` 的内存文本加入接收者，打开 8.2 秒后输入点号。计时从发出请求到解析响应，不含编辑器绘制。
- 证据：各取 3 次中位数，基线、只用写入索引、同时推迟函数求值的首次点号请求分别为 845、544、340 ms。输入产生新快照后，首次选中 `api_get_collider_collision_category` 的详情分别为 569、287、7 ms。去掉批次标识后，每轮的 6259 项列表及 3 份详情与基线相同。
- 边界：第二次点号请求分别为 657、360、363 ms。延迟函数求值主要改善首次列表和首次详情。两步同时启用后首次列表仍高于 100 ms。输入前与请求序列结束 2.5 秒后采样进程私有内存，基线增量为 −0.2 至 52.6 MiB，两步同时启用为 14.8 至 30.8 MiB，无法据此判断长期内存变化。
- 回归：`test/vm/cache.lua` 核对逐项查询与按声明索引的来源、继承、同名遮蔽及普通求值。`test/lsp/completion.lua` 核对可选参数、变参、接收者、跨快照重查和删除声明。
- 状态：已接入写入索引与延迟求值。上节的前缀过滤和事件注释实验仍未接入。

## 大型补全列表的 JSON 编码（2026-12-21）

- 条件：Windows x64，DM44 客户端工作区，在 `052cd64f6` 上使用同一份加入 yyjson 0.13.0 的宿主，分别选择原 Lua 编码器和原生协议编码。按 Lua、原生、原生、Lua、Lua、原生的顺序串行启动 6 个 stdio 进程。在 `global_main.lua` 的内存文本中输入 `GameAPI` 后，打开 7.3 秒时输入点号，每个进程查询 4 次。
- 证据：每份列表 6259 项，响应体 2,496,269 字节。每组 12 次的编码墙钟时间中位数分别为 106.48、8.36 ms。从请求发出到客户端完成 JSON 解析的中位数分别为 344、258 ms。其中每组 3 次首次请求的中位数分别为 334、269 ms。计时不含编辑器绘制。
- 核对：去除批次数据后，各进程的首次列表与 3 份详情一致。固定请求号和批次数据后，两个编码器对这份列表的输出逐字节相同。浮点数按解码后的值核对。
- 边界：结果只适用于该工作区和请求序列。首次点号补全仍超过 100 ms。`test/tools/transport-json.lua` 覆盖原生编码与稀疏数组、超深嵌套的回退。

## 大型合并类的候选生成成本（2026-12-21）

- 条件：Windows x64，`b8d395970`，沿用上节的 DM44 客户端、输入位置、7.3 秒等待和 yyjson。独立 stdio 进程串行运行，计时从发出补全请求到客户端完成 JSON 解析，不含编辑器绘制。只修改进程内文档。
- 分段：原版两个进程共 8 次点号请求，分段中位数为 VM 收集成员 165.7 ms、生成候选 89.4 ms、排序 7.1 ms、LSP 列表打包 27.3 ms、编码 10.4 ms。VM 内部逐字段读取占 85.1 ms。一次细分记录中，索引检查 11 个文件的 6304 处写入，命中 6257 处。6256 次提取形参共 15.7 ms，计入字段读取。
- 临时实验：在同一次索引中复用能确定的全局绑定，区分同文件写入位置。沿既有查找顺序，只为首组声明中来源唯一、无需解释额外类型声明的普通函数直接生成预览。首轮命中 6254 项。候选组装时跳过已知函数的重复相容检查，简化单签名来源收集，禁用片段时跳过占位符。另测在索引前按前缀过滤，前缀放宽或换词时重查。
- 对照：关闭分段计时，原版和提前过滤版交错运行，保留全量成员缓存版随后运行。每版 3 个进程。下表为中位数，前四次点号请求每版共 12 个样本，其他各行每版 3 个样本。

| 操作 | 原版 | 优化生成，保留全量缓存 | 优化生成，提前过滤 |
| --- | ---: | ---: | ---: |
| 首次点号 | 296 ms | 211 ms | 208 ms |
| 前四次点号，6259 项 | 332 ms | 206 ms | 210.5 ms |
| 首次输入 `api_get`，74 项 | 173 ms | 101 ms | 12 ms |
| 缩短到 `api_`，240 项 | 6 ms | 6 ms | 10 ms |
| 换成 `set_player`，7 项 | 2 ms | 2 ms | 4 ms |
| 删回点号，6259 项 | 127 ms | 109 ms | 187 ms |

- 核对：9 个进程各保存 10 份列表和 3 份详情。去掉批次数据，以第一个原版进程为基准，另 8 个进程的 104 份结果全部一致。单独各启动一次原版和保留全量缓存版，仅在请求内暂停 GC，首个点号从进入补全处理到编码结束的 Lua 堆增量为 46.5 和 31.7 MiB，未测常驻内存。
- 边界：各轮负载不同，按本轮原版对照。提前过滤在扩大查询范围时需要重新收集成员。实验限于这组输入，尚未验证其他继承、遮蔽及编辑失效场景。未接入主线。

## 合并类补全接入复测（2026-12-21）

- 范围：复用当前来源文件内稳定的全局绑定，直接预览首组声明中来源唯一的普通函数，简化候选组装。保留完整成员缓存，未提前按前缀裁剪写入。
- 条件：沿用上一节的 Windows x64、DM44 客户端、输入序列和计时边界。以 `64bd80b7d` 为基线，核对新旧宿主文件哈希一致。按旧、新、新、旧、旧、新的顺序串行运行独立 stdio 进程。每版 3 个进程，点号各 12 次。
- 证据：首个点号的中位数从 269 降至 182 ms，前四次点号的总体中位数从 276.5 降至 174.5 ms。首次输入 `api_get` 从 156 降至 83 ms，换词后删回点号从 114 降至 97 ms。所有点号请求均返回 6259 项。去掉批次数据，以第一个基线进程的 10 份列表和 3 份详情为参照，另外 5 个进程的 65 份结果一致。
- 回归：`test/vm/cache.lua` 核对初始化位置、重赋值、跨文件绑定、继承、同名写入和显式签名。`test/lsp/completion.lua` 覆盖片段开关、形参显示与详情。首次点号仍超过 100 ms。

## 事件方法输入左括号的参数提示（2026-12-21）

- 条件：Windows x64，`39f766d81`，DM44 客户端。独立 stdio 进程打开 `global_main.lua` 的内存副本，等待 7.3 秒，模拟在 `y3.game:event` 后输入左括号，区分有无自动配对的右括号。发出增量编辑后立即请求 `textDocument/signatureHelp`，计时从发出请求到客户端解析响应，不含编辑器绘制。
- 定位：两次带计时的首次请求均返回 218 个签名。`script/feature/documentation.lua` 为每个重载向前查找连续注释，累计读取 24089 行，却没有可展示的正文。文档提取用时 74.8 和 83.8 ms，解析被调用值 27.5 和 24.1 ms，快照等待约 1 ms，JSON 编码约 0.2 ms。已触发重载选择的一次匹配用时 2.0 ms。
- 实验：只在单次请求内按快照和注释位置复用连续注解的扫描结果，仍逐个生成标签、参数说明和活动参数。去掉分段计时后每版 4 个进程，交替选择首先输入单个左括号或成对括号。首次请求中位数 125.1 → 50.9 ms，未编辑直接重复请求 56.9 → 10.1 ms，再次输入成对括号 81.5 → 28.2 ms。文件中间和文件末尾的 50 份参数提示响应逐项相同。
- 连续操作：补全详情合并各来源的 Markdown 和悬浮签名也会重复查询注释。在这两处分别使用相同的请求内复用，每版各运行 3 个进程。选中双参数的事件方法后，解析补全详情的中位数 122 → 7 ms，随后输入成对括号的参数提示 79.8 → 25.1 ms，输入“物品-获得”和逗号后 65.4 → 27.2 ms。去除补全批次数据后，15 份详情、签名帮助和悬浮响应相同。
- 反例：在 `y3.config.debug` 所在行之前插入未闭合调用，输入“物品-获得”和逗号后，原版与实验版都将活动参数定位到第二项，但选中第一个重载。补上右括号或移到文件末尾均选中第 176 个重载。尚未定位原因。
- 状态：只在临时副本验证，未接入主线。该事件的签名没有正文，还需覆盖重载间穿插正文、参数说明、跨空行、符号链接及声明编辑。

## 事件参数提示与补全详情接入复测（2026-12-21）

- 条件：以 `4d65e52e5` 的运行代码为基线，沿用上一节的 DM44 输入、独立进程和计时边界。每版先直接输入括号 4 轮，再用补全选择方法后输入括号 3 轮，另测文件末尾。
- 耗时：首次左括号的中位数从 125.1 降到 52.9 ms，同一文档立即重复请求从 56.9 降到 9.2 ms。先选中双参数方法时，补全详情从 122 降到 7 ms，随后输入括号的参数提示从 79.8 降到 30.4 ms，输入事件名和逗号后从 65.4 降到 21.6 ms。
- 反例复核：未闭合调用把下一行的 `y3.config.debug` 当成第二个书写实参。仅将其替换为未知值仍会多计一个参数。签名帮助忽略这段尚未输入的尾部后，4 次均选中“物品-获得”对应的第 176 个重载，高亮第二个参数。比较 65 份响应，除这 4 份的活动重载编号外，所有字段一致。补全详情比较时忽略批次数据。
- 状态：已接入。`test/feature/partial-signature.lua` 覆盖原始注释、Markdown、链接、空行、参数说明、点号与冒号调用及合法多行调用。`test/lsp/stdio-restoration.mjs` 验证改动正文后重新渲染、UTF-16 参数范围与重载选择。

## 全局首字母补全阻塞后续事件名请求（2026-12-21）

- 条件：Windows x64，服务端 `9e6b74ed6`，DM44 客户端 1171 个文件。独立 stdio 进程只打开 `global_main.lua`，在第 77 行前通过 `didChange` 模拟输入，未写盘。开启行内提示与引用计数，等首次全量诊断和空闲回收完成。耗时均从测试客户端发出请求计到收到响应，不含界面渲染。
- 现场：Insiders 日志在空闲回收后记录了 1349、1513 ms 两次主线程协程连续运行。两次均已退出，只留下调度栈，不能据此认定请求类型。
- 复现：依次请求首字母 `y`、点号、冒号、左括号和单引号处的补全或参数提示。等每步返回时，首字母 1323 ms，单引号 43 ms。改为首字母发出 80 ms 后发送取消并连续输入，首字母仍用 1351 ms 才返回，引号处 218 个事件名等了 1000 ms。紧接着重复同一过程，引号处为 45 ms。
- 拆分：另起进程在临时副本计时，首字母全局候选生成 1336 ms，名称和共享环境筛选合计 9 ms，329 次 `VM:getGlobalCompletionInfo` 合计 1321 ms，最终返回 154 项。此轮引号请求用时 1014 ms。
- 实验：仅在临时副本的全局名查询之间检查 8 ms 时间片，超时让出以处理取消和编辑。首次连打的引号请求用时 48 ms。单次查询仍可跨过时间片，首字母请求到收到取消响应共 263 ms。停在首字母等完整结果的独立对照为原版 1352 ms、实验版 1330 ms。忽略 `data` 后，154 个全局候选和 218 个事件候选与原版逐项相同。
- 边界：以上为单轮对照。让出可减少过期请求带来的排队，不能降低完整查询的总成本。未接入主线，尚需核对让出期间快照、配置和文档会话变化。

## 全局名补全按时间片让出接入复测（2026-12-21）

- 条件：沿用上节客户端、工程和输入序列。服务端使用仓库宿主加载改动后的脚本。4 个独立进程串行运行，首诊中途一轮，完成首诊和空闲回收后连打两轮，另一次停在首字母等完整列表。
- 结果：回收后首次连打的引号请求分别耗时 47、49 ms，第二次为 59、54 ms。两次首次请求从发出首字母到收到取消响应均为 265 ms。首诊中途两次连打分别为 45、114 ms，后一次点号请求耗时 314 ms。停在首字母等完整列表耗时 1353 ms。
- 一致性：忽略 `data` 后，16 份 218 个事件名的列表、4 份 154 个全局候选的列表与原版逐项一致。单次 VM 求值和完整全局查询仍可超过 100 ms。
- 证据：`test/lsp/completion.lua` 让第一次查询跨过时间片。原版在取消通知排队后仍查完 3 项。接入后只查 1 项，文档编辑、同文本重开、配置修订和跨文件修改均不交付部分结果。复用旧快照时也不会因为中断而改用新快照重复查询。
- 交错请求：另起进程通过 stdio 在全局补全进行中查询同文件的局部变量。只取消补全时，该 ID 返回 `-32800`，悬浮和定义均有效。长查询中途编辑时旧补全返回 `null`，新补全只剩 `y3`。未取消时，从发出补全算起，悬浮、定义和完整列表分别在 71、79 和 928 ms 返回。已完成的短请求无法被稍后处理的编辑撤回。
- 状态：已接入 LSP，CLI 继续共用候选生成逻辑，不在临时文档上让出。

## 空实参列表与相同配置通知

- 编辑器在空实参位置能取得字符串字面量和局部名，列表标记为未完成。输入前缀后，匹配的全局名带有类型并能解析文档。旧客户端初次即取得全局名。
- DM44 进程启动并完成预加载后，首次空实参补全的 stdio 往返实测由 2967 ms（869 项）变为两轮各 26 ms（227 项）。两轮引号内均返回 218 项。该计时不包含客户端绘制。
- 重复通知相同的空配置、嵌套数组和文件关联均未增加重载次数。首次加载、变更与移除均触发重载。utility 的大型输入文件在修改前后均按大小跳过。
- 证据：`test/lsp/completion.lua`、`test/lsp/capability.lua`。

## 模块导出方法的引用

- 在同一工作区用 `workspace.folders` 分开两份含 `lib/mod.lua` 的项目，两个调用分别跳到自己的模块。修正前从模块方法查引用只有定义，从调用处只有调用。修正后从两端都能找到相同项目的定义和调用，改名也只修改该项目。
- 同一项目里，两个文本相同但路径不同的模块仍是不同来源。对导入表的稳定别名能找到同一方法。使用方写入或通过分支在两个模块间选择时拒绝不完整改名；撤回冲突后恢复，模块改为条件返回后不再跨表关联。
- 证据：`test/feature/references/method.lua`。

## 表构造式中的联合标签

- #2109 的两个类分别声明了不同的字符串标签。直接实参原先同时提示两个类独有的字段；放入数组时没有字段候选，定义跳转也为空。现在两项分别只提示自己未填写的字段，跳转各自返回一处声明。
- 反例：标签重叠、标签之间冲突、动态键、重复键或宽泛取值都不能确定单一来源。可选字段的问号只保留在标签里。已声明的数组元素、外层记录、返回类型和直接实参共用标签筛选。
- 证据：`test/feature/constructor-fields.lua`。

## 构造键悬浮与预期的类字段

- #3514 的跨文件声明中，字段类型为泛型条目数组。修改前，键的悬浮只显示首项为表，回调的接收者已是具体类，定义也能跳到字段。修复后，数组显示为 `Entry<MyObject>[]`，数组和回调各显示自己的说明，跳转位置不变。
- 反例：存在两个不同的重载或类联合且未选定分支时，空表仍显示为空表。构造键自己的类型注解优先，独立的同名键不引用外层说明。回归见 `test/feature/constructor-fields.lua`。

## 混合联合中的基础类型

- 断言：字面量与基础类型混合时，别名、引用、变量、形参和返回槽的候选列表按源码顺序保留更宽的基础类型。字符串字面量与同名类型分开去重，Markdown 与纯文本一致。
- 反例：只有基础类型的普通联合不生成额外列表。以布尔 `false` 为键的候选集不是空集。列表的上限和继续展开仍然生效。
- 证据：`test/feature/hover/choices.lua`。
- 代码：`script/feature/hover/choices.lua`。

## 字符串类型的单行转义

- 实测：#2440 的变量类型和表键原本会在反斜杠后显示实际换行，制表符会变成十进制转义。按 Lua 短字符串显示后，类型展示保留在一行，源字符串的独立预览仍显示解码后的原文。
- 反例：字面反斜杠与后接字母不能合并为控制字符。其他控制字节使用短十进制转义，后接数字时补齐三位。单引号、双引号、非法 UTF-8、中文和含控制字符的记录键均按原始字节核对。
- 证据：`test/vm/evaluation.lua` 重新解析两种引号下的字面量，`test/feature/hover/types.lua` 核对变量、表键和解码预览，入口为 `script/vm/value.lua`。

## 悬浮中的形参说明（2027-01-01）

- 断言：函数名、形参声明和形参读取都保留首行及续行说明。同名形参的其他重载不借用这份说明；关联收窄时说明和判断来源同时可见。
- 证据：#2333 的缩进和无缩进用例在 4.0.11-preview 上悬浮均只有签名和类型。当前两处都能看到完整的单行说明。见 `test/feature/hover/choices.lua` 与 `test/feature/hover/flow.lua`。
- 反例：列表、空行和代码块保留换行；参数整体说明只出现一次，不成为最后一个候选的说明。签名帮助仍保留续行原文。
- 代码：`script/feature/documentation.lua`、`script/feature/hover/choices.lua`、`script/feature/hover/providers.lua`。
- 状态：成立。

## 连续输入时的共享环境补全（2027-01-02）

- 证据：按 #2803 的分支和调用结构生成 7,837 行文件，两个解析线程。相同源码改动前后，六种输入各四次，24 次补全的可见项、编辑范围和排序一致。条件后输入单个 t 的四次中位耗时从约 363 毫秒降至 269 毫秒。局部函数名前缀从 49 毫秒到 44 毫秒，具体数字随请求次序变化。
- 反例：只改成按词法绑定查环境，会漏掉把隐式环境恢复原值后的共享候选。跳过完整流分析后直接丢弃上次的可用函数结果，会使后续局部函数补全反而变慢。中间修改函数体后再改文件末尾，不得复用该函数的旧结果。
- 测试：`test/lsp/incremental.lua`、`test/feature/environment.lua`、`test/feature/completion-vm.lua`。实现见 `script/feature/completion/metadata.lua`、`script/vm/vm.lua`。

## 初次索引期间的行内提示（2027-01-02）

- 证据：#3344。先发送 initialized 和 didOpen，不预热工作区，立即请求参数名提示。4.0.11-preview 在同一文件中能查到形参，声明移到另一文件后首次为空，完成索引后才得到一项。修复后两次均指向声明文件中的同一形参。
- 边界：支持刷新时，配置响应尚未返回也能取得首轮结果，加载完成后由服务端请求刷新。不能刷新时等待项目就绪，等待期间修改文件则放弃旧版本。其他补全仍可在加载期间返回。
- 测试：`test/lsp/stdio-restoration.mjs` 的 startup 和 startup-refresh 场景。实现见 `script/language-server/capability/language-features/calls.lua`。
- 状态：成立。

## 设置函数环境的参数与返回值（2027-01-02）

- 证据：#2503。在 Lua 5.1 和 LuaJIT 中，原声明将栈层级的整数分支解析到回调返回值，传入 1 报参数不匹配。改用整数开头的联合类型后，传入函数或 1 均返回函数，字面量 0 由独立重载提供零个返回值。字符串仍报错。
- 依据：[Lua 5.1 手册](https://www.lua.org/manual/5.1/manual.html#pdf-setfenv)、[LuaJIT 的实现](https://github.com/LuaJIT/LuaJIT/blob/v2.1/src/lib_base.c#L151-L175)。
- 测试：`test/feature/stdlib.lua` 中的返回包与六个目标版本的参数检查。实现见 `meta/template/basic.lua`。
- 状态：成立。

## 外部元数据的中间表补全（2027-01-02）

- 证据：[#1948 原包](https://github.com/LuaLS/lua-language-server/files/10938136/default.07cbe424.utf8.zip) 作为 `workspace.library` 加载，含 153 份声明。4.0.11-preview 在 `CS`、`CS.UnityEngine`、继续输入 V、`CS.UnityEngine.Vector3` 四处各提供 2、0、0、63 项。修复后十轮均为 5、769、11、63 项，直接跳转到 Vector3 的位置不变。
- 原因：根类省略中间表初始化。带方法的泛型子表还会妨碍整个接收者求值，另一个分支的函数和容器冲突会使原静态索引整体失效。补全沿用共享命名空间的独立路径。冲突索引不用于字段诊断。
- 边界：仅补显式元数据的静态表名，不合成值或声明。局部遮蔽、动态改写、重绑和普通文件不额外补入。类名参数直接出现在 Lua 赋值名称中的语法问题仍须生成器处理。
- 测试：`test/vm/meta-member.lua` 覆盖缺少中间表、泛型子表、冲突两种顺序、重新发布、撤回、同名局部绑定和重绑。实现见 `script/vm/namespace-field.lua`、`script/vm/field-completion.lua`。
- 状态：成立。

## 函数注解代码操作

- 断言：函数头的重构和三横线补全共用签名。重构写入普通文本，补全保留占位符，推断生成的泛型随签名声明。对直接读取参数字段的函数，索引返回类型保留已知实参的字段值。
- 证据：#2517 在 `2fe68d850` 的函数头没有代码操作，补全生成的透传泛型没有对应声明。见 `test/lsp/stdio-restoration.mjs` 和 `test/feature/completion-vm.lua`。
- 反例：已经标注参数、返回值、函数类型或重载时不重复写入。隐式接收者、直接传入的匿名函数和跨越函数头的选区不添加注解。
- 代码：`script/feature/function-annotations.lua`、`script/feature/completion/luadoc.lua`、`script/language-server/capability/language-features/actions.lua`。

## 条件赋值的双向重构（2027-01-02）

- 证据：#1498。4.0.11-preview 和改动前的主分支在条件、分支赋值与短路表达式上均不提供操作。修复后，指向同一个局部变量的两种写法可双向转换，保留换行、外层缩进和条件中逻辑或的优先级。零、空字符串和 true 可以作为真分支。
- 反例：真分支可能为 false 或 nil 时，改写可能错误地取到假分支。目标不一致、多重赋值、注释、缺少 end 以及后接括号调用时均不转换。
- 测试：`test/lsp/stdio-restoration.mjs` 校验文档编辑、字节范围和操作类型。实现见 `script/feature/conditional-assignment.lua`、`script/language-server/capability/language-features/actions.lua`。

## 联合字段和同组变量的提示（2027-01-02）

- 证据：#704。实测 Chat 与 Notify 组成的联合在判断前按 msg、type、colour、target 给出候选。target 的补全详情与悬浮均显示可空字符串并注明 Chat。若另一个返回位置是布尔标签，提示同时标明 ok 为真。重载实现中的字面量形参也能标识相应的记录形参。
- 反例：选定 Chat 后 target 是字符串，分支标记消失。重写或遮蔽 ok 后，target 仍标注 Chat，不再引用 ok。两个位置能任意组合时不展示关联。
- 测试：`test/feature/union-fields.lua` 覆盖别名、继承、匿名记录、静态字符串键及关联失效，`test/lsp/stdio-restoration.mjs` 覆盖候选顺序和延迟解析。
