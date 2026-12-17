local snapshot = require 'parser'

---@param code string
---@param options? LuaParser.CompileOptions
---@return string[]
local function errorCodes(code, options)
    local codes = {}
    for index, problem in ipairs(snapshot.parse(code, options).errors) do
        codes[index] = problem.code
    end
    return codes
end

---@param name string
---@param options? LuaParser.CompileOptions
---@return boolean
local function isLegalName(name, options)
    return #errorCodes('local ' .. name .. ' = 1', options) == 0
end

local lua51 = { version = 'Lua 5.1' }
local luajit = { version = 'Lua 5.1', jit = true }
local lua55 = { version = 'Lua 5.5' }
local unicodeName = { unicodeName = true }

-- 标识符字符：下划线、字母、数字和（开启时的）非 ASCII 字符
assert(isLegalName 'abc')
assert(isLegalName '_abc')
assert(isLegalName 'a123')
assert(isLegalName '_')
assert(not isLegalName '1abc')
assert(#errorCodes('local  = 1') == 1)

-- 普通关键字与字面量在任何版本都不能作名
for _, name in ipairs { 'and', 'end', 'true', 'false', 'nil', 'while', 'in' } do
    assert(not isLegalName(name), name)
    assert(not isLegalName(name, lua51), name)
    assert(not isLegalName(name, luajit), name)
    assert(not isLegalName(name, lua55), name)
end

-- goto 从 5.2 起是关键字，5.1 和 LuaJIT 仍是合法名
assert(not isLegalName 'goto')
assert(not isLegalName('goto', { version = 'Lua 5.2' }))
assert(not isLegalName('goto', { version = 'Lua 5.3' }))
assert(not isLegalName('goto', lua55))
assert(isLegalName('goto', lua51))
assert(isLegalName('goto', luajit))

-- global 是 5.5 的声明前缀，但仍可作普通名；continue 不是关键字
assert(isLegalName 'global')
assert(isLegalName('global', lua51))
assert(isLegalName('global', { version = 'Lua 5.4' }))
assert(isLegalName('global', lua55))
assert(isLegalName('global', luajit))
assert(isLegalName('continue', { version = 'Lua 5.4' }))

-- 非 ASCII 名称需要 unicodeName
assert(not isLegalName '中文字段')
local unicode = errorCodes('local 中文字段 = 1')
assert(#unicode == 1 and unicode[1] == 'unicode-name')
assert(isLegalName('中文字段', unicodeName))
assert(isLegalName('中_文2', unicodeName))
assert(not isLegalName('1中文', unicodeName))
