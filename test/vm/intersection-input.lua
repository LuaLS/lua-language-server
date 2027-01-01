local parse = require 'parser'.parse
local returnRead = require 'test.vm.return-read'
local vm = test.newIndexVM(true)
local uri = 'intersection-input.lua'
local source = [=[
--[[@@@ alias(transparent, local) Input<A, N = number, S = string>
    if A:valueType() == 'integer' then return N end
    return S
]]
---@alias Loop Loop
---@type Loop, any, unknown
local loop, opaque, missing
---@type fun<A>(v: A & Input<A>): A
local left
---@type fun<A>(v: Input<A> & (A)): A
local right
---@type fun<A>(v: A & Input<A>, other: A): A
local after
---@type fun<A>(other: A, v: A & Input<A>): A
local before
---@type fun<A, B>(v: A & B): (A, B)
local both
---@type fun<A>(v: A & A): A
local twice
---@alias Select<A, B> { item: B, source?: A }
---@type fun<A, B>(v: A & Select<A, B>): B
local selectOther
---@type fun<A, B>(v: A & (B & Input<A>)): A
local ambiguous
---@type fun<A>(v: A & Input<A>, get: fun(): A): A
local viaCallback
---@type fun(): string
local readText
---@type integer, string
local i, s
]=]

---@async
local function check(code, expected)
    local ast = parse(source .. code)
    lt.assertEquals(#ast.errors, 0, code)
    vm:publish(uri, ast)
    local result, complete = vm:evaluateReturns(uri, returnRead(ast))
    assert(complete and result, code)
    lt.assertEquals(result.n, #expected, code)
    for index, view in ipairs(expected) do
        lt.assertEquals(ls.vm.viewValue(result[index]), view, code)
    end
end

check('return left(i)', { 'integer' })
check('return right(s)', { 'string' })
check('return after(i, s)', { 'string' })
check('return before(s, i)', { 'string' })
check('return both(i)', { 'any', 'any' })
check('return twice(i)', { 'any' })
check('return left(loop)', { 'any' })
check('return left(opaque)', { 'any' })
check('return right(missing)', { 'any' })
check('return selectOther({ item = 1 })', { 'any' })
check('return viaCallback(i, readText)', { 'string' })
check('return ambiguous(i)', { 'any' })

for _, input in ipairs { 'M & { pick: fun(key: K): V }', '{ pick: fun(key: K): V } & M' } do
    check([[
---@generic M, K, V
---@param obj ]] .. input .. '\n' .. [[
---@return M, integer
local function wrap(obj) return obj, 1 end
local data = { id = 7, pick = function(k) return k end }
return wrap(data)
]], { 'table', 'integer' })
end
