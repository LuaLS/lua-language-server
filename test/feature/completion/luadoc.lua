-- luadoc 补全测试
-- 迁移对照；现行 LuaDoc 补全回归见 completion-vm.lua。

-- [MIGRATED][tag] class 标签候选见 completion-vm.lua。

-- [MIGRATED][class-parent] 继承类型名前缀与自身排除见 completion-vm.lua。

-- [MIGRATED][type-name] 类和未解析别名前缀候选见 completion-vm.lua。

-- [MIGRATED][class-parent] 继承类型名空前缀与自身排除见 completion-vm.lua。

-- [MIGRATED][duplicate-class] 重复父类声明的精确候选见 completion-vm.lua。

-- [MIGRATED][type-name] type 注解空前缀候选见 completion-vm.lua。

-- [MIGRATED][type-name] 联合类型末段与参数类型前缀候选见 completion-vm.lua。

-- [MIGRATED][param-name] 参数名前缀、作用域、方法和批量片段见 completion-vm.lua。

-- [MIGRATED][type-name] param 类型注解空前缀候选见 completion-vm.lua。

-- [MIGRATED][param-declaration] 形参声明位置的名称前缀候选见 completion-vm.lua。

-- [MIGRATED][param-declaration] 空前缀的未闭合与已闭合形参列表见 completion-vm.lua。

-- [MIGRATED][tag] 函数体内 type 标签候选见 completion-vm.lua。

-- [MIGRATED][class-field] 类绑定字段的精确候选见 completion-vm.lua。

-- [MIGRATED][overload-call] 重载和基础签名的候选及插入文本见 completion-vm.lua。

-- [MIGRATED][optional-call] 多个可选参数及变参的调用候选和片段见 completion-vm.lua。

-- [MIGRATED][function-param-call] 函数类型参数的调用候选及插入文本见 completion-vm.lua。

-- [MIGRATED][array-class-field] 类数组元素字段候选见 completion-vm.lua。

-- [MIGRATED][field-type-conflict] 字段声明与函数写入的双候选见 completion-vm.lua。

-- [MIGRATED][callback-snippet] 函数类型回调的三项候选及编辑范围见 completion-vm.lua。

-- [MIGRATED][table-call-fields] 调用实参表的字段候选及已写字段过滤见 completion-vm.lua。

-- [MIGRATED][table-call-position] 已完成名称元素后的空白位置无候选见 completion-vm.lua。

-- [MIGRATED][table-call-fields] 类字段关键字前缀候选见 completion-vm.lua。

-- [MIGRATED][table-call-position] 记录实参数组元素位置的嵌套表无候选见 completion-vm.lua。

-- [MIGRATED][basic-type-method] 字符串返回值的库声明方法候选见 completion-vm.lua。

-- [CONFIRMED-DIFFERENCE][documentation] 按主人确认显示源 LuaDoc 原文，不恢复旧格式化代码块；现行回归见 completion-vm.lua。
-- TEST_COMPLETION [[
-- ---@class cc
-- ---@field aaa number
-- ---@field bbb number
--
-- ---@type cc
-- local t
-- print(t.aa<??>)
-- ]] {
-- 	{
-- 		label = 'aaa',
-- 		kind  = ls.spec.CompletionItemKind.Field,
-- 		description = [[
-- ```lua
-- (field) cc.aaa: number
-- ```]]
-- 	},
-- }

-- [MIGRATED][duplicate-class] 重复类声明的类型与继承候选去重见 completion-vm.lua。

-- [MIGRATED][table-call-fields] 类字段前缀及第二参数表实参见 completion-vm.lua。

-- [MIGRATED][class-inherited-method] 子类绑定表的继承方法候选见 completion-vm.lua。

-- [CONFIRMED-DIFFERENCE][quoted-string-literal] 保留内层引号，不按旧行为剥除；现行枚举回归精确验证候选及插入文本，见 completion-vm.lua。
-- TEST_COMPLETION [[
-- --- @class Emit
-- --- @field on fun(self: Emit, eventName: string, cb: function)
-- --- @field on fun(self: Emit, eventName: '"died"', cb: fun(i: integer))
-- --- @field on fun(self: Emit, eventName: '"won"', cb: fun(s: string))
-- local emit = {}
--
-- emit:on('<??>')
-- ]] (EXISTS)
--
-- [MIGRATED][quoted-string-overload-callback] 保留内层引号作为实参值，覆盖函数调用、冒号调用与显式 self 调用的回调重载筛选，见 completion-vm.lua。
-- TEST_COMPLETION [[
-- --- @class Emit
-- --- @field on fun(eventName: string, cb: function)
-- --- @field on fun(eventName: '"died"', cb: fun(i: integer))
-- --- @field on fun(eventName: '"won"', cb: fun(s: string))
-- local emit = {}
--
-- emit.on('died', <??>)
-- ]] {
-- 	[1] = {
-- 		label    = 'fun(i: integer)',
-- 		kind     = ls.spec.CompletionItemKind.Function,
-- 	}
-- }
--
-- TEST_COMPLETION [[
-- --- @class Emit
-- --- @field on fun(self: Emit, eventName: string, cb: function)
-- --- @field on fun(self: Emit, eventName: '"died"', cb: fun(i: integer))
-- --- @field on fun(self: Emit, eventName: '"won"', cb: fun(s: string))
-- local emit = {}
--
-- emit:on('won', <??>)
-- ]] {
-- 	[1] = {
-- 		label    = 'fun(s: string)',
-- 		kind     = ls.spec.CompletionItemKind.Function,
-- 	}
-- }
--
-- TEST_COMPLETION [[
-- --- @class Emit
-- --- @field on fun(self: Emit, eventName: string, cb: function)
-- --- @field on fun(self: Emit, eventName: '"died"', cb: fun(i: integer))
-- --- @field on fun(self: Emit, eventName: '"won"', cb: fun(s: string))
-- local emit = {}
--
-- emit.on(emit, 'won', <??>)
-- ]] {
-- 	[1] = {
-- 		label    = 'fun(s: string)',
-- 		kind     = ls.spec.CompletionItemKind.Function,
-- 	}
-- }

-- [MIGRATED][overload-alias-callback] 别名重载的首分支回调候选见 completion-vm.lua。

-- [MIGRATED][overload-alias] 多行字面量别名的类方法重载枚举见 completion-vm.lua。

-- [MIGRATED][duplicate-class] 多次重复的限定类名候选去重见 completion-vm.lua。

-- [MIGRATED][cast-local] 空前缀局部变量候选见 completion-vm.lua。

-- [MIGRATED][cast-local] 局部变量前缀与编辑范围见 completion-vm.lua。

-- [MIGRATED][overload-alias-callback] 别名重载的第二分支回调候选见 completion-vm.lua。

-- [MIGRATED][iolib-table] iolib 表构造字段候选见 completion-vm.lua。

-- [MIGRATED][qualified-type] 限定类名的精确候选及编辑范围见 completion-vm.lua。

-- [MIGRATED][numeric-field] 数字索引的精确候选及编辑范围见 completion-vm.lua。

-- [MIGRATED][declared-function-field] 类绑定上函数字段的冒号候选见 completion-vm.lua。

-- [MIGRATED][table-field-callback] 类型化表字段值的回调骨架候选见 completion-vm.lua。

-- [MIGRATED][record-shorthand] 匿名记录形参与无括号表构造调用见 completion-vm.lua。

-- [MIGRATED][recursive-alias] 递归数组别名的字符串补全空结果见 completion-vm.lua。

-- [MIGRATED][callback-local] 表实参嵌套回调内的局部变量候选见 completion-vm.lua。

-- [CONFIRMED-DIFFERENCE][documentation] 普通和带引号字段均显示源 LuaDoc 原文；旧格式化代码块仅保留作对照，现行回归见 completion-vm.lua。
-- Cared['description'] = true
-- TEST_COMPLETION [[
-- ---@class Foo
-- ---@field ['with quotes'] integer
-- ---@field without_quotes integer
--
-- ---@type Foo
-- local bar = {}
--
-- bar.<??>
-- ]] {
-- 	{
-- 		label = "'with quotes'",
-- 		kind  = ls.spec.CompletionItemKind.Field,
-- 		textEdit = {
-- 			start   = 70004,
-- 			finish  = 70004,
-- 			newText = "['with quotes']"
-- 		},
-- 		additionalTextEdits = {
-- 			{
-- 				start   = 70003,
-- 				finish  = 70004,
-- 				newText = '',
-- 			}
-- 		},
-- 		description = [[
-- ```lua
-- (field) Foo['with quotes']: integer
-- ```]]
-- 	},
-- 	{
-- 		label = 'without_quotes',
-- 		kind  = ls.spec.CompletionItemKind.Field,
-- 		description = [[
-- ```lua
-- (field) Foo.without_quotes: integer
-- ```]]
-- 	},
-- }
-- Cared['description'] = false

-- [MIGRATED][class-method] 普通类实例的点号、冒号方法与静态函数候选见 completion-vm.lua。

-- [MIGRATED][optional-property] 可选字段标签与插入文本见 completion-vm.lua。

-- [MIGRATED][description] 字面量枚举注释 description 见 completion-vm.lua。
-- TEST_COMPLETION [[
-- ---@param x string
-- ---| "选项1" # 注释1
-- ---| "选项2" # 注释2
-- function f(x) end
--
-- f(<??>)
-- ]] {
-- 	{
-- 		label = '"选项1"',
-- 		kind = ls.spec.CompletionItemKind.EnumMember,
-- 		description = '注释1',
-- 	},
-- 	{
-- 		label = '"选项2"',
-- 		kind = ls.spec.CompletionItemKind.EnumMember,
-- 		description = '注释2',
-- 	},
-- }

-- [MIGRATED][description] 局部变量类型与声明双来源 documentation 见 completion-vm.lua。
-- TEST_COMPLETION [[
-- ---@class C
-- local t
--
-- local vvv = assert(t)
-- vvv<??>
-- ]] {
-- 	{
-- 		label  = 'vvv',
-- 		detail = 'C',
-- 		kind   = ls.spec.CompletionItemKind.Variable,
-- 		description = EXISTS,
-- 	},
-- }

-- [MIGRATED][description] typed callback Function 候选代码块 documentation 见 completion-vm.lua。
-- TEST_COMPLETION [[
-- ---@param callback fun(x: number, y: number):string
-- local function f(callback) end
--
-- f(<??>)
-- ]] {
-- 	{
-- 		label  = 'fun(x: number, y: number):string',
-- 		kind   = ls.spec.CompletionItemKind.Function,
-- 		insertText = "\z
-- function (${1:x}, ${2:y})\
-- 	$0\
-- end",
-- 		description = "\z
-- ```lua\
-- function (x, y)\
-- 	\
-- end\
-- ```"
-- 	},
-- }

-- [MIGRATED][basic-type-method] 标注字符串变量的成员候选见 completion-vm.lua。

-- [CONFIRMED-DIFFERENCE][typed-table-enum] 主人确认已知键保留 Field 分类，不恢复旧 Enum；候选回归见 completion-vm.lua。
-- TEST_COMPLETION [[
-- ---@type table<string, integer>
-- local x = {
--     a = 1,
--     b = 2,
--     c = 3
-- }
--
-- x.<??>
-- ]] {
-- 	{
-- 		label = 'a',
-- 		kind  = ls.spec.CompletionItemKind.Enum,
-- 	},
-- 	{
-- 		label = 'b',
-- 		kind  = ls.spec.CompletionItemKind.Enum,
-- 	},
-- 	{
-- 		label = 'c',
-- 		kind  = ls.spec.CompletionItemKind.Enum,
-- 	},
-- }

-- [MIGRATED][field-call-snippet] 类字段函数在 callSnippet=Both/Replace/Disable 下的 Function 与 Snippet 候选见 completion-vm.lua。

-- [MIGRATED][class-overload] 类声明及限定类名的 @overload 表实参候选见 completion-vm.lua。

-- [MIGRATED][generic-class] 泛型类实例的点号、冒号字段与方法补全见 completion-vm.lua。

-- [MIGRATED][table-call-count] 两字段记录表实参的候选数量见 completion-vm.lua。

-- [MIGRATED][overload-word] 局部及全局函数的重载 Function 候选见 completion-vm.lua。

-- [CONFIRMED-DIFFERENCE][virtual-overload] 按 2026-12-07 主人确认的虚函数规则，无注解变参声明完全覆盖全部重载故省略基础签名 `fff(...)`；现行回归验证输出 `fff(x)` 与 `fff(x, y)`，见 completion-vm.lua。
-- TEST_COMPLETION [[
-- ---@overload fun(x: number)
-- ---@overload fun(x: number, y: number)
-- function t.fff(...)
-- end
--
-- t.fff<??>
-- ]] {
-- 	care = {
-- 		kind = ls.spec.CompletionItemKind.Function,
-- 		label = 'fff(...)',
-- 	},
-- 	{
-- 		label    = 'fff(...)',
-- 		kind     = ls.spec.CompletionItemKind.Function,
-- 	},
-- }

-- [MIGRATED][public-field] 私有或受保护字段并存时，公开字段的候选见 completion-vm.lua；旧例未断言隐藏其他字段。

-- [MIGRATED][see-class] see 注解的类名候选见 completion-vm.lua。

-- [CONFIRMED-DIFFERENCE][vararg-completion] 2026-12-10 主人确认补全不提供顶层隐式 `...` Variable 候选；以下类型化数组嵌套表、空位置、回调体与 `@vararg` 表实参的字段与函数候选回归均已迁入 completion-vm.lua。
-- （原 12 例均以 `...` Variable 存在性或空前缀 nil 作为探针，已对照核验并迁入有效语义断言。）

-- [MIGRATED][typed-table-fields] 类类型表构造的精确字段及前缀候选见 completion-vm.lua。

-- [MIGRATED][numeric-alias-comments] 调用前额外数字注释仍无 EnumMember 候选见 completion-vm.lua。

-- [MIGRATED][optional-property] 调用实参的可选字段统一按主人确认显示 `y?`；回归见 completion-vm.lua。
