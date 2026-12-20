local API = {}

local wvmt = { __mode = 'v' }

---@param weakValue? boolean
---@return table<string, any>
function API.create(weakValue)
    ---@type table<string, any>
    local lowerMap = {}
    if weakValue then
        setmetatable(lowerMap, wvmt)
    end
    ---@type table<string, string>
    local upperKeyMap = {}
    local out = {}

    local function iterate()
        local previous, lower
        local function step(t, k)
            if t ~= lowerMap then
                error('invalid table')
            end
            local key = k and (k == previous and lower or string.lower(k))
            local nextK, nextV = next(lowerMap, key)
            if not nextK then
                return nil
            end
            previous, lower = upperKeyMap[nextK], nextK
            return previous, nextV
        end
        return step, lowerMap, nil
    end

    setmetatable(out, {
        __newindex = function (t, k, v)
            local lk = string.lower(k)
            lowerMap[lk] = v
            if v == nil then
                upperKeyMap[lk] = nil
                return
            elseif not upperKeyMap[lk] then
                upperKeyMap[lk] = k
            end
        end,
        __index = function (t, k)
            local lk = string.lower(k)
            local v = lowerMap[lk]
            if v == nil then
                upperKeyMap[lk] = nil
            end
            return v
        end,
        __pairs = iterate,
    })
    return out
end

return API
