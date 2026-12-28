---@class VM.OverloadSet
---@field groupedParameters? true
---@field [table] boolean?
---@field signatures VM.Signature[]

---@class VM.ParameterQuery
---@field [integer] table<VM.Signature, VM.Signature>
---@field alternatives? VM.ParameterQuery[] # 每条实参序列独立复用对应的尾部

---@class VM.CallArguments
---@field incompleteTail? boolean
---@field deferredCallbacks? boolean
---@field ambiguousCallbacks? table<integer, true> # 各组实参未能共同确定输入的回调位置
---@field contextArgument? integer # 仅用其他实参确定此位置的签名
---@field editingArgument? integer # 签名帮助中光标所在的实参
---@field signatureHelp? boolean # 展示尚未填入的形参
---@field requireMatch? boolean # 没有匹配的重载时不回退到候选列表
---@field parameterQuery? VM.ParameterQuery # 本次形参查询中共享同一段尾实参的转发结果
---@field arguments VM.ValuePack
---@field tableLiterals table<integer, true?>
---@field literalBases? table<integer, VM.LiteralBase>
---@field tableValueNodes table<table, integer>

local constructor = require 'vm.constructor-check'
local classCall = require 'vm.generic-class-call'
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
                    if template and ast.kind[node] == 'cat-function' then
                        for i = first, #signatures do
                            classCall.attach(signatures[i], template, ast)
                        end
                    end
                    if factory and not isCall then
                        for i = first, #signatures do
                            local signature = signatures[i]
                            if signature.returns[1]?.type == abstract.type then
                                signature.constructorView = true
                            end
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

--- 解析直接函数、函数别名或类声明提供的调用签名。
---@async
---@param vm VM
---@param value? VM.Value
---@return VM.Signature|VM.OverloadSet|nil
function ls.vm.resolveCallable(vm, value)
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
    local source, owner = classCall.owner(vm, value)
    if source and owner then
        value = classCall.tableType(vm, source, owner) or value
    end
    if ls.vm.asType(value)?.classes then
        local overloads = ls.vm.classCallOverloads(vm, value)
        return overloads
    end
    return nil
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
    return ls.vm.resolveCallable(vm, value)
end

--- 判断签名是否来自冒号方法声明。
---@param vm VM
---@param signature VM.Signature
---@return boolean
function ls.vm.isMethodSignature(vm, signature)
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
    local nodiscard, elementWrites
    local current = annotation
    while current and ast.annotationGroups[current] == group do
        local kind = ast.kind[current]
        if kind == 'cat-overload' then
            if not appendOverload(signatures, vm, uri, ast.first[current], bindings, generics, genericPacks, defaults) then
                return nil, false
            end
        elseif kind == 'cat-nodiscard' then
            nodiscard = true
        elseif kind == 'cat-writes' and ast.kind[ast.next[ast.first[current]]] == 'cat-write-element' then
            elementWrites = elementWrites or {}
            elementWrites[#elementWrites+1] = current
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
        if nodiscard then signature.nodiscard = true end
        signature.name = graph.functionNames?[nodeId]
        signature.narrowArguments = graph.narrowSignatures[nodeId]
        if elementWrites and not signature.effects then
            signature.effects = ls.vm.signatureWrites(uri, ast, elementWrites, signature.parameters)
        end
    end
    return { [overloadSetKind] = true, signatures = signatures }, true
end

---@param entry VM.SignatureEntry?
---@return VM.Value?
local function entryValue(entry)
    if not entry or entry.generic then
        return ls.vm.typeValue('any')
    end
    if entry.value ~= nil then
        return entry.value
    end
    if entry.type == 'nil' then
        return nil
    end
    return ls.vm.typeValue(entry.type)
end

---@alias VM.CheckExpression async fun(signature: VM.Signature, parameter: VM.SignatureEntry, actual?: VM.Value): boolean?
---@alias VM.ArgumentMatch table<integer, true>
---@alias VM.SignaturePack { n: integer, [integer]: VM.Value?, variadic?: boolean }

---@param signature VM.Signature
---@param side 'parameters'|'returns'
---@return VM.SignaturePack?
local function signaturePack(signature, side)
    if next(signature.generics) then
        return nil
    end
    local pack = { n = 0 }
    for _, entry in ipairs(signature[side]) do
        if entry.expression or entry.generic then
            return nil
        end
        if entry.spread and entry.pack then
            for index = 1, entry.pack.n do
                pack.n = pack.n + 1
                pack[pack.n] = entry.pack[index]
            end
            if entry.pack.variadic then pack.variadic = true end
        else
            local value = entryValue(entry)
            if entry.optional then
                local members = ls.vm.createUnion()
                members:add(value)
                members:add(nil)
                value = members:result()
            end
            pack.n = pack.n + 1
            pack[pack.n] = value
            pack.variadic = entry.variadic or entry.spread or nil
        end
    end
    if side == 'parameters' and signature.variadic then
        pack.n = pack.n + 1
        local variadicValue = signature.variadicValue
        if variadicValue == nil then
            variadicValue = signature.variadicType
                and ls.vm.typeValue(signature.variadicType)
                or ls.vm.typeValue('any')
        end
        pack[pack.n] = variadicValue
        pack.variadic = true
    end
    return pack
end

local maxGuardOverloads = 64

---@param callee? VM.Value
---@param visit fun(parameter: VM.Value?, result: VM.Value?, basic?: string)
---@param allowClasses? boolean
---@param booleanTest? boolean
---@return boolean
local function eachLiteralOverload(callee, visit, allowClasses, booleanTest)
    if not ls.vm.isOverloadSet(callee) then
        return false
    end
    local count = #callee.signatures
    if count < 2 or booleanTest and count > maxGuardOverloads then
        return false
    end
    for _, signature in ipairs(callee.signatures) do
        local parameters = signaturePack(signature, 'parameters')
        local returns = signaturePack(signature, 'returns')
        if  not parameters or parameters.n ~= 1 or parameters.variadic
        or  not returns or returns.n ~= 1 or returns.variadic then
            return false
        end
        local parameter = parameters[1]
        local name = ls.vm.valueType(parameter)
        local basic = ls.vm.isBasicType(name) and ls.vm.sameTypeMember(parameter, ls.vm.typeValue(name))
        if not basic and (not allowClasses or count > maxGuardOverloads or not ls.vm.asType(parameter)?.classes) then
            return false
        end
        local result = returns[1]
        if type(result) == 'table' or booleanTest and type(result) ~= 'boolean' then
            return false
        end
        visit(parameter, result, basic and name or nil)
    end
    return true
end

--- 只有一个重载能返回目标字面量时，取其形参类型。
---@param callee? VM.Value
---@param tag string
---@return VM.Value?
function ls.vm.uniqueLiteralParameter(callee, tag)
    local result, count = nil, 0
    local complete = eachLiteralOverload(callee, function (parameter, literal)
        if literal == tag then
            result = parameter
            count = count + 1
        end
    end)
    if complete and count == 1 then
        return result
    end
    return nil
end

local truthyKinds = { 'number', 'string', 'table', 'function', 'thread', 'userdata' }

---@param input? VM.Value
---@param jit? boolean
---@return VM.Value? domain
---@return boolean truthy
local function guardDomain(input, jit)
    local members = ls.vm.asUnion(input)
    local truthy = ls.vm.asType(input)?.type == 'truly'
    if members then
        for _, member in members:each() do
            if ls.vm.asType(member)?.type == 'truly' then
                truthy = true
                break
            end
        end
    end
    if not truthy then return input, false end
    local domain = ls.vm.createUnion()
    domain:add(true)
    for _, name in ipairs(truthyKinds) do
        domain:add(ls.vm.typeValue(name))
    end
    if jit then domain:add(ls.vm.typeValue('cdata')) end
    if members then
        for _, member in members:each() do
            if ls.vm.asType(member)?.type ~= 'truly' then domain:add(member) end
        end
    end
    return domain:result(), true
end

--- 从单实参的字面量返回重载中取得比较允许的参数类型。
---@async
---@param callee? VM.Value
---@param argument? VM.Value
---@param literal VM.FlowKey
---@param equal boolean
---@param booleanTest? boolean
---@param jit? boolean
---@return VM.Value? constraint
---@return boolean complete
---@return boolean? filtered 已按原实参排除不匹配的成员
function ls.vm.comparedCallParameter(callee, argument, literal, equal, booleanTest, jit)
    local input, resolved = ls.vm.expandAliases(argument)
    if not resolved then return nil, false end
    local domain, truthy = guardDomain(input, jit)
    local allowed, matched = ls.vm.createUnion(), ls.vm.createUnion()
    local excluded
    if not equal and not booleanTest then
        local kind = ls.vm.asType(input)?.type
        if kind == 'any' or kind == 'unknown' or truthy then
            excluded = ls.vm.createUnion()
        end
    end
    local integer, float = false, false
    local complete = eachLiteralOverload(callee, function (parameter, result, basic)
        if basic == 'integer' then integer = true end
        if basic == 'float' then float = true end
        allowed:add(parameter)
        if (result == literal) == equal then
            matched:add(parameter)
        elseif excluded then
            excluded:add(parameter)
        end
    end, true, booleanTest)
    if integer and float then allowed:add(ls.vm.typeValue('number')) end
    if not complete or matched.n == 0 or ls.vm.isSubtype(domain, allowed:result()) ~= true then
        return nil, false
    end
    if excluded then
        if excluded.n == 0 then return nil, false end
        return ls.vm.subtractTypes(input, excluded:result()), true, truthy
    end
    return matched:result(), true
end

--- 获取比较补全所需的完整字面量返回集合，不受当前实参限制。
---@async
---@param vm VM
---@param uri Uri
---@param node integer
---@return VM.Value? value
---@return boolean complete
function ls.vm.comparedCallResults(vm, uri, node)
    local ast = vm.files[uri]
    if not ast then
        return nil, false
    end
    while ast.kind[node] == 'paren' do
        node = ast.first[node]
    end
    if ast.kind[node] == 'read' then
        local graph = vm:getGraph(uri)
        local declaration = graph?.definitions[node]
        if not graph or not declaration or graph.reassignedLocals[declaration]
        or graph.castTargets[declaration] or graph.declaredTypes[declaration] then
            return nil, false
        end
        local slot = graph.declaredReturnSlots[declaration]
        if not slot or slot.index ~= 1 then
            return nil, false
        end
        node = slot.call
    end
    if ast.kind[node] ~= 'call' or ls.vm.hasSafeChain(ast, node) then
        return nil, false
    end
    local callee, complete = vm:evaluate(uri, assert(ast.first[node]))
    if not complete then
        return nil, false
    end
    local members = ls.vm.createUnion()
    if not eachLiteralOverload(callee, function (_, result)
        members:add(result)
    end, true) then
        return nil, false
    end
    return members:result(), true
end

---@param pack VM.SignaturePack
---@param index integer
---@return VM.Value?
local function packValue(pack, index)
    if pack.variadic and index >= pack.n then
        return pack[pack.n]
    end
    return pack[index]
end

--- 读取值包的指定槽，并合并各条候选序列的对应值。
---@param pack VM.ValuePack
---@param index integer
---@return VM.Value?
function ls.vm.selectPackValue(pack, index)
    local alternatives = pack.alternatives
    if not alternatives then
        return packValue(pack, index)
    end
    local values = ls.vm.createUnion()
    for _, alternative in ipairs(alternatives) do
        values:add(packValue(alternative, index))
    end
    return values:result()
end

---@async
---@param source VM.SignaturePack
---@param target VM.SignaturePack
---@param strict boolean
---@param seen? table<any, any>
---@param depth? integer
---@return boolean?
local function packCanCast(source, target, strict, seen, depth)
    local complete = true
    for index = 1, math.max(source.n, target.n) do
        if not target.variadic and index > target.n then
            break
        end
        if  index > source.n
        and not source.variadic
        and target.variadic
        and index >= target.n then
            break
        end
        local compatible
        if strict then
            compatible = ls.vm.isSubtype(
                packValue(source, index),
                packValue(target, index),
                seen,
                (depth or 0) + 1
            )
        else
            compatible = ls.vm.canCast(
                packValue(source, index),
                packValue(target, index),
                seen,
                (depth or 0) + 1
            )
        end
        if compatible == false then
            return false
        end
        if compatible == nil then
            complete = false
        end
    end
    return complete or nil
end

--- 按目标签名的返回契约检查调用点已求出的返回序列。
---@async
---@param signature VM.Signature
---@param results VM.ValuePack
---@param comparisons table<any, any>
---@return boolean?
function ls.vm.acceptsReturnPack(signature, results, comparisons)
    local target = signaturePack(signature, 'returns')
    if not target then return nil end
    return packCanCast(results, target, false, comparisons)
end

---@async
---@param source VM.Signature
---@param target VM.Signature
---@param strict boolean
---@param seen? table<any, any>
---@param depth? integer
---@return boolean?
local function signatureCanCast(source, target, strict, seen, depth)
    local sourceParameters = signaturePack(source, 'parameters')
    local sourceReturns = signaturePack(source, 'returns')
    if not sourceParameters or not sourceReturns then return nil end
    local targetParameters = source == target and sourceParameters or signaturePack(target, 'parameters')
    local targetReturns = source == target and sourceReturns or signaturePack(target, 'returns')
    if not targetParameters or not targetReturns then return nil end
    local parameters = packCanCast(targetParameters, sourceParameters, strict, seen, depth)
    if parameters == false then
        return false
    end
    local returns = packCanCast(sourceReturns, targetReturns, strict, seen, depth)
    if returns == false then
        return false
    end
    if parameters == true and returns == true then
        return true
    end
    return nil
end

---@param value VM.Signature|VM.OverloadSet
---@return VM.Signature[]
local function signatureList(value)
    if ls.vm.isOverloadSet(value) then
        return value.signatures
    end
    return { value }
end

--- 判断源签名集合能否覆盖目标的每个签名，可选择按类型包含关系判断。
---@async
---@param source VM.Signature|VM.OverloadSet
---@param target VM.Signature|VM.OverloadSet
---@param strict? boolean
---@param seen? table<any, any>
---@param depth? integer
---@return boolean?
function ls.vm.signatureCanCast(source, target, strict, seen, depth)
    local sources = signatureList(source)
    local targets = signatureList(target)
    ---@type table<Uri, table<integer, VM.Signature>>?
    local byUri
    if sources ~= targets and #sources > 1 and #targets > 1 then
        byUri = {}
        for _, signature in ipairs(sources) do
            if signature.uri and signature.node then
                local nodes = byUri[signature.uri] or {}
                nodes[signature.node] = signature
                byUri[signature.uri] = nodes
            end
        end
    end
    local complete = true
    for index, targetSignature in ipairs(targets) do
        local candidate = sources[index] == targetSignature and targetSignature
                       or byUri?[targetSignature.uri]?[targetSignature.node]
        if candidate and candidate ~= sources[1]
        and signatureCanCast(candidate, targetSignature, strict == true, seen, depth) then
            goto covered
        end
        local matched = false
        local uncertain = false
        for _, sourceSignature in ipairs(sources) do
            local compatible = signatureCanCast(
                sourceSignature,
                targetSignature,
                strict == true,
                seen,
                depth
            )
            if compatible then
                matched = true
                break
            end
            if compatible == nil then
                uncertain = true
            end
        end
        if not matched then
            if not uncertain then
                return false
            end
            complete = false
        end
        ::covered::
    end
    return complete or nil
end

---@param ast LuaParser.Ast
---@param nodeId? integer
---@return true?
local function isTableLiteral(ast, nodeId)
    while ast.kind[nodeId] == 'paren' do
        nodeId = ast.first[nodeId]
    end
    return ast.kind[nodeId] == 'table' or nil
end

---@param ast LuaParser.Ast
---@param tableValueNodes table<table, integer>
---@param value? VM.Value
---@param node integer
local function recordTableValue(ast, tableValueNodes, value, node)
    while ast.kind[node] == 'paren' do
        node = ast.first[node]
    end
    if ls.vm.asType(value)?.tuple or ls.vm.asUnion(value) then
        tableValueNodes[value] = node
    elseif type(value) == 'table'
    and getmetatable(value) == nil
    and not ls.vm.asType(value)
    and not ls.vm.asUnion(value)
    and not ls.vm.isSignature(value) then
        tableValueNodes[value] = node
    end
end

--- 将末位调用的各条返回路径追加到已有实参。
---@async
---@param arguments VM.ValuePack
---@param tail VM.ValuePack
---@return VM.ValuePack
function ls.vm.appendCallTail(arguments, tail)
    local prefixes = arguments.alternatives
    if prefixes then
        if not ls.vm.canCombinePacks(prefixes, tail.alternatives) then
            tail = table.move(tail, 1, tail.n, 1, { n = tail.n, variadic = tail.variadic })
        end
        local combinations = {}
        for _, prefix in ipairs(prefixes) do
            local copy = table.move(prefix, 1, prefix.n, 1, { n = prefix.n })
            combinations[#combinations+1] = ls.vm.appendCallTail(copy, tail)
        end
        return ls.vm.mergeReturnPacks(combinations)
    end
    if not tail.alternatives then
        for index = 1, tail.n do
            arguments.n = arguments.n + 1
            arguments[arguments.n] = tail[index]
        end
        arguments.variadic = tail.variadic
        return arguments
    end
    local alternatives = {}
    for _, values in ipairs(tail.alternatives) do
        local combined = { n = arguments.n, variadic = values.variadic }
        for index = 1, arguments.n do
            combined[index] = arguments[index]
        end
        for index = 1, values.n do
            combined.n = combined.n + 1
            combined[combined.n] = values[index]
        end
        alternatives[#alternatives+1] = combined
    end
    return ls.vm.mergeReturnPacks(alternatives)
end

--- 形成调用的规范化实参，并登记每个表值的来源节点。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param callee? integer
---@param incompleteArgument? integer
---@param allowUnknown? boolean 用 any 补齐无法求值的单值实参，保留其他已知实参
---@param deferCallbacks? boolean
---@return VM.CallArguments? call
---@return boolean complete
function ls.vm.evaluateCallArguments(context, uri, ast, callee, incompleteArgument, allowUnknown, deferCallbacks)
    local graph = incompleteArgument and context.callbacks and context.vm:getBindings(uri)
    local deferred
    local tableValueNodes = {}
    local arguments = { n = 0 }
    local tableLiterals = {}
    local literalBases
    if ast.kind[callee] == 'method' or ast.kind[callee] == 'safe-method' then
        local receiverNode = assert(ast.first[callee])
        local receiver, complete = ls.vm.evaluateNode(context, uri, receiverNode)
        if not complete then
            return nil, false
        end
        if ast.kind[callee] == 'safe-method' or ls.vm.hasSafeChain(ast, receiverNode) then
            local hasValue, ignored
            receiver, hasValue, ignored, complete = ls.vm.splitChain(
                context.vm, uri, receiverNode, receiver, ast.kind[callee] == 'safe-method', context.fieldQuery)
            if not complete or not hasValue then
                return nil, false
            end
        end
        arguments.n = 1
        arguments[1] = receiver
        tableLiterals[1] = isTableLiteral(ast, receiverNode)
        recordTableValue(ast, tableValueNodes, receiver, receiverNode)
    end
    local offset = arguments.n
    local unresolved = 0
    local argument = ast.next[callee]
    while argument do
        local following = ast.next[argument]
        local expand = not following and ls.vm.isCall(ast.kind[argument])
        local value, complete
        local recursionCount = context.recursionCount
        if arguments.n + 1 == incompleteArgument then
            value, complete = ls.vm.typeValue('any'), true
            expand = false
        elseif graph then
            local node = argument
            while ast.kind[node] == 'paren' do node = ast.first[node] end
            local fn = ast.kind[node] == 'function' and node or graph.declaredInitializers[graph.definitions[node]]
            local site = graph.uniqueCalls?[fn]
            if site and site.callee == callee and (deferCallbacks or context.callbacks?[site] == false) then
                value, complete = ls.vm.typeValue('function'), true
                deferred = deferCallbacks
                expand = false
            end
        end
        if not complete then
            value, complete = ls.vm.evaluateNode(context, uri, argument, expand and 0 or nil)
        end
        if not complete then
            if not allowUnknown or context.recursionCount ~= recursionCount
            or expand or not following and ast.kind[argument] == 'varargs' then
                return nil, false
            end
            unresolved = unresolved + 1
            value = ls.vm.typeValue('any')
        end
        if expand then
            if type(value) ~= 'table' then
                return nil, false
            end
            if value.signature?.inferredReturnCount ~= 0 then
                for index = 1, value.n do
                    recordTableValue(ast, tableValueNodes, value[index], argument)
                end
                arguments = ls.vm.appendCallTail(arguments, value)
            end
        else
            arguments.n = arguments.n + 1
            arguments[arguments.n] = value
            -- 末尾裸 ... 可以展开为零至多个值，括号和非末尾位置只传一个。
            if not following and ast.kind[argument] == 'varargs' and arguments.n ~= incompleteArgument then
                arguments.variadic = true
            end
            tableLiterals[arguments.n] = isTableLiteral(ast, argument)
            local base, kept = constructor.literalSource(context.vm, uri, ast, argument, value)
            if base and kept == nil then
                literalBases = literalBases or {}
                literalBases[arguments.n] = base
            end
            recordTableValue(ast, tableValueNodes, value, argument)
        end
        argument = following
    end
    if unresolved > 0 and arguments.n == offset + unresolved then
        return nil, false
    end
    if not incompleteArgument then
        arguments = ls.vm.projectPackReads(context.vm, uri, ast, ast.next[callee], offset, arguments)
    end
    return {
        arguments = arguments,
        tableLiterals = tableLiterals,
        deferredCallbacks = deferred,
        literalBases = literalBases,
        tableValueNodes = tableValueNodes,
    }, true
end

---@async
---@param signature VM.Signature
---@param resolveGeneric? async fun(signature: VM.Signature, parameter: VM.SignatureEntry): VM.Value?, boolean
---@param checkExpression? VM.CheckExpression
---@return integer min
---@return integer? max
local function parameterRange(signature, resolveGeneric, checkExpression)
    local minimum = 0
    ---@type integer?
    local maximum = #signature.parameters
    for index, parameter in ipairs(signature.parameters) do
        if parameter.variadic or parameter.spread then
            maximum = nil
        elseif not parameter.optional then
            local expected = entryValue(parameter)
            if parameter.generic and resolveGeneric then
                local value, complete = resolveGeneric(signature, parameter)
                if complete then
                    expected = value
                end
            end
            local _, _, hasNil, complete = ls.vm.splitNil(expected)
            ---@type boolean?
            local canOmit = not complete or hasNil
            if parameter.expression and checkExpression then
                canOmit = checkExpression(signature, parameter, nil)
            end
            if canOmit == false then
                minimum = index
            end
        end
    end
    if signature.variadic then
        maximum = nil
    end
    return minimum, maximum
end

---@param signature VM.Signature
---@param arguments VM.ValuePack
---@param contextArgument? integer
---@return boolean
local function differentLiteral(signature, arguments, contextArgument)
    local fixed = arguments.variadic and arguments.n - 1 or arguments.n
    for index = 1, fixed do
        local actual = arguments[index]
        if index ~= contextArgument and type(actual) == 'string' then
            local parameter = ls.vm.signatureParameterAt(signature, index)
            if parameter and not parameter.generic and not parameter.expression
            and type(parameter.value) == 'string' and parameter.value ~= actual then
                return true
            end
        end
    end
    return false
end

---@async
---@param signature VM.Signature
---@param arguments VM.ValuePack
---@param checkExpression? VM.CheckExpression
---@param resolveGeneric? async fun(signature: VM.Signature, parameter: VM.SignatureEntry): VM.Value?, boolean
---@param strict? boolean
---@param contextArgument? integer
---@param literalBases? table<integer, VM.LiteralBase>
---@param comparisons? table<any, any>
---@return boolean
---@return VM.ArgumentMatch special
local function matchesArguments(signature, arguments, checkExpression, resolveGeneric, strict, contextArgument, literalBases, comparisons)
    local special = {}
    local count = arguments.n
    if arguments.variadic then
        count = math.max(count, #signature.parameters)
    end
    for index = 1, count do
        local actual = ls.vm.selectPackValue(arguments, index)
        local parameter = ls.vm.signatureParameterAt(signature, index)
        if not parameter then
            if arguments.variadic and index >= arguments.n then
                break
            end
            return false, special
        end
        if index == contextArgument then goto continue end
        local expected = entryValue(parameter)
        if parameter.generic and not parameter.variadic and resolveGeneric then
            local value, complete = resolveGeneric(signature, parameter)
            if complete then
                expected = value
            end
        end
        if comparisons?.recordInput and type(actual) == 'table' then
            actual = comparisons.recordInput(actual, expected) or actual
        end
        if strict then
            local kind = ls.vm.valueType(actual)
            if (kind == 'any' or kind == 'unknown') and ls.vm.valueType(expected) ~= 'any' then
                return false, special
            end
            local target = ls.vm.asType(expected)?.classes?[1]
            local value = ls.vm.asType(actual)
            if target and not value?.owner?:findAncestor(value, target) then
                return false, special
            end
        end
        local members = ls.vm.asUnion(actual)
        local matched = false
        local count = members and members.n or 1
        for memberIndex = 1, count do
            local member = actual
            if members then
                member = members[memberIndex]
            end
            if member == nil and parameter.optional then
                matched = true
            else
                if parameter.expression and checkExpression then
                    local compatible = checkExpression(signature, parameter, member)
                    if compatible == false then goto nextMember end
                end
                local base = not strict and literalBases?[index]
                local forward = base and constructor.acceptsLiteral(expected, base)
                             or ls.vm.canCast(member, expected, comparisons)
                if forward == true then
                    matched = true
                    if type(member) == 'table' and ls.vm.isSubtype(member, expected, comparisons) == false then
                        special[index] = true
                    end
                elseif not strict and type(member) == 'table'
                and ls.vm.isSubtype(expected, member, comparisons) == true then
                    matched = true
                    special[index] = true
                end
            end
            ::nextMember::
        end
        if not matched then
            return false, special
        end
        ::continue::
    end
    return true, special
end

---@async
---@param left VM.SignatureEntry?
---@param right VM.SignatureEntry?
---@return boolean?
local function isMoreExact(left, right)
    if not left or not right then
        return nil
    end
    return ls.vm.isMoreSpecific(entryValue(left), entryValue(right))
end

---@async
---@param left VM.Signature
---@param right VM.Signature
---@param arguments VM.ValuePack
---@param leftSpecial VM.ArgumentMatch
---@param rightSpecial VM.ArgumentMatch
---@param checkExpression? VM.CheckExpression
---@param strict? boolean
---@return boolean?
local function compareSignatures(left, right, arguments, leftSpecial, rightSpecial, checkExpression, strict)
    if strict then
        local preferred
        for index = 1, arguments.n do
            local a, b = left.parameters[index], right.parameters[index]
            local more = isMoreExact(a, b)
            if more == nil then
                local actual = arguments[index]
                local same = ls.vm.sameTypeMember(actual, entryValue(a))
                if same ~= ls.vm.sameTypeMember(actual, entryValue(b)) then
                    more = same
                end
            end
            if more ~= nil then
                if preferred ~= nil and preferred ~= more then
                    return nil
                end
                preferred = more
            end
        end
        return preferred
    end
    local preferred
    for index = 1, arguments.n do
        if leftSpecial[index] ~= rightSpecial[index] then
            if ls.vm.asType(arguments[index])?.type ~= 'float' then return nil end
            local moreExact = rightSpecial[index] == true
            local exact = moreExact and left or right
            local converted = moreExact and right or left
            if  ls.vm.signatureParameterAt(exact, index)?.type ~= 'float'
            or  ls.vm.signatureParameterAt(converted, index)?.type ~= 'integer' then
                return nil
            end
            if preferred ~= nil and preferred ~= moreExact then return nil end
            preferred = moreExact
        end
    end
    for index = 1, arguments.n do
        if type(arguments[index]) ~= 'table' then
            local moreExact = isMoreExact(ls.vm.signatureParameterAt(left, index), ls.vm.signatureParameterAt(right, index))
            if moreExact ~= nil then
                return moreExact
            end
        end
    end
    if not checkExpression then
        return preferred
    end
    for index = 1, arguments.n do
        if leftSpecial[index] ~= rightSpecial[index] then goto continue end
        if type(arguments[index]) == 'table' then
            local leftParameter = ls.vm.signatureParameterAt(left, index)
            local rightParameter = ls.vm.signatureParameterAt(right, index)
            if not leftParameter or not rightParameter then
                return nil
            end
            local moreExact
            if leftParameter.expression and rightParameter.generic then
                if checkExpression(left, leftParameter, arguments[index]) ~= true then
                    return nil
                end
                moreExact = true
            elseif rightParameter.expression and leftParameter.generic then
                if checkExpression(right, rightParameter, arguments[index]) ~= true then
                    return nil
                end
                moreExact = false
            elseif leftParameter.generic and rightParameter.generic then
                if leftParameter.type ~= rightParameter.type
                or left.generics[leftParameter.type] ~= right.generics[rightParameter.type] then
                    return nil
                end
            elseif leftParameter.expression or rightParameter.expression
            or leftParameter.optional ~= rightParameter.optional
            or not ls.vm.sameTypeMember(entryValue(leftParameter), entryValue(rightParameter)) then
                return nil
            end
            if moreExact ~= nil then
                if preferred ~= nil and preferred ~= moreExact then
                    return nil
                end
                preferred = moreExact
            end
        end
        ::continue::
    end
    return preferred
end

---@param signature VM.Signature
---@param argumentCount integer
---@return integer
local function arityDistance(signature, argumentCount)
    local last = signature.parameters[#signature.parameters]
    local variadic = signature.variadic or last?.variadic or last?.spread
    local count = #signature.parameters - ((last?.variadic or last?.spread) and 1 or 0)
    if variadic and argumentCount >= count then
        return 0
    end
    return math.abs(count - argumentCount)
end

---@async
---@param signatures VM.Signature[]
---@param arguments VM.ValuePack
---@param checkExpression? VM.CheckExpression
---@param resolveGeneric? async fun(signature: VM.Signature, parameter: VM.SignatureEntry): VM.Value?, boolean
---@param strict? boolean
---@param incompleteTail? boolean
---@param contextArgument? integer
---@param literalBases? table<integer, VM.LiteralBase>
---@param recordInput? async fun(actual: table, expected?: VM.Value): table?
---@return VM.Signature[]?
---@return boolean? fallback
local function selectOverloadSignatures(signatures, arguments, checkExpression, resolveGeneric, strict, incompleteTail, contextArgument, literalBases, recordInput)
    if not strict and #signatures > 1 then
        arguments = ls.vm.literalArguments(arguments)
    end
    local feasible = {}
    local argumentMin = arguments.variadic and arguments.n - 1 or arguments.n
    for _, signature in ipairs(signatures) do
        local minimum, maximum = parameterRange(signature, resolveGeneric, checkExpression)
        if (incompleteTail or arguments.variadic or arguments.n >= minimum)
        and (not maximum or argumentMin <= maximum) then
            feasible[#feasible+1] = signature
        end
    end
    if not strict and #feasible > 1 and feasible[#feasible].fieldDepth then
        local filtered = ls.vm.selectFieldSignatures(feasible, arguments, contextArgument)
        if filtered ~= feasible then
            feasible, signatures = filtered, filtered
        end
    end
    local candidates = {}
    local specialBySignature = {}
    local comparisons = #feasible > 1 and { overloadCasts = {} } or nil
    if recordInput then
        comparisons = comparisons or {}
        comparisons.recordInput = recordInput
    end
    for _, signature in ipairs(feasible) do
        if #feasible > 8 and differentLiteral(signature, arguments, contextArgument) then goto continue end
        local matched, special = matchesArguments(
            signature, arguments, checkExpression, resolveGeneric, strict, contextArgument, literalBases, comparisons
        )
        if matched then
            candidates[#candidates+1] = signature
            specialBySignature[signature] = special
        end
        ::continue::
    end
    if #candidates == 0 then
        if strict or contextArgument then return {} end
        return ls.vm.preferLiteralSignatures(signatures, arguments), true
    end
    if not strict and #candidates > 1 then
        candidates = ls.vm.preferLiteralSignatures(candidates, arguments)
    end
    if contextArgument or incompleteTail or #candidates == 1 then
        return candidates
    end
    local distance = math.huge
    for _, signature in ipairs(candidates) do
        distance = math.min(distance, arityDistance(signature, arguments.n))
    end
    local nearest = {}
    for _, signature in ipairs(candidates) do
        if arityDistance(signature, arguments.n) == distance then
            nearest[#nearest+1] = signature
        end
    end
    local best = {}
    for _, candidate in ipairs(nearest) do
        local dominated = false
        for _, other in ipairs(nearest) do
            if  other ~= candidate
            and compareSignatures(other, candidate, arguments, specialBySignature[other], specialBySignature[candidate], checkExpression, strict) == true then
                dominated = true
                break
            end
        end
        if not dominated then
            best[#best+1] = candidate
        end
    end
    if #best > 0 then
        return best
    end
end

--- 按实参与原型宽窄筛选签名。
---@async
---@param signatures VM.Signature[]
---@param arguments VM.ValuePack
---@return VM.Signature[]?
function ls.vm.selectOverloadSignatures(signatures, arguments)
    return (selectOverloadSignatures(signatures, arguments))
end

---@param actual? VM.Value
---@param expected? VM.Value
---@param seen table<table, table<table, true>>
---@return boolean
local function hasUnknownRecordField(actual, expected, seen)
    local target = ls.vm.asType(expected)
    if target?.type == 'any' or target?.type == 'unknown' then
        return false
    end
    local source = ls.vm.asType(actual)
    if source?.type == 'any' or source?.type == 'unknown' then
        return true
    end
    local members = ls.vm.asUnion(actual)
    if members then
        for _, member in members:each() do
            if hasUnknownRecordField(member, expected, seen) then
                return true
            end
        end
    end
    if not source or not target then return false end
    local sourceFields, targetFields = source.fields, target.fields
    if not sourceFields or not targetFields then return false end
    local targets = seen[source]
    if not targets then
        targets = {}
        seen[source] = targets
    elseif targets[target] then
        return false
    end
    targets[target] = true
    for _, field in ipairs(targetFields) do
        for _, candidate in ipairs(sourceFields) do
            if candidate.name == field.name and hasUnknownRecordField(candidate.value, field.value, seen) then
                return true
            end
        end
    end
    return false
end

--- 按调用实参与可确定的复合泛型形参结构筛选签名。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param callee? integer
---@param signatures VM.Signature[]
---@param call VM.CallArguments
---@param strict? boolean
---@return VM.Signature[]?
function ls.vm.selectCallOverloadSignatures(context, uri, ast, callee, signatures, call, strict)
    ---@async
    ---@param signature VM.Signature
    ---@param parameter VM.SignatureEntry
    ---@return VM.Value?
    ---@return boolean
    local function resolveGeneric(signature, parameter)
        local constraint = signature.generics[parameter.type]
        if type(constraint) ~= 'number' then
            return ls.vm.typeValue('any'), true
        end
        return ls.vm.evaluateGenericConstraint(context.vm, signature, parameter.type, constraint, signature.outerBindings)
    end

    ---@async
    ---@param signature VM.Signature
    ---@param parameter VM.SignatureEntry
    ---@param actual? VM.Value
    ---@return boolean?
    local function checkExpression(signature, parameter, actual)
        local bindings = {}
        for name, binding in pairs(signature.outerBindings or {}) do
            bindings[name] = binding
        end
        for name in pairs(signature.generics) do
            bindings[name] = { ls.vm.typeValue('any'), n = 1 }
        end
        local expected, complete = ls.vm.evaluateType(
            context.vm, assert(signature.uri), assert(parameter.expression), nil, bindings
        )
        if not complete then
            return nil
        end
        if actual == nil then
            local _, _, hasNil, nilComplete = ls.vm.splitNil(expected)
            if not nilComplete then
                return nil
            end
            return hasNil
        end
        local input = actual
        local evaluate = ls.vm.asType(expected)?.fields and ls.vm.evaluateTableValue or ls.vm.evaluateIndexedArgument
        actual, complete = evaluate(context, uri, ast, actual, call.tableValueNodes, nil, callee)
        if not complete then
            local node = call.tableValueNodes?[input]
            if not node or type(input) ~= 'table' then return nil end
            actual = ls.vm.recordInputAtRead(context.vm, uri, node, input, expected)
            if not actual or ls.vm.asType(actual)?.type == 'unknown' then return nil end
        end
        local compatible = ls.vm.canCast(actual, expected, { matchGeneric = true })
        if compatible and hasUnknownRecordField(actual, expected, {}) then
            return nil
        end
        return compatible
    end
    if not strict and #signatures == 1 then
        return signatures
    end
    -- 只在筛选时补齐隐含接收者。返回原声明，保持活动重载和泛型实例的身份。
    local projected, originals
    for index, signature in ipairs(signatures) do
        local full = ls.vm.signatureForCall(context.vm, signature, false)
        if full ~= signature then
            projected = projected or table.move(signatures, 1, #signatures, 1, {})
            originals = originals or {}
            projected[index] = full
            originals[full] = signature
        end
    end
    local candidates = projected or signatures
    local recordInput
    if call.tableValueNodes and next(call.tableValueNodes) then
        local cache = {}
        recordInput = function (actual, expected) ---@async
            local node = call.tableValueNodes[actual]
            if not node then return nil end
            return ls.vm.recordInputAtRead(context.vm, uri, node, actual, expected, cache)
        end
    end
    local selected, fallback = selectOverloadSignatures(
        candidates, call.arguments, checkExpression, resolveGeneric, strict, call.incompleteTail,
        call.contextArgument, call.literalBases, recordInput
    )
    if fallback and call.requireMatch then return nil end
    local position = not call.contextArgument and call.editingArgument
    if fallback and position and position <= call.arguments.n
    and not call.incompleteTail and selected and #selected > 1 then
        local partial, unmatched = selectOverloadSignatures(
            selected, call.arguments, checkExpression, resolveGeneric, false, true, nil, call.literalBases, recordInput
        )
        if unmatched then
            partial = selectOverloadSignatures(
                selected, call.arguments, checkExpression, resolveGeneric, false, true, position, call.literalBases, recordInput
            )
        end
        if partial and partial[1] then selected = partial end
    end
    if position and call.signatureHelp and selected and selected[1]
    and not ls.vm.signatureParameterAt(selected[1], position) then
        local arguments = call.arguments
        local missing
        if arguments.n < position then
            arguments = table.move(arguments, 1, position - 1, 1, { n = position })
            missing = position
        end
        local longer = selectOverloadSignatures(
            candidates, arguments, checkExpression, resolveGeneric, false, true, missing, call.literalBases, recordInput
        )
        if longer and longer[1] then selected = longer end
    end
    if originals and selected then
        for index, signature in ipairs(selected) do
            selected[index] = originals[signature] or signature
        end
    end
    return selected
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
            local overloads, ok = ls.vm.classCallOverloads(context.vm, value)
            if not ok then
                failed = true
                return
            end
            if overloads then
                groups[#groups+1] = overloads.signatures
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
        local candidate = {
            incompleteTail = incompleteArgument == arguments.n,
            arguments = arguments,
            tableLiterals = call.tableLiterals,
            literalBases = call.literalBases,
            tableValueNodes = call.tableValueNodes,
        }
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
                    if incompleteArgument and signature.uri and (entry.expression or constraint == true) then
                        local position = incompleteArgument == argumentIndex and index or incompleteArgument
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

---@async
---@param value? VM.Value
---@return boolean
local function neverSlot(value)
    local abstract = ls.vm.asType(value)
    if not abstract then return false end
    if abstract.type == 'never' then return true end
    if not abstract.aliases or ls.vm.isSpeculative(abstract) then return false end
    local expanded, complete = ls.vm.expandSequenceAliases(abstract)
    return complete and ls.vm.asType(expanded)?.type == 'never'
end

--- 合并返回槽并保留各条返回路径。
---@async
---@param packs VM.ValuePack[]
---@return VM.ValuePack
function ls.vm.mergeReturnPacks(packs)
    local alternatives = {}
    local emptyAlternatives = {}
    ---@async
    ---@param pack VM.ValuePack
    local function append(pack)
        if pack.alternatives then
            for _, alternative in ipairs(pack.alternatives) do
                append(alternative)
            end
        else
            for index = 1, pack.variadic and pack.n - 1 or pack.n do
                if neverSlot(pack[index]) then
                    emptyAlternatives[#emptyAlternatives+1] = pack
                    return
                end
            end
            alternatives[#alternatives+1] = pack
        end
    end
    for _, pack in ipairs(packs) do
        append(pack)
    end
    if #alternatives == 0 then
        alternatives = emptyAlternatives
    end
    local merged = { n = 0, alternatives = alternatives }
    for _, pack in ipairs(alternatives) do
        merged.n = math.max(merged.n, pack.n)
        if pack.variadic then
            merged.variadic = true
        end
    end
    for index = 1, merged.n do
        local members = ls.vm.createUnion()
        for _, pack in ipairs(alternatives) do
            members:add(packValue(pack, index))
        end
        merged[index] = members:result()
    end
    return merged
end

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param callee? integer
---@param callable? VM.Value
---@param call VM.CallArguments
---@return VM.ValuePack? results
---@return boolean complete
local function evaluateCallableValue(context, uri, ast, callee, callable, call)
    if not ls.vm.isFunctionSignature(callable) then return nil, false end
    local overloads
    ---@type VM.Signature[]
    local signatures
    if ls.vm.isOverloadSet(callable) then
        overloads = callable.signatures
    else
        signatures = { callable }
    end
    local packs = {}
    local ambiguous = ls.vm.ambiguousCallbacks(context, uri, ast, callee, callable, call)
    for _, alternative in ipairs(call.arguments.alternatives or { call.arguments }) do
        if overloads then
            local selected = ls.vm.selectCallOverloadSignatures(context, uri, ast, callee, overloads, {
                arguments = alternative,
                ambiguousCallbacks = ambiguous,
                tableLiterals = call.tableLiterals,
                literalBases = call.literalBases,
                tableValueNodes = call.tableValueNodes,
            })
            if not selected then
                return nil, false
            end
            signatures = selected
        end
        for _, signature in ipairs(signatures) do
            local results, resolved = ls.vm.evaluateSignatureCall(
                context,
                uri,
                ast,
                callee,
                signature,
                {
                    arguments = alternative,
                    ambiguousCallbacks = ambiguous,
                    tableLiterals = call.tableLiterals,
                    literalBases = call.literalBases,
                    tableValueNodes = call.tableValueNodes,
                }
            )
            if not resolved or not results then
                return nil, false
            end
            packs[#packs+1] = results
        end
    end
    if #packs == 1 then
        return packs[1], true
    end
    return ls.vm.mergeReturnPacks(packs), true
end

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param nodeId integer
---@param overloads VM.OverloadSet
---@return VM.ValuePack? results
---@return boolean complete
function ls.vm.evaluateOverloadCall(context, uri, ast, nodeId, overloads)
    local callee = assert(ast.first[nodeId])
    local signatures = overloads.signatures
    if #signatures == 1 and not next(signatures[1].generics) then
        return ls.vm.evaluateSignatureCall(context, uri, ast, callee, signatures[1])
    end
    local call, complete = ls.vm.evaluateCallArguments(context, uri, ast, callee, nil, #signatures == 1)
    if not complete or not call then
        return nil, false
    end
    return evaluateCallableValue(context, uri, ast, callee, overloads, call)
end

---@param value? VM.Value
---@return boolean
local function isIntegerLoopControl(value)
    local union = ls.vm.asUnion(value)
    if union then
        if union.n == 0 then
            return false
        end
        for _, member in union:each() do
            if not isIntegerLoopControl(member) then
                return false
            end
        end
        return true
    end
    local abstract = ls.vm.asType(value)
    if abstract then
        return abstract.type == 'integer'
    end
    return type(value) == 'number' and math.type(value) == 'integer'
end

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param controls integer
---@return VM.Value
local function evaluateNumericLoopVariable(context, uri, ast, controls)
    local version = ast.version
    local limit = (version == 'Lua 5.3' or version == 'Lua 5.4' or version == 'Lua 5.5') and ast.next[controls]
    local control = controls
    while control and ast.kind[control] ~= 'block' do
        if control ~= limit then
            local value, complete = ls.vm.evaluateNode(context, uri, control)
            if not complete or not isIntegerLoopControl(value) then
                return assert(ls.vm.typeValue('number'))
            end
        end
        control = ast.next[control]
    end
    return assert(ls.vm.typeValue('integer'))
end

--- 按循环控制表达式或迭代器签名求循环变量值，不执行函数体。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param nodeId integer
---@return VM.Value? value
---@return boolean complete
function ls.vm.evaluateLoopVariable(context, uri, ast, graph, nodeId)
    local slot = graph.loopVariables[nodeId]
    if not slot then
        return nil, false
    end
    if slot.numericControls then
        return evaluateNumericLoopVariable(context, uri, ast, slot.numericControls), true
    end
    if not slot.iterator then
        return nil, false
    end
    local cached = context.vm.values[uri]?[nodeId]
    if cached ~= nil then return cached, true end
    local values = { n = 0 }
    local tableLiterals = {}
    local tableValueNodes = {}
    local expression = slot.iterator
    while expression and ast.kind[expression] ~= 'block' do
        local following = ast.next[expression]
        local expand = (not following or ast.kind[following] == 'block')
            and ls.vm.isCall(ast.kind[expression])
        local value, complete = ls.vm.evaluateNode(context, uri, expression, expand and 0 or nil)
        if not complete then
            return nil, false
        end
        if expand then
            if type(value) ~= 'table' then
                return nil, false
            end
            for index = 1, value.n do
                recordTableValue(ast, tableValueNodes, value[index], expression)
            end
            values = ls.vm.appendCallTail(values, value)
        else
            values.n = values.n + 1
            values[values.n] = value
            tableLiterals[values.n] = isTableLiteral(ast, expression)
            recordTableValue(ast, tableValueNodes, value, expression)
        end
        expression = following
    end

    local packs = {}
    local inferred
    for _, alternative in ipairs(values.alternatives or { values }) do
        local target = alternative[1]
        if not ls.vm.isFunctionSignature(target) then
            local complete
            target, complete = ls.vm.expandAliases(target)
            if not complete then return nil, false end
        end
        local union = ls.vm.asUnion(target)
        if union?.n == 0 then return nil, false end
        for index = 1, union?.n or 1 do
            local member = target
            if union then member = union[index] end
            local iterator = ls.vm.resolveCallable(context.vm, member)
            if not iterator then return nil, false end
            local state = alternative[2]
            local input = ls.vm.iterationTable(context, uri, ast, tableValueNodes[state], state, iterator)
            local call = {
                arguments = {
                    n = 2,
                    [1] = input or state,
                    [2] = alternative[3],
                },
                tableLiterals = {
                    [1] = not input and tableLiterals[2] or nil,
                    [2] = tableLiterals[3],
                },
                tableValueNodes = tableValueNodes,
            }
            local results, complete = evaluateCallableValue(context, uri, ast, nil, iterator, call)
            if not complete or not results then return nil, false end
            if input and not union and not values.alternatives then inferred = input end
            for _, branch in ipairs(results.alternatives or { results }) do
                local first, known = ls.vm.expandAliases(ls.vm.selectPackValue(branch, 1))
                if not known then return nil, false end
                if not ls.vm.isNilMember(first) and ls.vm.asType(first)?.type ~= 'never' then
                    packs[#packs+1] = branch
                end
            end
        end
    end
    if #packs == 0 then
        return ls.vm.typeValue('never'), true
    end
    local results = #packs == 1 and packs[1] or ls.vm.mergeReturnPacks(packs)
    local value = ls.vm.selectPackValue(results, slot.index)
    if slot.index == 1 then
        local nonNil, hasValue, hasNil, complete = ls.vm.splitNil(value)
        if complete and hasNil then
            if hasValue then
                value = nonNil
            else
                value = ls.vm.typeValue('never')
            end
        end
    end
    if inferred and #packs == 1 then
        local cache = context.vm.values[uri] or {}
        cache[nodeId] = value
        local following = ast.next[nodeId]
        while graph.loopVariables[following] do
            cache[following] = ls.vm.selectPackValue(results, graph.loopVariables[following].index)
            following = ast.next[following]
        end
        context.vm.values[uri] = cache
    end
    return value, true
end

---@class VM.SignatureOverloadAPI
---@field evaluateCallParameterValues async fun(context: VM.Evaluation, uri: Uri, ast: LuaParser.Ast, callNode: integer, argumentIndex: integer, incompleteArgument?: integer, completionCallable?: VM.Value, onSource?: fun(ast: LuaParser.Ast, node: integer)): VM.ValuePack?, boolean
local api = {
    evaluateCallParameterValues = evaluateCallParameterValues,
}

return api
