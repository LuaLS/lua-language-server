local origin = {}
local maybeNil = ls.vm.createType('nil')
maybeNil[origin] = true

--- 判断成员是否仅由推测得到。
---@param value? VM.Value
---@return boolean
function ls.vm.isSpeculative(value)
    return type(value) == 'table' and rawget(value, origin) ~= nil
end

--- 还原单个推测成员表示的值，保留 nil 和 false。
---@param value? VM.Value
---@return VM.Value?
function ls.vm.speculativeBase(value)
    if value == maybeNil then return nil end
    if type(value) == 'table' then
        local base = rawget(value, origin)
        if base ~= nil then return base end
    end
    return value
end

--- 为每个成员附加推测标记，保留原有的声明和签名。
---@param value? VM.Value
---@return VM.Value
function ls.vm.speculate(value)
    if value == nil then return maybeNil end
    if ls.vm.isSpeculative(value) then return value end
    local members = ls.vm.asUnion(value)
    if members then
        local result = ls.vm.createUnion()
        for _, member in members:each() do
            result:add(ls.vm.speculate(member))
        end
        local inferred = result:result()
        if inferred == nil then return maybeNil end
        return inferred
    end
    local copy
    local abstract = ls.vm.asType(value)
    if abstract then
        if abstract.type == 'never' then return abstract end
        copy = ls.util.tableMerge(ls.vm.createType(abstract.type), abstract)
    elseif type(value) == 'table' and ls.vm.isFunctionSignature(value) then
        copy = ls.util.tableMerge({}, value)
    else
        copy = ls.vm.createType(ls.vm.valueType(value))
    end
    copy[origin] = value
    return copy
end

--- 只将可空联合中明确的空值改为推测空值，保留其他成员和原声明。
---@async
---@param value? VM.Value
---@return VM.Value? value
---@return boolean changed
function ls.vm.speculateNilMember(value)
    local expanded, complete = ls.vm.expandAliases(value)
    local union = complete and ls.vm.asUnion(expanded)
    if union and union.n > 1 then
        for index, member in union:each() do
            if member == nil then
                local members = ls.vm.createUnion()
                members:add(union)
                members[index] = maybeNil
                members.speculative = true
                return members, true
            end
        end
    end
    return value, false
end

--- 判断已知的空值或推测空值。
---@param value? VM.Value
---@return boolean
function ls.vm.isNilMember(value)
    return value == nil or value == maybeNil
end

---@param value? VM.Value
---@param target? VM.Value
---@return boolean
local function contains(value, target)
    if value == target then return true end
    local union = ls.vm.asUnion(value)
    if union then
        for _, member in union:each() do
            if member == target then return true end
        end
    end
    return false
end

--- 普通成员访问和调用沿用联合中已知的非空类型。
---@async
---@param value? VM.Value
---@return VM.Value?
function ls.vm.accessValue(value)
    local members = ls.vm.asUnion(value)
    if not members?.speculative then return value end
    if members.n == 2 then
        if members[1] == maybeNil then return members[2] end
        if members[2] == maybeNil then return members[1] end
    elseif contains(members, maybeNil) then
        local present = ls.vm.splitNil(members)
        return present
    end
    return value
end

--- 在声明保留推测空值时，合并读点可达的明确空值写入。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param graph VM.Graph
---@param read integer
---@param declaration integer
---@param declared? VM.Value
---@param sources integer[]
---@return VM.Value?
function ls.vm.confirmNilWrites(context, uri, graph, read, declaration, declared, sources)
    if not graph.reassignedLocals[declaration] then return declared end
    local expanded, complete = ls.vm.expandAliases(declared)
    if not complete or not contains(expanded, maybeNil) then return declared end
    local facts = graph.flowReads[read]?.sourceFacts
    for _, source in ipairs(sources) do
        if source ~= declaration and not ls.vm.isNonNilFact(facts?[source]) then
            local value, known = ls.vm.evaluateLocalSource(context, uri, graph, source)
            if known then
                local written, ready = ls.vm.expandAliases(value)
                if ready and contains(written, nil) then
                    local members = ls.vm.createUnion()
                    members:add(expanded)
                    members:add(nil)
                    return members:result()
                end
            end
        end
    end
    return declared
end

--- 为推测调用的各个返回位置保留推测性质。
---@param pack VM.ValuePack
---@return VM.ValuePack
function ls.vm.speculatePack(pack)
    local result = ls.util.tableMerge({}, pack)
    result.speculative = true
    for i = 1, pack.n do
        result[i] = ls.vm.speculate(pack[i])
    end
    local alternatives = pack.alternatives
    if alternatives then
        result.alternatives = {}
        for i, alternative in ipairs(alternatives) do
            result.alternatives[i] = ls.vm.speculatePack(alternative)
        end
    end
    return result
end
