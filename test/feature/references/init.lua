---@diagnostic disable: await-in-sync

local function founded(targets, results)
    targets = targets or {}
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
---@param includeDeclaration boolean?
function TEST_REF(script, includeDeclaration)
    local ranges, catched = TEST_FRAME(script, function (catched, uri)
        local results = ls.feature.references(uri, catched['?'][1][1], includeDeclaration)

        local ranges = ls.util.map(results, function (v)
            return v.range
        end)

        return ranges
    end)
    if not founded(catched['!'], ranges) then
        print('FAILED TEST_REF:')
        print(script)
        print('Expected:', #catched['!'], 'got:', #(ranges or {}))
        local lastCode = rawget(_G, 'LAST_CODE')
        if type(lastCode) == 'string' then
            ls.fs.write(ls.env.ROOT_URI / 'tmp' / 'LAST_CODE', lastCode)
        end
        assert(false)
    end
end

test.require 'test.feature.references.local'
test.require 'test.feature.references.field'
test.require 'test.feature.references.method'
