# luacats-function-signatures Specification

## Purpose

把函数注解和可证明的原样返回关系转换为通用签名，区分函数定义与具体调用提供的类型信息，让调用、悬浮、补全和诊断使用一致的推断结果。

## Requirements

### Requirement: 参数注解按名称补充普通函数签名

对简单名称的局部和全局函数声明，已附着、无冲突的基本类型及受支持的非泛型命名类型 `---@param` SHALL 按形参名称补充签名。命名类型 SHALL 在函数声明所在文件按共享类型解析规则解析。形参顺序 SHALL 取自函数声明。未标注且无可用推断依据的形参 SHALL 回退到 `any`。缺少返回注解时可从可达返回位置推断类型，没有返回语句时默认返回类型为 `any`。

#### Scenario: 参数注解顺序不同且只标注部分形参
- **WHEN** `local function example(first, middle, last) end` 的注解先写 `---@param last string`，再写 `---@param first integer`，且没有返回注解
- **THEN** 签名 SHALL 依次包含 `first: integer`、`middle: any` 和 `last: string`，返回类型为 `any`

#### Scenario: 形参使用声明文件可见的命名类型
- **WHEN** 普通函数的参数注解引用声明文件的局部命名类型，另一文件读取该函数签名
- **THEN** 该参数的类型 SHALL 按声明文件求得，不受调用方同名局部类型影响

### Requirement: 注解检查泛型类型实参数量

当类型名解析到可见的类或别名时，若所有候选都拒绝当前类型实参数量，语言服务 SHALL 在类型名上报告 `doc-type-argument-count`，说明允许的数量和实际数量。检查 SHALL 允许省略具有默认值的尾部参数。无法确定声明、可见泛型形参、类内运算符的同类简写和未闭合的类型实参列表 SHALL NOT 因该检查产生额外诊断。

#### Scenario: 普通类与必填实参
- **GIVEN** 普通类 `Plain` 和有一个必填类型参数的类 `Box`
- **WHEN** 类型注解写作 `Plain<string>` 和 `Box`
- **THEN** 前者 SHALL 报告期望 0 个实参、实际 1 个，后者 SHALL 报告期望 1 个、实际 0 个
- **AND** 将声明改成带默认值的 `Box<T = integer>` 后，引用文件中的缺参警告 SHALL 消失

#### Scenario: 多份别名声明的数量不连续
- **WHEN** 同名别名分别接受 1 个和 3 个实参
- **THEN** 提供 2 个实参 SHALL 报告数量错误，提供 1 个或 3 个 SHALL 通过检查

#### Scenario: 内置索引表
- **WHEN** 使用 `table`、`table<string>` 和 `table<string, integer>`
- **THEN** 只有第二处 SHALL 报告数量错误

### Requirement: 泛型迭代器从未注解的状态表推断键和值

当迭代器的状态形参为泛型索引表或数组时，VM SHALL 从普通表构造式及读点前可确定的写入推断类型。字符串键 SHALL 在预算内保留字面量，超出预算时整体宽化为 `string`。数字键、布尔键与标量值 SHALL 按基础类型合并。显式表类型 SHALL 优先。规则 SHALL 同样适用于用户声明的迭代器。

#### Scenario: 小表保留键名且不固定值
- **WHEN** 状态表有两个键 `b` 和 `a`，值分别为整数 2 和 1
- **THEN** 索引表迭代器推断键为 `"a" | "b"`，值为 `integer`
- **AND** 之后删除一个键并改写另一个键不影响前一个循环的结果

#### Scenario: 数组迭代只收集正整数下标
- **WHEN** 状态表包含字符串数组和布尔类型的命名字段
- **THEN** 数组形参推断元素为 `string`

### Requirement: 无返回注解的函数保留可达返回值组合

函数没有显式返回契约时，VM SHALL 在推断签名时保留各条可达返回路径的返回值组合，供直接转发和[关联收窄](../snapshot-local-nil-narrowing/spec.md#requirement-同一次调用的多个返回值按条件关联收窄)使用。各位置的联合类型 SHALL NOT 取代原始组合。显式返回契约仍 SHALL 优先。

#### Scenario: 不同返回语句中的状态码与结果保持对应
- **GIVEN** 未标注返回类型的函数在两个可达分支分别返回 `'ok', 42` 和 `'error', 'missing'`
- **WHEN** 调用方用 `status` 和 `value` 接收这次调用的结果，判断 `status == 'ok'`
- **THEN** 真分支的 `value` SHALL 只来自返回 `42` 的路径，假分支 SHALL 只来自返回 `'missing'` 的路径

#### Scenario: 无返回注解的包装函数转发全部结果
- **GIVEN** 被调用函数的候选返回值为 `(true, integer)` 和 `(false, string)`
- **WHEN** 包装函数没有返回注解，直接返回该调用的全部结果
- **THEN** 包装函数的调用方 SHALL 仍能根据第一个返回值的真假将第二个返回值分别收窄为 `integer` 和 `string`

### Requirement: 固定元组在签名中按位置展开

函数签名的形参列表和返回值列表 SHALL 支持用 `...` 展开固定元组。每个元组元素 SHALL 按原顺序占一个位置，包括显式的 `nil`。展开 SHALL 保留前后其他固定项的位置关系。未展开的元组 SHALL 仍占一个位置。形参列表展开固定元组的联合时，VM SHALL 按完整的形参组合匹配实参，签名提示 SHALL 根据已输入的实参筛选候选组合。普通别名和元编程生成的元组 SHALL 遵守相同规则。

#### Scenario: 未展开的固定元组在签名提示中保留结构
- **WHEN** 一个形参直接声明为固定元组，调用处请求签名提示
- **THEN** 签名 SHALL 显示方括号和各槽的类型，保留嵌套元组和显式 `nil`，整个元组只占一个活动参数位置
- **AND** 裸名称调用能定位到唯一、未重赋值的普通函数声明，但元组形参无法求值时，签名提示 MAY 显示该形参的注解原文并标记 `-- unresolved`。此展示结果 SHALL NOT 参与求值或诊断

#### Scenario: 元组展开成固定数量的形参
- **GIVEN** 别名 `Pair` 表示元组 `[integer, string]`
- **WHEN** 签名以 `...Pair` 声明形参
- **THEN** 签名 SHALL 接受两个固定形参，依次要求 `integer` 和 `string`，不产生变长尾部

#### Scenario: 返回元组与展开元组
- **GIVEN** 元编程别名根据类型实参生成元组 `[integer, nil, string]`
- **WHEN** 签名在一个固定的 `boolean` 返回值之前展开该元组
- **THEN** 调用 SHALL 依次返回 `integer`、`nil`、`string`、`boolean` 四个值
- **AND** 去掉展开标记时 SHALL 返回元组和 `boolean` 两个值

#### Scenario: 形参列表展开固定元组的联合
- **GIVEN** 普通别名或元编程别名 `EventArgs` 表示 `['login', integer] | ['chat', string]`，函数在形参列表中展开 `...EventArgs`
- **WHEN** 调用方输入第一个实参 `'login'` 或 `'chat'`
- **THEN** 第二个参数的签名提示 SHALL 分别为 `integer` 或 `string`
- **AND** 调用检查 SHALL 接受登录事件与整数、聊天事件与字符串两种组合，SHALL 拒绝登录事件与字符串、聊天事件与整数的交叉组合

#### Scenario: 返回值列表展开固定元组的联合
- **GIVEN** 普通别名或元编程别名 `Result` 表示 `[true, integer] | [false, string]`
- **WHEN** 函数在返回值列表中展开 `...Result`
- **THEN** 调用 SHALL 保留 `(true, integer)` 和 `(false, string)` 两组候选，供转发和[关联收窄](../snapshot-local-nil-narrowing/spec.md#requirement-同一次调用的多个返回值按条件关联收窄)使用
- **AND** 转发全部返回值时 SHALL NOT 产生 `(true, string)` 或 `(false, integer)` 组合

### Requirement: 关联变量重新传参或返回时保留组合

同一次调用的多个返回值分别绑定到稳定的局部变量，或函数签名为多个稳定形参声明了关联时，VM SHALL 在这些变量一起作为实参或返回值时，按当前分支仍有效的候选组合和实际表达式顺序求值。关联 SHALL 沿用[返回值与形参的失效规则](../snapshot-local-nil-narrowing/spec.md#requirement-函数体内按形参组合关联收窄)。不同调用或独立声明的联合类型 SHALL NOT 仅因各位置类型相同而建立关联。

#### Scenario: 拆开事件后重新传参
- **GIVEN** 接收函数返回 `('login', integer)` 或 `('chat', string)`，发送函数接受这两组形参
- **WHEN** 调用方用两个局部变量接收同一次调用的事件名和数据，再原样传给发送函数
- **THEN** 调用检查 SHALL 接受这两组实参，SHALL NOT 因交叉组合而报告类型不匹配

#### Scenario: 函数将关联形参作为多个值返回
- **GIVEN** 函数的两个形参来自上述事件组合，函数没有显式返回契约
- **WHEN** 函数依次返回事件名和数据
- **THEN** 调用方 SHALL 仍能根据事件名收窄数据类型

#### Scenario: 分别读取两次调用的结果
- **WHEN** 事件名和数据分别来自接收函数的两次独立调用
- **THEN** 判断事件名 SHALL NOT 收窄另一次调用的数据，重新传参时也 SHALL NOT 将两者视为同一组结果

### Requirement: 打包再完整解包保留返回值组合

签名将参数包保存为元组时，VM SHALL 为每组候选实参保留一个完整的元组。按签名将未改写的元组完整展开为返回值时，VM SHALL 恢复各组候选，供[关联收窄](../snapshot-local-nil-narrowing/spec.md#requirement-同一次调用的多个返回值按条件关联收窄)使用。标准库与自定义函数 SHALL 遵循相同规则。对打包结果的写入 SHALL 沿用已有的字段写入和失效规则。

#### Scenario: 打包并解包保护调用的结果
- **GIVEN** 被保护函数成功时返回 `User`，调用方用 `table.pack` 保存 `pcall` 的全部返回值
- **WHEN** 调用方用 `table.unpack` 从第一项解包到表的 `n` 所指定的末项，将结果赋给 `ok` 和 `user`
- **THEN** 在 `ok` 成立的分支，`user` SHALL 为 `User`，失败分支的错误对象 SHALL NOT 混入该类型

#### Scenario: 自定义函数打包和解包两组结果
- **GIVEN** 同一次调用可能返回 `(true, integer)` 或 `(false, string)`，自定义函数的签名分别声明参数包的保存与完整展开
- **WHEN** 调用方将结果打包后完整解包
- **THEN** 解包结果 SHALL 保留原来的两组候选，SHALL NOT 产生 `(true, string)` 或 `(false, integer)` 组合
- **AND** 若在解包前将第二项覆盖为布尔值，判断第一项时 SHALL NOT 根据原来的组合把第二项收窄为整数或字符串

### Requirement: 数组只允许在签名列表末尾展开

函数签名 SHALL 只允许在形参列表或返回值列表的最后一项用 `...` 展开数组类型。展开结果 SHALL 保留前面的固定项，并以数组元素类型表示零个或多个后续值。通过类型实参或别名得到的数组 SHALL 遵守相同的位置限制。

#### Scenario: 固定项之后展开数组
- **GIVEN** 别名 `Names` 表示 `string[]`
- **WHEN** 形参列表以一个整数形参开头，最后一项为 `...Names`
- **THEN** 签名 SHALL 接受一个整数及其后的零个或多个字符串
- **WHEN** 返回值列表为 `(boolean, ...Names)`
- **THEN** 第一个返回值 SHALL 为 `boolean`，后续变长部分的元素类型 SHALL 为 `string`

#### Scenario: 数组展开后还有其他项
- **GIVEN** `Names` 表示 `string[]`
- **WHEN** 形参列表或返回值列表在 `...Names` 后还有一项
- **THEN** 语言服务 SHALL 拒绝在该位置展开数组
- **AND** 将 `Names` 改成固定元组 `[string, string]` 后，同一位置 SHALL 允许展开

### Requirement: 自定义调用行为由实际绑定的声明提供

语言服务 SHALL 根据调用点绑定的函数签名及其引用的类型声明提供调用行为。已废弃的 `Lua.runtime.special` SHALL NOT 改变绑定结果、注入签名或按名称赋予函数额外行为。

#### Scenario: 只接收模块名的函数保留自己的返回值
- **GIVEN** 自定义函数的参数类型为内置 `Lua.ModName`，返回类型为 `false`，旧配置将该函数映射为 `require`
- **WHEN** 用户为实参请求模块补全、悬浮和定义跳转，并查询调用结果
- **THEN** 实参 SHALL 提供模块名交互，调用结果 SHALL 仍为 `false`
- **AND** 删除旧映射后，上述结果 SHALL 保持不变

#### Scenario: 旧断言映射不产生收窄
- **GIVEN** 旧配置将某函数映射为 `assert`，该函数的声明及实现均未提供正常返回后实参为真的依据
- **WHEN** 调用方传入可能为空的局部变量，随后读取该变量
- **THEN** 该变量的类型 SHALL 仍包含 `nil`
- **AND** 在签名上为该形参显式声明真值收窄后，正常返回路径上的读取 SHALL 排除 `nil`，与旧映射是否存在无关

### Requirement: 从回调签名推断转发参数包

当包装函数的签名用同一泛型包表示回调形参和转发实参时，VM SHALL 从已知的回调签名推断形参包，按原顺序保留参数名、类型、可选性和变参信息。转发实参 SHALL 按该包检查，SHALL NOT 放宽回调已声明的形参类型。回调的返回值包 SHALL 从本次调用匹配的回调签名取得。

#### Scenario: 自定义包装函数转发参数和返回值
- **GIVEN** 包装函数声明为 `fun<...P, ...R>(f: fun(...P): (...R), ...P): (...R)`，传入的回调接受 `id: integer` 和 `name?: string`，依次返回 `boolean` 和 `integer`
- **WHEN** 调用方在回调之后只传入一个整数
- **THEN** 签名提示 SHALL 保留两个形参的名称和类型，第二个形参可省略，调用结果 SHALL 依次为 `boolean` 和 `integer`
- **AND** 将该整数换成字符串时 SHALL 在转发实参处报告类型不匹配

### Requirement: 转发实参参与回调的泛型推断和重载选择

包装函数的签名明确转发参数时，VM SHALL 按直接调用回调的规则，用转发实参选择重载、实例化泛型并取得对应的返回值组合。语言服务 SHALL 在转发实参的源码位置提供回调签名声明的补全和定义跳转。该规则 SHALL 同时适用于标准库和用户声明的包装函数。

#### Scenario: 通过 pcall 加载可选模块
- **GIVEN** 调用文件可解析模块 `player`，该模块返回带有 `login` 成员的表
- **WHEN** 调用方用 `ok, mod` 接收 `pcall(require, 'player')` 的结果
- **THEN** 模块名位置 SHALL 提供与同一文件直接调用 `require` 一致的模块补全和定义跳转
- **AND** 在 `ok` 成立的分支，`mod` SHALL 具有直接加载该模块得到的类型，成员补全 SHALL 包含 `login`

#### Scenario: 同一包装函数按转发实参选择不同重载
- **GIVEN** 自定义包装函数转发回调的全部参数和返回值，回调的两个重载分别接受字面量 `'id'` 和 `'name'`，对应返回 `integer` 和 `string`
- **WHEN** 两个调用点分别转发 `'id'` 和 `'name'`
- **THEN** 调用结果 SHALL 分别为 `integer` 和 `string`，交换查询顺序后结果 SHALL 保持不变

### Requirement: 从唯一读点的转发实参推断回调形参

未重绑的局部函数只有一个读点，且在该处作为回调传给包装函数时，若能从包装函数的签名独立确定参数转发关系，VM SHALL 按位置用可独立求出的转发实参类型推断未标注的回调形参。显式形参注解（包括 `any`）SHALL 优先。若推断依赖该形参自身，VM SHALL 放弃该位置的反推，SHALL NOT 在包装函数和回调之间反复求解。

#### Scenario: 通过 pcall 转发记录
- **GIVEN** 局部函数 `handle` 只有一个未标注的形参 `data`，返回该表的 `id` 字段
- **WHEN** 唯一读点通过 `pcall` 向它转发一个含整数字段 `id` 的表
- **THEN** 函数和形参悬浮 SHALL 展示含该字段的表类型，函数体内的成员补全 SHALL 提供 `id`
- **AND** 在保护调用成功的分支，回调的返回值 SHALL 保留该字段的整数类型

#### Scenario: 自定义包装函数中的唯一读点发生变化
- **GIVEN** 自定义包装函数的签名声明了相同的参数转发关系，局部回调从唯一读点的转发实参获得形参类型
- **WHEN** 增加第二处回调使用，再撤销这次修改
- **THEN** 仅由唯一读点提供的类型信息 SHALL 先撤回再恢复，交换查询顺序后结果 SHALL 与全新分析一致

### Requirement: 参数转发不传播回调的收窄效果

VM SHALL NOT 仅凭参数转发关系将回调的 `@narrow` 应用于调用方传入的变量。包装函数自身声明的收窄规则和[返回值之间的关联收窄](../snapshot-local-nil-narrowing/spec.md#requirement-同一次调用的多个返回值按条件关联收窄) SHALL 继续生效。

#### Scenario: 保护调用成功时区分原实参与返回值
- **GIVEN** 局部变量 `value` 的类型为 `string | nil`，调用方用 `ok, name` 接收 `pcall(assert, value)` 的结果
- **WHEN** 在 `ok` 成立的分支读取 `value` 和 `name`，没有其他收窄条件
- **THEN** `value` SHALL 保持 `string | nil`，`name` SHALL 为 `string`

### Requirement: pcall 按回调签名检查转发参数

标准库 `pcall` 的声明 SHALL 表达首个实参之后的参数转发关系。回调形参可确定时，语言服务 SHALL 按回调签名提供转发位置的参数提示和类型检查。转发实参 SHALL NOT 放宽回调已声明的形参类型。该行为 SHALL 来自实际绑定的签名。

#### Scenario: 转发实参与已声明的回调形参不相容
- **GIVEN** `loadPlayer` 的形参为 `id: integer`，调用方把它作为标准库 `pcall` 的第一个实参
- **WHEN** 用户在第二个实参位置请求参数提示
- **THEN** 提示 SHALL 包含 `id: integer`
- **AND** 在该位置传入字符串 SHALL 在该实参上报告类型不匹配，传入整数 SHALL 通过该项检查

### Requirement: 保护调用区分成功结果与错误对象

标准库签名 SHALL 为 `pcall` 和 `xpcall` 分别保留成功和失败两组返回值。成功时 SHALL 在 `true` 后转发被保护函数的全部返回值。`pcall` 失败时 SHALL 返回 `false` 和类型为 `any` 的错误对象。`xpcall` 失败且错误处理函数正常返回时，第二个返回值 SHALL 取错误处理函数的首个返回值类型，后续返回值 SHALL NOT 转发。

#### Scenario: pcall 的错误对象不影响成功分支
- **GIVEN** 被保护函数返回 `integer` 和 `string`，调用方用 `ok, value, name` 接收 `pcall` 的结果
- **WHEN** 根据 `ok` 的真假分别读取 `value` 和 `name`
- **THEN** 成功分支 SHALL 依次得到 `integer` 和 `string`
- **AND** 失败分支 SHALL 依次得到 `any` 和 `nil`

#### Scenario: xpcall 的错误处理函数返回多个值
- **GIVEN** 错误处理函数的首个返回值类型为 `{ message: string }`，第二个为 `integer`
- **WHEN** 调用方用 `ok, result, extra` 接收 `xpcall` 的结果，在失败分支读取后两个变量
- **THEN** `result.message` SHALL 为 `string`，`extra` SHALL 为 `nil`

### Requirement: 签名声明的字段写入按表对象身份生效

试行按对象身份追踪时，若实际绑定的函数签名明确声明正常返回后对实参的字段写入，VM SHALL 在正常返回路径上按普通字段赋值规则处理。写入目标 SHALL 是调用时传入的表。所有可证明仍指向该表的别名 SHALL 能观察到写入，与是否使用返回值及查询顺序无关。VM SHALL NOT 据此修改同类型其他对象或共享类型声明。

#### Scenario: 初始化函数通过实参写入多个字段
- **GIVEN** `t` 和 `alias` 指向同一张只有 `active` 字段的表，`other` 是结构相同的另一张表，`init` 的签名声明为实参写入整数类型的 `id` 和字符串类型的 `name`
- **WHEN** 调用方将 `t` 传给 `init` 并忽略返回值，随后先查询 `alias` 再查询 `t`
- **THEN** 两者 SHALL 都能读到整数类型的 `id` 和字符串类型的 `name`，`active` SHALL 保留原值
- **AND** `other` 和调用之前的读点 SHALL NOT 因该调用获得这两个字段

#### Scenario: 别名重绑与后续覆盖
- **GIVEN** `t` 和 `alias` 原先指向同一张表，调用正常返回后已为 `t` 写入整数类型的 `id`
- **WHEN** `t` 被重新绑定到另一张空表
- **THEN** `alias` SHALL 仍能读到整数类型的 `id`，新表 SHALL NOT 获得该字段
- **AND** 随后通过 `alias` 对原表的 `id` 直接赋值时，后续读取 SHALL 使用新写入的结果

#### Scenario: 分支中的调用可能被跳过
- **GIVEN** 调用前表中 `id` 为字符串，函数签名声明正常返回时写入整数类型的 `id`
- **WHEN** 只有一条可达分支执行该调用，另一条分支保持原值
- **THEN** 合流后通过原变量或指向同一张表的别名读取 `id` 时，结果 SHALL 保留字符串和整数两种可能

### Requirement: 调用写入的全局名按静态候选跨文件查找

试行跨文件查找时，对于由实参提供写入键的调用，语言服务 SHALL 在索引阶段按字符串字面量收集候选，查询时核对实际绑定的签名、键所在的实参位置和目标表身份。只有确认该调用向当前项目 Scope 的共享全局环境写入对应键时，候选才可作为全局声明参与普通全局名查询。语言服务 SHALL NOT 在求值时将动态计算出的键注册为跨文件全局名。

#### Scenario: 未先求值写入方也能找到全局声明
- **GIVEN** 同一 Scope 已发布 `init.lua` 和 `main.lua`，前者通过 `rawset` 向共享全局表写入字面量键 `Game`，后者直接读取全局名 `Game`，没有其他同名声明
- **WHEN** 先在 `main.lua` 查询 `Game`，或先在 `init.lua` 查询写入调用
- **THEN** 两种顺序下读取方 SHALL 得到相同的写入值类型，定义跳转 SHALL 指向 `init.lua` 的写入位置，全局补全 SHALL 提供 `Game`
- **AND** 换成具有相同写入声明的自定义函数后，结果 SHALL 保持一致

#### Scenario: 同名字面量不足以产生全局声明
- **WHEN** 调用未声明写入、同名字面量位于非键参数，或实际写入的是局部 `_G` 指向的私有表
- **THEN** 这些调用 SHALL NOT 为其他文件提供该全局名的定义或补全，也不得据此抑制未定义全局名诊断

#### Scenario: 验证结果随签名变化
- **GIVEN** 写入调用与读取方均未修改，另一文件提供的函数签名是该全局写入成立的唯一依据
- **WHEN** 撤销签名中的写入声明，随后再恢复
- **THEN** 对应的全局声明 SHALL 随之消失并重新出现，结果 SHALL 与每次全新分析一致

### Requirement: 调用使用普通函数的显式返回签名

基本类型及非泛型命名类型 `---@return` 项 SHALL 按源码声明顺序成为固定返回项。命名类型 SHALL 在函数声明所在文件按共享类型解析规则解析；无可见声明时 SHALL 保留同名的名义类型。调用 SHALL 只消费签名，不执行函数体，也不以实参或函数体内容替换声明的返回类型。

#### Scenario: 跨注解顺序与 nil 返回位置
- **WHEN** 普通函数依次声明 `---@return integer, nil` 与 `---@return string`，调用方读取三个返回位置
- **THEN** 调用方 SHALL 依次得到 `integer`、`nil`、`string`，即使函数体没有对应的返回表达式

#### Scenario: 跨文件签名换代
- **WHEN** 调用方引用另一文件中带 `---@return integer` 的全局函数，该声明文件随后将返回注解改为 `string`，再被移除
- **THEN** 查询 SHALL 在各次发布生效后分别得到 `integer`、`string` 和未完成

#### Scenario: 保留已有签名来源
- **WHEN** 函数使用既有 `---@type fun(...)` 声明完整签名，或完全未标注
- **THEN** 签名和调用 SHALL 不依赖新注解入口，并保留函数来源

#### Scenario: 返回别名随贡献文件变化
- **WHEN** 普通函数的返回注解引用由多个文件贡献的同名 alias，随后替换其中一个贡献、移除全部贡献并重新发布一个贡献
- **THEN** 调用结果 SHALL 依次反映更新后的联合、同名的名义类型和重新发布的声明
- **AND** 不得使用调用方同名的局部声明，不得返回旧联合或默认 `any`

### Requirement: 签名槽位保留未声明类型名

构造函数类型、普通函数声明的签名或代入泛型绑定时，普通具名类型 SHALL 保留其名称，SHALL NOT 因缺少可见声明而替换为 `any` 或 `nil`。绑定到类声明后，检查 SHALL 遵循[类与普通表的相容规则](../class-fields/spec.md#requirement-类与普通表按目标类型检查相容性)。无类或别名声明时，类型 SHALL 保留为不透明的名义类型，按名称判断相容性。此时字段查询 SHALL NOT 臆造成员，定义查询 SHALL NOT 伪造目标。签名 SHALL 保留创建位置。本要求不改变槽位求值时机。

#### Scenario: 未声明参数或返回类型不丢失函数注解位置
- **WHEN** 函数类型注解的参数或返回槽使用未声明的类型名
- **THEN** 定义查询 SHALL 保留函数类型注解的来源位置，不为未声明的类型名提供伪造的定义

#### Scenario: 泛型调用返回含未声明类型名的联合
- **WHEN** 泛型函数的返回类型是绑定的泛型类型与未声明类型名的联合
- **THEN** 调用结果 SHALL 保留两个成员；未声明名 SHALL 按自身名义身份参与类型相容比较

#### Scenario: 未声明名称与已声明名称只在诊断上有区别
- **WHEN** 同一名称先没有声明、随后发布为类或别名
- **THEN** 无声明时 SHALL 按该名称的名义类型求值，发布后重新查询 SHALL 绑定新声明
- **AND** 无声明时 SHALL 不借用调用文件或其他文件中不可见的同名声明

### Requirement: 函数签名保留可证明的原样返回关系

VM SHALL 在函数定义处独立推断简单泛型关系，保留显式注解。若某个固定返回槽在所有可达路径上都原样返回同一未标注形参的传入值，签名 SHALL 用同一类型参数关联该形参与返回槽。VM SHALL NOT 将某次调用的具体类型写回通用泛型签名。

#### Scenario: 各次调用独立代入参数
- **WHEN** 未标注函数原样返回传入值，分别以整数和字符串调用
- **THEN** 两次调用 SHALL 分别保留各自实参的类型，与查询顺序无关
- **AND** VM SHALL 保留通用签名，交换两个形参返回时各槽按对应的形参绑定

#### Scenario: 返回来源不确定
- **WHEN** 某个返回槽有未提供值的可达路径，或不同路径返回的值无法证明来自同一形参的初始值
- **THEN** 该槽 SHALL 沿用普通返回值推断，SHALL NOT 建立原样返回关系

### Requirement: 稳定的参数推断统一启用

VM SHALL 在满足各自推断条件时统一启用简单泛型推断和唯一使用位置的形参推断。已废弃的 `Lua.type.inferParamType` SHALL NOT 改变推断结果。显式形参注解 SHALL 优先于上下文推断。

#### Scenario: 旧配置不改变参数推断
- **GIVEN** 一个未重绑的局部函数只有一处直接调用，未标注形参接收带有 `id` 字段的表并原样返回
- **WHEN** 分别省略旧配置、设为 `false` 和设为 `true`
- **THEN** 三种情况下函数签名、形参悬浮、成员补全及调用返回类型 SHALL 一致，均保留该表的字段信息

#### Scenario: 显式选择宽泛参数类型
- **WHEN** 作者将该形参显式标注为 `any`
- **THEN** 形参入口类型 SHALL 保持为 `any`，唯一调用的具体实参类型 SHALL NOT 覆盖该注解

### Requirement: 唯一使用位置提供局部函数的形参上下文

未重绑的局部函数只有一个可确定的使用位置时，VM SHALL 允许未标注形参从直接调用的实参、接收方独立可确定的回调签名或按签名转发的实参获得类型。显式标注 SHALL 优先。

#### Scenario: 原样返回的形参同时用于字段读取
- **WHEN** 局部函数读取形参的字段后原样返回该形参，唯一调用传入带该字段的表
- **THEN** 函数名在定义处和调用处的悬浮 SHALL 展示含该字段的参数和返回类型，形参悬浮 SHALL 展示相同的入口类型，成员补全 SHALL 提供该字段
- **AND** 函数签名 SHALL 保留原样返回关系，SHALL NOT 因字段读取自动生成泛型约束

#### Scenario: 使用位置变化
- **WHEN** 增加第二处使用，随后撤销
- **THEN** 函数定义处的悬浮 SHALL 先恢复通用签名，再恢复唯一读点提供的具体签名。形参悬浮和补全 SHALL 同步撤回再恢复相应信息，各次调用的泛型实例保持独立
- **AND** 增量更新后的悬浮、补全和诊断 SHALL 与相同源码的全新分析一致

### Requirement: 从明确注解补足回调与重写方法的形参

VM SHALL 使用能独立确定的显式签名补足内联回调和重写方法中未标注的形参。形参自身的显式注解（包括 `any`）SHALL 优先。确定上下文签名 SHALL NOT 依赖正在推断的形参或其函数体。没有明确依据时，本规则 SHALL NOT 补充类型。

#### Scenario: 内联回调和唯一读点的命名回调使用同一签名
- **GIVEN** 接收方显式声明回调参数为含整数字段 `id` 的记录
- **WHEN** 直接传入匿名函数或传入只有一个读点的局部函数
- **THEN** 两种写法的形参和函数体内的读取 SHALL 获得相同类型，悬浮、字段补全、定义与诊断 SHALL 使用一致的字段信息

#### Scenario: 冒号方法的显式接收者注解参与泛型推断
- **GIVEN** 父类的冒号方法声明泛型 `T`，以 `@param self T` 标明隐式接收者，回调形参或返回值使用 `T`
- **WHEN** 分别通过父类及继承该方法的子类调用
- **THEN** VM SHALL 分别以实际接收者的父类或子类类型绑定 `T`，将结果代入回调签名和返回值。内联回调和只有一个读点的命名回调 SHALL 使用相同规则
- **AND** 冒号调用的签名提示 SHALL NOT 要求用户再次填写接收者，普通形参的活动位置 SHALL 保持不变

#### Scenario: 初始化为表的子类调用泛型方法
- **GIVEN** 父类方法以 `@param self T` 标注接收者并返回 `T`，子类绑定到本地表且未被重新赋值
- **WHEN** 子类继承该方法，使用冒号调用或以点号调用并传入子类作为首参
- **THEN** VM SHALL 将 `T` 绑定到子类类型，保留类名和已有类型实参
- **AND** 子类表中已知的同名字段 SHALL 优先于继承的方法。存在不确定的同名写入时 SHALL NOT 假定该字段缺失

#### Scenario: 重写方法沿用明确声明的参数
- **GIVEN** 基类以 `@field` 或字段上的 `@type` 明确声明方法签名
- **WHEN** 子类用冒号语法重写该方法且没有为某个形参提供注解
- **THEN** VM SHALL 对齐隐式接收者，按位置取对应形参的类型。可选方法中的空值分支 SHALL NOT 使形参可选

#### Scenario: 由其他实参选定回调重载
- **GIVEN** 两个显式重载按首个字符串字面量分别接收数字回调和字符串回调
- **WHEN** 首个实参可以独立选定唯一重载
- **THEN** VM SHALL 用该重载的回调签名补足未标注形参。编辑字面量后 SHALL 更新参数类型，结果与重新分析一致
- **AND** 若剩余重载的回调形参类型不同且无法独立选定，VM SHALL NOT 猜测其中一个或依赖回调函数体反选

### Requirement: 重载实现的形参按位置取联合类型

仅由多个显式重载提供类型且对应位置类型可确定时，VM SHALL 对实现中未标注的形参按位置取联合类型。显式形参注解 SHALL 优先。该联合 SHALL 仅用于实现内部的形参及读取，SHALL NOT 改写对外重载或增加可调用组合。

#### Scenario: 两个位置的联合不放宽调用约束
- **GIVEN** 函数声明两个重载，分别接收字符串与数字、数字与字符串
- **WHEN** 查询实现中未标注的两个形参
- **THEN** 两者 SHALL 分别显示为 `string | number`，无需保留两者间的联动收窄
- **AND** 调用方传入两个字符串时 SHALL 仍不匹配这两个重载

### Requirement: 未注解形参从一致的直接调用或入口转发获得类型

VM SHALL 保留显式注解和唯一使用位置的推断。没有函数签名注解时，VM 可用下列证据补充函数体内的形参类型及悬浮，SHALL NOT 将证据作为新的调用限制写回原始签名。

#### Scenario: 多次直接调用的同一位置有一致的简单类型
- **GIVEN** 局部函数未重绑，全部读点均为可直接定位的非递归调用
- **WHEN** 某个位置每次都提供同种基础字面量，或同一可解析具名类型的稳定变量
- **THEN** 该形参 SHALL 获得一致的入口类型，调用返回值中可证明的泛型关系 SHALL 继续逐次实例化
- **AND** 某次缺参、类型冲突、出现间接使用或重绑时，VM SHALL 撤回这项证据

#### Scenario: 首句将形参直接转交给有声明的局部函数
- **WHEN** 函数没有可观察到的局部读点，首句直接调用或返回稳定的局部函数调用，某个形参只在实参列表中直接转交一次，接收位置是显式声明的简单必填类型
- **THEN** 该形参 SHALL 允许使用接收位置的类型
- **AND** 条件调用、可选或泛型接收位置、重载歧义和显式选择的 `any` SHALL NOT 被这项规则改窄

### Requirement: 未注解局部函数保留可验证的返回关系

VM SHALL 按当前快照中绑定的表达式和已解析签名识别单一直接返回的关系。显式契约 SHALL 优先。查询和预热 SHALL 共用同一 VM 的推断结果，放弃已经过期的预热任务。

#### Scenario: 唯一形参的固定字段原样返回
- **WHEN** 函数体仅直接返回该形参的一个具名字段，两次调用分别传入字段类型不同的表
- **THEN** 调用 SHALL 分别得到对应的字段值，函数悬浮 SHALL 展示字段与返回值共用的类型参数。唯一读点能够确定字段时，悬浮 SHALL 展示具体值
- **AND** 动态键、改写、分支、多返回项或仅访问字段后返回整个形参 SHALL NOT 建立这一关系

#### Scenario: 断言包装在正常返回后收窄
- **GIVEN** 包装函数只向外层调用传入内层分类结果与字符串字面量相等的比较，以及原样转发的第二形参
- **WHEN** 外层声明能证明真值分支原样返回实参、假值分支不返回并收窄首参，内层单实参重载中只有一项返回目标字面量
- **THEN** 正常返回时首槽 SHALL 为真，第二槽 SHALL 保留消息，省略时为 `nil`。对稳定局部函数的独立调用之后，首个局部实参的联合类型 SHALL 按命中的分类收窄
- **AND** 仅部分路径调用、实参被覆盖、绑定失效或匹配歧义时 SHALL NOT 沿用无依据的收窄。等价声明改名后 SHALL 保持相同行为

### Requirement: 标准库按版本声明垃圾收集模式切换参数

标准库的 `collectgarbage` 模式切换重载 SHALL 按所选 Lua 版本声明生效的参数。Lua 5.5 接受但忽略的尾部实参 SHALL NOT 作为可选参数或变参出现在这两种模式的签名中。

#### Scenario: Lua 5.5 只传模式名
- **WHEN** 项目使用 Lua 5.5，所选模式为 `incremental` 或 `generational`
- **THEN** 对应重载 SHALL 只声明一个必填的模式参数，返回切换前的模式
- **AND** 查询或修改收集器参数 SHALL 由独立的 `param` 重载表达

#### Scenario: Lua 5.4 保留切换时的调参能力
- **WHEN** 项目使用 Lua 5.4
- **THEN** `incremental` 重载 SHALL 在模式名后保留三个可选整数参数，`generational` 重载 SHALL 保留两个可选整数参数

### Requirement: 调用重载优先匹配确定的字面量

普通调用 SHALL 先保留数量和类型均相容的完整重载。在这些重载中，VM SHALL 按实参顺序优先保留与确定字面量匹配的字面量形参或纯字面量联合，再比较参数数量距离和已有的类型精确度。没有确定字面量时 SHALL 保留原有优先级。

#### Scenario: 可选尾参不降低字面量匹配的优先级
- **GIVEN** 两个重载分别接收一个字符串，或特定字符串字面量及可选的整数
- **WHEN** 只传入该字符串字面量
- **THEN** VM SHALL 选择带可选尾参的重载。显式的数字、布尔值和 `nil` 字面量也遵循同一顺序

#### Scenario: 合法的宽签名优先于不合法的字面量签名
- **GIVEN** 字面量重载只接收一个模式名，另一个重载接收字符串和整数
- **WHEN** 调用传入该模式名和一个整数
- **THEN** 返回值和活动签名 SHALL 取第二个重载，参数诊断 SHALL NOT 把合法的整数标为多余

#### Scenario: 没有完整匹配时按已知字面量恢复
- **WHEN** 所有重载都不接受完整调用，但已知实参能按字面量区分重载
- **THEN** 返回值推断、签名帮助和参数检查 SHALL 使用相应的候选，按该组形参检查缺参、多参和不相容的实参
- **AND** 若字面量无法区分重载，普通调用 SHALL 保留原有回退。严格匹配 SHALL NOT 将不合法的调用视为成功
- **AND** 末位裸变参的长度不确定，参数检查 SHALL NOT 将其当作恰好一个值。被括号包裹的变参 SHALL 按一个值处理

#### Scenario: 补全尚未完成的实参
- **WHEN** 用户正在输入最后一个实参
- **THEN** 补全 SHALL 保留需要更多后续实参的可行重载，按已知的字面量筛选后续选项
