---@class Custom.Node
---@operator bor(Custom.Node): Custom.Node
---@operator band(Custom.Node): Custom.Node
---@operator sub(Custom.Node): Custom.Node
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
---@class Custom.Context
---@field vm? VM
---@field uri? Uri
---@field callUri? Uri
---@field seen? Custom.AliasVisits
---@field incompleteFields? boolean
---@field previous? Custom.Context

---@type table<thread, Custom.Context?>
local activeContexts = setmetatable({}, { __mode = 'k' })
local contextGuard = {
    __close = function (context)
        activeContexts[coroutine.running()] = context.previous
        context.previous = nil
    end,
}

---@type table<Custom.Node, Custom.Context?>
local standaloneContexts = setmetatable({}, { __mode = 'k' })

---@param node Custom.Node
---@return Custom.Context?
local function contextOf(node)
    return activeContexts[coroutine.running()] or standaloneContexts[node]
end

---@param value VM.Value?
---@param context? Custom.Context
---@return Custom.Node
local function wrap(value, context)
    local node = setmetatable({}, CustomNode)
    if context and getmetatable(context) ~= contextGuard then
        standaloneContexts[node] = context
    end
    if value == nil then
        value = nilValue
    end
    customValues[node] = value
    return node
end

--- 将 VM 值包装为扩展回调可操作的节点。
---@param value VM.Value?
---@param seen? Custom.AliasVisits
---@param vm? VM
---@return Custom.Node
function ls.vm.wrapCustomNode(value, seen, vm)
    if not seen and not vm then return wrap(value) end
    return wrap(value, { seen = seen, vm = vm })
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

---@async
---@param node Custom.Node
---@return VM.Value?
---@return boolean
local function resolve(node)
    if not ls.vm.isCustomNode(node) then return nil, false end
    local value, complete = ls.vm.unwrapCustomNode(node)
    if not complete then return nil, false end
    return ls.vm.expandAliases(value, contextOf(node)?.seen)
end

--- 取得展开别名后的值类型，未完成求值时返回空值。
---@async
---@param self Custom.Node
---@return string?
function customMethods.valueType(self)
    local value, complete = resolve(self)
    if not complete then return nil end
    return ls.vm.valueType(value)
end

--- 读取节点表示的字面量。
---@async
---@param self Custom.Node
---@return string|number|boolean|nil
function customMethods.literal(self)
    local value, complete = resolve(self)
    if complete and (type(value) == 'string' or type(value) == 'number' or type(value) == 'boolean') then
        ---@cast value string|number|boolean
        return value
    end
    return nil
end

---@param member? VM.Value
---@return boolean
local function definiteMember(member)
    if ls.vm.isNilMember(member) or ls.vm.isSpeculative(member) then return false end
    local kind = ls.vm.asType(member)?.type
    return kind ~= 'any' and kind ~= 'unknown' and kind ~= 'never' and kind ~= 'nil'
end

---@async
---@param value? VM.Value
---@return boolean
local function definiteSlot(value)
    local expanded, complete = ls.vm.expandAliases(value)
    if not complete then return false end
    local union = ls.vm.asUnion(expanded)
    if not union then return definiteMember(expanded) end
    for _, member in union:each() do
        if not definiteMember(member) then return false end
    end
    return union.n > 0
end

---@async
---@param source? VM.Type
---@return VM.ValuePack?
local function sequenceSlots(source)
    if not source or source.tuple then return source?.tuple end
    if ls.vm.isSpeculative(source) then return nil end
    if source.array or source.classes or source.fallback or source.metatable then return nil end
    local index = source.indexer
    if index then
        if index[1] ~= 1 or source.indexerOptional or not definiteSlot(index[2]) then return nil end
        return { index[2], n = 1 }
    end
    local fields = source.indexers
    if not fields or #fields == 0 then return nil end
    local slots = { n = #fields }
    for _, field in ipairs(fields) do
        local key = field.key
        if type(key) ~= 'number' or key < 1 or key > slots.n or not math.tointeger(key)
        or slots[key] ~= nil or field.optional or field.ambiguous or not definiteSlot(field.value) then
            return nil
        end
        slots[key] = field.value
    end
    return slots
end

--- 读取固定序列的槽位数，元组保留显式空值。
---@async
---@param self Custom.Node
---@return integer?
function customMethods.len(self)
    local value, complete = resolve(self)
    if not complete then return nil end
    local tuple = sequenceSlots(ls.vm.asType(value))
    if tuple and not tuple.variadic then return tuple.n end
    return nil
end

---@async
---@param value? VM.Value
---@param first integer
---@param last integer
---@return VM.Type?
local function sliceTuple(value, first, last)
    local source = ls.vm.asType(value)
    local tuple = sequenceSlots(source)
    if not tuple then return nil end
    local n = tuple.n
    if tuple.variadic then
        if first < 0 or last < -1 or last >= n then return nil end
        if last == -1 then
            first = math.min(first, n)
            last = n
        end
    else
        if first < 0 then first = n + first + 1 end
        if last < 0 then last = n + last + 1 end
        last = math.min(last, n)
    end
    first = math.max(first, 1)
    if first == 1 and last == n then
        if source?.tuple then return source end
        return ls.vm.createTuple(tuple)
    end
    if first > last then return ls.vm.createTuple { n = 0 } end
    local slots = table.move(tuple, first, last, 1, {
        n = last - first + 1,
        variadic = last == n and tuple.variadic or nil,
    })
    if tuple.parameters then
        slots.parameters = table.move(tuple.parameters, first, last, 1, {})
        slots.parameterUri = tuple.parameterUri
    end
    return ls.vm.createTuple(slots)
end

--- 按 Lua 的首尾闭区间截取元组，保留形参信息，无法确定范围时返回空值。
---@async
---@param self Custom.Node
---@param first integer
---@param last? integer
---@return Custom.Node?
function customMethods.slice(self, first, last)
    first = math.tointeger(first)
    last = last == nil and -1 or math.tointeger(last)
    if not first or not last then return nil end
    local context = contextOf(self)
    local value, complete = resolve(self)
    if not complete then return wrap(incomplete, context) end
    local union = ls.vm.asUnion(value)
    if not union then
        local result = sliceTuple(value, first, last)
        return result and wrap(result, context)
    end
    local result = ls.vm.createUnion()
    for _, member in union:each() do
        local part = sliceTuple(member, first, last)
        if not part then return nil end
        result:add(part)
    end
    return wrap(result:result(), context)
end

--- 按普通字段读取规则取得字段或下标的类型。
---@async
---@param self Custom.Node
---@param key string|integer|Custom.Node
---@return Custom.Node?
---@return 'missing'|'unknown'|nil status
function customMethods.get(self, key)
    local context = contextOf(self)
    if not context or not context.vm then return nil, 'unknown' end
    local vm = context.vm
    local base, complete = resolve(self)
    if not complete then return nil, 'unknown' end
    if ls.vm.isCustomNode(key) then
        ---@cast key Custom.Node
        key = customMethods.literal(key)
    end
    if type(key) ~= 'string' and (type(key) ~= 'number' or not math.tointeger(key)) then
        return nil, 'unknown'
    end
    local value, ready, status = ls.vm.evaluateTypeField(vm, base, key, context.uri)
    if status == 'missing' then
        local abstract = ls.vm.asType(base)
        if abstract and abstract.type == 'table' and not abstract.classes
        and not abstract.fields and not abstract.array and not abstract.tuple
        and not abstract.indexer and not abstract.indexers then
            return nil, 'unknown'
        end
        return nil, 'missing'
    end
    if not ready or status ~= 'found' then return nil, 'unknown' end
    return wrap(value, context)
end

--- 取得字段回退前的原始类型。
---@async
---@param self Custom.Node
---@return Custom.Node?
function customMethods.raw(self)
    local value, complete = resolve(self)
    if not complete then return nil end
    local context = contextOf(self)
    local union = ls.vm.asUnion(value)
    if not union then return wrap(ls.vm.asType(value)?.original or value, context) end
    local originals = ls.vm.createUnion()
    for _, branch in union:each() do
        originals:add(ls.vm.asType(branch)?.original or branch)
    end
    return wrap(originals:result(), context)
end

--- 为当前类型构造带有字段回退的副本。
---@async
---@param self Custom.Node
---@param base? Custom.Node
---@param meta? Custom.Node
---@return Custom.Node?
function customMethods.fallback(self, base, meta)
    local value, complete = resolve(self)
    if not complete then return nil end
    if base == nil or type(value) ~= 'table' then return self end
    local original = ls.vm.asType(value)
    if original and not original.classes and original.type ~= 'table' then return self end
    local context = contextOf(self)
    if not context or not context.vm then return nil end
    local vm = context.vm
    local parent, resolved = resolve(base)
    if not resolved then return nil end
    local uri = context.callUri or context.uri
    if not uri then return nil end
    local metatable
    if meta then
        local mt, ready = resolve(meta)
        if not ready then return nil end
        if mt == nil then
            metatable = false
            parent = nil
        else
            metatable = ls.vm.asType(mt) or ls.vm.asUnion(mt)
        end
    end
    local result = ls.vm.createFallback(vm, uri, value, parent, metatable)
    return result and wrap(result, context)
end

--- 取得显式附着的元表，未知时不提供节点。
---@async
---@param self Custom.Node
---@return Custom.Node?
function customMethods.metatable(self)
    local value, complete = resolve(self)
    if not complete then return nil end
    local mt = ls.vm.asType(value)?.metatable
    if mt == nil then return nil end
    return wrap(mt or nil, contextOf(self))
end

--- 转发函数签名，可替换返回类型和省略接收者。
---@async
---@param self Custom.Node
---@param options? { omitReceiver?: boolean, returns: Custom.Node[] }
---@return Custom.Node?
function customMethods.signature(self, options)
    local source, complete = resolve(self)
    if not complete or not source or not ls.vm.isFunctionSignature(source) then return nil end
    local context = contextOf(self)
    if not options then return wrap(source, context) end
    local vm = context?.vm
    if not vm or type(options) ~= 'table' or type(options.returns) ~= 'table' then return nil end
    local returns = {}
    for index, slot in ipairs(options.returns) do
        if not ls.vm.isCustomNode(slot) then return nil end
        local value, ready = ls.vm.unwrapCustomNode(slot)
        if not ready then return nil end
        returns[index] = { type = ls.vm.valueType(value), value = value }
    end
    if ls.vm.isSignature(source) then
        return wrap(ls.vm.forwardSignature(vm, source, returns, options.omitReceiver), context)
    end
    local overloads = source.signatures
    if not overloads then return nil end
    local signatures = {}
    for index, signature in ipairs(overloads) do
        signatures[index] = ls.vm.forwardSignature(vm, signature, returns, options.omitReceiver)
    end
    return wrap(ls.vm.createOverloadSet(signatures), context)
end

---@async
---@param vm? VM
---@param signature VM.Signature
---@return VM.Type
local function parameterTuple(vm, signature)
    return ls.vm.createTuple(ls.vm.signatureParameterPack(vm, signature))
end

--- 提取包含隐式接收者的形参元组，展开时保留形参名、可选性和变参。
---@async
---@param self Custom.Node
---@return Custom.Node?
function customMethods.parameters(self)
    local source, complete = resolve(self)
    if not complete then return wrap(incomplete, contextOf(self)) end
    local context = contextOf(self)
    if ls.vm.isSignature(source) then
        return wrap(parameterTuple(context?.vm, source), context)
    end
    if not ls.vm.isOverloadSet(source) or not source.signatures then return nil end
    local union = ls.vm.createUnion()
    for _, signature in ipairs(source.signatures) do
        union:add(parameterTuple(context?.vm, signature))
    end
    return wrap(union:result(), context)
end

--- 以节点为元素构造数组，不对联合分配。
---@async
---@param node Custom.Node
---@return Custom.Node
function ls.vm.customArray(node)
    local context = contextOf(node)
    local value, complete = resolve(node)
    if not complete then
        return wrap(incomplete, context)
    end
    return wrap(ls.vm.createArray(value), context)
end

--- 逐成员映射联合；非联合只映射一次。
---@async
---@param self Custom.Node
---@param callback fun(node: Custom.Node): Custom.Node
---@return Custom.Node
function customMethods.every(self, callback)
    local context = contextOf(self)
    local value, complete = resolve(self)
    if not complete then
        return wrap(incomplete, context)
    end
    local source = ls.vm.asUnion(value) or { value, n = 1 }
    local result = ls.vm.createUnion()
    for index = 1, source.n do
        local node = callback(wrap(source[index], context))
        local mapped, resolved = resolve(node)
        if not resolved then
            return wrap(incomplete, context)
        end
        result:add(mapped)
    end
    return wrap(result:result(), context)
end

--- 标记此节点的每个类型成员为推测。
---@param self Custom.Node
---@return Custom.Node
function customMethods.maybe(self)
    local value, complete = ls.vm.unwrapCustomNode(self)
    if not complete then return self end
    return wrap(ls.vm.speculate(value), contextOf(self))
end

--- 将整个节点作为数组元素。
---@async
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
---@async
---@param self Custom.Chain
---@return Custom.Chain
function chainMethods.every(self)
    local branches = {}
    for _, node in ipairs(chainBranches[self]) do
        local context = contextOf(node)
        local value, complete = resolve(node)
        if not complete then
            return newChain { wrap(incomplete, context) }
        end
        local union = ls.vm.asUnion(value)
        if union then
            for _, member in union:each() do
                branches[#branches+1] = wrap(member, context)
            end
        else
            branches[#branches+1] = wrap(value, context)
        end
    end
    return newChain(branches)
end

--- 将当前各分支分别构造成数组。
---@async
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

---@param entries? table<string, Custom.Node>
---@param context Custom.Context
---@return Custom.Node?
local function buildTable(entries, context)
    if entries ~= nil and type(entries) ~= 'table' then
        return nil
    end
    local value = ls.vm.createRecord({})
    building[value] = {}
    local node = wrap(value, context)
    if not entries then return node end
    local keys = {}
    for key in pairs(entries) do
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

--- 从匿名记录构造自定义类型，按字段名固定顺序。
---@param entries? table<string, Custom.Node>
---@param seen? table
---@param vm VM
---@return Custom.Node?
function ls.vm.customTable(entries, seen, vm)
    return buildTable(entries, { seen = seen, vm = vm })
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
        freeze(abstract?.metatable)
        for _, field in ipairs(abstract?.fields or {}) do freeze(field.value) end
        local slots = abstract?.array or abstract?.tuple or ls.vm.asUnion(current)
        if slots then
            for index = 1, slots.n do freeze(slots[index]) end
        end
    end
    freeze(value)
    return value, true
end

--- 枚举已解析的具名字段，保留声明来源。
---@async
---@param self Custom.Node
---@return fun(): Custom.Field?
function customMethods.fields(self)
    local context = contextOf(self)
    local vm = context?.vm
    local value, complete = resolve(self)
    local fields = vm and complete and ls.vm.getNamedRecordFields(vm, value, context?.seen)
    if not fields then
        if context then context.incompleteFields = true end
        return function () end
    end
    local index = 0
    return function ()
        index = index + 1
        local field = fields[index]
        if field then return wrapField(field) end
    end
end

---@param handle Custom.Field
---@param attribute 'optional'|'readonly'
---@param enabled? boolean
---@return Custom.Field?
local function copyField(handle, attribute, enabled)
    local field = fieldValues[handle]
    if not field then return nil end
    local copy = ls.util.tableMerge({}, field)
    copy[attribute] = enabled
    return wrapField(copy)
end

--- 生成可选字段，保留其余属性。
---@param self Custom.Field
---@return Custom.Field?
function fieldMethods.optional(self)
    return copyField(self, 'optional', true)
end

--- 生成必填字段，保留其余属性。
---@param self Custom.Field
---@return Custom.Field?
function fieldMethods.required(self)
    return copyField(self, 'optional')
end

--- 生成只读字段，保留其余属性。
---@param self Custom.Field
---@return Custom.Field?
function fieldMethods.readonly(self)
    return copyField(self, 'readonly', true)
end

--- 判断字段名是否属于给定的键类型。
---@async
---@param self Custom.Field
---@param key Custom.Node
---@return boolean
function fieldMethods.matchesKey(self, key)
    local field = fieldValues[self]
    local expected, complete = resolve(key)
    if not field or not complete then return false end
    return ls.vm.isSubtype(field.name, expected) == true
end

---@async
---@param node Custom.Node
---@param callback fun(field: Custom.Field): Custom.Field
---@return Custom.Node
local function mapFields(node, callback)
    local context = contextOf(node)
    local value, complete = resolve(node)
    if not complete then
        return wrap(incomplete, context)
    end
    local abstract = ls.vm.asType(value)
    local kind = ls.vm.valueType(value)
    if not ls.vm.asUnion(value) and not abstract?.classes
    and kind ~= 'table' and kind ~= 'any' and kind ~= 'unknown' and kind ~= 'truly' then
        return node
    end
    local vm = context?.vm
    local fields = vm and ls.vm.getNamedRecordFields(vm, value, context?.seen)
    if not fields then
        return wrap(incomplete, context)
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
    return wrap(ls.vm.createRecord(mapped), context)
end

--- 变换各分支的具名字段，不能完整枚举时保持未完成。
---@async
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
    local context = contextOf(branches[1])
    local result = ls.vm.createUnion()
    for _, node in ipairs(branches) do
        local value, complete = ls.vm.unwrapCustomNode(node)
        if not complete then
            return wrap(incomplete, context)
        end
        result:add(value)
    end
    return wrap(result:result(), context)
end

--- 进入当前协程的别名求值，返回的上下文须用 <close> 恢复上一层。
---@param context Custom.Context
---@return table
---@return fun(value: VM.Value?): Custom.Node
---@return Custom.Context guard
function ls.vm.customTypeInputs(context)
    local thread = coroutine.running()
    context.previous = activeContexts[thread]
    activeContexts[thread] = setmetatable(context, contextGuard)
    return {
        value = function (literal)
            local kind = type(literal)
            if kind == 'string' or kind == 'number' or kind == 'boolean' or kind == 'nil' then
                return wrap(literal)
            end
            return nil
        end,
        tuple = function (nodes)
            if type(nodes) ~= 'table' then return nil end
            local values = { n = #nodes }
            for index, item in ipairs(nodes) do
                if not ls.vm.isCustomNode(item) then return nil end
                local value, complete = ls.vm.unwrapCustomNode(item)
                if not complete then return nil end
                values[index] = value
            end
            return wrap(ls.vm.createTuple(values))
        end,
        table = function (entries)
            return buildTable(entries, context)
        end,
        field = ls.vm.customField,
        record = function (entries)
            if type(entries) ~= 'table' then return nil end
            local fields, names = {}, {}
            for _, handle in ipairs(entries) do
                local field = fieldValues[handle]
                if not field or names[field.name] then return nil end
                names[field.name] = true
                fields[#fields+1] = field
            end
            return wrap(ls.vm.createRecord(fields))
        end,
        literal = customMethods.literal,
        member = function (base, key) ---@async
            if ls.vm.isCustomNode(key) then key = customMethods.literal(key) end
            if type(key) ~= 'string' or not ls.vm.isCustomNode(base) then return nil end
            return customMethods.get(base, key)
        end,
        signature = customMethods.signature,
        array = customMethods.array,
        fallback = customMethods.fallback,
        metatable = customMethods.metatable,
        raw = customMethods.raw,
        fields = customMethods.fields,
        optional = fieldMethods.optional,
        required = fieldMethods.required,
        readonly = fieldMethods.readonly,
        matchesKey = fieldMethods.matchesKey,
    }, wrap, context
end

--- 合并两个扩展节点，保留 VM 的联合语义。
---@param self Custom.Node
---@param other Custom.Node
---@return Custom.Node
function CustomNode:__bor(other)
    local left, leftComplete = ls.vm.unwrapCustomNode(self)
    local right, rightComplete = ls.vm.unwrapCustomNode(other)
    local context = contextOf(self) or contextOf(other)
    if not leftComplete or not rightComplete then
        return wrap(incomplete, context)
    end
    local members = ls.vm.createUnion()
    members:add(left)
    members:add(right)
    return wrap(members:result(), context)
end

--- 按 VM 注解规则求交集。
---@async
---@param self Custom.Node
---@param other Custom.Node
---@return Custom.Node
function CustomNode:__band(other)
    local left, leftComplete = ls.vm.unwrapCustomNode(self)
    local right, rightComplete = ls.vm.unwrapCustomNode(other)
    local context = contextOf(self) or contextOf(other)
    if not leftComplete or not rightComplete then
        return wrap(incomplete, context)
    end
    local value, complete = ls.vm.intersectTypes(left, right, context?.seen)
    if not complete then
        return wrap(incomplete, context)
    end
    return wrap(value, context)
end

--- 按 VM 注解规则求差集。
---@async
---@param self Custom.Node
---@param other Custom.Node
---@return Custom.Node
function CustomNode:__sub(other)
    local left, leftComplete = ls.vm.unwrapCustomNode(self)
    local right, rightComplete = ls.vm.unwrapCustomNode(other)
    local context = contextOf(self) or contextOf(other)
    if not leftComplete or not rightComplete then
        return wrap(incomplete, context)
    end
    return wrap(ls.vm.subtractTypes(left, right), context)
end
