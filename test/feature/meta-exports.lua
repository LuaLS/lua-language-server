local file <close> = assert(io.open('meta/template/builtin.lua', 'rb'))
local builtin = file:read('a')
local rule = 'cats-missing-local-export'
local enabled = { ['Lua.diagnostics.neededFileStatus'] = { [rule] = 'Any' } }

---@async
---@param code string
---@param expected string[]
---@param disabled? boolean
local function check(code, expected, disabled)
    local config
    if not disabled then config = enabled end
    TEST_FRAME(code, function (_, uri, scope)
        local library = uri .. '.library.lua'
        local source <close> = ls.file.setServerText(library, assert(builtin) .. '\nfunction External() end')
        assert(scope:awaitSnapshot(library))
        local registry = assert(require 'metaprogram.registry'.get(scope.vm))
        local entry = assert(registry.diagnostic[rule][1])
        assert(entry.fn and not entry.failure and not entry.invalidOptions)
        local actual = {}
        local text = assert(scope:getDocument(uri)).text
        for _, diag in ipairs(ls.feature.diagnostic(uri)) do
            assert(diag.code ~= 'metaprogram', diag.message)
            if diag.code == rule then
                actual[#actual+1] = text:sub(diag.start+1, diag.finish)
            end
        end
        assert(not entry.runtimeError and not entry.misuse, entry.line)
        table.sort(actual)
        lt.assertEquals(actual, expected, code)
        scope.vm:publish(library, nil)
        scope.vm:flushPublications()
    end, config)
end

check('return function() end', {}, true)
check('return function() end', { 'function() end' })
check([[
local function run() end
return run
]], { 'run' })

check([[
local M = {}
local function run() end
M.alias = run
function M:method() end
M.field = function() end
---@private
function M:hidden() end
---@private
M.secret = function() end
--- Does the work.
function M:documented() end
M.nested = { member = function() end }
M.other = External
return M
]], { 'alias', 'field', 'method' })

check([[
local function run() end
--- Documented
local function documented() end
return {
    alias = run,
    direct = function() end,
    ['index'] = function() end,
    documented = documented,
    other = External,
    ---@private
    hidden = function() end,
    nested = { indirect = function() end },
}
]], { "'index'", 'alias', 'direct' })

check([[
local M = {}
local function create()
    local M = {}
    function M:inner() end
    return M
end
do
    local M = {}
    M.unrelated = function() end
end
return M
]], {})

check([[
local function create()
    local M = { helper = function() end }
    return M
end
return create()
]], {})
check('return External', {})
