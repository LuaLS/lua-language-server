---@class VM.Union
---@field n integer
---@field literals? table<string|number, true>
---@field [integer] VM.Value?
local M = Class 'VM.Union'

--- 初始化空联合。
function M:__init()
    self.n = 0
end

--- 创建用于收集成员的联合。
---@return VM.Union
function ls.vm.createUnion()
    return New 'VM.Union' ()
end

--- 取得联合对象；其他值返回 nil。
---@param value? VM.Value
---@return VM.Union?
function ls.vm.asUnion(value)
    if getmetatable(value) == M then
        ---@cast value VM.Union
        return value
    end
end

---@param union VM.Union
---@param index integer
---@return integer? index
---@return VM.Value? value
local function nextMember(union, index)
    index = index + 1
    if index <= union.n then
        return index, union[index]
    end
end

--- 按顺序迭代成员，以索引区分 nil 成员和结束。
---@return fun(union: VM.Union, index: integer): (integer?, VM.Value?)
---@return VM.Union
---@return integer
function M:each()
    return nextMember, self, 0
end

--- 添加成员，展平联合并去重。
---@param value? VM.Value
function M:add(value)
    local union = ls.vm.asUnion(value)
    if union then
        if self.n == 0 then
            table.move(union, 1, union.n, 1, self)
            self.n = union.n
        elseif union ~= self then
            for _, member in union:each() do
                self:add(member)
            end
        end
        return
    end
    local isNever = ls.vm.asType(value)?.type == 'never'
    if isNever and self.n > 0 then
        return
    end
    if not isNever and self.n == 1 and ls.vm.asType(self[1])?.type == 'never' then
        self[1] = value
        return
    end
    if self.n >= 16 and (type(value) == 'string' or type(value) == 'number' and value == value) then
        local literals = self.literals
        if not literals then
            literals = {}
            for index = 1, self.n do
                local member = self[index]
                if type(member) == 'string' or type(member) == 'number' and member == member then
                    literals[member] = true
                end
            end
            self.literals = literals
        end
        if literals[value] then return end
        literals[value] = true
    else
        for index, member in self:each() do
            if ls.vm.sameTypeMember(member, value) then
                self[index] = ls.vm.mergeEqualFieldSources(member, value)
                return
            end
        end
    end
    self.n = self.n + 1
    self[self.n] = value
end

--- 构造假值联合。
---@return VM.Union
function ls.vm.falsyValue()
    local union = ls.vm.createUnion()
    union:add(false)
    union:add(nil)
    return union
end

--- 取构造结果；单成员联合直接返回成员。
---@return VM.Value?
function M:result()
    if self.n == 1 then
        return self[1]
    end
    return self
end

--- 分离可能的 nil 与非 nil 成员。
---@param value? VM.Value
---@return VM.Value? nonNil
---@return boolean hasValue
---@return boolean hasNil
---@return boolean complete
function ls.vm.splitNil(value)
    local expanded, complete = ls.vm.expandAliases(value)
    if not complete then
        return nil, false, false, false
    end
    local union = ls.vm.asUnion(expanded)
    if not union then
        if expanded == nil then
            return ls.vm.createUnion(), false, true, true
        end
        return expanded, true, ls.vm.asType(expanded)?.type == 'any', true
    end
    local result = ls.vm.createUnion()
    local hasNil = false
    for index = 1, union.n do
        local member = union[index]
        if member == nil then
            hasNil = true
        else
            if ls.vm.asType(member)?.type == 'any' then
                hasNil = true
            end
            result.n = result.n + 1
            result[result.n] = member
        end
    end
    return result:result(), result.n > 0, hasNil, true
end

---@class Custom.Node
local customMethods = {}
local CustomNode = {
    __index = customMethods,
    __metatable = 'Custom.Node',
}

local incomplete = {}
local nilValue = {}

---@type table<Custom.Node, VM.Value?>
local customValues = setmetatable({}, { __mode = 'k' })
---@alias Custom.AliasVisits table<Uri, table<integer, true?>>
---@type table<Custom.Node, Custom.AliasVisits>
local customAliasVisits = setmetatable({}, { __mode = 'k' })
---@type table<Custom.AliasVisits, VM>
local customVMs = setmetatable({}, { __mode = 'k' })

--- 将 VM 值包装为扩展回调可操作的节点。
---@param value VM.Value?
---@param seen? Custom.AliasVisits
---@param vm? VM
---@return Custom.Node
function ls.vm.wrapCustomNode(value, seen, vm)
    local node = setmetatable({}, CustomNode)
    customAliasVisits[node] = seen
    if seen and vm then
        customVMs[seen] = vm
    end
    if value == nil then
        value = nilValue
    end
    customValues[node] = value
    return node
end

--- 判断值是否为扩展节点。
---@param value any
---@return boolean
function ls.vm.isCustomNode(value)
    return customValues[value] ~= nil
end

--- 将扩展节点还原为 VM 值，并区分未完成和显式 nil。
---@param node Custom.Node
---@return VM.Value? value
---@return boolean complete
function ls.vm.unwrapCustomNode(node)
    local value = customValues[node]
    assert(value ~= nil)
    if value == incomplete then
        return nil, false
    end
    if value == nilValue then
        return nil, true
    end
    return value, true
end

--- 以节点为元素构造数组，不对联合分配。
---@param node Custom.Node
---@return Custom.Node
function ls.vm.customArray(node)
    local value, complete = ls.vm.unwrapCustomNode(node)
    local seen = customAliasVisits[node]
    if complete then
        value, complete = ls.vm.expandAliases(value, seen)
    end
    if not complete then
        return ls.vm.wrapCustomNode(incomplete, seen)
    end
    return ls.vm.wrapCustomNode(ls.vm.createArray(value), seen)
end

--- 逐成员映射联合；非联合只映射一次。
---@param self Custom.Node
---@param callback fun(node: Custom.Node): Custom.Node
---@return Custom.Node
function customMethods.every(self, callback)
    local value, complete = ls.vm.unwrapCustomNode(self)
    local seen = customAliasVisits[self]
    if complete then
        value, complete = ls.vm.expandAliases(value, seen)
    end
    if not complete then
        return ls.vm.wrapCustomNode(incomplete, seen)
    end
    local source = ls.vm.asUnion(value) or { value, n = 1 }
    local result = ls.vm.createUnion()
    for index = 1, source.n do
        local node = callback(ls.vm.wrapCustomNode(source[index], seen))
        local mapped, resolved = ls.vm.unwrapCustomNode(node)
        if resolved then
            mapped, resolved = ls.vm.expandAliases(mapped, seen)
        end
        if not resolved then
            return ls.vm.wrapCustomNode(incomplete, seen)
        end
        result:add(mapped)
    end
    return ls.vm.wrapCustomNode(result:result(), seen)
end

--- 将整个节点作为数组元素。
---@param self Custom.Node
---@return Custom.Node
function customMethods.array(self)
    return ls.vm.customArray(self)
end

---@class Custom.Chain
local chainMethods = {}
local chainMeta = { __index = chainMethods, __metatable = 'Custom.Chain' }
---@type table<Custom.Chain, Custom.Node[]>
local chainBranches = setmetatable({}, { __mode = 'k' })

---@param branches Custom.Node[]
---@return Custom.Chain
local function newChain(branches)
    local chain = setmetatable({}, chainMeta)
    chainBranches[chain] = branches
    return chain
end

--- 开启独立的变换链。
---@param self Custom.Node
---@return Custom.Chain
function customMethods.chain(self)
    return newChain { self }
end

--- 展开各分支的联合，不拆交集。
---@param self Custom.Chain
---@return Custom.Chain
function chainMethods.every(self)
    local branches = {}
    for _, node in ipairs(chainBranches[self]) do
        local seen = customAliasVisits[node]
        local value, complete = ls.vm.unwrapCustomNode(node)
        if complete then
            value, complete = ls.vm.expandAliases(value, seen)
        end
        if not complete then
            return newChain { ls.vm.wrapCustomNode(incomplete, seen) }
        end
        local union = ls.vm.asUnion(value)
        if union then
            for _, member in union:each() do
                branches[#branches+1] = ls.vm.wrapCustomNode(member, seen)
            end
        else
            branches[#branches+1] = ls.vm.wrapCustomNode(value, seen)
        end
    end
    return newChain(branches)
end

--- 将当前各分支分别构造成数组。
---@param self Custom.Chain
---@return Custom.Chain
function chainMethods.array(self)
    local branches = {}
    for index, node in ipairs(chainBranches[self]) do
        branches[index] = ls.vm.customArray(node)
    end
    return newChain(branches)
end

---@class Custom.Field
local fieldMethods = {}
local fieldMeta = { __index = fieldMethods, __metatable = 'Custom.Field' }
---@type table<Custom.Field, VM.RecordField>
local fieldValues = setmetatable({}, { __mode = 'k' })

---@param field VM.RecordField
---@return Custom.Field
local function wrapField(field)
    local handle = setmetatable({}, fieldMeta)
    fieldValues[handle] = field
    return handle
end

local building = setmetatable({}, { __mode = 'k' })

--- 创建匿名字段句柄，字段值可以引用尚在构造的记录。
---@param name string
---@param node Custom.Node
---@return Custom.Field?
function ls.vm.customField(name, node)
    if type(name) ~= 'string' or not ls.vm.isCustomNode(node) then
        return nil
    end
    local value, complete = ls.vm.unwrapCustomNode(node)
    if not complete then return nil end
    return wrapField { name = name, value = value }
end

--- 查询字段句柄中的声明。
---@param handle Custom.Field
---@return VM.RecordField?
function ls.vm.customFieldValue(handle)
    return fieldValues[handle]
end

--- 为尚未提交的自建记录补充字段。
---@param self Custom.Node
---@param handle Custom.Field
---@return boolean
function customMethods.addField(self, handle)
    local value = customValues[self]
    local names = building[value]
    local field = fieldValues[handle]
    local fields = ls.vm.asType(value)?.fields
    if not names or not fields or not field or names[field.name] then
        return false
    end
    names[field.name] = true
    fields[#fields+1] = field
    return true
end

--- 从匿名记录构造自定义类型，按字段名固定顺序。
---@param entries? table<string, Custom.Node>
---@param seen? table
---@param vm VM
---@return Custom.Node?
function ls.vm.customTable(entries, seen, vm)
    if entries ~= nil and type(entries) ~= 'table' then
        return nil
    end
    local value = ls.vm.createRecord({})
    building[value] = {}
    local node = ls.vm.wrapCustomNode(value, seen, vm)
    local keys = {}
    for key in pairs(entries or {}) do
        if type(key) ~= 'string' then return nil end
        keys[#keys+1] = key
    end
    table.sort(keys)
    for _, name in ipairs(keys) do
        local field = ls.vm.customField(name, entries[name])
        if not field or not customMethods.addField(node, field) then
            return nil
        end
    end
    return node
end

--- 提交时冻结整张可达的匿名类型图，重复访问同一节点只处理一次。
---@param node Custom.Node
---@return VM.Value?
---@return boolean
function ls.vm.commitCustomNode(node)
    local value, complete = ls.vm.unwrapCustomNode(node)
    if not complete then return nil, false end
    local visited = {}
    local function freeze(current)
        if type(current) ~= 'table' or visited[current] then return end
        visited[current] = true
        building[current] = nil
        local abstract = ls.vm.asType(current)
        freeze(abstract?.original)
        freeze(abstract?.fallback)
        for _, field in ipairs(abstract?.fields or {}) do freeze(field.value) end
        local slots = abstract?.array or abstract?.tuple or ls.vm.asUnion(current)
        if slots then
            for index = 1, slots.n do freeze(slots[index]) end
        end
    end
    freeze(value)
    return value, true
end

--- 返回可选字段，不修改原字段。
---@param self Custom.Field
---@return Custom.Field
function fieldMethods.optional(self)
    local field = assert(fieldValues[self])
    return wrapField { name = field.name, value = field.value, optional = true, sources = field.sources }
end

---@param node Custom.Node
---@param callback fun(field: Custom.Field): Custom.Field
---@return Custom.Node
local function mapFields(node, callback)
    local seen = customAliasVisits[node]
    local value, complete = ls.vm.unwrapCustomNode(node)
    if complete then
        value, complete = ls.vm.expandAliases(value, seen)
    end
    if not complete then
        return ls.vm.wrapCustomNode(incomplete, seen)
    end
    local abstract = ls.vm.asType(value)
    local kind = ls.vm.valueType(value)
    if not ls.vm.asUnion(value) and not abstract?.classes
    and kind ~= 'table' and kind ~= 'any' and kind ~= 'unknown' and kind ~= 'truly' then
        return node
    end
    local vm = customVMs[seen]
    local fields = vm and ls.vm.getNamedRecordFields(vm, value, seen)
    if not fields then
        return ls.vm.wrapCustomNode(incomplete, seen)
    end
    if #fields == 0 then
        return node
    end
    local mapped = {}
    for index, field in ipairs(fields) do
        local replacement = assert(fieldValues[callback(wrapField(field))])
        assert(replacement.name == field.name)
        mapped[index] = replacement
    end
    return ls.vm.wrapCustomNode(ls.vm.createRecord(mapped), seen)
end

--- 变换各分支的具名字段，不能完整枚举时保持未完成。
---@param self Custom.Chain
---@param callback fun(field: Custom.Field): Custom.Field
---@return Custom.Chain
function chainMethods.eachField(self, callback)
    local branches = {}
    for index, node in ipairs(chainBranches[self]) do
        branches[index] = mapFields(node, callback)
    end
    return newChain(branches)
end

--- 结束变换链并合并分支。
---@param self Custom.Chain
---@return Custom.Node
function chainMethods.result(self)
    local branches = chainBranches[self]
    local seen = customAliasVisits[branches[1]]
    local result = ls.vm.createUnion()
    for _, node in ipairs(branches) do
        local value, complete = ls.vm.unwrapCustomNode(node)
        if not complete then
            return ls.vm.wrapCustomNode(incomplete, seen)
        end
        result:add(value)
    end
    return ls.vm.wrapCustomNode(result:result(), seen)
end

--- 合并两个扩展节点，保留 VM 的联合语义。
---@param other Custom.Node
---@return Custom.Node
function CustomNode:__bor(other)
    local left, leftComplete = ls.vm.unwrapCustomNode(self)
    local right, rightComplete = ls.vm.unwrapCustomNode(other)
    local seen = customAliasVisits[self] or customAliasVisits[other]
    if not leftComplete or not rightComplete then
        return ls.vm.wrapCustomNode(incomplete, seen)
    end
    local members = ls.vm.createUnion()
    members:add(left)
    members:add(right)
    return ls.vm.wrapCustomNode(members:result(), seen)
end

--- 按 VM 注解规则求交集。
---@param other Custom.Node
---@return Custom.Node
function CustomNode:__band(other)
    local left, leftComplete = ls.vm.unwrapCustomNode(self)
    local right, rightComplete = ls.vm.unwrapCustomNode(other)
    local seen = customAliasVisits[self] or customAliasVisits[other]
    if not leftComplete or not rightComplete then
        return ls.vm.wrapCustomNode(incomplete, seen)
    end
    local value, complete = ls.vm.intersectTypes(left, right, seen)
    if not complete then
        return ls.vm.wrapCustomNode(incomplete, seen)
    end
    return ls.vm.wrapCustomNode(value, seen)
end

--- 按 VM 注解规则求差集。
---@param other Custom.Node
---@return Custom.Node
function CustomNode:__sub(other)
    local left, leftComplete = ls.vm.unwrapCustomNode(self)
    local right, rightComplete = ls.vm.unwrapCustomNode(other)
    local seen = customAliasVisits[self] or customAliasVisits[other]
    if not leftComplete or not rightComplete then
        return ls.vm.wrapCustomNode(incomplete, seen)
    end
    return ls.vm.wrapCustomNode(ls.vm.subtractTypes(left, right), seen)
end
