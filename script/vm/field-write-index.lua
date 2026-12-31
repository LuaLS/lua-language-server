---@class VM.FieldWriteIndex
---@field fixed table<VM.FlowKey, integer|integer[]>
---@field other integer[]
---@field nonString? integer[]
---@field allFields? { fields: integer[], other: integer[] }

---@type table<table, VM.FieldWriteIndex|false>
local indexes = ls.util.weakKTable()

---@param ast LuaParser.Ast
---@param history VM.FieldWrite[]|VM.FlowReadWrite[]
---@return VM.FieldWriteIndex
local function build(ast, history)
    ---@type VM.FieldWriteIndex
    local index = { fixed = {}, other = {} }
    for i, entry in ipairs(history) do
        local write = entry.write or entry
        local key
        if not write.effect and ast.kind[write.target] ~= 'read' and ast.kind[write.target] ~= 'name' then
            key = ls.vm.getFixedFieldKey(ast, write.receiver or ast.first[write.target])
        end
        if key ~= nil then
            if type(key) ~= 'string' then
                local nonString = index.nonString or {}
                nonString[#nonString+1] = i
                index.nonString = nonString
            end
            local positions = index.fixed[key]
            if not positions then
                index.fixed[key] = i
            elseif type(positions) == 'number' then
                index.fixed[key] = { positions, i }
            else
                positions[#positions+1] = i
            end
        else
            index.other[#index.other+1] = i
        end
    end
    return index
end

---@class VM.CachedFieldReceivers
---@field count integer
---@field byTable table<table, integer[]>

---@type table<table, table<integer[], VM.CachedFieldReceivers>>
local receivers = ls.util.weakKTable()

---@param ast LuaParser.Ast
---@param history VM.FieldWrite[]|VM.FlowReadWrite[]
---@param positions integer[]
---@param limit integer
---@param values table<integer, VM.Value?>
---@param base table
---@return integer[]?
local function sameReceiver(ast, history, positions, limit, values, base)
    local groups = receivers[values]
    if not groups then
        groups = ls.util.weakKTable()
        receivers[values] = groups
    end
    local group = groups[positions]
    if not group then
        group = { count = 0, byTable = {} }
        groups[positions] = group
    end
    local first = group.count + 1
    for i = first, #positions do
        local position = positions[i]
        if position > limit then break end
        local entry = history[position]
        local write = entry.write or entry
        local receiver = write.receiver or ast.first[write.target]
        local value = values[receiver]
        if write.receiverSite or ast.kind[receiver] ~= 'field' or type(value) ~= 'table' or getmetatable(value) ~= nil then break end
        local matches = group.byTable[value] or {}
        matches[#matches+1] = position
        group.byTable[value] = matches
        group.count = i
    end
    if group.count == 0 then return nil end
    local matches = group.byTable[base] or {}
    local nextPosition = positions[group.count+1]
    if not nextPosition or nextPosition > limit then return matches end
    local subset = table.move(matches, 1, #matches, 1, {})
    for i = group.count + 1, #positions do
        if positions[i] > limit then break end
        subset[#subset+1] = positions[i]
    end
    return subset
end

---@param ast LuaParser.Ast
---@param history VM.FieldWrite[]|VM.FlowReadWrite[]
---@param index VM.FieldWriteIndex
---@return integer[] fields
---@return integer[] other
local function receiverPositions(ast, history, index)
    local all = index.allFields
    if not all then
        all = { fields = {}, other = {} }
        for i, entry in ipairs(history) do
            local write = entry.write or entry
            local receiver = write.receiver or ast.first[write.target]
            local kind = ast.kind[write.target]
            local field = not write.effect and not write.receiverSite and kind ~= 'read' and kind ~= 'name'
                      and ast.kind[receiver] == 'field'
            local list = field and all.fields or all.other
            list[#list+1] = i
        end
        index.allFields = all
    end
    return all.fields, all.other
end

--- 在复用的写入序列中按读点上限合并同名写入和无法静态排除的写入。
---@generic T
---@param ast LuaParser.Ast
---@param writes T[]
---@param key? VM.Value
---@param values? table<integer, VM.Value?>
---@param base table
---@param numeric boolean
---@return T[]
local function selectWrites(ast, writes, key, values, base, numeric)
    local typed = type(key) == 'table'
    if #writes < 32 or typed and not numeric or key == nil and not values then return writes end
    if type(key) ~= 'string' and next(ast.numberSuffixes) then return writes end
    local history = rawget(writes, 'history') or writes
    local index = indexes[history]
    if not index then
        if index == nil then
            indexes[history] = false
            return writes
        end
        index = build(ast, history)
        indexes[history] = index
    end
    local limit = #writes
    local positions = typed and index.nonString or index.fixed[key]
    local other = index.other
    if key == nil then
        positions, other = receiverPositions(ast, history, index)
    end
    local fixed
    if type(positions) == 'number' then
        if not other[1] then
            if positions > limit then return {} end
            return { history[positions] }
        end
        fixed = { positions }
    elseif not typed and positions and #positions >= 32 and values then
        fixed = sameReceiver(ast, history, positions, limit, values, base) or positions
    else
        fixed = positions
    end
    if #other + (fixed and #fixed or 0) >= limit then return writes end
    local selected = {}
    local i, j = 1, 1
    while true do
        local a, b = fixed?[i], other[j]
        local nextIndex = a and (not b or a < b) and a or b
        if not nextIndex or nextIndex > limit then break end
        selected[#selected+1] = history[nextIndex]
        if nextIndex == a then i = i + 1 else j = j + 1 end
    end
    return selected
end

return selectWrites
