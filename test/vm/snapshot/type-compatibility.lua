local createType = ls.vm.createType
local canCast = ls.vm.canCast

local any = createType 'any'
local never = createType 'never'
local unknown = createType 'unknown'
local integer = createType 'integer'
local number = createType 'number'
local boolean = createType 'boolean'
local string = createType 'string'

local values = { any, nil, never, unknown, 1 }
for source, row in ipairs {
    { true, true, false, true, true },
    { true, true, false, false, false },
    { true, true, true, true, true },
    { true, false, false, true, true },
    { true, false, false, true, true },
} do
    for target, expected in ipairs(row) do
        lt.assertEquals(canCast(values[source], values[target]), expected, '{} → {}' % { source, target })
    end
end

local function directions(left, right, forward, backward)
    lt.assertEquals(canCast(left, right), forward)
    lt.assertEquals(canCast(right, left), backward)
end

directions(1, 1.0, true, true)
directions(1, 2, false, false)
directions(1, integer, true, false)
directions(1.0, integer, true, false)
directions(1.1, integer, false, false)
directions(1.1, number, true, false)
directions(integer, number, true, false)
directions(true, false, false, false)
directions(true, boolean, true, false)
directions(false, boolean, true, false)
directions('abc', "abc", true, true)
directions('abc', string, true, false)
directions(number, string, false, false)

local numbers = createType('1 | 2', { 1, 2, n = 2 })
local numberOrString = createType('number | string', { number, string, n = 2 })
local numberOrBoolean = createType('number | boolean', { number, boolean, n = 2 })
local wider = createType('number | boolean | string', { number, boolean, string, n = 3 })
local optional = createType('number | nil', { number, n = 2 })
local oneOrNumber = createType('1 | number', { 1, number, n = 2 })
local twoOrNumber = createType('2 | number', { 2, number, n = 2 })

directions(number, numberOrString, true, false)
directions(numberOrString, numberOrBoolean, false, false)
directions(numberOrString, wider, true, false)
directions(numbers, number, true, false)
directions(numbers, numberOrString, true, false)
directions(1, twoOrNumber, true, false)
directions(2, oneOrNumber, true, false)
directions(nil, optional, true, false)
directions(optional, unknown, false, true)
directions(createType('unknown | nil', { unknown, n = 2 }), nil, false, true)
directions(false, unknown, true, true)

lt.assertEquals(canCast(createType 'Record', number), nil)
