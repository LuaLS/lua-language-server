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
