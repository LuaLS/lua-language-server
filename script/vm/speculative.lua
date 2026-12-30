local guide = require 'parser.guide'
local archive = require 'vm.declaration-archive'
local classField = require 'vm.class-field'
local methodResult = require 'vm.speculative-method-result'
local moduleHint = require 'vm.speculative-module'
local properties = require 'vm.speculative-property'
local guardedUse = properties.guardedUse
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
---@alias VM.InstanceMethodUses { methods: VM.ReceiverMethods, write?: VM.FieldWrite }

---@class VM.Graph
---@field parameterMethods? table<integer, table<integer, VM.ReceiverMethods>>
---@field localMethods? table<integer, VM.ReceiverMethods>
---@field localMethodUses? integer[]
---@field instanceMethodUses? integer[]
---@field memberBindings? table<integer, table<string, true>>
---@field memberParameters? table<integer, table<integer, integer>>
---@field instanceMethods? table<integer, table<string, VM.InstanceMethodUses>>

---@param previous? VM.ReceiverMethods
---@param key string
---@return VM.ReceiverMethods
local function addMethod(previous, key)
    if not previous then
        return key
    elseif type(previous) == 'table' then
        previous[key] = true
    elseif previous ~= key then
        return { [previous] = true, [key] = true }
    end
    return previous
end

--- 按词法绑定记录接收者直接调用的方法。
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param receiver integer
function ls.vm.indexReceiverMethod(ast, graph, receiver)
    if ast.kind[receiver] == 'field' then
        local root = ast.first[receiver]
        if not graph.implicitMethodReads[root] then
            local binding = graph.definitions[root]
            local fieldKey = ls.vm.getFixedFieldKey(ast, root)
            if not binding or ast.kind[root] ~= 'read' or graph.classTypes[binding]
            or graph.declaredTypes[binding] or graph.reassignedLocals[binding]
            or graph.capturedWrites[binding] or graph.castTargets[binding]
            or type(fieldKey) ~= 'string' then return end
            local slot = graph.parameters[binding]
            if slot then
                if slot.typeNode then return end
                graph.memberParameters = graph.memberParameters or {}
                local positions = graph.memberParameters[slot.functionNode] or {}
                graph.memberParameters[slot.functionNode] = positions
                positions[slot.index] = binding
            else
                local initializer = graph.declaredInitializers[binding]
                while ast.kind[initializer] == 'paren' do initializer = ast.first[initializer] end
                if ast.kind[initializer] == 'annotated-expression' then return end
            end
            graph.memberBindings = graph.memberBindings or {}
            graph.memberBindings[binding] = graph.memberBindings[binding] or {}
        end
        graph.instanceMethodUses = graph.instanceMethodUses or {}
        graph.instanceMethodUses[#graph.instanceMethodUses+1] = receiver
        return
    end
    local declaration = graph.definitions[receiver]
    if not declaration or graph.reassignedLocals[declaration] then return end
    local key = ast.data[ast.next[receiver]]
    if type(key) ~= 'string' then return end
    local slot = graph.parameters[declaration]
    if slot then
        if slot.typeNode then return end
        graph.parameterMethods = graph.parameterMethods or {}
        local methods = graph.parameterMethods[slot.functionNode] or {}
        graph.parameterMethods[slot.functionNode] = methods
        methods[slot.index] = addMethod(methods[slot.index], key)
    elseif not graph.implicitMethodReads[receiver] and not graph.declaredTypes[declaration]
    and not graph.classTypes[declaration] and not graph.castTargets[declaration] then
        local initializer = graph.declaredInitializers[declaration]
        while ast.kind[initializer] == 'paren' do initializer = ast.first[initializer] end
        if ast.kind[initializer] == 'annotated-expression' then return end
        graph.localMethodUses = graph.localMethodUses or {}
        graph.localMethodUses[#graph.localMethodUses+1] = receiver
    end
end

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param uses integer[]
local function collectLocalMethods(ast, graph, uses)
    local methods = {}
    for _, read in ipairs(uses) do
        local declaration = graph.definitions[read]
        if declaration and not guardedUse(ast, graph, read) then
            methods[declaration] = addMethod(methods[declaration], ast.data[ast.next[read]])
        end
    end
    graph.localMethods = methods
    graph.localMethodUses = nil
end

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param uses integer[]
local function collectInstanceMethods(ast, graph, uses)
    ---@type table<integer, table<string, VM.InstanceMethodUses>>
    local methods = {}
    for _, field in ipairs(uses) do
        local root = ast.first[field]
        local binding = graph.definitions[root]
        local key = ls.vm.getFixedFieldKey(ast, root)
        local name = ast.data[ast.next[field]]
        if root and binding and type(key) == 'string' and type(name) == 'string'
        and not graph.reassignedLocals[binding] and not graph.castTargets[binding]
        and not guardedUse(ast, graph, field) and not guardedUse(ast, graph, root) then
            local fields = methods[binding] or {}
            local item = fields[key]
            if item then
                item.methods = addMethod(item.methods, name)
            else
                fields[key] = { methods = name }
            end
            methods[binding] = fields
        end
    end
    for _, write in ipairs(graph.fieldWrites) do
        local root = ast.first[write.target]
        local binding = graph.definitions[root]
        local fields = methods[binding]
        if fields and graph.implicitMethodReads[root] then
            local key = ls.vm.getFixedFieldKey(ast, root)
            if key == nil then
                methods[binding] = nil
            elseif type(key) == 'string' and fields[key] then
                if fields[key].write or write.declaredType or graph.classTypes[write.target]
                or ast.kind[write.initializer] == 'annotated-expression' then
                    fields[key] = nil
                else
                    fields[key].write = write
                end
            end
        end
    end
    local bindings = graph.memberBindings
    if bindings then
        if graph.fieldWrites[1] then properties.discardWrites(ast, graph, bindings, methods) end
        for field in guide.eachKind(ast, 'field', 'safe-field') do
            local root = ast.first[field]
            if not root then goto continue end
            local binding = graph.definitions[root]
            local keys = bindings[binding]
            if not keys or not methods[binding] or graph.fieldWritesByNode[field] then goto continue end
            local key = ls.vm.getFixedFieldKey(ast, root)
            if type(key) == 'string' and not methods[binding][key] and not guardedUse(ast, graph, root) then
                keys[key] = true
            end
            ::continue::
        end
    end
    graph.instanceMethods = methods
    graph.instanceMethodUses = nil
end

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

---@async
---@param vm VM
---@param uri Uri
---@param receiver VM.Value
---@param method VM.ReceiverMethods
---@return boolean
local function providesMethods(vm, uri, receiver, method)
    if type(method) == 'string' then
        local field, complete = ls.vm.evaluateTypeField(vm, receiver, method, uri)
        return complete and callableMethod(vm, receiver, field)
    end
    for name in pairs(method) do
        if not providesMethods(vm, uri, receiver, name) then return false end
    end
    return true
end

---@class VM
---@field receiverHints? table<Uri, table<VM.ReceiverMethods, VM.Type|false>>
---@field instanceFieldHints? table<VM.InstanceMethodUses, VM.Value>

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
---@param methods VM.ReceiverMethods
---@return boolean
local function providesPublicMethods(vm, uri, candidate, methods)
    if type(methods) == 'string' then
        local field, complete = classField.evaluateClassField(vm, assert(candidate.classes), methods, false,
            candidate.arguments, publicMethods, uri)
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
---@param fields table<string, true>
---@param methods VM.ReceiverMethods
---@return VM.Type?
local function propertyOwner(vm, uri, fields, methods)
    local owner = properties.uniqueOwner(vm, fields)
    if not owner then return nil end
    local candidate = visibleOwner(vm, uri, {}, owner.uri, owner.node)
    if not candidate or not providesPublicMethods(vm, uri, candidate, methods) then return nil end
    return candidate
end

--- 综合固定字段读取和公开方法调用推测所属类。
---@async
---@param vm VM
---@param uri Uri
---@param graph VM.Graph
---@param binding integer
---@param direct? VM.ReceiverMethods
---@return VM.Value?
function ls.vm.speculateMemberOwner(vm, uri, graph, binding, direct)
    local keys = graph.memberBindings?[binding]
    if graph.reassignedLocals[binding] or graph.capturedWrites[binding] or graph.castTargets[binding] then
        return nil
    end
    local groups
    if keys then
        if graph.instanceMethodUses then
            if not graph.flowReady then vm:getGraph(uri) end
            collectInstanceMethods(assert(vm.files[uri]), graph, graph.instanceMethodUses)
        end
        groups = graph.instanceMethods?[binding]
        if not groups or not next(groups) then return nil end
    elseif direct and graph.localMethods?[binding] then
        keys = properties.readKeys(assert(vm.files[uri]), graph, binding)
        if not keys or not next(keys) then return nil end
    else
        return nil
    end
    local identity = groups or keys
    local cached = vm.ownerHints?[identity]
    if cached ~= nil then return cached or nil end
    vm.ownerHints = vm.ownerHints or ls.util.weakKTable()
    vm.ownerHints[identity] = false
    local owner
    if groups then
        owner = findMemberOwner(vm, uri, groups, direct)
    else
        owner = propertyOwner(vm, uri, keys, assert(direct))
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

---@async
---@param vm VM
---@param signature VM.Signature
---@param index integer
---@return boolean
local function genericResult(vm, signature, index)
    local entry = signature.returns[index]
    if not entry then return false end
    if entry.generic or entry.genericPack then return true end
    if not entry.expression or not signature.uri then return false end
    local ast = vm.files[signature.uri]
    if not ast then return false end
    for name in pairs(signature.generics) do
        if ls.vm.signatureUsesGeneric(ast, entry.expression, name) then return true end
    end
    return false
end

---@async
---@param vm VM
---@param uri Uri
---@param graph VM.Graph
---@param declaration integer
---@return boolean
---@return VM.Value? callee
local function localCallResult(vm, uri, graph, declaration)
    local slot = graph.declaredReturnSlots[declaration]
    local expression = slot?.call or graph.declaredInitializers[declaration]
    if not expression then return false end
    local ast = assert(vm.files[uri])
    while ast.kind[expression] == 'paren' do expression = ast.first[expression] end
    if not ls.vm.isCall(ast.kind[expression]) then return false end
    local callee = vm:evaluate(uri, ast.first[expression])
    local index = slot?.index or 1
    if ls.vm.isSignature(callee) then return genericResult(vm, callee, index), callee end
    if ls.vm.isOverloadSet(callee) then
        for _, signature in ipairs(callee.signatures) do
            if genericResult(vm, signature, index) then return true end
        end
    end
    return false
end

---@param value? VM.Value
---@return integer?
local function receiverSlot(value)
    local members = ls.vm.asUnion(value)
    if not members then
        local broad = ls.vm.asType(value)
        if broad?.type == 'any' or broad?.truthyOrigin == 'any' then return 0 end
        return nil
    end
    if members.n > 3 then return nil end
    local replace
    for i, member in members:each() do
        if ls.vm.asType(member)?.type == 'any' then
            replace = i
        elseif not ls.vm.isNilMember(member) and ls.vm.speculativeBase(member) ~= false then
            return nil
        end
    end
    return replace
end

---@async
---@param vm VM
---@param uri Uri
---@param key string
---@return VM.MethodCandidate[]?
local function methodCandidates(vm, uri, key)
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
            local field, ready = classField.evaluateClassField(vm, assert(candidate.classes), key, false,
                candidate.arguments, publicMethods, uri)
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

--- 从宽泛接收者的同名公开方法提取一致的返回类，保持接收者未定。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param callee integer
---@return VM.ValuePack?
function ls.vm.speculateMethodResult(context, uri, ast, callee)
    return methodResult(context, uri, ast, callee, methodCandidates)
end

---@param value? VM.Value
---@param replace integer
---@param inferred VM.Value
---@return VM.Value?
local function replaceReceiver(value, replace, inferred)
    if replace == 0 then return inferred end
    local result = ls.vm.createUnion()
    for i, member in assert(ls.vm.asUnion(value)):each() do
        result:add(i == replace and inferred or member)
    end
    return result:result()
end

---@async
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param write? VM.FieldWrite
---@return boolean
local function broadInitializer(vm, uri, ast, write)
    if not write or write.conditional or write.loop then return false end
    local call = write.initializer
    if type(call) ~= 'number' or ast.kind[call] ~= 'call' then return false end
    local callee = ast.first[call]
    if ast.kind[callee] ~= 'method' then return false end
    local root = ast.first[callee]
    if not root or not ast.data[ast.next[root]] then return false end
    local receiver, ready = vm:evaluate(uri, root)
    return ready and ls.vm.asType(receiver)?.type == 'any'
end

--- 根据同一隐式接收者的固定字段上调用的公开方法推测字段类型。
---@async
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param field integer
---@param value? VM.Value
---@param sourceWrite? VM.FieldWrite
---@return VM.Value?
function ls.vm.speculateInstanceField(vm, uri, ast, graph, field, value, sourceWrite)
    local root = ast.first[field]
    local binding = graph.definitions[root]
    if not binding or graph.fieldWritesByNode[field] ~= sourceWrite
    or graph.uniqueCalls and not graph.instanceMethodUses and not graph.instanceMethods?[binding] then
        return value
    end
    local slot = value == nil and 0 or receiverSlot(value)
    if not slot then return value end
    local key = ls.vm.getFixedFieldKey(ast, root)
    if type(key) ~= 'string' then return value end
    if not graph.uniqueCalls then ls.vm.indexCallUses(ast, graph) end
    if graph.instanceMethodUses then collectInstanceMethods(ast, graph, graph.instanceMethodUses) end
    local item = graph.instanceMethods?[binding]?[key]
    if not item or sourceWrite and sourceWrite ~= item.write
    or value == nil and not broadInitializer(vm, uri, ast, item.write) then return value end
    local hints = vm.instanceFieldHints or {}
    local inferred = hints[item]
    if inferred == nil then
        vm.instanceFieldHints = hints
        hints[item] = false
        local class = graph.classTypes[binding]
        if not class then return value end
        local classes = vm:getBoundClasses(uri, uri, class)
        local _, _, status = classField.evaluateClassField(vm, classes, key, true, nil, { source = 'declarations' })
        if status ~= 'missing' then return value end
        inferred = ls.vm.speculateReceiver(vm, uri, item.methods)
        if not inferred then return value end
        hints[item] = inferred
    end
    if not inferred then return value end
    return replaceReceiver(value, slot, inferred)
end

---@async
---@param vm VM
---@param uri Uri
---@param field integer
---@param inferred VM.Value
---@return boolean
local function agreesWithReader(vm, uri, field, inferred)
    local ast = assert(vm.files[uri])
    local root = ast.first[field]
    local graph = assert(vm:getGraph(uri))
    if not graph.implicitMethodReads[root] then return true end
    local key = ls.vm.getFixedFieldKey(ast, root)
    if type(key) ~= 'string' then return false end
    if not graph.uniqueCalls then ls.vm.indexCallUses(ast, graph) end
    if graph.instanceMethodUses then collectInstanceMethods(ast, graph, graph.instanceMethodUses) end
    local uses = graph.instanceMethods?[graph.definitions[root]]?[key]
    if not uses then return true end
    return providesMethods(vm, uri, assert(ls.vm.speculativeBase(inferred)), uses.methods)
end

--- 从类字段唯一的实例写入取得推测，按读取方的可见范围和方法用法复核。
---@async
---@param vm VM
---@param writes VM.Declarations
---@param uri Uri
---@param field integer
---@param value VM.Value
---@return VM.Value
function ls.vm.speculateFieldSource(vm, writes, uri, field, value)
    local source, nodes = next(writes)
    if not source or not nodes or #nodes ~= 1 or next(writes, source) then return value end
    local ast = assert(vm.files[source])
    local graph = assert(vm:getBindings(source))
    local target = nodes[1]
    local root = ast.first[target]
    local write = graph.fieldWritesByNode[target]
    if not write or not graph.implicitMethodReads[root]
    or source == uri and graph.implicitMethodReads[ast.first[field]]
    and graph.definitions[ast.first[field]] == graph.definitions[root] then return value end
    local inferred = ls.vm.speculateInstanceField(vm, source, ast, assert(vm:getGraph(source)), target, value, write)
    if not inferred or inferred == value then return value end
    local candidate = ls.vm.asType(inferred)
    if source ~= uri and candidate and candidate.classes then
        local visible = vm:getTypeDeclarations(uri, candidate.type)
        if not ls.vm.sameTypeDeclarations(candidate.classes, visible) then return value end
    end
    if not agreesWithReader(vm, uri, field, inferred) then return value end
    vm:observeFile(uri, source)
    return inferred
end

--- 根据稳定局部变量上的方法和模块成员调用推测宽泛的接收者，保留空值和假值分支。
---@async
---@param vm VM
---@param uri Uri
---@param graph VM.Graph
---@param declaration integer
---@param value? VM.Value
---@return VM.Value?
function ls.vm.speculateLocalReceiver(vm, uri, graph, declaration, value)
    if graph.parameters[declaration] or graph.declaredTypes[declaration]
    or graph.uniqueCalls and not graph.localMethodUses and not graph.localMethods?[declaration]
    and not graph.moduleHints?[declaration] and not graph.memberBindings?[declaration] then return value end
    local replace = value == nil and 0 or receiverSlot(value)
    if not replace then return value end
    if value == nil and not graph.declaredInitializers[declaration] then return nil end
    if not graph.uniqueCalls then ls.vm.indexCallUses(assert(vm.files[uri]), graph) end
    local uses = graph.localMethodUses
    if uses then
        if not graph.flowReady then vm:getGraph(uri) end
        collectLocalMethods(assert(vm.files[uri]), graph, uses)
    end
    local methods = graph.localMethods?[declaration]
    local hint = graph.moduleHints?[declaration]
    if not methods and not hint and not graph.memberBindings?[declaration] then return value end
    if value == nil then
        local owner = properties.sourceReceiver(vm, assert(vm.files[uri]), graph, declaration)
        if not owner then return nil end
        local base, ready = vm:evaluate(uri, owner)
        if not ready or ls.vm.isSpeculative(base) or receiverSlot(base) ~= 0 then return nil end
    end
    local generic, callee = localCallResult(vm, uri, graph, declaration)
    if generic then return value end
    local inferred = hint and moduleHint.infer(vm, uri, hint, callee)
                  or methods and ls.vm.speculateReceiver(vm, uri, methods)
                  or ls.vm.speculateMemberOwner(vm, uri, graph, declaration, methods)
    if not inferred then return value end
    return replaceReceiver(value, replace, inferred)
end

---@alias VM.ArgumentHint { callee: integer, position: integer, read: integer }

---@class VM.Graph
---@field argumentHints? table<integer, table<integer, VM.ArgumentHint|false>>

--- 记录未标注形参直接传入静态成员调用的位置。
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param callee integer
---@param read integer
---@param index integer
function ls.vm.indexArgumentHint(ast, graph, callee, read, index)
    local declaration = graph.definitions[read]
    local slot = graph.parameters[declaration]
    if not slot or slot.index == 0 or slot.typeNode or slot.functionNode ~= graph.readOwners[read]
    or graph.reassignedLocals[declaration] or graph.capturedWrites[declaration]
    or graph.castTargets[declaration] then return end
    local kind = ast.kind[callee]
    if kind ~= 'field' and kind ~= 'method' then return end
    local root = callee
    while ast.kind[root] == 'field' or ast.kind[root] == 'method' do
        root = ast.first[root]
        if ast.kind[ast.next[root]] ~= 'field-name' then return end
    end
    if ast.kind[root] ~= 'read' or graph.definitions[root] == declaration then return end
    graph.argumentHints = graph.argumentHints or {}
    local hints = graph.argumentHints[slot.functionNode] or {}
    if hints[slot.index] == nil then
        hints[slot.index] = { callee = callee, position = index, read = read }
    else
        hints[slot.index] = false
    end
    graph.argumentHints[slot.functionNode] = hints
end

--- 从唯一成员调用位置的显式具名类形参推测输入，不改变函数本身的约束。
---@async
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param site VM.ArgumentHint
---@param method? VM.ReceiverMethods
---@return VM.Value?
function ls.vm.speculateArgument(vm, uri, ast, graph, site, method)
    if not graph.flowReady then vm:getGraph(uri) end
    if guardedUse(ast, graph, site.read) or graph.castReads[site.read] then return nil end
    local target, ready = vm:evaluate(uri, site.callee)
    if not ready or not ls.vm.isSignature(target) or ls.vm.isSpeculative(target)
    or next(target.generics) or target.parameterAlternatives or target.forwarding then return nil end
    local owner = target.uri
    if not owner or owner == uri and target.node == graph.readOwners[site.read] then return nil end
    local signature = ls.vm.signatureForCall(vm, target, ast.kind[site.callee] == 'method')
    local input = signature.parameters[site.position]
    if not input or input.generic or input.optional or input.variadic or input.expression
    or not input.sourceType or vm.files[owner]?.kind[input.sourceType] ~= 'cat-name' then return nil end
    local value = input.inputValue or input.value
    local candidate = ls.vm.asType(value)
    if not candidate or not candidate.classes or ls.vm.isSpeculative(value) or ls.vm.isBasicType(candidate.type) then return nil end
    if owner ~= uri and not ls.vm.sameTypeDeclarations(candidate.classes, vm:getTypeDeclarations(uri, candidate.type)) then return nil end
    if method and not providesMethods(vm, uri, candidate, method) then return nil end
    return ls.vm.speculate(candidate)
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
