local guide = require 'parser.guide'
---@class VM.OverloadSet
---@field groupedParameters? true
---@field [table] boolean?
---@field signatures VM.Signature[]

local callArguments = require 'vm.call-arguments'
local entryValue = require 'vm.signature-compatibility'.entryValue
local classCall = require 'vm.generic-class-call'
local metamethod = require 'vm.metamethod'
local overloadSetKind = {}
---@type VM.AnnotationHelpers
local annotation = require 'vm.annotation'

--- 判断值是否为 LuaCats 重载集合。
---@generic T: VM.Value?
---@param value T
---@return Is<T, VM.OverloadSet>
function ls.vm.isOverloadSet(value)
    return type(value) == 'table' and value[overloadSetKind] == true
end

---@async
---@param signatures VM.Signature[]
---@param vm VM
---@param uri Uri
---@param node? integer
---@param bindings? table<string, VM.ValuePack?>
---@param generics? table<string, true|integer>
---@param genericPacks? table<string, true>
---@param defaults? table<string, integer>
---@return boolean
local function appendOverload(signatures, vm, uri, node, bindings, generics, genericPacks, defaults)
    if not node then
        return false
    end
    if vm.files[uri]?.kind[node] == 'cat-function' then
        local signature, complete = ls.vm.evaluateFunctionType(vm, uri, node, nil, bindings, generics, genericPacks, defaults)
        if not complete or not signature then
            return false
        end
        signatures[#signatures+1] = signature
        return true
    end
    local value, complete = ls.vm.evaluateType(vm, uri, node, nil, bindings)
    if not complete then
        return false
    end
    value, complete = ls.vm.expandAliases(value)
    if not complete then return false end
    if ls.vm.isSignature(value) then
        signatures[#signatures+1] = ls.util.tableMerge({}, value)
    elseif ls.vm.isOverloadSet(value) then
        for _, signature in ipairs(value.signatures) do
            signatures[#signatures+1] = ls.util.tableMerge({}, signature)
        end
    else
        return false
    end
    return true
end

--- 从类声明及其父类继承链收集可调用重载集合。
---@async
---@param vm VM
---@param value? VM.Value
---@return VM.OverloadSet? overloads
---@return boolean complete
function ls.vm.classCallOverloads(vm, value)
    local expanded, aliasesComplete = ls.vm.expandAliases(value)
    if not aliasesComplete then
        return nil, false
    end
    local abstract = ls.vm.asType(expanded)
    if not abstract or not abstract.classes then
        return nil, true
    end
    if abstract.callSignatures then
        return abstract.callSignatures, true
    end
    ---@type VM.Signature[]
    local signatures = {}
    ---@type { declaration: VM.TypeDeclaration, arguments?: VM.ValuePack, origin?: VM.GenericClassCall }[]
    local queue = {}
    local visited = {}
    ---@param declaration VM.TypeDeclaration
    ---@param arguments? VM.ValuePack
    ---@param origin? VM.GenericClassCall
    local function enqueue(declaration, arguments, origin)
        local fileVisited = visited[declaration.uri]
        if not fileVisited then
            fileVisited = {}
            visited[declaration.uri] = fileVisited
        end
        if fileVisited[declaration.node] then
            return
        end
        fileVisited[declaration.node] = true
        queue[#queue+1] = { declaration = declaration, arguments = arguments, origin = origin }
    end
    local factory
    for _, declaration in ipairs(abstract.classes) do
        if declaration.factory then factory = true end
        enqueue(declaration, not abstract.inferClassArguments and abstract.arguments or nil)
    end
    local head = 1
    while head <= #queue do
        local target = queue[head]
        head = head + 1
        local declaration = target.declaration
        local ast = vm.files[declaration.uri]
        if ast then
            local baseAst, base, source = annotation.classBody(vm, declaration)
            local bindings, template
            local parameters = base
            if parameters and baseAst.kind[parameters] == 'cat-generics' then
                bindings = annotation.classBindings(vm, declaration, target.arguments)
                if not target.origin and not bindings and not target.arguments and baseAst == ast then
                    template = classCall.template(ast, source, parameters, abstract)
                end
                base = baseAst.next[parameters]
            end
            if target.origin then
                template = classCall.inherited(target.origin, declaration.uri, bindings, baseAst, parameters)
            end
            local group = ast.annotationGroups[declaration.node]
            local current = ast.next[declaration.node]
            local callBindings
            while group and current and ast.annotationGroups[current] == group and ast.kind[current] ~= 'class' do
                local isCall = ast.kind[current] == 'cat-operator' and ast.data[current] == 'call'
                if ast.kind[current] == 'cat-overload' or isCall then
                    if not callBindings then
                        callBindings = { self = { n = 1, ls.vm.instanceView(abstract) } }
                        if bindings then ls.util.tableMerge(callBindings, bindings) end
                    end
                    local node = isCall and ast.next[ast.first[current]] or ast.first[current]
                    local first = #signatures + 1
                    if not appendOverload(signatures, vm, declaration.uri, node, callBindings,
                        template?.generics, nil, template?.defaults) then
                        return nil, false
                    end
                    for i = first, #signatures do
                        local signature = signatures[i]
                        if not ls.vm.isMethodSignature(vm, signature) then
                            signature.boundCall = true
                        end
                        if template and ast.kind[node] == 'cat-function' then
                            classCall.attach(signature, template, ast)
                        end
                        if factory and not isCall and signature.returns[1]?.type == abstract.type then
                            signature.constructorView = true
                        end
                    end
                end
                current = ast.next[current]
            end
            while base do
                local kind = baseAst.kind[base]
                if kind == 'cat-name' or kind == 'cat-generic' then
                    local parentBindings = classCall.baseBindings(template, bindings)
                    local parent, parentComplete = ls.vm.evaluateClassBase(vm, declaration, source, base, nil, parentBindings)
                    if parentComplete then
                        parent, parentComplete = ls.vm.expandAliases(parent)
                    end
                    if not parentComplete then
                        return nil, false
                    end
                    local parentType = ls.vm.asType(parent)
                    classCall.rememberExpressions(template, baseAst, base, parentType)
                    for _, parentDecl in ipairs(parentType?.classes or {}) do
                        enqueue(parentDecl, parentType?.arguments, template)
                    end
                end
                base = baseAst.next[base]
            end
        end
    end
    if #signatures == 0 then
        return nil, true
    end
    return ls.vm.createOverloadSet(signatures), true
end

--- 判断注解组是否含有 LuaCats 重载。
---@param ast LuaParser.Ast
---@param annotation integer
---@return boolean
function ls.vm.hasOverloads(ast, annotation)
    local group = ast.annotationGroups[annotation]
    while annotation and ast.annotationGroups[annotation] == group do
        if ast.kind[annotation] == 'cat-overload' then
            return true
        end
        annotation = ast.next[annotation]
    end
    return false
end

--- 构造函数重载集合。
---@param signatures VM.Signature[]
---@return VM.OverloadSet
function ls.vm.createOverloadSet(signatures)
    return { [overloadSetKind] = true, signatures = signatures }
end

--- 判断值是否为函数签名或重载集合。
---@generic T: VM.Value?
---@param value T
---@return Is<T, VM.Signature | VM.OverloadSet>
function ls.vm.isFunctionSignature(value)
    return ls.vm.isSignature(value) or ls.vm.isOverloadSet(value)
end

--- 优先使用表的显式调用声明，再按读点查询真实元表。
---@async
---@param vm VM
---@param value? VM.Value
---@param uri? Uri
---@param node? integer
---@return VM.Signature|VM.OverloadSet|nil
---@return boolean
function ls.vm.resolveTableCall(vm, value, uri, node)
    local original = ls.vm.asType(value)
    local source, owner = classCall.owner(vm, value)
    if not owner and original?.original then
        source, owner = classCall.wrappedOwner(vm, original)
    end
    if source and owner then
        value = classCall.tableType(vm, source, owner) or value
    end
    if ls.vm.asType(value)?.classes then
        local overloads, complete = ls.vm.classCallOverloads(vm, value)
        if overloads or not complete then return overloads, complete end
    end
    if uri and node then
        local graph = vm.graphs[uri]
        if graph?.recordWrites then
            local ast = assert(vm.files[uri])
            while ast.kind[node] == 'paren' do node = ast.first[node] end
            if ast.kind[node] == 'read' and graph.fieldReadWrites[node] then
                local record, complete = vm:withEvaluation(ls.vm.metatableWriteAt, uri, ast, graph, node)
                if not complete then return nil, false end
                if record then original = record end
            end
        end
    end
    if original?.metatable then return metamethod.call(vm, original), true end
    return nil, true
end

--- 解析直接函数、函数别名或类声明提供的调用签名。
---@async
---@param vm VM
---@param value? VM.Value
---@param uri? Uri
---@param node? integer
---@return VM.Signature|VM.OverloadSet|nil
local function resolve(vm, value, uri, node)
    if ls.vm.asType(value)?.aliases then
        local complete
        value, complete = ls.vm.expandAliases(value)
        if not complete then
            return nil
        end
    end
    value = ls.vm.accessValue(value)
    if ls.vm.isFunctionSignature(value) then
        if value.parameterAlternatives then
            local group = ls.vm.createOverloadSet(ls.vm.parameterSignatures(value))
            group.groupedParameters = true
            return group
        end
        return value
    end
    local callable = ls.vm.resolveTableCall(vm, value, uri, node)
    return callable
end

--- 解析直接函数、函数别名或表的调用签名。
---@async
---@param vm VM
---@param value? VM.Value
---@return VM.Signature|VM.OverloadSet|nil
function ls.vm.resolveCallable(vm, value)
    return resolve(vm, value)
end

--- 取调用实际执行时的唯一签名或重载组，可选调用排除空值短路分支。
---@async
---@param vm VM
---@param uri Uri
---@param callee integer
---@param value? VM.Value
---@return VM.Signature|VM.OverloadSet|nil
function ls.vm.resolveCallSite(vm, uri, callee, value)
    if ls.vm.asUnion(value) or ls.vm.asType(value)?.aliases then
        local call = vm:getBindings(uri)?.safeCallTargets?[callee]
        if call then
            local guarded = vm.files[uri]?.kind[call] == 'safe-call'
            local target, present, _, complete = ls.vm.splitChain(vm, uri, callee, value, guarded)
            if not complete or not present then return nil end
            value = target
        end
    end
    return resolve(vm, value, uri, callee)
end

--- 判断签名是否来自冒号方法声明。
---@param vm VM
---@param signature VM.Signature
---@return boolean
function ls.vm.isMethodSignature(vm, signature)
    if signature.boundCall then return false end
    if signature.methodOrigin then return true end
    local uri = signature.uri
    if not uri then
        return false
    end
    -- 重载签名可能指向注解节点，通过声明名关联回原方法。
    local methods = vm:getBindings(uri)?.methodSignatures
    return methods?[signature.node] ~= nil or methods?[signature.name] ~= nil
end

--- 方法声明隐含接收者，重载也可以把它明确写进参数列表。
---@param vm VM
---@param signature VM.Signature
---@return boolean
function ls.vm.hasImplicitReceiver(vm, signature)
    if not ls.vm.isMethodSignature(vm, signature) then
        return false
    end
    local uri = assert(signature.uri)
    local ast = assert(vm.files[uri])
    -- @type fun(...) 的签名保留实现节点，完整形参来自绑定的类型注解。
    if ast.kind[signature.node] == 'function' then
        local annotation = vm:getBindings(uri)?.signatures[signature.node]
        return ast.kind[annotation] ~= 'cat-function'
    end
    return not ls.vm.hasExplicitReceiver(ast, signature)
end

--- 按调用写法投影形参。调用匹配使用包含接收者的完整实参，冒号提示只展示用户要填的部分。
---@param vm VM
---@param signature VM.Signature
---@param colon boolean
---@return VM.Signature
function ls.vm.signatureForCall(vm, signature, colon)
    if colon == ls.vm.hasImplicitReceiver(vm, signature) then
        return signature
    end
    local copy = ls.util.tableMerge({}, signature)
    local args = signature.parameters
    if signature.asyncSlots then
        copy.asyncSlots = table.move(signature.asyncSlots, colon and 2 or 1, #args, colon and 1 or 2, {})
    end
    if colon then
        copy.parameters = table.move(args, 2, #args, 1, {})
    else
        copy.parameters = table.move(args, 1, #args, 2, { signature.receiver or { name = 'self', type = 'any' } })
    end
    return copy
end

--- 未标注的首参 self 使用声明类，显式类型（包括 any）保持原样。
---@async
---@param vm VM
---@param signature VM.Signature
---@param uri Uri
---@param classNode integer
---@return VM.Signature
function ls.vm.bindReceiverType(vm, signature, uri, classNode)
    local first = signature.parameters[1]
    if first?.name ~= 'self' or first.sourceType or first.type ~= 'any' then
        return signature
    end
    local ast = assert(vm.files[uri])
    local name = ast.data[classNode]
    if (ast.kind[classNode] ~= 'class' and ast.kind[classNode] ~= 'string') or type(name) ~= 'string' then
        return signature
    end
    local value = ls.vm.createType(name, vm:getBoundClasses(uri, uri, classNode))
    value.owner = vm
    value.generation = vm.valueGeneration
    local copy = ls.util.tableMerge({}, signature)
    copy.parameters = table.move(signature.parameters, 1, #signature.parameters, 1, {})
    copy.parameters[1] = ls.util.tableMerge({}, first)
    copy.parameters[1].type = name
    copy.parameters[1].value = value
    return copy
end

--- 只沿方法声明的词法接收者查类，不能从调用处的同名变量猜测 self。
---@async
---@param vm VM
---@param uri Uri
---@param graph VM.Graph
---@param nodeId integer|string
---@param signature VM.Signature
---@return VM.Signature
function ls.vm.bindMethodReceiver(vm, uri, graph, nodeId, signature)
    local receiver = graph.methodSignatures[nodeId]
    local first = signature.parameters[1]
    if not receiver or first?.name ~= 'self' then
        return signature
    end
    if first.expression and vm.files[signature.uri]?.kind[first.expression] == 'cat-generic' then
        local copy = ls.util.tableMerge({}, signature)
        copy.receiver = first
        return copy
    end
    if first.sourceType then return signature end
    local source, classNode = vm:getClassTypeDeclaration(uri, receiver)
    if source and classNode then
        return ls.vm.bindReceiverType(vm, signature, source, classNode)
    end
    local binding = graph.definitions[receiver]
    local factory = binding and vm:getFactoryClass(uri, binding)
    if factory then
        return ls.vm.bindReceiverType(vm, signature, uri, factory.node)
    end
    return signature
end

--- 从 LuaCats 注解组构造独立的重载签名集合。
---@async
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param nodeId integer
---@param annotation integer
---@param bindings? table<string, VM.ValuePack?>
---@return VM.OverloadSet? signatures
---@return boolean complete
function ls.vm.evaluateOverloadFunction(vm, uri, ast, graph, nodeId, annotation, bindings)
    local group = ast.annotationGroups[annotation]
    local generics, genericPacks, defaults = ls.vm.collectSignatureGenerics(ast, annotation)
    local signatures = {}
    local hasBaseSignature = false
    local nodiscard, nodiscardReason, elementWrites, recordWrites
    local current = annotation
    while current and ast.annotationGroups[current] == group do
        local kind = ast.kind[current]
        if kind == 'cat-overload' then
            if not appendOverload(signatures, vm, uri, ast.first[current], bindings, generics, genericPacks, defaults) then
                return nil, false
            end
        elseif kind == 'cat-nodiscard' then
            nodiscard = true
            nodiscardReason = guide.annotationReason(ast, current)
        elseif kind == 'cat-writes' then
            local expression = ast.kind[ast.next[ast.first[current]]]
            if expression == 'cat-write-element' then
                elementWrites = elementWrites or {}
                elementWrites[#elementWrites+1] = current
            elseif expression ~= 'cat-table' then
                recordWrites = recordWrites or {}
                recordWrites[#recordWrites+1] = current
            end
        elseif kind == 'cat-param' or kind == 'cat-return' or kind == 'cat-vararg' then
            hasBaseSignature = true
        end
        current = ast.next[current]
    end
    local method = graph.methodSignatures[nodeId] ~= nil
    if method then
        for i, signature in ipairs(signatures) do
            if signature.uri ~= uri then
                signature.methodOrigin = { uri = uri, node = nodeId }
            end
            signatures[i] = ls.vm.bindMethodReceiver(vm, uri, graph, nodeId, signature)
        end
    end
    if not hasBaseSignature then
        local parameters = ast.first[nodeId]
        local parameter = ast.first[parameters]
        local fixed, variadic = 0, false
        while parameter do
            if ast.kind[parameter] == 'param' then
                fixed = fixed + 1
            elseif ast.kind[parameter] == 'vararg-param' then
                variadic = true
            end
            parameter = ast.next[parameter]
        end
        for _, signature in ipairs(signatures) do
            local count, required, open = 0, 0, signature.variadic == true
            -- 冒号实现的固定参数不含 self，按相同口径检查是否已覆盖重载。
            local source = signature.uri and vm.files[signature.uri] or ast
            local first = method and ls.vm.hasExplicitReceiver(source, signature) and 2 or 1
            for slot = first, #signature.parameters do
                local entry = signature.parameters[slot]
                if entry.variadic or entry.spread then
                    open = true
                else
                    count = count + 1
                    if not entry.optional then
                        required = count
                    end
                end
            end
            if variadic and fixed > count or not variadic and (open or fixed < required or fixed > count) then
                hasBaseSignature = true
                break
            end
        end
    end
    if hasBaseSignature then
        local signature, complete = ls.vm.evaluateDeclaredSignature(vm, uri, ast, nodeId, annotation, bindings)
        if not complete or not signature then
            return nil, false
        end
        if method and signature.receiver then
            for _, overload in ipairs(signatures) do
                local source = overload.uri and vm.files[overload.uri] or ast
                if not ls.vm.hasExplicitReceiver(source, overload) then
                    overload.receiver = ls.vm.overloadReceiver(vm, signature, overload)
                end
            end
        end
        table.insert(signatures, 1, signature)
    end
    for _, signature in ipairs(signatures) do
        if nodiscard then
            signature.nodiscard = true
            signature.nodiscardReason = signature.nodiscardReason or nodiscardReason
        end
        signature.name = graph.functionNames?[nodeId]
        signature.narrowArguments = graph.narrowSignatures[nodeId]
        if not signature.effects then
            if recordWrites then
                signature.metatableWrites = ls.vm.signatureWrites(uri, ast, recordWrites, signature.parameters)
            end
            if elementWrites then
                signature.effects = ls.vm.signatureWrites(uri, ast, elementWrites, signature.parameters)
            end
        end
    end
    return { [overloadSetKind] = true, signatures = signatures }, true
end

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param callee integer
---@param group VM.Signature[]
---@param call VM.CallArguments
---@param index integer
---@param incomplete? integer
---@return VM.Signature[]?
---@return VM.CallArguments
---@return integer
local function parameterCandidates(context, uri, ast, callee, group, call, index, incomplete)
    local signatures = ls.vm.selectCallOverloadSignatures(context, uri, ast, callee, group, call)
    if index ~= incomplete then return signatures, call, index end
    while signatures and (#signatures > 1 or signatures[1]?.forwarding) do
        local inner, inputs, position = ls.vm.forwardedTarget(context.vm, signatures, call, index)
        if not inner or not inputs or not position then break end
        call, index = inputs, position
        signatures = ls.vm.selectCallOverloadSignatures(context, uri, ast, callee, inner.signatures or { inner }, call)
    end
    return signatures, call, index
end

--- 查询调用实参对应的签名参数值。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param callNode integer
---@param argumentIndex integer
---@param incompleteArgument? integer
---@param completionCallable? VM.Value
---@param onSource? fun(ast: LuaParser.Ast, node: integer)
---@return VM.ValuePack? values
---@return boolean complete
local function evaluateCallParameterValues(context, uri, ast, callNode, argumentIndex, incompleteArgument, completionCallable, onSource)
    local callee = ast.first[callNode]
    if not callee then
        return nil, false
    end
    local callable, complete = completionCallable, true
    if not callable then
        callable, complete = ls.vm.evaluateNode(context, uri, callee)
    end
    if not complete then
        return nil, false
    end
    local expanded, aliasesComplete = ls.vm.expandAliases(callable)
    if not aliasesComplete then
        return nil, false
    end
    ---@type VM.Signature[][]
    local groups = {}
    local failed = false
    ---@async
    ---@param value? VM.Value
    local function collect(value)
        if not value or failed then
            return
        end
        local union = ls.vm.asUnion(value)
        if union then
            for index = 1, union.n do
                collect(union[index])
            end
        elseif ls.vm.isOverloadSet(value) then
            groups[#groups+1] = value.signatures
        elseif ls.vm.isSignature(value) then
            groups[#groups+1] = value.parameterAlternatives and ls.vm.parameterSignatures(value) or { value }
        else
            local resolved, ok = ls.vm.resolveTableCall(context.vm, value, uri, callee)
            if not ok then
                failed = true
                return
            end
            if ls.vm.isOverloadSet(resolved) then
                groups[#groups+1] = resolved.signatures
            elseif resolved then
                groups[#groups+1] = { resolved }
            end
        end
    end
    collect(expanded)
    if failed then
        return nil, false
    end
    if #groups == 0 then
        return { n = 0 }, true
    end
    local call
    call, complete = ls.vm.evaluateCallArguments(context, uri, ast, callee, incompleteArgument)
    if not complete or not call then
        return nil, false
    end
    local values = { n = 0 }
    for _, alternative in ipairs(call.arguments.alternatives or { call.arguments }) do
        local arguments = alternative
        if incompleteArgument then
            arguments = { n = math.max(alternative.n, incompleteArgument), variadic = alternative.variadic }
            for index = 1, arguments.n do
                arguments[index] = index == incompleteArgument and ls.vm.typeValue('any') or alternative[index]
            end
        end
        local candidate = callArguments.branch(call, arguments)
        candidate.incompleteTail = incompleteArgument == arguments.n
        for _, group in ipairs(groups) do
            local signatures, inputs, index = parameterCandidates(
                context, uri, ast, callee, group, candidate, argumentIndex, incompleteArgument
            )
            if not signatures then
                return nil, false
            end
            for _, signature in ipairs(signatures) do
                local active = ls.vm.forwardedSignature(context, uri, ast, callee, signature, inputs)
                local full = ls.vm.signatureForCall(context.vm, active, false)
                local entry = ls.vm.signatureParameterAt(full, index)
                if entry then
                    local value = entryValue(entry)
                    local constraint = entry.generic and signature.generics[entry.type]
                    if signature.uri and (constraint == true or incompleteArgument and entry.expression) then
                        local position = incompleteArgument and incompleteArgument ~= argumentIndex and incompleteArgument or index
                        local inferred, resolved = ls.vm.inferExpectedParameter(
                            context, uri, ast, signature, entry, inputs, position
                        )
                        if resolved then
                            value = ls.vm.signatureInputElement(entry, inferred)
                        end
                    elseif incompleteArgument and type(constraint) == 'number' and signature.uri then
                        local complete
                        value, complete = ls.vm.evaluateGenericConstraint(
                            context.vm, signature, entry.type, constraint, signature.outerBindings
                        )
                        if not complete then
                            return nil, false
                        end
                    end
                    if onSource then
                        local source = entry.argumentSource?.uri or active.uri
                        local node = entry.argumentSource?.node or entry.sourceType
                        if type(constraint) == 'number' then
                            source, node = ls.vm.genericConstraintSource(signature, entry.type), constraint
                        end
                        local sourceAst = source and context.vm.files[source]
                        if sourceAst and node then
                            onSource(sourceAst, node)
                        end
                    end
                    values.n = values.n + 1
                    values[values.n] = value
                end
            end
        end
    end
    return values, true
end

---@class VM.SignatureOverloadAPI
---@field evaluateCallParameterValues async fun(context: VM.Evaluation, uri: Uri, ast: LuaParser.Ast, callNode: integer, argumentIndex: integer, incompleteArgument?: integer, completionCallable?: VM.Value, onSource?: fun(ast: LuaParser.Ast, node: integer)): VM.ValuePack?, boolean
local api = {
    evaluateCallParameterValues = evaluateCallParameterValues,
}

return api
