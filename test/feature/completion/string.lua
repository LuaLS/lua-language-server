-- string 补全测试
-- 旧夹具保留对照；现行枚举回归见 completion-vm.lua。

-- [MIGRATED][stdlib-dependent] collectgarbage(<?>) 与字符串枚举见 completion-vm.lua。
-- [MIGRATED][stdlib-dependent] io.read(<?>) 与 io.open('', <?>) 枚举见 completion-vm.lua。
-- [MIGRATED][stdlib-dependent] io.close(1, <?>) 的额外参数不产生枚举，见 completion-vm.lua。
-- [MIGRATED][stdlib-dependent] type() 返回值局部比较见 completion-vm.lua。
-- [MIGRATED][stdlib-dependent] type(arg) 的有引号与无引号比较见 completion-vm.lua。
-- [MIGRATED][stdlib-dependent] if type() == '<?>' 枚举见 completion-vm.lua。

TEST_COMPLETION [[
---@param x string | "AAA" | "BBB" | "CCC"
function f(y, x)
end

f(1, <??>)
]] {
	{
		label = '"AAA"',
		kind = ls.spec.CompletionItemKind.EnumMember,
	},
	{
		label = '"BBB"',
		kind = ls.spec.CompletionItemKind.EnumMember,
	},
	{
		label = '"CCC"',
		kind = ls.spec.CompletionItemKind.EnumMember,
	}
}

TEST_COMPLETION [[
---@param x string | "AAA" | "BBB" | "CCC"
function f(y, x)
end

f(1,<??>)
]] {
	{
		label = '"AAA"',
		kind = ls.spec.CompletionItemKind.EnumMember,
	},
	{
		label = '"BBB"',
		kind = ls.spec.CompletionItemKind.EnumMember,
	},
	{
		label = '"CCC"',
		kind = ls.spec.CompletionItemKind.EnumMember,
	}
}

TEST_COMPLETION [[
---@param x string | "AAA" | "BBB" | "CCC"
function f(x)
end

f(<??>)
]] {
	{
		label = '"AAA"',
		kind = ls.spec.CompletionItemKind.EnumMember,
	},
	{
		label = '"BBB"',
		kind = ls.spec.CompletionItemKind.EnumMember,
	},
	{
		label = '"CCC"',
		kind = ls.spec.CompletionItemKind.EnumMember,
	}
}

TEST_COMPLETION [[
---@alias Option string | "AAA" | "BBB" | "CCC"
---@param x Option
function f(x)
end

f(<??>)
]] {
	{
		label = '"AAA"',
		kind = ls.spec.CompletionItemKind.EnumMember,
	},
	{
		label = '"BBB"',
		kind = ls.spec.CompletionItemKind.EnumMember,
	},
	{
		label = '"CCC"',
		kind = ls.spec.CompletionItemKind.EnumMember,
	}
}

TEST_COMPLETION [[
---@param x string | "AAA" | "BBB" | "CCC"
function f(x)
end

f('<??>')
]] {
	{
		label = "'AAA'",
		kind = ls.spec.CompletionItemKind.EnumMember,
		textEdit = EXISTS,
	},
	{
		label = "'BBB'",
		kind = ls.spec.CompletionItemKind.EnumMember,
		textEdit = EXISTS,
	},
	{
		label = "'CCC'",
		kind = ls.spec.CompletionItemKind.EnumMember,
		textEdit = EXISTS,
	}
}

TEST_COMPLETION [[
---@alias Option string | "AAA" | "BBB" | "CCC"
---@param x Option[]
function f(x)
end

f({<??>})
]] {
	{
		label = '"AAA"',
		kind = ls.spec.CompletionItemKind.EnumMember,
		textEdit = EXISTS
	},
	{
		label = '"BBB"',
		kind = ls.spec.CompletionItemKind.EnumMember,
		textEdit = EXISTS
	},
	{
		label = '"CCC"',
		kind = ls.spec.CompletionItemKind.EnumMember,
		textEdit = EXISTS
	}
}

TEST_COMPLETION [[
---@alias Option string | "AAA" | "BBB" | "CCC"
---@param x Option[]
function f(x)
end

f({"<??>"})
]] {
	{
		label = '"AAA"',
		kind = ls.spec.CompletionItemKind.EnumMember,
		textEdit = EXISTS
	},
	{
		label = '"BBB"',
		kind = ls.spec.CompletionItemKind.EnumMember,
		textEdit = EXISTS
	},
	{
		label = '"CCC"',
		kind = ls.spec.CompletionItemKind.EnumMember,
		textEdit = EXISTS
	}
}

TEST_COMPLETION [[
---@alias Option string | "AAA" | "BBB" | "CCC"
---@param x Option[]
function f(x)
end

f(<??>)
]] (nil)

TEST_COMPLETION [[
---@alias Option "AAA" | "BBB" | "CCC"

---@type Option[]
local l = {<??>}
]] {
	{
		label = '"AAA"',
		kind = ls.spec.CompletionItemKind.EnumMember,
	},
	{
		label = '"BBB"',
		kind = ls.spec.CompletionItemKind.EnumMember,
	},
	{
		label = '"CCC"',
		kind = ls.spec.CompletionItemKind.EnumMember,
	}
}

TEST_COMPLETION [[
---@alias Option "AAA" | "BBB" | "CCC"

---@type Option[]
local l = {"<??>"}
]] {
	{
		label = '"AAA"',
		kind = ls.spec.CompletionItemKind.EnumMember,
		textEdit = EXISTS
	},
	{
		label = '"BBB"',
		kind = ls.spec.CompletionItemKind.EnumMember,
		textEdit = EXISTS
	},
	{
		label = '"CCC"',
		kind = ls.spec.CompletionItemKind.EnumMember,
		textEdit = EXISTS
	}
}

TEST_COMPLETION [[
---@alias Option "AAA" | "BBB" | "CCC"

---@type Option[]
local l = <??>
]] (nil)

TEST_COMPLETION [[
---@type "a"|"b"|"c"
local x

print(x == <??>)
]] {
	{
		label  = '"a"',
		kind   = ls.spec.CompletionItemKind.EnumMember,
	},
	{
		label  = '"b"',
		kind   = ls.spec.CompletionItemKind.EnumMember,
	},
	{
		label  = '"c"',
		kind   = ls.spec.CompletionItemKind.EnumMember,
	},
}

TEST_COMPLETION [[
---@type "a"|"b"|"c"
local x

x = <??>
]] {
	{
		label  = '"a"',
		kind   = ls.spec.CompletionItemKind.EnumMember,
	},
	{
		label  = '"b"',
		kind   = ls.spec.CompletionItemKind.EnumMember,
	},
	{
		label  = '"c"',
		kind   = ls.spec.CompletionItemKind.EnumMember,
	},
}

TEST_COMPLETION [[
---@type "a"|"b"|"c"
local x

print(x == '<??>')
]] {
	{
		label  = "'a'",
		kind   = ls.spec.CompletionItemKind.EnumMember,
		textEdit = EXISTS,
	},
	{
		label  = "'b'",
		kind   = ls.spec.CompletionItemKind.EnumMember,
		textEdit = EXISTS,
	},
	{
		label  = "'c'",
		kind   = ls.spec.CompletionItemKind.EnumMember,
		textEdit = EXISTS,
	},
}

TEST_COMPLETION [[
---@type "a"|"b"|"c"
local x

x = '<??>'
]] {
	{
		label  = "'a'",
		kind   = ls.spec.CompletionItemKind.EnumMember,
		textEdit = EXISTS,
	},
	{
		label  = "'b'",
		kind   = ls.spec.CompletionItemKind.EnumMember,
		textEdit = EXISTS,
	},
	{
		label  = "'c'",
		kind   = ls.spec.CompletionItemKind.EnumMember,
		textEdit = EXISTS,
	},
}

-- table<string, literal-union> 四种场景
TEST_COMPLETION [[
---@type table<string, "a"|"b"|"c">
local t

t.foo = <??>
]] {
	{ label = '"a"', kind = ls.spec.CompletionItemKind.EnumMember },
	{ label = '"b"', kind = ls.spec.CompletionItemKind.EnumMember },
	{ label = '"c"', kind = ls.spec.CompletionItemKind.EnumMember },
}

TEST_COMPLETION [[
---@type table<string, "a"|"b"|"c">
local t

t["foo"] = <??>
]] {
	{ label = '"a"', kind = ls.spec.CompletionItemKind.EnumMember },
	{ label = '"b"', kind = ls.spec.CompletionItemKind.EnumMember },
	{ label = '"c"', kind = ls.spec.CompletionItemKind.EnumMember },
}

TEST_COMPLETION [[
---@type ["a", "b", "c"]
local t = { <??> }
]] {
	{ label = '"a"', kind = ls.spec.CompletionItemKind.EnumMember },
}

TEST_COMPLETION [[
---@type ["a", "b", "c"]
local t = { x, <??> }
]] {
	{ label = '"b"', kind = ls.spec.CompletionItemKind.EnumMember },
}

TEST_COMPLETION [[
---@type ["a", "b", "c"]
local t = { x, y, <??> }
]] {
	{ label = '"c"', kind = ls.spec.CompletionItemKind.EnumMember },
}

TEST_COMPLETION [[
---@type table<string, "a"|"b"|"c">
local t = { foo = <??> }
]] {
	{ label = '"a"', kind = ls.spec.CompletionItemKind.EnumMember },
	{ label = '"b"', kind = ls.spec.CompletionItemKind.EnumMember },
	{ label = '"c"', kind = ls.spec.CompletionItemKind.EnumMember },
}

TEST_COMPLETION [[
---@type table<string, "a"|"b"|"c">
local t = { ["foo"] = <??> }
]] {
	{ label = '"a"', kind = ls.spec.CompletionItemKind.EnumMember },
	{ label = '"b"', kind = ls.spec.CompletionItemKind.EnumMember },
	{ label = '"c"', kind = ls.spec.CompletionItemKind.EnumMember },
}

TEST_COMPLETION [[
---@type { x: "a", y: "b", z: "c" }
local t = { x = <??> }
]] {
	{ label = '"a"', kind = ls.spec.CompletionItemKind.EnumMember },
}

TEST_COMPLETION [[
---@type { x: "a", y: "b", z: "c" }
local t = { y = <??> }
]] {
	{ label = '"b"', kind = ls.spec.CompletionItemKind.EnumMember },
}

TEST_COMPLETION [[
---@type { x: "a", y: "b", z: "c" }
local t = { z = <??> }
]] {
	{ label = '"c"', kind = ls.spec.CompletionItemKind.EnumMember },
}

TEST_COMPLETION [[
---@type table<"foo"|"bar", "red"|"blue">
local t

t.foo = <??>
]] {
	{
		label = '"red"',
		kind  = ls.spec.CompletionItemKind.EnumMember,
	},
	{
		label = '"blue"',
		kind  = ls.spec.CompletionItemKind.EnumMember,
	},
}

TEST_COMPLETION [[
---@type table<"foo"|"bar", "red"|"blue">
local t

t["foo"] = <??>
]] {
	{
		label = '"red"',
		kind  = ls.spec.CompletionItemKind.EnumMember,
	},
	{
		label = '"blue"',
		kind  = ls.spec.CompletionItemKind.EnumMember,
	},
}

TEST_COMPLETION [[
---@alias enum '"aaa"'|'"bbb"'

---@param x enum
---@return enum
local function f(x)
end

local r = f('<??>')
]] {
	{
		label = "'aaa'",
		kind  = ls.spec.CompletionItemKind.EnumMember,
		textEdit = {
			newText = "'aaa'",
			start   = 70012,
			finish  = 70014,
		},
	},
	{
		label = "'bbb'",
		kind  = ls.spec.CompletionItemKind.EnumMember,
		textEdit = {
			newText = "'bbb'",
			start   = 70012,
			finish  = 70014,
		},
	},
}

TEST_COMPLETION [[
---@type fun(x: "'aaa'"|"'bbb'")
local f

f('<??>')
]] {
	{
		label = "'aaa'",
		kind  = ls.spec.CompletionItemKind.EnumMember,
		textEdit = {
			newText = "'aaa'",
			start   = 30002,
			finish  = 30004,
		},
	},
	{
		label = "'bbb'",
		kind  = ls.spec.CompletionItemKind.EnumMember,
		textEdit = {
			newText = "'bbb'",
			start   = 30002,
			finish  = 30004,
		},
	},
}

TEST_COMPLETION [[
---@type `CONST.X` | `CONST.Y`
local x

if x == <??>
]] {
	{
		label = 'CONST.X',
		kind  = ls.spec.CompletionItemKind.EnumMember,
	},
	{
		label = 'CONST.Y',
		kind  = ls.spec.CompletionItemKind.EnumMember,
	},
}

TEST_COMPLETION [[
---@param x `CONST.X` | `CONST.Y`
local function f(x) end

f(<??>)
]] {
	{
		label = 'CONST.X',
		kind  = ls.spec.CompletionItemKind.EnumMember,
	},
	{
		label = 'CONST.Y',
		kind  = ls.spec.CompletionItemKind.EnumMember,
	},
}

TEST_COMPLETION [[
---@class A
---@field xxx 'aaa'|'bbb'

---@type A
local t = {
    xxx = '<??>
}
]] {
	{
		label    = "'aaa'",
		kind     = ls.spec.CompletionItemKind.EnumMember,
		textEdit = EXISTS,
	},
	{
		label    = "'bbb'",
		kind     = ls.spec.CompletionItemKind.EnumMember,
		textEdit = EXISTS,
	},
}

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

TEST_COMPLETION [[
---@class A
---@field a '"hello"'|'"world"'

---@param t A
function api(t) end

api({<??>})
]] (EXISTS)

TEST_COMPLETION [[
---@class A
---@field a '"hello"'|'"world"'

---@param t A
function m:api(t) end

m:api({<??>})
]] (EXISTS)

TEST_COMPLETION [[
---@class Class
---@field on fun(self, x: "'aaa'"|"'bbb'")
local c

c:on(<??>)
]] (EXISTS)

TEST_COMPLETION [[
---@class Class
---@field on fun(x: "'aaa'"|"'bbb'")
local c

c.on('<??>')
]] (EXISTS)

-- local 初始化位置：通过 Node:getExpectValue() 反推期望类型（赋值值场景）
TEST_COMPLETION [[
---@alias Option "AAA" | "BBB" | "CCC"

---@type Option
local x = '<??>'
]] {
	{ label = "'AAA'", kind = ls.spec.CompletionItemKind.EnumMember, textEdit = EXISTS },
	{ label = "'BBB'", kind = ls.spec.CompletionItemKind.EnumMember, textEdit = EXISTS },
	{ label = "'CCC'", kind = ls.spec.CompletionItemKind.EnumMember, textEdit = EXISTS },
}

-- 函数参数枚举：通过 Node:getExpectValue() 反推参数签名类型（如 require 'x'）
TEST_COMPLETION [[
---@alias ModName "mod-a" | "mod-b"

---@generic T: ModName
---@param modname T
---@return unknown
function require(modname) end

require '<??>'
]] {
	{ label = "'mod-a'", kind = ls.spec.CompletionItemKind.EnumMember, textEdit = EXISTS },
	{ label = "'mod-b'", kind = ls.spec.CompletionItemKind.EnumMember, textEdit = EXISTS },
}
