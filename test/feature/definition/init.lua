---@diagnostic disable: await-in-sync

local function founded(targets, results)
    if #targets ~= #results then
        return false
    end
    for _, target in ipairs(targets) do
        for _, result in ipairs(results) do
            if target[1] == result[1] and target[2] == result[2] then
                goto NEXT
            end
        end
        do return false end
        ::NEXT::
    end
    return true
end

---@param script string
function TEST_DEF(script)
    local ranges, catched = TEST_FRAME(script, function (catched, uri)
        local results = ls.feature.definition(uri, catched['?'][1][1])

        local ranges = ls.util.map(results, function (v, k)
            return v.range
        end)

        return ranges
    end)
    if not founded(catched['!'], ranges) then
        print('FAILED TEST_DEF:')
        print(script)
        print('Expected:', #catched['!'], 'got:', #(ranges or {}))
        local lastCode = rawget(_G, 'LAST_CODE')
        if type(lastCode) == 'string' then
            ls.fs.write(ls.env.ROOT_URI / 'tmp' / 'LAST_CODE', lastCode)
        end
        assert(false)
    end
end

test.require 'test.feature.definition.local'
test.require 'test.feature.definition.set'
test.require 'test.feature.definition.field'
test.require 'test.feature.definition.arg'
test.require 'test.feature.definition.function'
test.require 'test.feature.definition.table'
test.require 'test.feature.definition.method'
test.require 'test.feature.definition.label'
test.require 'test.feature.definition.special'
test.require 'test.feature.definition.bug'
test.require 'test.feature.definition.types'

TEST_FRAME([=[
--[[@@@ alias Module<T>
return moduleReturn(args.T)
]]
---@generic T: string
---@param name T
---@return Module<T>
function require(name) end

---@generic T: string
---@param name T
---@return Module<T>
function import(name) end
]=], function (_, _, scope)
    local vm = scope.vm
    vm.enableCustomAliases = true

    local left = scope.uri / 'left' / 'sample.lua'
    local right = scope.uri / 'right' / 'sample.lua'
    local leftCaller = scope.uri / 'left' / 'caller.lua'
    local rightCaller = scope.uri / 'right' / 'caller.lua'
    local root = New 'Scope.Root' (scope, 'workspace', scope.uri, scope.fs, scope.config)
    scope.roots[#scope.roots+1] = root
    root.uriSet[left] = true
    root.uriSet[right] = true

    local leftFile <close> = ls.file.setServerText(left, 'return { x = 1 }')
    local rightFile <close> = ls.file.setServerText(right, 'return { x = 2 }')
    local code = [[
local t = import 'sample'
return t.x, t.missing
]]
    local leftCall <close> = ls.file.setServerText(leftCaller, code)
    local rightCode = code:gsub('import', 'require')
    local rightCall <close> = ls.file.setServerText(rightCaller, rightCode)
    for _, uri in ipairs { left, right, leftCaller, rightCaller } do
        assert(scope:awaitSnapshot(uri))
    end

    local function check(caller, target, start)
        local text = assert(scope:getDocument(caller)).text
        local offset = assert(text:find('t.x', 1, true)) + 1
        local results = ls.feature.definition(caller, offset)
        lt.assertEquals(#results, target and 1 or 0)
        if target and start then
            lt.assertEquals(results[1].uri, target)
            lt.assertEquals(results[1].range, { start, start + 1 })
        end
    end
    check(leftCaller, left, 9)
    check(rightCaller, right, 9)
    local missing = assert(code:find('t.missing', 1, true)) + 1
    lt.assertEquals(#ls.feature.definition(leftCaller, missing), 0)

    leftFile:setServerText('\nreturn { x = 3 }')
    check(leftCaller)
    assert(scope:awaitSnapshot(left))
    check(leftCaller, left, 10)
    leftFile:setServerText("return import 'sample'")
    rightFile:setServerText("return import 'sample'")
    assert(scope:awaitSnapshot(left))
    assert(scope:awaitSnapshot(right))
    check(leftCaller)
    rightFile:setServerText('return { x = 2 }')
    assert(scope:awaitSnapshot(right))
    vm:publish(left, nil)
    check(leftCaller)
    check(rightCaller, right, 9)

    rightCall:setServerText('local function require() end\n' .. rightCode)
    assert(scope:awaitSnapshot(rightCaller))
    check(rightCaller)

    vm.enableCustomAliases = false
    for _, uri in ipairs { right, leftCaller, rightCaller } do
        vm:publish(uri, nil)
    end
    table.remove(scope.roots)
end)
