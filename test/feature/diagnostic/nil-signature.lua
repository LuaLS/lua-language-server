TEST_FRAME([[
---@param v nil
local function onlyNil(v) end
onlyNil(nil)
onlyNil(42)
onlyNil(false)

---@overload fun(value: number, alpha?: nil): nil
---@param value number
---@param alpha number
---@return number
local function convert(value, alpha)
    return alpha
end
convert(1)
convert(1, nil)
convert(1, 0)
convert(1, 'wrong')

---@param other false
local function onlyFalse(other) end
onlyFalse(false)
onlyFalse(1)

---@return nil
local function good()
    return nil
end

---@return nil
local function bad()
    return 'bad'
end

---@param x any
---@param y unknown
---@return any, unknown
local function broad(x, y)
    return x, y
end
broad(1, false)
broad(nil, nil)

---@overload fun(x: integer): 'i'
---@overload fun(x: float): 'f'
---@overload fun(x: nil): nil
local function whichNumber(x) end
---@type number
local num
---@type number?
local maybe
---@type number|string
local mixed
whichNumber(num)
whichNumber(maybe)
whichNumber(mixed)
whichNumber(nil)
whichNumber('bad')

---@param x integer
local function onlyInt(x) end
onlyInt(num)
onlyInt(2.5)
onlyInt(3)

---@overload fun(identityValue: string): string
---@param identityValue number
---@return number
local function identity(identityValue)
    return identityValue
end
identity('s')
identity(1)
identity(true)

---@overload fun(switch: false): false
---@param switch true
---@return true
local function flag(switch)
    return switch
end

---@alias Choices string|number
---@overload fun(): string
---@return number
local function covered()
    ---@type Choices
    local choice
    return choice
end

---@overload fun(): string
---@return number
local function uncovered()
    ---@type number|string|boolean
    local missing
    return missing
end

---@overload fun(pairValue: string): string, string
---@param pairValue number
---@return number, number
local function pair(pairValue)
    return pairValue, pairValue
end

---@overload fun(partialValue: string): string, string
---@param partialValue number
---@return number
local function partial(partialValue)
    return partialValue
end

---@overload fun(rest: string): string
---@param rest number
---@return ...number
local function several(rest)
    return rest
end

---@overload fun(): false
---@return true
local function either()
    ---@type boolean
    local condition
    return condition
end

---@overload fun(): integer
---@return float
local function numeric()
    return num
end
]], function (_, uri, scope)
    local source = assert(scope:getDocument(uri)).text
    local errors = {}
    for _, issue in ipairs(ls.feature.diagnostic(uri)) do
        if issue.code == 'type-param-mismatch' or issue.code == 'type-return-mismatch' then
            errors[#errors+1] = issue.code .. ' ' .. source:sub(issue.start+1, issue.finish)
        end
    end
    table.sort(errors)
    lt.assertEquals(errors, {
        "type-param-mismatch 'bad'",
        "type-param-mismatch 'wrong'",
        "type-param-mismatch 1",
        "type-param-mismatch 2.5",
        "type-param-mismatch 42",
        "type-param-mismatch false",
        "type-param-mismatch mixed",
        "type-param-mismatch nil",
        "type-param-mismatch num",
        "type-param-mismatch true",
        "type-return-mismatch 'bad'",
        "type-return-mismatch missing",
        "type-return-mismatch pairValue",
        "type-return-mismatch pairValue",
        "type-return-mismatch partialValue",
        "type-return-mismatch rest",
    })
end, {
    ['Lua.type.castNumberToInteger'] = false,
    ['Lua.diagnostics.neededFileStatus'] = {
        ['type-param-mismatch'] = 'Any',
        ['type-return-mismatch'] = 'Any',
    },
})

TEST_FRAME([=[
---@param obj? { id: integer, child?: { name: string } }
local function read(obj)
    local name = obj?.child?.name
    if name then return obj.id end
    return obj.id
end

---@param obj? { id: integer }
---@param replacement? { id: integer }
local function changed(obj, replacement)
    local id = obj?.id
    obj = replacement
    if id then return obj.id end
end

---@param obj? { id: integer }
local function changedFlag(obj)
    local id = obj?.id
    id = 1
    if id then return obj.id end
end

---@param obj? { id: integer }
local function fallback(obj)
    local id = obj?.id or 1
    if id then return obj.id end
end
]=], function (_, uri, scope)
    local text = assert(scope:getDocument(uri)).text
    local warnings = {}
    for _, diag in ipairs(ls.feature.diagnostic(uri)) do
        if diag.code == 'type-need-check-nil' then
            warnings[#warnings+1] = select(2, text:sub(1, diag.start):gsub('\n', ''))
        end
    end
    table.sort(warnings)
    lt.assertEquals(warnings, { 4, 12, 19, 25 })
end)

TEST_FRAME([=[
---@class DefaultOptions
---@field limit integer

---@param options? DefaultOptions
---@param other? string
---@param raw { limit: integer }
local function open(options, other, raw)
    ---@type DefaultOptions
    local good = options or { limit = 1 }
    ---@type DefaultOptions
    local bad = options or { limit = false }
    ---@type DefaultOptions
    local badLeft = other or { limit = 1 }
    ---@type DefaultOptions
    local unknown = options or raw
end
]=], function (_, uri, scope)
    local text = assert(scope:getDocument(uri)).text
    local warnings = {}
    for _, diag in ipairs(ls.feature.diagnostic(uri)) do
        if diag.code == 'type-assign-mismatch' then
            warnings[#warnings+1] = select(2, text:sub(1, diag.start):gsub('\n', ''))
        end
    end
    table.sort(warnings)
    lt.assertEquals(warnings, { 10, 12, 14 })
end, { ['Lua.type.strictClassCheck'] = true })

TEST_FRAME([=[
---@class ProxyOptions
---@field recursive? boolean
local defaultOptions = {}

---@param options? ProxyOptions
local function withDefault(options)
    options = options or defaultOptions
    return options.recursive
end

---@param options? ProxyOptions
local function guarded(options)
    if not options then
        options = defaultOptions
    end
    return options.recursive
end

---@param options? ProxyOptions
---@param alternative? ProxyOptions
local function nullable(options, alternative)
    options = options or alternative
    return options.recursive
end

---@class OtherOptions
---@field recursive string
local other = { recursive = 'bad' }

---@param options? ProxyOptions
local function incompatible(options)
    options = options or other
    return options.recursive
end
]=], function (_, uri, scope)
    local text = assert(scope:getDocument(uri)).text
    local warnings = {}
    for _, diag in ipairs(ls.feature.diagnostic(uri)) do
        if diag.code == 'type-need-check-nil' then
            warnings[#warnings+1] = select(2, text:sub(1, diag.start):gsub('\n', ''))
        end
    end
    table.sort(warnings)
    lt.assertEquals(warnings, { 22, 32 })
end)

TEST_FRAME([[
---@type fun(kind: number, ...: string)
local function read(kind, a, b)
    local copy = b
    print(copy:sub(1))
end

---@type fun(kind: number, ...: string?)
local function maybe(kind, a, b)
    local copy = b
    print(copy:sub(1))
end

---@type fun(kind: number, ...: integer)
local function numeric(kind, a, b)
    local copy = b
    print(copy:sub(1))
end

read(1, 'a', 3)
print(read, maybe, numeric)
]], function (_, uri, scope)
    local text = assert(scope:getDocument(uri)).text
    local warnings = {}
    for _, diag in ipairs(ls.feature.diagnostic(uri)) do
        if diag.code == 'type-need-check-nil' or diag.code == 'type-not-indexable' or diag.code == 'type-param-mismatch' then
            local _, line = text:sub(1, diag.start):gsub('\n', '')
            warnings[#warnings+1] = { line + 1, diag.code }
        end
    end
    table.sort(warnings, function (a, b) return a[1] < b[1] end)
    lt.assertEquals(warnings, {
        { 10, 'type-need-check-nil' },
        { 16, 'type-not-indexable' },
        { 19, 'type-param-mismatch' },
    })
end)

TEST_FRAME([[
---@alias Present unknown
---@param value unknown
local function plain(value) end
---@type fun(value: Present)
local aliased
---@type fun(value: truly)
local truthy
---@param value unknown?
local function maybe(value) end
---@param value? unknown
local function optional(value) end
local function loose(value) end

plain()
plain(nil)
plain(false)
aliased()
aliased(nil)
aliased(false)
truthy()
truthy(nil)
truthy(false)
truthy(0)
maybe()
maybe(nil)
optional()
optional(nil)
loose()
loose(nil)

---@return unknown
local function bad() return nil end
---@return unknown
local function good() return false end
---@param value string?
local function forward(value)
    plain(value)
    if value ~= nil then plain(value) end
end

---@param value falsy
local function negative(value) end
negative()
negative(nil)
negative(false)
---@return unknown
local function missing() end
---@return never
local function stop() end
---@param value lightuserdata
local function pointer(value) end
pointer()
---@param value imaginary
local function imag(value) end
imag()
]], function (_, uri, scope)
    local text = assert(scope:getDocument(uri)).text
    local warnings = {}
    for _, diag in ipairs(ls.feature.diagnostic(uri)) do
        if diag.code == 'missing-parameter' or diag.code == 'type-param-mismatch'
        or diag.code == 'type-return-mismatch' or diag.code == 'missing-return' then
            local _, line = text:sub(1, diag.start):gsub('\n', '')
            warnings[#warnings+1] = { line + 1, diag.code }
        end
    end
    table.sort(warnings, function (a, b) return a[1] < b[1] end)
    lt.assertEquals(warnings, {
        { 14, 'missing-parameter' },
        { 15, 'type-param-mismatch' },
        { 17, 'missing-parameter' },
        { 18, 'type-param-mismatch' },
        { 20, 'missing-parameter' },
        { 21, 'type-param-mismatch' },
        { 22, 'type-param-mismatch' },
        { 32, 'type-return-mismatch' },
        { 37, 'type-param-mismatch' },
        { 47, 'missing-return' },
        { 52, 'missing-parameter' },
        { 55, 'missing-parameter' },
    })
end)
