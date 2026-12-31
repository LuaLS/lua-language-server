local archive = require 'vm.declaration-archive'
local classField = require 'vm.class-field'
local registry = require 'vm.speculative-registry'
local entryValue = require 'vm.signature-compatibility'.entryValue
local properties = require 'vm.speculative-property'

local API = {}

local basicClasses = {}
for name in pairs(ls.vm.basicTypeNames()) do
    if ls.vm.isBasicType(name) and name ~= 'nil' then
        basicClasses['class:' .. name] = name
    end
end

---@async
---@param vm VM
---@param receiver VM.Value
---@param signature VM.Signature
---@return boolean
local function acceptsReceiver(vm, receiver, signature)
    local entry
    if ls.vm.hasImplicitReceiver(vm, signature) then
        entry = signature.receiver
        if not entry then return true end
    else
        entry = ls.vm.signatureParameterAt(signature, 1)
        if not entry then return false end
    end
    if entry.generic or entry.type == 'any' then return true end
    local expected = entry.inputValue
    if expected == nil then expected = entry.value end
    if expected == nil then expected = ls.vm.typeValue(entry.type) end
    return ls.vm.canCast(receiver, expected) ~= false
end

---@async
---@param vm VM
---@param receiver VM.Value
---@param field? VM.Value
---@return boolean
local function callableMethod(vm, receiver, field)
    if ls.vm.isSignature(field) then
        return acceptsReceiver(vm, receiver, field)
    end
    if ls.vm.isOverloadSet(field) then
        for _, signature in ipairs(field.signatures) do
            if acceptsReceiver(vm, receiver, signature) then return true end
        end
    end
    return false
end

--- 检查接收者能否直接调用所用的全部方法。
---@async
---@param vm VM
---@param uri Uri
---@param receiver VM.Value
---@param method VM.ReceiverMethods
---@return boolean
function API.providesMethods(vm, uri, receiver, method)
    if type(method) == 'string' then
        local field, complete = ls.vm.evaluateTypeField(vm, receiver, method, uri)
        return complete and callableMethod(vm, receiver, field)
    end
    for name in pairs(method) do
        if not API.providesMethods(vm, uri, receiver, name) then return false end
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
---@param key string
---@return VM.Value?
---@return boolean complete
local function publicMember(vm, uri, candidate, key)
    local value, complete = classField.evaluateClassField(vm, assert(candidate.classes), key, false,
        candidate.arguments, publicMethods, uri)
    return value, complete
end

---@async
---@param vm VM
---@param uri Uri
---@param candidate VM.Type
---@param methods VM.ReceiverMethods
---@return boolean
local function providesPublicMethods(vm, uri, candidate, methods)
    if type(methods) == 'string' then
        local field, complete = publicMember(vm, uri, candidate, methods)
        return complete and callableMethod(vm, candidate, field)
    end
    for name in pairs(methods) do
        if not providesPublicMethods(vm, uri, candidate, name) then return false end
    end
    return true
end

---@async
---@param vm VM
---@param uri Uri
---@param checked table<string, true>
---@param owner? Uri
---@param node? integer
---@return VM.Type?
---@return boolean complete
local function visibleOwner(vm, uri, checked, owner, node)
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
                local candidate, complete = visibleOwner(vm, uri, checked, methodOwner(vm, source, target))
                if not complete then return nil end
                if candidate and providesPublicMethods(vm, uri, candidate, methods) then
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

--- 在类名、登记方法和后续调用一致时推测本次字典查找的结果。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param node integer
---@param signature VM.Signature
---@param method VM.ReceiverMethods
---@return VM.Value?
---@return boolean matched
function ls.vm.speculateNamedInstance(context, uri, ast, node, signature, method)
    local recursion = context.recursionCount
    local name, registration, source = registry.match(context, uri, ast, node, signature)
    if not name or not registration or not source then return nil, false end
    local vm = context.vm
    local candidate = registry.candidate(vm, uri, source, name)
    if not candidate or method == registration or not providesPublicMethods(vm, uri, candidate, method) then
        return nil, true
    end
    local field, complete = publicMember(vm, uri, candidate, registration)
    if not complete or not ls.vm.isSignature(field) or not ls.vm.hasImplicitReceiver(vm, field)
    or not acceptsReceiver(vm, candidate, field) or #field.parameters > 0 or field.variadic
    or next(field.generics) then return nil, true end
    if field.canInferReturns and not field.returnsInferred and field.uri and field.node then
        ls.vm.inferFunctionReturns(context, field.uri, assert(vm.files[field.uri]),
            assert(vm:getNodeGraph(field.uri, field.node)), field.node, field)
    end
    local result = field.returns[1]
    if not result or ls.vm.canCast(name, entryValue(result)) == false or recursion ~= context.recursionCount then
        return nil, true
    end
    local union = ls.vm.createUnion()
    union:add(ls.vm.speculate(candidate))
    union:add(ls.vm.speculate(nil))
    return union:result(), true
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
            if receiver and API.providesMethods(vm, uri, receiver, method) then
                if candidate then return nil end
                candidate = receiver
            end
        end
    end
    if candidate then return ls.vm.speculate(candidate) end
    return userReceiver(vm, uri, method)
end

---@type VM.ClassFieldOptions
local declaredMembers = { source = 'declarations', hideNonPublic = true }

---@async
---@param vm VM
---@param uri Uri
---@param owner VM.Type
---@param groups table<string, VM.InstanceMethodUses>
---@return boolean
local function matchesMemberMethods(vm, uri, owner, groups)
    for key, uses in pairs(groups) do
        local field, complete = classField.evaluateClassField(vm, assert(owner.classes), key, false,
            owner.arguments, declaredMembers, uri)
        if not complete or ls.vm.isSpeculative(field) then return false end
        local present = ls.vm.splitNil(field)
        local child = ls.vm.asType(present)
        if not child or not child.classes then return false end
        if ls.vm.isSpeculative(child) or not providesPublicMethods(vm, uri, child, uses.methods) then return false end
    end
    return true
end

---@async
---@param vm VM
---@param uri Uri
---@param groups table<string, VM.InstanceMethodUses>
---@param direct? VM.ReceiverMethods
---@return VM.Type?
local function findMemberOwner(vm, uri, groups, direct)
    local checked = {}
    local result
    for key in pairs(groups) do
        local sources = archive.limited(vm.declarations['field-owner:' .. key], maxMethodWrites)
        if not sources then return nil end
        for source, targets in pairs(sources) do
            for _, target in ipairs(targets) do
                local candidate, complete = visibleOwner(vm, uri, checked, source, target)
                if not complete then return nil end
                if candidate and matchesMemberMethods(vm, uri, candidate, groups)
                and (not direct or providesPublicMethods(vm, uri, candidate, direct)) then
                    if result then return nil end
                    result = candidate
                end
            end
        end
    end
    return result
end

---@class VM
---@field ownerHints? table<table, VM.Type|false>

---@async
---@param vm VM
---@param uri Uri
---@param fields table<string, boolean>
---@param methods? VM.ReceiverMethods
---@return VM.Type?
local function propertyOwner(vm, uri, fields, methods)
    local owner = properties.uniqueOwner(vm, fields, methods and 1 or 2)
    if not owner then return nil end
    local candidate = visibleOwner(vm, uri, {}, owner.uri, owner.node)
    if not candidate or methods and not providesPublicMethods(vm, uri, candidate, methods) then return nil end
    return candidate
end

--- 根据字段、字段上的方法和直接调用的方法确认唯一可见类。
---@async
---@param vm VM
---@param uri Uri
---@param keys table<string, boolean>
---@param groups? table<string, VM.InstanceMethodUses>
---@param direct? VM.ReceiverMethods
---@return VM.Type?
function API.memberOwner(vm, uri, keys, groups, direct)
    local identity = groups or keys
    local cached = vm.ownerHints?[identity]
    if cached ~= nil then return cached or nil end
    vm.ownerHints = vm.ownerHints or ls.util.weakKTable()
    vm.ownerHints[identity] = false
    local owner
    if groups then
        owner = findMemberOwner(vm, uri, groups, direct)
    else
        owner = propertyOwner(vm, uri, keys, direct)
    end
    if not owner then return nil end
    for key in pairs(keys) do
        local _, _, status = classField.evaluateClassField(vm, assert(owner.classes), key, true,
            owner.arguments, publicMethods, uri)
        if status ~= 'found' then return nil end
    end
    local value = ls.vm.asType(ls.vm.speculate(owner))
    vm.ownerHints[identity] = value or false
    return value
end

---@alias VM.MethodCandidate { owner: VM.Type, signature: VM.Signature }

--- 收集同名方法的全部可见候选，保留所属类和单个签名。
---@async
---@param vm VM
---@param uri Uri
---@param key string
---@return VM.MethodCandidate[]?
function API.methods(vm, uri, key)
    local lookup = lookupMethod(vm, key)
    if not lookup.writes or lookup.count < 2 then return nil end
    local checked, methods = {}, {}
    for source, targets in pairs(lookup.writes) do
        for _, target in ipairs(targets) do
            local owner, node = methodOwner(vm, source, target)
            if not node then return nil end
            local candidate, complete = visibleOwner(vm, uri, checked, owner, node)
            if not complete then return nil end
            if not candidate then goto continue end
            local field, ready = publicMember(vm, uri, candidate, key)
            if not ready then return nil end
            if field and callableMethod(vm, candidate, field) then
                if not ls.vm.isSignature(field) then return nil end
                methods[#methods+1] = { owner = candidate, signature = field }
            end
            ::continue::
        end
    end
    if #methods < 2 then return nil end
    return methods
end

return API
