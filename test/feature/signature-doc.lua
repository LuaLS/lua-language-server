local public = 'cats-missing-public-signature'
local internal = 'cats-missing-internal-signature'
local partial = 'cats-incomplete-signature'
local global = 'cats-missing-global'
local exported = 'cats-missing-local-export'
local all = { public, internal, partial, global, exported }
local builtin <close> = assert(io.open('meta/template/builtin.lua', 'rb'))
local library = assert(builtin:read('a'))

---@async
---@param code string
---@param rules string[]
---@param expected string[]
local function check(code, rules, expected)
    local status = {}
    for _, name in ipairs(rules) do status[name] = 'Any' end
    TEST_FRAME(code, function (_, uri, scope)
        local path = uri .. '.library.lua'
        local source <close> = ls.file.setServerText(path, library)
        assert(scope:awaitSnapshot(path))
        local text = assert(scope:getDocument(uri)).text
        local actual = {}
        for _, diag in ipairs(ls.feature.diagnostic(uri)) do
            assert(diag.code ~= 'metaprogram', diag.message)
            if ls.util.arrayHas(all, diag.code) then
                actual[#actual+1] = diag.code .. ' ' .. text:sub(diag.start+1, diag.finish)
            end
        end
        table.sort(actual)
        table.sort(expected)
        lt.assertEquals(actual, expected, code)
        scope.vm:publish(path, nil)
        scope.vm:flushPublications()
    end, { ['Lua.diagnostics.neededFileStatus'] = status })
end

local branches = [[
---@param n integer
function sign(n)
    local function nested() return 42, 43 end
    if n > 0 then
        return 1
    else
        return -1, 2
    end
end
]]
check(branches, {}, {})
check(branches, { partial }, { partial .. ' 1', partial .. ' 2' })
check(branches, { global }, { global .. ' 1', global .. ' 2' })

local sample = [[
local M = {}
--- Get a player.
function M.get(id) return id end
function M:clear() end
M.set = function(value) end
---@package
function M:shared(key) end
---@private
function M:hidden(secret) end
local function helper(input) return input end
local function exported(data) end
M.alias = exported
local other = {}
function other:run(arg) end
local work = function(x) end
register(function(cb) return cb end)
return M
]]
local publicIssues = { public .. ' id', public .. ' clear', public .. ' value', public .. ' data', public .. ' id' }
local internalIssues = { internal .. ' key', internal .. ' secret', internal .. ' input', internal .. ' input', internal .. ' arg', internal .. ' x' }
check(sample, {}, {})
check(sample, { public }, publicIssues)
check(sample, { internal }, internalIssues)
check(sample, { public, exported }, publicIssues)
check(sample, { exported }, { exported .. ' clear', exported .. ' set', exported .. ' alias' })

check([[
local function work(name) return name end
return { first = work, again = work, direct = function(x) end }
]], all, { public .. ' name', public .. ' name', public .. ' x' })

check([[
local function work() end
return work
]], all, { public .. ' work' })

check([[
return function(input) return input end
]], all, { public .. ' input', public .. ' input' })

check([[
local function run(self, _, ...) end
--- Already documented.
local function clear() end
---@param a number
---@return ...[integer, string] | nil
local function f(a)
    if a == 0 then return nil end
    return 1, 'ok'
end
]], { internal }, { internal .. ' ...' })

check([[
---@param value integer
local function f(value)
    local function g() return 1 end
    print(g())
end
]], { partial }, {})

check([[
---@param value integer
function example(value, missing)
    if value then return true end
end
]], all, { partial .. ' missing', partial .. ' true' })

check([[
local M = {}
---@diagnostic disable-next-line: cats-missing-public-signature
function M.run(id) end
return M
]], { public, exported }, { exported .. ' run' })

check([[
--- No arguments.
function Ready() end
function Global(value) return value end
function API.open(id) end
function API:close() end
Assigned = function(path) end
local function hidden(id) end
]], { public }, { public .. ' value', public .. ' value', public .. ' id', public .. ' close', public .. ' path' })

check([[
local M = {}
--- Resets the module.
function M:clear() end
--- Loads defaults.
M.defaults = function() end
M['store'] = function(id) end
local function run(data) end
M.run = run
M.run = nil
---@package
M.private = function(k) end
return M
]], { public, internal, exported }, { public .. ' id', internal .. ' data', internal .. ' k' })

check([[
local function one() end
local function two(k) end
return {
    run = one,
    again = one,
    ['two'] = two,
    callback = function(n) return n end,
}
]], all, { public .. ' one', public .. ' k', public .. ' n', public .. ' n' })

check([[
---@param arg string
local function f(arg)
    for i = 1, 3 do
        if arg == '' then return i, arg end
    end
    return 0, arg
end
]], { internal, partial }, { partial .. ' i', partial .. ' arg' })

check([[
---@param n number
---@return ...: number
local function f(n)
    if n > 0 then return 1, 2, 3 end
    return 0
end
]], all, {})

check([[
local function f(x) return x end
local function g(x) return x end
return f, g
]], { public, internal }, { public .. ' x', public .. ' x', internal .. ' x', internal .. ' x' })

check([[
--- Module entry.
return function() end
]], { public }, {})

check([[
local M = {}
--- Reads state.
M['read'] = function() end
--- Resets state.
local reset = function() end
return M
]], { public, internal }, {})

check([[
API = {
    open = function(path) end,
    ['save'] = function(id) end,
    ---@private
    internal = function(i) end,
}
local handlers = {
    find = function(item) end,
}
]], { public, internal }, {
    public .. ' path', public .. ' id', internal .. ' i', internal .. ' item',
})

check([[
local M = {}
function M.open(...) end
return M
]], all, { public .. ' ...' })

check([[
local M = {}
---@param ... string
function M.open(...) end
return M
]], all, {})
