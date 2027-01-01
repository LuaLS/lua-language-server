---@async
local function check(code, call, expected, errors)
    TEST_FRAME(code, function (_, uri, scope)
        local doc = assert(scope:getDocument(uri))
        local offset = assert(code:find(call, 1, true))
        local pos = assert(code:find('(', offset, true))
        local help = assert(ls.feature.calls.help(scope, uri, assert(doc.ast), code, pos))
        lt.assertEquals(#help.signatures, #expected, code)
        for i, text in ipairs(expected) do
            local label = help.signatures[i].label
            assert(label:find(text, 1, true), label)
        end
        local found = {}
        for _, diag in ipairs(ls.feature.diagnostic(uri)) do
            if diag.code:find('^type%-') or diag.code:find('^cats%-') then
                found[#found+1] = diag.code .. '/' .. code:sub(diag.start+1, diag.finish)
            end
        end
        table.sort(found)
        lt.assertEquals(found, errors, code)
    end)
end

check([[
---@class Box<T>
local Box = {}
---@param value Box
---@param label string
---@return boolean
local function read(value, label) return true end
local result = read(1, false)
]], 'read(1,', { 'read(value: any, label: string)\n  -> boolean' }, {
    'cats-type-argument-count/Box', 'type-param-mismatch/false',
})

check([[
---@class Box<T>
local Box = {}
---@overload fun(): string
---@param x Box
---@return integer
local function read(x) return 1 end
local result = read()
]], 'read()', { 'read(x: any)', 'read()' }, { 'cats-type-argument-count/Box' })

check([[
---@class Box<T>
local Box = {}
---@type fun(f: fun(item: Box, ok: boolean): integer, label: string): boolean
local run
local result = run(false, 42)
]], 'run(false', { 'f: function, label: string' }, {
    'cats-type-argument-count/Box', 'type-param-mismatch/42', 'type-param-mismatch/false',
})

check([[
---@class Box<T, U>
local Box = {}
---@generic T
---@param good T
---@param bad Box<T>
---@return T
local function first(good, bad) return good end
---@type string
local result = first(42, true)
]], 'first(42', { 'bad: any' }, {
    'cats-type-argument-count/Box', 'type-assign-mismatch/first(42, true)',
})

TEST_FRAME([[
---@class Pair<A, B>
local Pair = {}
---@class Box<T>
local Box = {}
---@param v Pair<Box<integer>
local function partial(v) end
---@param v Pair<integer,
local function nextPartial(v) end
---@param v Pair<integer>
local function complete(v) end
]], function (_, uri, scope)
    local text = assert(scope:getDocument(uri)).text
    local counts = {}
    for _, d in ipairs(ls.feature.diagnostic(uri)) do
        if d.code == 'cats-type-argument-count' then
            counts[#counts+1] = d.start + 1
        end
    end
    lt.assertEquals(counts, { (text:find('Pair<integer>', 1, true)) })
end)

check([[
---@class Box<T>
local Box = {}
---@overload fun(value: Box): boolean
---@param x string
---@return integer
local function read(x) return 1 end
local answer = read('ok')
]], "read('ok')", { 'read(x: string)', 'read(value: any)' }, {
    'cats-type-argument-count/Box',
})
