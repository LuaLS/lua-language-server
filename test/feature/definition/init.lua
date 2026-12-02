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
