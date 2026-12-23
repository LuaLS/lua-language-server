local M = {}

---@alias VM.FieldOverloads { signatures: VM.Signature[], first: VM.Value, depth: integer, groups: table<integer, integer|false>, optional?: boolean, merged?: true }

--- 按接收者实例和当前基类的泛型绑定求出一组函数字段。
---@async
---@param vm VM
---@param classes VM.TypeDeclaration[]
---@param arguments? VM.ValuePack
---@param target VM.ClassFieldTarget
---@param nodes integer[]
---@param aliasVisits? table<Uri, table<integer, true?>>
---@return VM.Signature|VM.OverloadSet?
---@return boolean
function M.evaluate(vm, classes, arguments, target, nodes, aliasVisits)
    local declaration = target.declaration
    local bindings = target.bindings
    local owner = classes[1]
    local name = assert(vm.files[owner.uri]).data[owner.node]
    if type(name) == 'string' and not bindings?.self then
        local instance = ls.vm.createType(name, classes)
        instance.owner, instance.generation = vm, vm.valueGeneration
        instance.arguments = arguments
        bindings = { self = { n = 1, instance } }
        if target.bindings then ls.util.tableMerge(bindings, target.bindings) end
    end
    local signatures = {}
    for _, node in ipairs(nodes) do
        local signature, resolved = ls.vm.evaluateType(vm, declaration.uri, node, aliasVisits, bindings)
        if not resolved or not ls.vm.isSignature(signature) then
            return nil, false
        end
        signatures[#signatures+1] = ls.vm.bindReceiverType(vm, signature, declaration.uri, declaration.node)
    end
    if #signatures == 1 then return signatures[1], true end
    return ls.vm.createOverloadSet(signatures), true
end

--- 确认较近的类是否在顶层无条件实现了继承的可选方法。
---@async
---@param vm VM
---@param target VM.ClassFieldTarget
---@param key string
---@return boolean
function M.implemented(vm, target, key)
    local parent = target.parent
    while parent do
        local writes = vm:getClassFieldWrites(parent.declaration, key)
        if writes then
            for source, nodes in pairs(writes) do
                local ast = assert(vm.files[source])
                local graph = assert(vm:getBindings(source))
                for _, node in ipairs(nodes) do
                    local write = graph.fieldWritesByNode[node]
                    local receiver = ast.first[node]
                    if not write?.methodVisibility or write.scope ~= ast.root or write.conditional
                    or graph.implicitMethodReads[receiver] or graph.reassignedLocals[graph.definitions[receiver]]
                    or (vm.memberPermissions[source]?[node] or write.methodVisibility) ~= 'public' then
                        return false
                    end
                end
            end
            return true
        end
        parent = parent.parent
    end
    return false
end

--- 按继承层次追加同名函数字段，记录本组贡献所在的优先级。
---@async
---@param methods? VM.FieldOverloads
---@param target VM.ClassFieldTarget
---@param value? VM.Value
---@param optional? boolean
---@param aliasVisits? table<Uri, table<integer, true?>>
---@return VM.FieldOverloads?
function M.collect(methods, target, value, optional, aliasVisits)
    if not target.group or value == nil then return nil end
    local callable = value
    if ls.vm.asType(value)?.aliases then
        local complete
        callable, complete = ls.vm.expandAliases(value, aliasVisits)
        if not complete then return nil end
    end
    if not ls.vm.isFunctionSignature(callable) then return nil end
    ---@cast callable VM.Signature|VM.OverloadSet
    local depth = 0
    local parent = target.parent
    while parent do
        depth = depth + 1
        parent = parent.parent
    end
    if not methods then
        methods = { signatures = {}, first = value, depth = depth, groups = {}, optional = optional }
    else
        methods.merged = true
    end
    methods.groups[target.group] = target.declaration.priority or 0
    local incoming = ls.vm.isOverloadSet(callable) and callable.signatures or { callable }
    for _, signature in ipairs(incoming) do
        if depth > methods.depth then
            signature = ls.util.tableMerge({}, signature)
            signature.fieldDepth = depth - methods.depth
        end
        methods.signatures[#methods.signatures+1] = signature
    end
    return methods
end

---@param signature VM.Signature
---@param receiver VM.Type
---@return VM.Signature
local function bindSelf(signature, receiver)
    local first = signature.parameters[1]
    if first?.name ~= 'self' or not first.value or not rawequal(first.value, signature.outerBindings?.self?[1]) then
        return signature
    end
    local bound = ls.util.tableMerge({}, signature)
    bound.parameters = table.move(signature.parameters, 1, #signature.parameters, 1, {})
    bound.parameters[1] = ls.util.tableMerge({}, first)
    bound.parameters[1].value = ls.vm.instanceView(receiver)
    bound.parameters[1].type = receiver.type
    return bound
end

--- 比较子类与父类的函数字段时，让父类声明的 self 接收者指向同一实例。
---@param value VM.Signature|VM.OverloadSet
---@param receiver VM.Type
---@return VM.Signature|VM.OverloadSet
function M.forReceiver(value, receiver)
    if ls.vm.isSignature(value) then
        ---@cast value VM.Signature
        return bindSelf(value, receiver)
    end
    ---@cast value VM.OverloadSet
    local signatures
    for index, signature in ipairs(value.signatures) do
        local bound = bindSelf(signature, receiver)
        if bound ~= signature then
            signatures = signatures or table.move(value.signatures, 1, #value.signatures, 1, {})
            signatures[index] = bound
        end
    end
    return signatures and ls.vm.createOverloadSet(signatures) or value
end

return M
