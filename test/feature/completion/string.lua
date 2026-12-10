-- string 补全测试
-- 旧夹具保留对照；现行枚举回归见 completion-vm.lua。

-- [MIGRATED][stdlib-dependent] collectgarbage(<?>) 与字符串枚举见 completion-vm.lua。
-- [MIGRATED][stdlib-dependent] io.read(<?>) 与 io.open('', <?>) 枚举见 completion-vm.lua。
-- [MIGRATED][stdlib-dependent] io.close(1, <?>) 的额外参数不产生枚举，见 completion-vm.lua。
-- [MIGRATED][stdlib-dependent] type() 返回值局部比较见 completion-vm.lua。
-- [MIGRATED][stdlib-dependent] type(arg) 的有引号与无引号比较见 completion-vm.lua。
-- [MIGRATED][stdlib-dependent] if type() == '<?>' 枚举见 completion-vm.lua。

-- [MIGRATED][string-enum] 多位置参数枚举（含逗号无空格、别名、字符串字面量、数组与外层裸位置空结果）见 completion-vm.lua。

-- [MIGRATED][string-enum] 比较表达式、赋值与嵌套表/元组/索引字段枚举（含 `CONST.X` 反引号）见 completion-vm.lua。

-- [CONFIRMED-DIFFERENCE][quoted-string-literal] 主人已确认 LuaDoc 字符串字面量中的内层引号属于实际值，不按旧行为剥除。
-- TEST_COMPLETION [[
-- ---@alias enum '"aaa"'|'"bbb"'
--
-- ---@param x enum
-- ---@return enum
-- local function f(x)
-- end
--
-- local r = f('<??>')
-- ]] {
-- 	{
-- 		label = "'aaa'",
-- 		kind  = ls.spec.CompletionItemKind.EnumMember,
-- 		textEdit = {
-- 			newText = "'aaa'",
-- 			start   = 70012,
-- 			finish  = 70014,
-- 		},
-- 	},
-- 	{
-- 		label = "'bbb'",
-- 		kind  = ls.spec.CompletionItemKind.EnumMember,
-- 		textEdit = {
-- 			newText = "'bbb'",
-- 			start   = 70012,
-- 			finish  = 70014,
-- 		},
-- 	},
-- }
--
-- TEST_COMPLETION [[
-- ---@type fun(x: "'aaa'"|"'bbb'")
-- local f
--
-- f('<??>')
-- ]] {
-- 	{
-- 		label = "'aaa'",
-- 		kind  = ls.spec.CompletionItemKind.EnumMember,
-- 		textEdit = {
-- 			newText = "'aaa'",
-- 			start   = 30002,
-- 			finish  = 30004,
-- 		},
-- 	},
-- 	{
-- 		label = "'bbb'",
-- 		kind  = ls.spec.CompletionItemKind.EnumMember,
-- 		textEdit = {
-- 			newText = "'bbb'",
-- 			start   = 30002,
-- 			finish  = 30004,
-- 		},
-- 	},
-- }

-- [MIGRATED][string-enum] 反引号枚举 `CONST.X` | `CONST.Y` 与未闭合类字段 `xxx = '<??>` 见 completion-vm.lua。

if false then
TEST_COMPLETION [[
---@class optional
---@field enum enum

---@enum(key) enum
local t = {
    a = 1,
    b = 2,
}

---@param a optional
local function f(a)
end

f {
    enum = <??>
}
]] {
	{
		label    = '"a"',
		kind     = ls.spec.CompletionItemKind.EnumMember,
	},
	{
		label    = '"b"',
		kind     = ls.spec.CompletionItemKind.EnumMember,
	},
}

TEST_COMPLETION [[
---@enum(key) enum
local t = {
    a = 1,
    b = 2,
    c = 3,
}

---@class A
local M

---@param optional enum
function M:optional(optional)
end

---@return A
function M:self()
    return self
end

---@type A
local m

m:self(<??>):optional()
]] (nil)

TEST_COMPLETION [[
---@enum(key) enum
local t = {
    a = 1,
    b = 2,
    c = 3,
}

---@class A
local M

---@return A
function M.create()
    return M
end

---@param optional enum
---@return self
function M:optional(optional)
    return self
end

---@return A
function M:self()
    return self
end

M.create():optional(<??>):self()
]] {
	{
		label = '"a"',
		kind  = ls.spec.CompletionItemKind.EnumMember,
	},
	{
		label = '"b"',
		kind  = ls.spec.CompletionItemKind.EnumMember,
	},
	{
		label = '"c"',
		kind  = ls.spec.CompletionItemKind.EnumMember,
	},
}
end

-- [MIGRATED][string-enum] 函数与方法表实参字段枚举候选见 completion-vm.lua。

-- [CONFIRMED-DIFFERENCE][quoted-string-literal] 主人已确认 LuaDoc 字符串字面量中的内层引号属于实际值，不按旧行为剥除。
-- TEST_COMPLETION [[
-- ---@class Class
-- ---@field on fun(self, x: "'aaa'"|"'bbb'")
-- local c
--
-- c:on(<??>)
-- ]] (EXISTS)
--
-- TEST_COMPLETION [[
-- ---@class Class
-- ---@field on fun(x: "'aaa'"|"'bbb'")
-- local c
--
-- c.on('<??>')
-- ]] (EXISTS)

-- [MIGRATED][string-enum] 赋值值初始化枚举与无括号字符串调用泛型约束枚举见 completion-vm.lua。
