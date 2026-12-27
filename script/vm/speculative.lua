local archive = require 'vm.declaration-archive'
local classField = require 'vm.class-field'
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
        if abstract.type == 'never' or abstract.type == 'any' then return abstract end
        copy = ls.util.tableMerge(ls.vm.createType(abstract.type), abstract)
    elseif type(value) == 'table' and ls.vm.isFunctionSignature(value) then
        copy = ls.util.tableMerge({}, value)
    else
        copy = ls.vm.createType(ls.vm.valueType(value))
    end
    copy[origin] = value
    return copy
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

---@alias VM.ReceiverMethods string|table<string, true>

local basicClasses = {}
for name in pairs(ls.vm.basicTypeNames()) do
    if ls.vm.isBasicType(name) and name ~= 'nil' then
        basicClasses['class:' .. name] = name
    end
end

---@async
---@param vm VM
---@param uri Uri
---@param receiver VM.Value
---@param method VM.ReceiverMethods
---@return boolean
local function providesMethods(vm, uri, receiver, method)
    if type(method) == 'string' then
        local field, complete = ls.vm.evaluateTypeField(vm, receiver, method, uri)
        return complete and ls.vm.isFunctionSignature(field)
    end
    for name in pairs(method) do
        if not providesMethods(vm, uri, receiver, name) then return false end
    end
    return true
end

---@class VM
---@field receiverHints? table<Uri, table<VM.ReceiverMethods, VM.Type|false>>

local maxMethodWrites = 32

---@async
---@param vm VM
---@param source Uri
---@param target integer
---@return Uri?
---@return integer?
local function methodOwner(vm, source, target)
    local ast = vm.files[source]
    local receiver = ast?.first[target]
    if not receiver then return nil end
    local uri, node = vm:getClassTypeDeclaration(source, receiver)
    if node then return uri, node end
    local binding = vm:getBindings(source)?.definitions[receiver]
    if binding then
        local factory = vm:getFactoryClass(source, binding)
        if factory then return source, factory.node end
    end
    return nil
end

---@alias VM.MethodLookup { key: string, count: integer, writes?: VM.Declarations }
---@type VM.ClassFieldOptions
local publicMethods = { viewWrites = 'all', hideNonPublic = true }

---@async
---@param vm VM
---@param uri Uri
---@param candidate VM.Type
---@param methods VM.MethodLookup[]
---@return boolean
local function providesPublicMethods(vm, uri, candidate, methods)
    local classes = assert(candidate.classes)
    for _, method in ipairs(methods) do
        local field, complete = classField.evaluateClassField(vm, classes, method.key, false,
            candidate.arguments, publicMethods, uri)
        if not complete or not ls.vm.isFunctionSignature(field) then return false end
    end
    return true
end

---@async
---@param vm VM
---@param uri Uri
---@param source Uri
---@param target integer
---@param checked table<string, true>
---@return VM.Type?
---@return boolean complete
local function visibleOwner(vm, uri, source, target, checked)
    local owner, node = methodOwner(vm, source, target)
    local name = owner and node and vm.files[owner]?.data[node]
    if type(name) ~= 'string' or checked[name] or ls.vm.isBasicType(name) then return nil, true end
    local value, complete = ls.vm.evaluateNamedType(vm, uri, name)
    if not complete then return nil, false end
    local candidate = ls.vm.asType(value)
    local declarations = candidate?.classes
    if declarations then
        for _, declaration in ipairs(declarations) do
            if declaration.uri == owner and declaration.node == node then
                checked[name] = true
                return candidate, true
            end
        end
    end
    return nil, true
end

---@param vm VM
---@param key string
---@return VM.MethodLookup
local function lookupMethod(vm, key)
    local writes, count = archive.limited(vm.declarations['field-write:' .. key], maxMethodWrites)
    return { key = key, writes = writes, count = count or math.maxinteger }
end

---@async
---@param vm VM
---@param uri Uri
---@param methods VM.ReceiverMethods
---@return VM.Type?
local function findReceiverClass(vm, uri, methods)
    local lookups = {}
    if type(methods) == 'string' then
        local lookup = lookupMethod(vm, methods)
        if not lookup.writes then return nil end
        lookups[1] = lookup
    else
        for key in pairs(methods) do
            lookups[#lookups+1] = lookupMethod(vm, key)
        end
        table.sort(lookups, function (a, b)
            if a.count == b.count then return a.key < b.key end
            return a.count < b.count
        end)
    end
    local checked = {}
    local result
    for _, lookup in ipairs(lookups) do
        if not lookup.writes then break end
        for source, targets in pairs(lookup.writes) do
            for _, target in ipairs(targets) do
                local candidate, complete = visibleOwner(vm, uri, source, target, checked)
                if not complete then return nil end
                if candidate and providesPublicMethods(vm, uri, candidate, lookups) then
                    if result then return nil end
                    result = candidate
                end
            end
        end
    end
    return result
end

---@async
---@param vm VM
---@param uri Uri
---@param methods VM.ReceiverMethods
---@return VM.Type?
local function userReceiver(vm, uri, methods)
    local cache = vm.receiverHints?[uri]
    if not cache then
        cache = ls.util.weakKTable()
        vm.receiverHints = vm.receiverHints or {}
        vm.receiverHints[uri] = cache
    end
    cache[methods] = false
    local candidate = findReceiverClass(vm, uri, methods)
    if not candidate then return nil end
    local value = ls.vm.asType(ls.vm.speculate(candidate))
    cache[methods] = value or false
    return value
end

--- 先检查可见基础类型，再根据所用方法推测唯一的用户类。
---@async
---@param vm VM
---@param uri Uri
---@param method VM.ReceiverMethods
---@return VM.Value?
function ls.vm.speculateReceiver(vm, uri, method)
    local cached = vm.receiverHints?[uri]?[method]
    if cached ~= nil then return cached or nil end
    local candidate
    for key, name in pairs(basicClasses) do
        if vm.declarations[key] then
            local receiver = ls.vm.typeValue(name)
            if receiver and providesMethods(vm, uri, receiver, method) then
                if candidate then return nil end
                candidate = receiver
            end
        end
    end
    if candidate then return ls.vm.speculate(candidate) end
    return userReceiver(vm, uri, method)
end

--- 为推测调用的各个返回位置保留推测性质。
---@param pack VM.ValuePack
---@return VM.ValuePack
function ls.vm.speculatePack(pack)
    local result = ls.util.tableMerge({}, pack)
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
