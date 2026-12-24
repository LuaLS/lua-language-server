---@meta _

---#DES('table<K, V>', false)
---@alias table<K, V> { [K]: V }

---#DES('Is', false)
---@alias(transparent) Is<T, C> { [C]: true, [T - C]: false }[T]

---#DES('ParamsOf', false)
--[[@@@ alias(transparent) ParamsOf<F: function>
    return F:parameters()
]]

---#DES('Slice', false)
--[[@@@ alias(transparent) Slice<T: table, Start: integer, End: integer = -1>
    local first = math.tointeger(Start:literal())
    local last = math.tointeger(End:literal())
    if not first or not last then return lua.type('any'):array() end
    return T:slice(first, last) or lua.type('any'):array()
]]

---#DES('Partial', false)
--[[@@@ alias(transparent) Partial<T: table>
    local result = {}
    for field in T:fields() do
        result[#result+1] = field:optional()
    end
    return lua.record(result)
]]

---#DES('Required', false)
--[[@@@ alias(transparent) Required<T: table>
    local result = {}
    for field in T:fields() do
        result[#result+1] = field:required()
    end
    return lua.record(result)
]]

---#DES('Readonly', false)
--[[@@@ alias(transparent) Readonly<T: table>
    local result = {}
    for field in T:fields() do
        result[#result+1] = field:readonly()
    end
    return lua.record(result)
]]

---#DES('Pick', false)
--[[@@@ alias(transparent) Pick<T: table, K: string|integer>
    local result = {}
    for field in T:fields() do
        if field:matchesKey(K) then
            result[#result+1] = field
        end
    end
    return lua.record(result)
]]

---#DES('Omit', false)
--[[@@@ alias(transparent) Omit<T: table, K: string|integer>
    local result = {}
    for field in T:fields() do
        if not field:matchesKey(K) then
            result[#result+1] = field
        end
    end
    return lua.record(result)
]]
