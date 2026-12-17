--- 为同一函数内的覆盖集合共享写入编号，每个集合按位记录成员。
---@return table
local function createCoverIndex()
    ---@type table<VM.FieldWrite, integer>
    local ids = {}
    ---@type VM.FieldWrite[]
    local writes = {}

    local function contains(set, write)
        local id = ids[write]
        if not id then return nil end
        local bits = rawget(set, (id >> 6) + 1)
        if bits and bits & (1 << (id & 63)) ~= 0 then
            return true
        end
        return nil
    end

    local function assign(set, write, value)
        local id = ids[write]
        if not id then
            if not value then return end
            id = #writes
            ids[write] = id
            writes[id + 1] = write
        end
        local slot = (id >> 6) + 1
        local bits = rawget(set, slot) or 0
        local mask = 1 << (id & 63)
        rawset(set, slot, value and (bits | mask) or (bits & ~mask))
    end

    local function members(set)
        local slot, bits, id = nil, 0, 0
        return function ()
            while bits == 0 do
                slot, bits = next(set, slot)
                if not slot then return end
                id = (slot - 1) << 6
            end
            while bits & 1 == 0 do
                bits = bits >> 1
                id = id + 1
            end
            bits = bits >> 1
            id = id + 1
            return writes[id], true
        end
    end

    return {
        __index = contains,
        __newindex = assign,
        __pairs = members,
    }
end

return createCoverIndex
