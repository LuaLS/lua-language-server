---@async
local function check(marks, uri, valid)
    local file = assert(ls.file.get(uri))
    local serverText = assert(file.serverText)
    ls.file.setClientText(uri, serverText, file.clientVersion + 1)
    local expected, actual = {}, {}
    for _, range in ipairs(marks['?'] or {}) do
        expected[#expected+1] = { range[1], range[2] }
    end
    for _, issue in ipairs(ls.feature.diagnostic(uri)) do
        if issue.code == 'discard-returns' then
            actual[#actual+1] = { issue.start, issue.finish }
        elseif valid and (issue.code == 'undefined-global'
                       or issue.code == 'type-param-mismatch'
                       or issue.code == 'missing-parameter'
                       or issue.code == 'redundant-parameter') then
            lt.assertEquals(issue.code, nil, serverText:sub(1, issue.finish) .. ' ' .. issue.message)
        end
    end
    table.sort(actual, function (a, b) return a[1] < b[1] end)
    lt.assertEquals(actual, expected, serverText)
end

TEST_FRAME([[
<?setting()?>
setting('updated')
<?viaGetter()?>
viaGetter('updated')
<?factory()?>
factory('updated')
local alias = setting
<?alias()?>
alias('updated')
---@type boolean
local flag
mode(flag)
<?mode(true)?>
mode(false)
mode(true, 2)
<?both(flag)?>
both('write')
<?whole()?>
<?whole('x')?>
<?explicit(1)?>
<?explicit('text')?>
<?setting?()?>
setting?('new')
---@type any
local unknown
mode(unknown)
local used = setting()
]], function (marks, uri, scope)
    scope:buildRoots({})
    local api = scope.roots[1].uri / 'api.lua'
    local library <close> = ls.file.setServerText(api, [[
---@meta
---@nodiscard
---@return string
function setting() end
---@param value string
---@return boolean
function setting(value) end

---@nodiscard
---@return string
local function getter() end

---@overload $getter
---@param value string
---@return boolean
function viaGetter(value) end

---@class Factory
---@overload $getter
---@overload fun(value: string): boolean
factory = {}

---@param read true
---@return string
---@nodiscard
function mode(read) end
---@param read false
---@return boolean
function mode(read) end

---@param read true
---@return integer
---@nodiscard
function both(read) end
---@param read false
---@return integer
---@nodiscard
function both(read) end
---@param value string
---@return integer
function both(value) end

---@overload fun(): string
---@param value string
---@return integer
---@nodiscard
function whole(value) end

---@nodiscard
---@overload fun(value: integer): integer
---@overload fun(value: string): string
function explicit(value) end
]])
    assert(scope:awaitSnapshot(api))
    check(marks, uri)
    scope.vm:publish(api, nil)
    scope.vm:flushPublications()
end, { ['Lua.runtime.nonstandardSymbol'] = { '?.' } })

local runtimes = { 'Lua 5.1', 'Lua 5.2', 'Lua 5.3', 'Lua 5.4', 'Lua 5.5', 'LuaJIT' }
for index, version in ipairs(runtimes) do
    local code = [[
<?io.input()?>
<?io.output()?>
<?io.input(nil)?>
<?io.output(nil)?>
---@type string?
local path
io.input(path)
io.input('input')
io.output(io.stdout)
<?io.stdin:seek()?>
io.stdin:seek('set', 1)
<?os.execute()?>
<?os.execute(nil)?>
os.execute(path)
os.execute('run')
<?os.setlocale(nil, 'time')?>
os.setlocale(path)
os.setlocale('C')
<?collectgarbage('count')?>
collectgarbage()
collectgarbage('step')
<?io.read()?>
]]
    if index >= 2 then
        code = code .. "<?collectgarbage('isrunning')?>\n"
    end
    if version == 'Lua 5.5' then
        code = code .. [[
<?collectgarbage('param', 'pause')?>
<?collectgarbage('param', 'pause', nil)?>
collectgarbage('param', 'pause', 100)
]]
    elseif version == 'LuaJIT' then
        code = code .. [[
local ffi = require 'ffi'
<?ffi.errno()?>
ffi.errno(0)
<?jit.prngstate()?>
<?jit.prngstate(nil)?>
jit.prngstate({1, 2})
]]
    end
    TEST_FRAME(code, function (marks, uri, scope)
        scope:buildRoots({})
        local libs = {}
        for _, root in ipairs(scope.roots) do
            if root.kind == 'builtin' then
                for _, name in ipairs { 'basic', 'tools-lua', 'io', 'os', 'package', 'jit', 'ffi' } do
                    if index == 6 or name ~= 'jit' and name ~= 'ffi' then
                        local path = root.uri / (name .. '.lua')
                        root.uriSet[path] = true
                        libs[#libs+1] = test.openBuiltin(scope, path)
                    end
                end
            end
        end
        check(marks, uri, true)
        for _, lib in ipairs(libs) do lib:close() end
        scope.roots = {}
    end, { ['Lua.runtime.version'] = version })
end

TEST_FRAME([[
---@type Item
local item
<?item:getPosition()?>
<?item.getPosition(item)?>
local point = item:getPosition()
local other = item.getPosition(item)
]], function (marks, uri, scope)
    scope:buildRoots({})
    local api = scope.roots[1].uri / 'item.lua'
    local library <close> = ls.file.setServerText(api, [[
---@meta
---@nodiscard
---@param self Item
---@return table
local function position(self) end

---@class Item
---@field getPosition $position
]])
    assert(scope:awaitSnapshot(api))
    check(marks, uri, true)
    scope.vm:publish(api, nil)
    scope.vm:flushPublications()
    scope.roots = {}
end)

TEST_FRAME([[
---@param object Item
---@param scale number
local function scale(object, scale) end
---@param object Item
---@param level integer
function setLevel(object, level) end
---@class Item
---@field scale $scale
---@field setLevel $setLevel
---@type Item
local item
item:setLevel(1)
item:setLevel('low')
item:scale(1)
item.scale(item, 1)
item:scale()
item.scale(item)
item:scale(1, 2)
item:scale('bad')
item.scale(item, false)
]], function (_, uri, scope)
    local text = assert(scope:getDocument(uri)).text
    local found = {
        ['missing-parameter'] = {},
        ['redundant-parameter'] = {},
        ['type-param-mismatch'] = {},
    }
    for _, issue in ipairs(ls.feature.diagnostic(uri)) do
        local targets = found[issue.code]
        if targets then
            targets[#targets+1] = text:sub(issue.start+1, issue.finish)
        end
    end
    for code, expected in pairs {
        ['missing-parameter'] = { 'item.scale(item)', 'item:scale()' },
        ['redundant-parameter'] = { '2' },
        ['type-param-mismatch'] = { "'bad'", "'low'", 'false' },
    } do
        table.sort(found[code])
        lt.assertEquals(found[code], expected, code)
    end
end, { ['Lua.diagnostics.neededFileStatus'] = {
    ['missing-parameter'] = 'Any',
    ['redundant-parameter'] = 'Any',
    ['type-param-mismatch'] = 'Any',
} })

TEST_FRAME([[
<?create()?>
local result = create()
<?plain()?>
<?parse('text')?>
<?parse(3)?>
<?setting()?>
setting('new')
<?loadItem()?>
<?loadItem(1)?>
---@type any
local unknown
<?parse(unknown)?>
<?generic(42)?>
]], function (marks, uri, scope)
    scope:buildRoots({})
    local api = scope.roots[1].uri / 'reason.lua'
    local library <close> = ls.file.setServerText(api, [[
---@meta
---@nodiscard Keep the new instance.
function create() end
---@nodiscard
function plain() end
---@nodiscard # Inspect the parsed string.
---@param value string
function parse(value) end
---@nodiscard Inspect the parsed number.
---@param value integer
function parse(value) end

---@nodiscard Keep the old value.
local function getter() end
---@overload $getter
---@param value string
function setting(value) end

---@nodiscard Use the loaded item.
---@overload fun(): string
---@param id integer
function loadItem(id) end
---@generic T
---@param x T
---@return T
---@nodiscard Keep the value.
function generic(x) end
]])
    assert(scope:awaitSnapshot(api))
    local messages = {}
    for _, issue in ipairs(ls.feature.diagnostic(uri)) do
        if issue.code == 'discard-returns' then
            messages[issue.start] = issue.message
        end
    end
    local base = ~'The return values of this function are discarded, did you forget to use them?'
    local expected = {}
    for i, reason in ipairs {
        ' Keep the new instance.', '', ' Inspect the parsed string.', ' Inspect the parsed number.',
        ' Keep the old value.', ' Use the loaded item.', ' Use the loaded item.',
        '', ' Keep the value.',
    } do
        expected[marks['?'][i][1]] = base .. reason
    end
    lt.assertEquals(messages, expected)
    scope.vm:publish(api, nil)
    scope.vm:flushPublications()
    scope.roots = {}
end)
