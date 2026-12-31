local guide = require 'parser.guide'
local classField = require 'vm.class-field'
local receiverHint = require 'vm.speculative-receiver'
local moduleHint = require 'vm.speculative-module'
local properties = require 'vm.speculative-property'
local candidates = require 'vm.speculative-candidates'
local guardedUse = properties.guardedUse

---@alias VM.ReceiverMethods string|table<string, true>
---@alias VM.InstanceMethodUses { methods: VM.ReceiverMethods, write?: VM.FieldWrite }

---@class VM.Graph
---@field receiverParameters? table<integer, table<integer, integer>>
---@field propertyBindings? table<integer, true>
---@field localMethods? table<integer, VM.ReceiverMethods>
---@field localMethodUses? integer[]
---@field instanceMethodUses? integer[]
---@field memberBindings? table<integer, table<string, true>>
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

---@param graph VM.Graph
---@param binding integer
local function noteParameter(graph, binding)
    local slot = graph.parameters[binding]
    if not slot then return end
    graph.receiverParameters = graph.receiverParameters or {}
    local positions = graph.receiverParameters[slot.functionNode] or {}
    graph.receiverParameters[slot.functionNode] = positions
    positions[slot.index] = binding
end

--- 按需标记至少读取了两个不同静态字段的未标注绑定。
---@param ast LuaParser.Ast
---@param graph VM.Graph
function ls.vm.indexPropertyBindings(ast, graph)
    local first, bindings = {}, {}
    for field in guide.eachKind(ast, 'field', 'safe-field') do
        local root = ast.first[field]
        local binding = graph.definitions[root]
        if not binding or bindings[binding] or graph.fieldWritesByNode[field]
        or ast.kind[root] ~= 'read' or graph.implicitMethodReads[root]
        or graph.classTypes[binding] or graph.declaredTypes[binding] or graph.parameters[binding]?.typeNode
        or graph.reassignedLocals[binding] or graph.capturedWrites[binding] or graph.castTargets[binding] then
            goto continue
        end
        local key = ls.vm.getFixedFieldKey(ast, root)
        if type(key) ~= 'string' then goto continue end
        if not first[binding] then
            first[binding] = key
        elseif first[binding] ~= key then
            local initializer = graph.declaredInitializers[binding]
            while ast.kind[initializer] == 'paren' do initializer = ast.first[initializer] end
            if ast.kind[initializer] ~= 'annotated-expression' then
                bindings[binding] = true
                noteParameter(graph, binding)
            end
        end
        ::continue::
    end
    graph.propertyBindings = bindings
end

--- 按词法绑定记录接收者直接调用的方法。
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param receiver integer
function ls.vm.indexReceiverMethod(ast, graph, receiver)
    local field = ast.kind[receiver] == 'field'
    local root = field and ast.first[receiver] or receiver
    if graph.implicitMethodReads[root] then
        if not field then return end
    else
        local binding = graph.definitions[root]
        if not binding or ast.kind[root] ~= 'read' or graph.classTypes[binding]
        or graph.declaredTypes[binding] or graph.reassignedLocals[binding]
        or graph.capturedWrites[binding] or graph.castTargets[binding] then return end
        if field then
            local key = ls.vm.getFixedFieldKey(ast, root)
            if type(key) ~= 'string' then return end
        elseif type(ast.data[ast.next[receiver]]) ~= 'string' then
            return
        end
        local slot = graph.parameters[binding]
        if slot then
            if slot.typeNode then return end
            noteParameter(graph, binding)
        else
            local initializer = graph.declaredInitializers[binding]
            while ast.kind[initializer] == 'paren' do initializer = ast.first[initializer] end
            if ast.kind[initializer] == 'annotated-expression' then return end
        end
        if field then
            graph.memberBindings = graph.memberBindings or {}
            graph.memberBindings[binding] = graph.memberBindings[binding] or {}
        end
    end
    if field then
        graph.instanceMethodUses = graph.instanceMethodUses or {}
        graph.instanceMethodUses[#graph.instanceMethodUses+1] = receiver
    else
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

--- 查询局部变量或形参在判型保护之外调用的方法。
---@async
---@param vm VM
---@param uri Uri
---@param graph VM.Graph
---@param declaration integer
---@return VM.ReceiverMethods?
function ls.vm.receiverMethods(vm, uri, graph, declaration)
    local uses = graph.localMethodUses
    if uses then
        if not graph.flowReady then vm:getNodeGraph(uri, declaration) end
        collectLocalMethods(assert(vm.files[uri]), graph, uses)
    end
    return graph.localMethods?[declaration]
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
            if not graph.flowReady then vm:getNodeGraph(uri, binding) end
            collectInstanceMethods(assert(vm.files[uri]), graph, graph.instanceMethodUses)
        end
        groups = graph.instanceMethods?[binding]
        if not groups or not next(groups) then return nil end
    elseif direct and graph.localMethods?[binding] or graph.propertyBindings?[binding] then
        if not graph.flowReady then vm:getNodeGraph(uri, binding) end
        keys = properties.readKeys(assert(vm.files[uri]), graph, binding)
        if not keys or not next(keys) then return nil end
    else
        return nil
    end
    return candidates.memberOwner(vm, uri, keys, groups, direct)
end

---@class VM
---@field instanceFieldHints? table<VM.InstanceMethodUses, VM.Value>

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
    local slot = value == nil and 0 or receiverHint.slot(value)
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
    return receiverHint.replace(value, slot, inferred)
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
    local graph = assert(vm:getNodeGraph(uri, field))
    if not graph.implicitMethodReads[root] then return true end
    local key = ls.vm.getFixedFieldKey(ast, root)
    if type(key) ~= 'string' then return false end
    if not graph.uniqueCalls then ls.vm.indexCallUses(ast, graph) end
    if graph.instanceMethodUses then collectInstanceMethods(ast, graph, graph.instanceMethodUses) end
    local uses = graph.instanceMethods?[graph.definitions[root]]?[key]
    if not uses then return true end
    return candidates.providesMethods(vm, uri, assert(ls.vm.speculativeBase(inferred)), uses.methods)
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
    local inferred = ls.vm.speculateInstanceField(vm, source, ast, assert(vm:getNodeGraph(source, target)), target, value, write)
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
    or graph.uniqueCalls and graph.propertyBindings and not graph.localMethodUses and not graph.localMethods?[declaration]
    and not graph.moduleHints?[declaration] and not graph.memberBindings?[declaration]
    and not graph.propertyBindings?[declaration] then return value end
    local replace = value == nil and 0 or receiverHint.slot(value)
    if not replace then return value end
    if value == nil and not graph.declaredInitializers[declaration] then return nil end
    if not graph.uniqueCalls then ls.vm.indexCallUses(assert(vm.files[uri]), graph) end
    if not graph.propertyBindings then ls.vm.indexPropertyBindings(assert(vm.files[uri]), graph) end
    local methods = ls.vm.receiverMethods(vm, uri, graph, declaration)
    local hint = graph.moduleHints?[declaration]
    if not methods and not hint and not graph.memberBindings?[declaration]
    and not graph.propertyBindings?[declaration] then return value end
    if value == nil then
        local owner = properties.sourceReceiver(vm, assert(vm.files[uri]), graph, declaration)
        if not owner then return nil end
        local base, ready = vm:evaluate(uri, owner)
        if not ready or ls.vm.isSpeculative(base) or receiverHint.slot(base) ~= 0 then return nil end
    end
    local generic, callee, call = receiverHint.localCallResult(vm, uri, graph, declaration)
    if generic then return value end
    if call and methods then
        local ast = assert(vm.files[uri])
        local getter = callee or vm:evaluate(uri, ast.first[call])
        if ls.vm.isSignature(getter) and getter.canInferReturns then
            local named, matched = vm:withEvaluation(ls.vm.speculateNamedInstance, uri, ast, call, getter, methods)
            if matched then
                if not named then return value end
                if ls.vm.asType(value)?.truthyOrigin then return ls.vm.accessValue(named) end
                return receiverHint.replace(value, replace, named)
            end
        end
    end
    local inferred = hint and moduleHint.infer(vm, uri, hint, callee)
                  or methods and ls.vm.speculateReceiver(vm, uri, methods)
                  or ls.vm.speculateMemberOwner(vm, uri, graph, declaration, methods)
    if not inferred then return value end
    return receiverHint.replace(value, replace, inferred)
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
    if not graph.flowReady then vm:getNodeGraph(uri, site.read) end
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
    return ls.vm.argumentClassHint(vm, uri, owner, value, method)
end

--- 核对类实参在使用方的可见性与方法集合，返回带推测标记的类型。
---@async
---@param vm VM
---@param uri Uri
---@param owner Uri
---@param value? VM.Value
---@param method? VM.ReceiverMethods
---@return VM.Value?
function ls.vm.argumentClassHint(vm, uri, owner, value, method)
    local candidate = ls.vm.asType(value)
    if not candidate or not candidate.classes or ls.vm.isSpeculative(value) or ls.vm.isBasicType(candidate.type) then return nil end
    if owner ~= uri and not ls.vm.sameTypeDeclarations(candidate.classes, vm:getTypeDeclarations(uri, candidate.type)) then return nil end
    if method and not candidates.providesMethods(vm, uri, candidate, method) then return nil end
    return ls.vm.speculate(candidate)
end
