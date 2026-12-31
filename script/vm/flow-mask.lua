local truthy   = 1 << 0
local falseBit = 1 << 1
local nilBit   = 1 << 2
local openRead = 1 << 3
local directRead = 1 << 4
local nonNil   = truthy | falseBit
local falsy    = falseBit | nilBit
local all      = truthy | falsy

return {
    truthy = truthy,
    falseBit = falseBit,
    nilBit = nilBit,
    openRead = openRead,
    directRead = directRead,
    nonNil = nonNil,
    falsy = falsy,
    all = all,
}
