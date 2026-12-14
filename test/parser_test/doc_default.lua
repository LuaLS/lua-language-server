local parser  = require 'parser'
local guide   = require 'parser.guide'
local catch   = require 'catch'
local compare = require 'compare'

---@param code string
local function parseDoc(code)
    local state, err = parser.compile(code, 'Lua', 'Lua 5.4')
    assert(state, ('compile failed: %s'):format(tostring(err)))
    parser.luadoc(state)
    return state
end

---@param code string
local function parseOk(code)
    local state = parseDoc(code)
    assert(#state.errs == 0, ('unexpected errors: %s'):format(state.errs[1] and state.errs[1].type or ''))
    return state
end

---@param state table
---@param parent table
---@param expect table
local function assertDefault(state, parent, expect)
    assert(parent.optional == true, 'default must imply optional')
    local def = parent.default
    assert(type(def) == 'table' and def.type == 'doc.default', 'expected doc.default node')
    ---@cast def parser.doc.default
    assert(def.parent == parent, 'wrong parent')
    local actual   = { kind = def.kind, raw = def.raw, val = def[1] }
    local expected = { kind = expect.kind, raw = expect.raw, val = expect.val }
    assert(compare.eq(actual, expected))
    if expect.kind == 'number' or expect.kind == 'integer' then
        local expectedMathType = expect.kind == 'integer' and 'integer' or 'float'
        assert(compare.eq(math.type(def[1]), expectedMathType))
    end
    assert(def.eqPos, 'missing eqPos')
    local eqOff = guide.positionToOffset(state, def.eqPos) + 1
    assert(compare.eq(state.lua:sub(eqOff, eqOff), '='))
    local s = guide.positionToOffset(state, def.start) + 1
    local e = guide.positionToOffset(state, def.finish)
    assert(compare.eq(state.lua:sub(s, e), expect.span or expect.raw))
    if expect.comment ~= nil then
        assert(compare.eq(parent.comment and parent.comment.text, expect.comment))
    end
end

---@param template string
---@param comment string
---@param cases table[]
local function checkParamDefaults(template, comment, cases)
    for _, c in ipairs(cases) do
        local raw, kind, val = c[1], c[2], c[3]
        local state = parseOk(template:format(raw))
        local doc = state.ast.docs[1]
        assert(doc.type == 'doc.param')
        assertDefault(state, doc, { kind = kind, raw = raw, val = val, comment = comment })
    end
end

---@param script string
local function TEST_ERR(script)
    return function (expect)
        local newScript, catched = catch(script, '!')
        local state = parseDoc(newScript)
        local expectedTypes = expect.types or { expect.type }
        local actualTypes, actualSpans = {}, {}
        for i, err in ipairs(state.errs) do
            assert(compare.eq(err.level, 'Warning'))
            actualTypes[i] = err.type
            actualSpans[i] = { err.start, err.finish }
        end
        assert(compare.eq(actualTypes, expectedTypes))
        assert(compare.eq(actualSpans, catched['!']))
        if expect.check then
            expect.check(state)
        end
    end
end

---@param cases string[]
local function assertMalformedDefaults(cases)
    for _, code in ipairs(cases) do
        local st = parseDoc(code .. '\n')
        assert(#st.errs == 1, ('expected 1 error for %s, got %d'):format(code, #st.errs))
        assert(compare.eq({ st.errs[1].type, st.errs[1].level }, { 'LUADOC_MISS_DEFAULT_VALUE', 'Warning' }))
        local doc = st.ast.docs[1]
        assert(doc.default == nil, ('malformed default should not attach: %s'):format(code))
        assert(doc.optional == nil, ('malformed default should not mark optional: %s'):format(code))
    end
end

checkParamDefaults('---@param n? number = %s Tail comment\nfunction f(n) end\n', 'Tail comment', {
    { '18',                   'integer', 18 },
    { '0',                    'integer', 0 },
    { '-1',                   'integer', -1 },
    { '-0',                   'integer', 0 },
    { '0xFF',                 'integer', 0xFF },
    { '-0xFF',                'integer', -0xFF },
    { '0X1a2B',               'integer', 0X1a2B },
    { '3.14',                 'number',  3.14 },
    { '-3.14',                'number',  -3.14 },
    { '0.0',                  'number',  0.0 },
    { '-0.0',                 'number',  -0.0 },
    { '.5',                   'number',  0.5 },
    { '-.5',                  'number',  -0.5 },
    { '3.',                   'number',  3.0 },
    { '-3.',                  'number',  -3.0 },
    { '1e5',                  'number',  1e5 },
    { '1E5',                  'number',  1E5 },
    { '1e+5',                 'number',  1e+5 },
    { '1e-5',                 'number',  1e-5 },
    { '-1e5',                 'number',  -1e5 },
    { '-1.5e-2',              'number',  -1.5e-2 },
    { '3.14e+2',              'number',  3.14e+2 },
    { '0x1.fp+3',             'number',  0x1.fp+3 },
    { '0x1p-3',               'number',  0x1p-3 },
    { '-0x1.8p-2',            'number',  -0x1.8p-2 },
    { '99999999999999999999', 'number',  tonumber('99999999999999999999') },
    { '1.e5',                 'number',  1.e5 },
    { '1.E-5',                'number',  1.E-5 },
    { '.5e-2',                'number',  .5e-2 },
    { '-.5e+2',               'number',  -.5e+2 },
    { '0x10p-2',              'number',  0x10p-2 },
    { '-0x1p+3',              'number',  -0x1p+3 },
    { '0x0',                  'integer', 0 },
    { '-0x0',                 'integer', 0 },
    { '1e0',                  'number',  1.0 },
    { '-1e0',                 'number',  -1.0 },
})

checkParamDefaults('---@param v? any = %s # desc\nfunction f(v) end\n', 'desc', {
    { '"guest"',     'string',  'guest' },
    { "'r'",         'string',  'r' },
    { '""',          'string',  '' },
    { '"a, b"',      'string',  'a, b' },
    { '"a\\"b\\nc"', 'string',  'a"b\nc' },
    { '[[raw]]',     'string',  'raw' },
    { '[[a=b]]',     'string',  'a=b' },
    { 'true',        'boolean', true },
    { 'false',       'boolean', false },
    { 'nil',         'nil',     nil },
})

do
    local state = parseOk [[
---@param opts? table = {} Default options
---@param spaced? table = { } # Spaced empty
function f(opts, spaced) end
]]
    assertDefault(state, state.ast.docs[1], { kind = 'table', raw = '{}', val = '{}', comment = 'Default options' })
    assertDefault(state, state.ast.docs[2],
        { kind = 'table', raw = '{}', val = '{}', span = '{ }', comment = 'Spaced empty' })
end

checkParamDefaults('---@param x number = %s Implicitly optional\nfunction f(x) end\n', 'Implicitly optional', {
    { 'DEFAULT_AGE', 'name', 'DEFAULT_AGE' },
    { 'math.huge', 'name', 'math.huge' },
    { 'Mode.Fast', 'name', 'Mode.Fast' },
    { '_G.A.B', 'name', '_G.A.B' },
    { '中文.常量', 'name', '中文.常量' },
})

do
    local state = parseOk [[
---@param opts? table = `{ a = 1, b = 2 }` Default options
---@param now number = `os.clock()` # Current time
function f(opts, now) end
]]
    assertDefault(state, state.ast.docs[1],
        { kind = 'code', raw = '`{ a = 1, b = 2 }`', val = '{ a = 1, b = 2 }', comment = 'Default options' })
    assertDefault(state, state.ast.docs[2],
        { kind = 'code', raw = '`os.clock()`', val = 'os.clock()', comment = 'Current time' })
end

-- @field defaults (named, visibility, computed index, omitted ?)
do
    local state = parseOk [[
---@class Config
---@field host? string = "localhost"
---@field port? integer = 8080 Server port
---@field retries number = 3
---@field public timeout number = 30 # Timeout
---@field public number = 5
---@field [string]? boolean = false
---@field [integer] table = {}
]]
    local docs = state.ast.docs
    local fTimeout, fPublic = docs[5], docs[6]

    assertDefault(state, docs[2], { kind = 'string', raw = '"localhost"', val = 'localhost' })
    assertDefault(state, docs[3], { kind = 'integer', raw = '8080', val = 8080, comment = 'Server port' })
    assertDefault(state, docs[4], { kind = 'integer', raw = '3', val = 3 })
    assert(fTimeout.visible == 'public' and fTimeout.field[1] == 'timeout')
    assertDefault(state, fTimeout, { kind = 'integer', raw = '30', val = 30, comment = 'Timeout' })
    assert(fPublic.visible == nil and fPublic.field[1] == 'public')
    assertDefault(state, fPublic, { kind = 'integer', raw = '5', val = 5 })
    assertDefault(state, docs[7], { kind = 'boolean', raw = 'false', val = false })
    assertDefault(state, docs[8], { kind = 'table', raw = '{}', val = '{}' })
end

-- fun(...) and @overload defaults
do
    local state = parseOk [[
---@overload fun(name: string, age?: number = 18)
---@type fun(x: number, y: number = 0, sep?: string = ", ", opts?: table = {}, fn?: any = `foo(1, 2)`): number
local f
]]
    local ov = state.ast.docs[1].overload
    assert(#ov.args == 2)
    assert(ov.args[1].default == nil and ov.args[1].optional == nil)
    assertDefault(state, ov.args[2], { kind = 'integer', raw = '18', val = 18 })

    local fn = state.ast.docs[2].types[1]
    assert(fn.type == 'doc.type.function' and #fn.args == 5 and #fn.returns == 1)
    assert(fn.args[1].default == nil and fn.args[1].optional == nil)
    assertDefault(state, fn.args[2], { kind = 'integer', raw = '0', val = 0 })
    assertDefault(state, fn.args[3], { kind = 'string', raw = '", "', val = ', ' })
    assertDefault(state, fn.args[4], { kind = 'table', raw = '{}', val = '{}' })
    assertDefault(state, fn.args[5], { kind = 'code', raw = '`foo(1, 2)`', val = 'foo(1, 2)' })
end

-- Inline table type { ... } defaults
do
    local state = parseOk [[
---@type { timeout?: number = 30, verbose: boolean = false, opts?: table = {}, [string]: integer = -1 }
local cfg
]]
    local tbl = state.ast.docs[1].types[1]
    assert(tbl.type == 'doc.type.table' and #tbl.fields == 4)
    assertDefault(state, tbl.fields[1], { kind = 'integer', raw = '30', val = 30 })
    assertDefault(state, tbl.fields[2], { kind = 'boolean', raw = 'false', val = false })
    assertDefault(state, tbl.fields[3], { kind = 'table', raw = '{}', val = '{}' })
    assertDefault(state, tbl.fields[4], { kind = 'integer', raw = '-1', val = -1 })
end

-- No spaces around =, unions, nested types, multiline table
do
    local state = parseOk [[
---@param mode? "r"|"w"="r" # File mode
---@param fn? fun(a: number = 1): boolean = nil
---@param tbl? {
--- a: number = 10,
--- b?: string = "x",
---} = {}
function g(mode, fn, tbl) end
]]
    local pMode, pFn, pTbl = state.ast.docs[1], state.ast.docs[2], state.ast.docs[3]
    assertDefault(state, pMode, { kind = 'string', raw = '"r"', val = 'r', comment = 'File mode' })
    assertDefault(state, pFn, { kind = 'nil', raw = 'nil', val = nil })
    assertDefault(state, pFn.extends.types[1].args[1], { kind = 'integer', raw = '1', val = 1 })
    assertDefault(state, pTbl, { kind = 'table', raw = '{}', val = '{}' })
    local innerFields = pTbl.extends.types[1].fields
    assertDefault(state, innerFields[1], { kind = 'integer', raw = '10', val = 10 })
    assertDefault(state, innerFields[2], { kind = 'string', raw = '"x"', val = 'x' })
end

-- guide.lua AST traversal visits all doc.default nodes
do
    local state = parseOk [[
---@class S
---@field a? number = 1
---@param b? string = "hi"
---@param c? fun(d: boolean = true)
---@param e? { f: table = {} }
function h(b, c, e) end
]]
    local found = {}
    guide.eachSourceType(state.ast, 'doc.default', function (src)
        ---@cast src parser.doc.default
        found[#found+1] = src.raw
    end)
    assert(compare.eq(found, { '1', '"hi"', 'true', '{}' }))
end

-- Varargs (...) warn and ignore
TEST_ERR [[
---@param ... number <!= 18!> trailing note
function v(...) end
]] {
    type  = 'LUADOC_VARARG_DEFAULT',
    check = function (state)
        local doc = state.ast.docs[1]
        assert(doc.default == nil, 'vararg must not have default')
        assert(doc.optional == nil, 'vararg must not become optional')
        assert(doc.comment and doc.comment.text == 'trailing note')
    end,
}

TEST_ERR [[
---@overload fun(a: string, ...: number <!= 18!>)
local v2
]] {
    type  = 'LUADOC_VARARG_DEFAULT',
    check = function (state)
        local args = state.ast.docs[1].overload.args
        assert(#args == 2)
        assert(args[2].default == nil and args[2].optional == nil)
    end,
}

-- Malformed defaults warn without crashing or swallowing
assertMalformedDefaults({
    '---@param a number =',
    '---@param a number = # comment',
    '---@param a number = 1.2.3',
    '---@param a number = 123abc',
    '---@param a number = 0xGG',
    '---@param a number = +5',
    '---@param a number = -foo',
    '---@param a table = { a = 1 }',
    '---@param a number = ``',
    '---@param a number = `   `',
    '---@param a number = foo-bar',
    '---@param a number = foo.',
    '---@param a number = a..b',
})

-- Malformed default inside fun(...) and { ... } still parses subsequent items cleanly
TEST_ERR [[
---@type fun(x: number =<!!> , y: string = "ok")
local fn
]] {
    type  = 'LUADOC_MISS_DEFAULT_VALUE',
    check = function (state)
        local fnArgs = state.ast.docs[1].types[1].args
        assert(#fnArgs == 2)
        assert(fnArgs[1].default == nil and fnArgs[1].optional == nil)
        assertDefault(state, fnArgs[2], { kind = 'string', raw = '"ok"', val = 'ok' })
    end,
}

TEST_ERR [[
---@type { x: number =<!!> , y: boolean = true }
local t
]] {
    type  = 'LUADOC_MISS_DEFAULT_VALUE',
    check = function (state)
        local tFields = state.ast.docs[1].types[1].fields
        assert(#tFields == 2)
        assert(tFields[1].default == nil and tFields[1].optional == nil)
        assertDefault(state, tFields[2], { kind = 'boolean', raw = 'true', val = true })
    end,
}

-- Non-regressions: multiline unions (---| / ---|>) & @version 5.4
do
    local state = parseOk [[
---@version 5.4
---@param mode? string
---|> "r" # read
---|  "w" # write
function open(mode) end
]]
    local ver = state.ast.docs[1]
    assert(ver.type == 'doc.version' and ver.versions[1].version == 5.4)
    local param = state.ast.docs[2]
    assert(param.type == 'doc.param' and param.default == nil)
    assert(#param.extends.types == 3)
    assert(param.extends.types[2].default == true)
end

-- Additional edge cases
do
    -- Trailing `?` on type, untyped fun args, parenthesized table fields, generics, -- and @ tail comments
    local state = parseOk [[
---@generic T
---@param a number? = 18 -- dash comment
---@param b T = nil @ at comment
function f1(a, b) end

---@type fun<T>(x = 1, y? = "a", z: T? = nil): T
local f2

---@class Bar : { (a?: number = 1), (b: string = "x") }
---@field c integer? = 42
local bar
]]
    local docs = state.ast.docs

    -- doc.param with trailing `?` on type + -- comment + binding
    local pA = docs[2]
    assert(pA.type == 'doc.param' and pA.extends.optional == true)
    assertDefault(state, pA, { kind = 'integer', raw = '18', val = 18, comment = 'dash comment' })
    assert(pA.bindSource and pA.bindSource[1] == 'a')

    -- doc.param with generic type + @ comment + binding
    local pB = docs[3]
    assert(pB.type == 'doc.param' and pB.extends.types[1].type == 'doc.generic.name')
    assertDefault(state, pB, { kind = 'nil', raw = 'nil', val = nil, comment = 'at comment' })
    assert(pB.bindSource and pB.bindSource[1] == 'b')

    -- fun<T> with untyped args and typed generic arg
    local fn = docs[4].types[1]
    assert(fn.type == 'doc.type.function' and #fn.args == 3)
    assert(fn.args[1].extends == nil)
    assertDefault(state, fn.args[1], { kind = 'integer', raw = '1', val = 1 })
    assert(fn.args[2].extends == nil)
    assertDefault(state, fn.args[2], { kind = 'string', raw = '"a"', val = 'a' })
    assert(fn.args[3].extends.types[1].type == 'doc.generic.name')
    assertDefault(state, fn.args[3], { kind = 'nil', raw = 'nil', val = nil })

    -- @class extending parenthesized inline table fields + @field bound to class
    local cls = docs[5]
    assert(cls.type == 'doc.class')
    local extTbl = cls.extends[1]
    assert(extTbl.type == 'doc.type.table' and #extTbl.fields == 2)
    assertDefault(state, extTbl.fields[1], { kind = 'integer', raw = '1', val = 1 })
    assertDefault(state, extTbl.fields[2], { kind = 'string', raw = '"x"', val = 'x' })
    assert(#cls.fields == 1 and cls.fields[1] == docs[6])
    assert(docs[6].extends.optional == true)
    assertDefault(state, docs[6], { kind = 'integer', raw = '42', val = 42 })
end

-- Untyped vararg in fun(... = 1) warns and ignores
TEST_ERR [[
---@type fun(... <!= 1!>)
local fv
]] {
    type  = 'LUADOC_VARARG_DEFAULT',
    check = function (state)
        local varg = state.ast.docs[1].types[1].args[1]
        assert(varg.default == nil and varg.optional == nil)
    end,
}

-- Extended warnings, recovery & error spans
-- @param ... with trailing `=` warns with LUADOC_VARARG_DEFAULT spanning `=`
TEST_ERR [[
---@param ... number <!=!>
function va3(...) end
]] { type = 'LUADOC_VARARG_DEFAULT' }

-- Unterminated strings, backticks, and braces in defaults warn with LUADOC_MISS_DEFAULT_VALUE
assertMalformedDefaults({
    '---@param a string = "unclosed',
    "---@param a string = 'unclosed",
    '---@param a string = "',
    "---@param a string = '",
    '---@param a string = "escaped\\"',
    '---@param a string = "escaped\\\\\\"',
    '---@param a string = [[unclosed',
    '---@param a string = [=[unclosed',
    '---@param a string = [==[mismatched]=]',
    '---@param a table = `{ a = 1',
    '---@param a table = {',
})

-- Properly closed strings with escaped quotes/backslashes still parse cleanly
do
    local state = parseOk [==[
---@param a string = "\\"
---@param b string = "\""
---@param c string = "\\\""
---@param d string = [[ok]]
function fEsc(a, b, c, d) end
]==]
    assertDefault(state, state.ast.docs[1], { kind = 'string', raw = '"\\\\"', val = '\\' })
    assertDefault(state, state.ast.docs[2], { kind = 'string', raw = '"\\""', val = '"' })
    assertDefault(state, state.ast.docs[3], { kind = 'string', raw = '"\\\\\\""', val = '\\"' })
    assertDefault(state, state.ast.docs[4], { kind = 'string', raw = '[[ok]]', val = 'ok' })
end

-- Malformed default on already-optional param preserves optional=true without attaching default
TEST_ERR [[
---@param a? number =<!!> # note
function fOpt(a) end
]] {
    type  = 'LUADOC_MISS_DEFAULT_VALUE',
    check = function (state)
        local optDoc = state.ast.docs[1]
        assert(optDoc.default == nil and optDoc.optional == true)
        assert(optDoc.comment and optDoc.comment.text == 'note')
    end,
}

-- Malformed defaults on @field (plain, visibility-qualified, and index fields)
TEST_ERR [[
---@class BadFields
---@field a number =<!!>
---@field public boolean =<!!>
---@field private b string =<!!> # note
---@field [string] boolean =<!!> 1.2.3
]] {
    types = {
        'LUADOC_MISS_DEFAULT_VALUE',
        'LUADOC_MISS_DEFAULT_VALUE',
        'LUADOC_MISS_DEFAULT_VALUE',
        'LUADOC_MISS_DEFAULT_VALUE',
    },
    check = function (state)
        local cls = state.ast.docs[1]
        assert(#cls.fields == 4)
        for i = 1, 4 do
            assert(cls.fields[i].default == nil and cls.fields[i].optional == nil)
        end
        assert(cls.fields[2].field[1] == 'public')
        assert(cls.fields[3].visible == 'private' and cls.fields[3].comment.text == 'note')
    end,
}

-- Recovery inside fun(...) with non-empty malformed defaults (numbers, nested tables)
TEST_ERR [[
---@type fun(x: number =<!!> 1.2.3, y: table =<!!> { a = 1, b = { 2, 3 } }, z: string = "ok")
local fnRec
]] {
    types = { 'LUADOC_MISS_DEFAULT_VALUE', 'LUADOC_MISS_DEFAULT_VALUE' },
    check = function (state)
        local fnArgs = state.ast.docs[1].types[1].args
        assert(#fnArgs == 3, ('expected 3 args after recovery, got %d'):format(#fnArgs))
        assert(fnArgs[1].name[1] == 'x' and fnArgs[1].default == nil and fnArgs[1].optional == nil)
        assert(fnArgs[2].name[1] == 'y' and fnArgs[2].default == nil and fnArgs[2].optional == nil)
        assert(fnArgs[3].name[1] == 'z')
        assertDefault(state, fnArgs[3], { kind = 'string', raw = '"ok"', val = 'ok' })
    end,
}

-- Recovery inside fun(...) with malformed vararg default
TEST_ERR [[
---@type fun(a: number, ...: table <!= { a = 1 }!>)
local fnVarRec
]] {
    type  = 'LUADOC_VARARG_DEFAULT',
    check = function (state)
        local fvArgs = state.ast.docs[1].types[1].args
        assert(#fvArgs == 2 and fvArgs[2].default == nil and fvArgs[2].optional == nil)
    end,
}

-- Recovery inside inline table { ... } with malformed defaults (including parenthesized fields)
TEST_ERR [[
---@type { x: number =<!!> 1.2.3, (y: table =<!!> { a = 1 }), z: boolean = true }
local tblRec
]] {
    types = { 'LUADOC_MISS_DEFAULT_VALUE', 'LUADOC_MISS_DEFAULT_VALUE' },
    check = function (state)
        local tblFields = state.ast.docs[1].types[1].fields
        assert(#tblFields == 3, ('expected 3 table fields after recovery, got %d'):format(#tblFields))
        assert(tblFields[1].name[1] == 'x' and tblFields[1].default == nil and tblFields[1].optional == nil)
        assert(tblFields[2].name[1] == 'y' and tblFields[2].default == nil and tblFields[2].optional == nil)
        assert(tblFields[3].name[1] == 'z')
        assertDefault(state, tblFields[3], { kind = 'boolean', raw = 'true', val = true })
    end,
}

-- Long-bracket strings, comments, multiline unions & compact syntax
do
    -- Long-bracket strings with `=` signs
    local stLongStr = parseOk [===[
---@param a? string = [=[a, b, [[c]], )]=] Long bracket with =
---@param b string = [==[x]=]y]==] # Nested close bracket
---@param c? string = [=[]=]
local function fLongStr(a, b, c) end
]===]
    assertDefault(stLongStr, stLongStr.ast.docs[1],
        { kind = 'string', raw = '[=[a, b, [[c]], )]=]', val = 'a, b, [[c]], )', comment = 'Long bracket with =' })
    assertDefault(stLongStr, stLongStr.ast.docs[2],
        { kind = 'string', raw = '[==[x]=]y]==]', val = 'x]=]y', comment = 'Nested close bracket' })
    assertDefault(stLongStr, stLongStr.ast.docs[3], { kind = 'string', raw = '[=[]=]', val = '' })

    -- Tail comments with and without `#`, including `=` in comments, and no-default comments with `=`
    local stComm = parseOk [[
---@param a string = "hi" # comment with = sign
---@param b string = "hi" comment with = sign
---@param c string = "hi" -- dash with = sign
---@param d string = "hi" @ at with = sign
---@param e string comment with = sign
---@param f string # comment with = sign
local function fComm(a, b, c, d, e, f) end
]]
    assertDefault(stComm, stComm.ast.docs[1],
        { kind = 'string', raw = '"hi"', val = 'hi', comment = 'comment with = sign' })
    assertDefault(stComm, stComm.ast.docs[2],
        { kind = 'string', raw = '"hi"', val = 'hi', comment = 'comment with = sign' })
    assertDefault(stComm, stComm.ast.docs[3],
        { kind = 'string', raw = '"hi"', val = 'hi', comment = 'dash with = sign' })
    assertDefault(stComm, stComm.ast.docs[4], { kind = 'string', raw = '"hi"', val = 'hi', comment = 'at with = sign' })
    assert(stComm.ast.docs[5].default == nil and stComm.ast.docs[5].optional == nil and
        stComm.ast.docs[5].comment.text == 'comment with = sign')
    assert(stComm.ast.docs[6].default == nil and stComm.ast.docs[6].optional == nil and
        stComm.ast.docs[6].comment.text == 'comment with = sign')

    -- Long comment --[[@param ...]] preserves exact eqPos and default spans
    local stLongComm = parseOk('--[[@param age? number = 18]]\nlocal function f(age) end\n')
    assertDefault(stLongComm, stLongComm.ast.docs[1], { kind = 'integer', raw = '18', val = 18 })

    -- Multiline union on @field and alongside sibling defaulted @param/@field;
    -- `=` on multiline union line stays comment
    local stMulti = parseOk [[
---@class MultiCfg
---@field mode? string
---|> "r" # read
---|  "w" # write
---@field retries integer = 3 Retry count

---@param mode? string = "r"
---|> "r" # read
---|  "w" # write
---@param limit number = math.huge # Max items
local function openMulti(mode, limit) end
]]
    local fMode, fRetries, pMode, pLimit = stMulti.ast.docs[2], stMulti.ast.docs[3], stMulti.ast.docs[4],
        stMulti.ast.docs[5]
    assert(fMode.type == 'doc.field' and fMode.default == nil and fMode.extends.types[2].default == true)
    assert(fRetries.type == 'doc.field')
    assertDefault(stMulti, fRetries, { kind = 'integer', raw = '3', val = 3, comment = 'Retry count' })
    assert(pMode.type == 'doc.param' and pMode.default == nil and pMode.extends.types[2].default == true)
    assert(pMode.comment and pMode.comment.text == '= "r"')
    assert(pLimit.type == 'doc.param')
    assertDefault(stMulti, pLimit, { kind = 'name', raw = 'math.huge', val = 'math.huge', comment = 'Max items' })

    -- Compact no-space fun(...) and semicolon-separated / nested / backtick inline { ... } table types
    local stCompact = parseOk [[
---@type fun(a:number=-1.5e-2,b:string="x, y",c:table={},d:any=`foo(1, 2)`,e:number=math.huge):boolean
local cf
---@type {a:number=-0xFF;b:string='a, \'b\'';c:table={};d:table=`{ x = 1, y = 2 }`;e:boolean=false;f:nil=nil;inner?:{x:number=1}={}}
local ct
]]
    local cfArgs = stCompact.ast.docs[1].types[1].args
    assert(#cfArgs == 5)
    assertDefault(stCompact, cfArgs[1], { kind = 'number', raw = '-1.5e-2', val = -1.5e-2 })
    assertDefault(stCompact, cfArgs[2], { kind = 'string', raw = '"x, y"', val = 'x, y' })
    assertDefault(stCompact, cfArgs[3], { kind = 'table', raw = '{}', val = '{}' })
    assertDefault(stCompact, cfArgs[4], { kind = 'code', raw = '`foo(1, 2)`', val = 'foo(1, 2)' })
    assertDefault(stCompact, cfArgs[5], { kind = 'name', raw = 'math.huge', val = 'math.huge' })

    local ctFields = stCompact.ast.docs[2].types[1].fields
    assert(#ctFields == 7)
    assertDefault(stCompact, ctFields[1], { kind = 'integer', raw = '-0xFF', val = -0xFF })
    assertDefault(stCompact, ctFields[2], { kind = 'string', raw = "'a, \\'b\\''", val = "a, 'b'" })
    assertDefault(stCompact, ctFields[3], { kind = 'table', raw = '{}', val = '{}' })
    assertDefault(stCompact, ctFields[4], { kind = 'code', raw = '`{ x = 1, y = 2 }`', val = '{ x = 1, y = 2 }' })
    assertDefault(stCompact, ctFields[5], { kind = 'boolean', raw = 'false', val = false })
    assertDefault(stCompact, ctFields[6], { kind = 'nil', raw = 'nil', val = nil })
    assertDefault(stCompact, ctFields[7], { kind = 'table', raw = '{}', val = '{}' })
    assertDefault(stCompact, ctFields[7].extends.types[1].fields[1], { kind = 'integer', raw = '1', val = 1 })
end
