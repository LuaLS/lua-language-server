local defaults = setmetatable({}, {
    __index = function ()
        return 2
    end,
})
local _, offset = assert(true, defaults.offset)
return SnapshotProjectValue + offset
