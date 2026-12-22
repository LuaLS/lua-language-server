---@class VM.OverloadSet
---@field groupedParameters? true
---@field [table] boolean?
---@field signatures VM.Signature[]

---@class VM.CallArguments
---@field incompleteTail? boolean
---@field contextArgument? integer # 仅用其他实参确定此位置的回调签名
---@field arguments VM.ValuePack
---@field tableLiterals table<integer, true?>
---@field integerLiterals? table<integer, true>
---@field tableValueNodes table<table, integer>

local constructor = require 'vm.constructor-check'
local overloadSetKind = {}
---@type VM.AnnotationHelpers
local annotation = require 'vm.annotation'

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
    if not complete or not ls.vm.isFunctionSignature(value) then
        return false
    end
    if ls.vm.isSignature(value) then
        signatures[#signatures+1] = ls.util.tableMerge({}, value)
    else
        for _, signature in ipairs(value.signatures) do
            signatures[#signatures+1] = ls.util.tableMerge({}, signature)
        end
    end
    return true
end

--- 从类声明及其父类继承链收集可调用重载集合。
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
    local function enqueue(declaration, arguments)
        local fileVisited = visited[declaration.uri]
        if not fileVisited then
            fileVisited = {}
            visited[declaration.uri] = fileVisited
        end
        if fileVisited[declaration.node] then
            return
        end
        fileVisited[declaration.node] = true
        queue[#queue+1] = { declaration = declaration, arguments = arguments }
    end
    local factory
    for _, declaration in ipairs(abstract.classes) do
        if declaration.factory then factory = true end
        enqueue(declaration, abstract.arguments)
    end
    local head = 1
    while head <= #queue do
        local target = queue[head]
        head = head + 1
        local declaration = target.declaration
        local ast = vm.files[declaration.uri]
        if ast then
            local base = annotation.declarationBody(ast, declaration.node)
            local bindings
            if ast.kind[base] == 'cat-generics' then
                bindings = annotation.classBindings(vm, declaration, target.arguments)
                base = ast.next[base]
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
                    if not appendOverload(signatures, vm, declaration.uri, node, callBindings) then
                        return nil, false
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
                local kind = ast.kind[base]
                if kind == 'cat-name' or kind == 'cat-generic' then
                    local parent, parentComplete = ls.vm.evaluateType(vm, declaration.uri, base, nil, bindings)
                    if parentComplete then
                        parent, parentComplete = ls.vm.expandAliases(parent)
                    end
                    if not parentComplete then
                        return nil, false
                    end
                    local parentType = ls.vm.asType(parent)
                    for _, parentDecl in ipairs(parentType?.classes or {}) do
                        enqueue(parentDecl, parentType?.arguments)
                    end
                end
                base = ast.next[base]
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

--- 判断值是否为 LuaCats 重载集合。
---@param value? VM.Value
---@return boolean
function ls.vm.isOverloadSet(value)
    return type(value) == 'table' and value[overloadSetKind] == true
end

--- 判断值是否为函数签名或重载集合。
---@param value? VM.Value
---@return boolean
function ls.vm.isFunctionSignature(value)
    return ls.vm.isSignature(value) or ls.vm.isOverloadSet(value)
end

--- 解析直接函数、函数别名或类声明提供的调用签名。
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
    if ls.vm.isFunctionSignature(value) then
        ---@cast value VM.Signature|VM.OverloadSet
        if value.parameterAlternatives then
            local group = ls.vm.createOverloadSet(ls.vm.parameterSignatures(value))
            group.groupedParameters = true
            return group
        end
        return value
    end
    if vm.declarations['operator:call'] then
        value = ls.vm.operatorOperand(vm, value)
    end
    if ls.vm.asType(value)?.classes then
        local overloads = ls.vm.classCallOverloads(vm, value)
        return overloads
    end
    return nil
end

--- 判断签名是否来自冒号方法声明。
---@param vm VM
---@param signature VM.Signature
---@return boolean
function ls.vm.isMethodSignature(vm, signature)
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
    if colon then
        copy.parameters = table.move(args, 2, #args, 1, {})
    else
        copy.parameters = table.move(args, 1, #args, 2, { signature.receiver or { name = 'self', type = 'any' } })
    end
    return copy
end

--- 未标注的首参 self 使用声明类，显式类型（包括 any）保持原样。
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
---@param vm VM
---@param uri Uri
---@param graph VM.Graph
---@param nodeId integer
---@param signature VM.Signature
---@return VM.Signature
function ls.vm.bindMethodReceiver(vm, uri, graph, nodeId, signature)
    local receiver = graph.methodSignatures[nodeId]
    local first = signature.parameters[1]
    if not receiver or first?.name ~= 'self' or first.sourceType then
        return signature
    end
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
    local current = annotation
    while current and ast.annotationGroups[current] == group do
        local kind = ast.kind[current]
        if kind == 'cat-overload' then
            if not appendOverload(signatures, vm, uri, ast.first[current], bindings, generics, genericPacks, defaults) then
                return nil, false
            end
        elseif kind == 'cat-param' or kind == 'cat-return' or kind == 'cat-vararg' then
            hasBaseSignature = true
        end
        current = ast.next[current]
    end
    if graph.methodSignatures[nodeId] then
        for i, signature in ipairs(signatures) do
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
            local first = graph.methodSignatures[nodeId] and ls.vm.hasExplicitReceiver(ast, signature) and 2 or 1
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
        table.insert(signatures, 1, signature)
    end
    for _, signature in ipairs(signatures) do
        signature.name = graph.functionNames?[nodeId]
        signature.narrowArguments = graph.narrowSignatures[nodeId]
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

---@alias VM.CheckExpression fun(signature: VM.Signature, parameter: VM.SignatureEntry, actual?: VM.Value, proven?: boolean): boolean?, boolean?
---@alias VM.ArgumentMatch table<integer, true|'nonempty'>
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
    ---@cast callee VM.OverloadSet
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

--- 从单实参的字面量返回重载中取得比较允许的参数类型。
---@param callee? VM.Value
---@param argument? VM.Value
---@param literal VM.FlowKey
---@param equal boolean
---@param booleanTest? boolean
---@return VM.Value? constraint
---@return boolean complete
function ls.vm.comparedCallParameter(callee, argument, literal, equal, booleanTest)
    local allowed, matched = ls.vm.createUnion(), ls.vm.createUnion()
    local excluded
    if not equal and not booleanTest then
        local input, resolved = ls.vm.expandAliases(argument)
        local kind = resolved and ls.vm.asType(input)?.type
        if kind == 'any' or kind == 'unknown' or kind == 'truly' then
            argument = input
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
    if not complete or matched.n == 0 or ls.vm.isSubtype(argument, allowed:result()) ~= true then
        return nil, false
    end
    if excluded then
        if excluded.n == 0 then return nil, false end
        return ls.vm.subtractTypes(argument, excluded:result()), true
    end
    return matched:result(), true
end

--- 获取比较补全所需的完整字面量返回集合，不受当前实参限制。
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

---@param source VM.Signature
---@param target VM.Signature
---@param strict boolean
---@param seen? table<any, any>
---@param depth? integer
---@return boolean?
local function signatureCanCast(source, target, strict, seen, depth)
    local sourceParameters = signaturePack(source, 'parameters')
    local targetParameters = signaturePack(target, 'parameters')
    local sourceReturns = signaturePack(source, 'returns')
    local targetReturns = signaturePack(target, 'returns')
    if not sourceParameters
    or not targetParameters
    or not sourceReturns
    or not targetReturns then
        return nil
    end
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
        ---@cast value VM.OverloadSet
        return value.signatures
    end
    ---@cast value VM.Signature
    return { value }
end

--- 判断源签名集合能否覆盖目标的每个签名，可选择按类型包含关系判断。
---@param source VM.Signature|VM.OverloadSet
---@param target VM.Signature|VM.OverloadSet
---@param strict? boolean
---@param seen? table<any, any>
---@param depth? integer
---@return boolean?
function ls.vm.signatureCanCast(source, target, strict, seen, depth)
    local sources = signatureList(source)
    local targets = signatureList(target)
    local complete = true
    for _, targetSignature in ipairs(targets) do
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
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param callee? integer
---@param incompleteArgument? integer
---@return VM.CallArguments? call
---@return boolean complete
function ls.vm.evaluateCallArguments(context, uri, ast, callee, incompleteArgument)
    local tableValueNodes = {}
    local arguments = { n = 0 }
    local tableLiterals = {}
    local integerLiterals
    if ast.kind[callee] == 'method' or ast.kind[callee] == 'safe-method' then
        local receiverNode = assert(ast.first[callee])
        local receiver, complete = ls.vm.evaluateNode(context, uri, receiverNode)
        if not complete then
            return nil, false
        end
        if ast.kind[callee] == 'safe-method' or ls.vm.hasSafeChain(ast, receiverNode) then
            local hasValue, ignored
            receiver, hasValue, ignored, complete = ls.vm.splitNil(receiver)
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
    local argument = ast.next[callee]
    while argument do
        local following = ast.next[argument]
        local expand = not following and ls.vm.isCall(ast.kind[argument])
        local value, complete
        if arguments.n + 1 == incompleteArgument then
            value, complete = ls.vm.typeValue('any'), true
            expand = false
        else
            value, complete = ls.vm.evaluateNode(context, uri, argument, expand and 0 or nil)
        end
        if not complete then
            return nil, false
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
            if constructor.isInteger(ast, argument, value, context.vm.graphs[uri]) then
                integerLiterals = integerLiterals or {}
                integerLiterals[arguments.n] = true
            end
            recordTableValue(ast, tableValueNodes, value, argument)
        end
        argument = following
    end
    if not incompleteArgument then
        arguments = ls.vm.projectPackReads(context.vm, uri, ast, ast.next[callee], offset, arguments)
    end
    return {
        arguments = arguments,
        tableLiterals = tableLiterals,
        integerLiterals = integerLiterals,
        tableValueNodes = tableValueNodes,
    }, true
end

---@param signature VM.Signature
---@param resolveGeneric? fun(signature: VM.Signature, parameter: VM.SignatureEntry): VM.Value?, boolean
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

---@param signature VM.Signature
---@param arguments VM.ValuePack
---@param checkExpression? VM.CheckExpression
---@param resolveGeneric? fun(signature: VM.Signature, parameter: VM.SignatureEntry): VM.Value?, boolean
---@param strict? boolean
---@param contextArgument? integer
---@param nonEmpty? table<integer, true>
---@param integerLiterals? table<integer, true>
---@return boolean
---@return VM.ArgumentMatch special
local function matchesArguments(signature, arguments, checkExpression, resolveGeneric, strict, contextArgument, nonEmpty, integerLiterals)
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
        local proven = nonEmpty?[index]
        local requiresNonEmpty
        if not parameter.expression and ls.vm.asType(expected)?.aliases then
            expected, requiresNonEmpty = ls.vm.arrayParameter(expected, proven)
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
                    local compatible
                    compatible, requiresNonEmpty = checkExpression(signature, parameter, member, proven)
                    if compatible == false then goto nextMember end
                end
                local forward = not strict and integerLiterals?[index] and constructor.acceptsInteger(expected)
                             or ls.vm.canCast(member, expected)
                if forward == true then
                    matched = true
                    if type(member) == 'table' and ls.vm.isSubtype(member, expected) == false then
                        special[index] = true
                    end
                elseif not strict and not requiresNonEmpty and type(member) == 'table'
                and ls.vm.isSubtype(expected, member) == true then
                    matched = true
                    special[index] = true
                end
            end
            ::nextMember::
        end
        if requiresNonEmpty then special[index] = 'nonempty' end
        if not matched then
            return false, special
        end
        ::continue::
    end
    return true, special
end

---@param left VM.SignatureEntry?
---@param right VM.SignatureEntry?
---@return boolean?
local function isMoreExact(left, right)
    if not left or not right then
        return nil
    end
    return ls.vm.isMoreSpecific(entryValue(left), entryValue(right))
end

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
            local moreExact = leftSpecial[index] == 'nonempty'
            if leftSpecial[index] == true or rightSpecial[index] == true then
                if ls.vm.asType(arguments[index])?.type ~= 'float' then return nil end
                moreExact = rightSpecial[index] == true
                local exact = moreExact and left or right
                local converted = moreExact and right or left
                if  ls.vm.signatureParameterAt(exact, index)?.type ~= 'float'
                or  ls.vm.signatureParameterAt(converted, index)?.type ~= 'integer' then
                    return nil
                end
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
        if leftSpecial[index] == 'nonempty' or rightSpecial[index] == 'nonempty' then goto continue end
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

---@param signatures VM.Signature[]
---@param arguments VM.ValuePack
---@param checkExpression? VM.CheckExpression
---@param resolveGeneric? fun(signature: VM.Signature, parameter: VM.SignatureEntry): VM.Value?, boolean
---@param strict? boolean
---@param incompleteTail? boolean
---@param contextArgument? integer
---@param nonEmpty? table<integer, true>
---@param integerLiterals? table<integer, true>
---@return VM.Signature[]?
local function selectOverloadSignatures(signatures, arguments, checkExpression, resolveGeneric, strict, incompleteTail, contextArgument, nonEmpty, integerLiterals)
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
    for _, signature in ipairs(feasible) do
        if #feasible > 8 and differentLiteral(signature, arguments, contextArgument) then goto continue end
        local matched, special = matchesArguments(signature, arguments, checkExpression, resolveGeneric, strict, contextArgument, nonEmpty, integerLiterals)
        if matched then
            candidates[#candidates+1] = signature
            specialBySignature[signature] = special
        end
        ::continue::
    end
    if #candidates == 0 then
        return (strict or contextArgument) and {} or ls.vm.preferLiteralSignatures(signatures, arguments)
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
---@param signatures VM.Signature[]
---@param arguments VM.ValuePack
---@return VM.Signature[]?
function ls.vm.selectOverloadSignatures(signatures, arguments)
    return selectOverloadSignatures(signatures, arguments)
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
    if not source or not target or not source.fields or not target.fields then
        return false
    end
    local targets = seen[source]
    if not targets then
        targets = {}
        seen[source] = targets
    elseif targets[target] then
        return false
    end
    targets[target] = true
    for _, field in ipairs(target.fields) do
        for _, candidate in ipairs(source.fields) do
            if candidate.name == field.name and hasUnknownRecordField(candidate.value, field.value, seen) then
                return true
            end
        end
    end
    return false
end

--- 按调用实参与可确定的复合泛型形参结构筛选签名。
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param callee? integer
---@param signatures VM.Signature[]
---@param call VM.CallArguments
---@param strict? boolean
---@return VM.Signature[]?
function ls.vm.selectCallOverloadSignatures(context, uri, ast, callee, signatures, call, strict)
    ---@param signature VM.Signature
    ---@param parameter VM.SignatureEntry
    ---@return VM.Value?
    ---@return boolean
    local function resolveGeneric(signature, parameter)
        local constraint = signature.generics[parameter.type]
        if type(constraint) ~= 'number' then
            return ls.vm.typeValue('any'), true
        end
        return ls.vm.evaluateType(context.vm, assert(signature.uri), constraint, nil, signature.outerBindings)
    end

    ---@param signature VM.Signature
    ---@param parameter VM.SignatureEntry
    ---@param actual? VM.Value
    ---@param proven? boolean
    ---@return boolean?
    ---@return boolean? requiresNonEmpty
    local function checkExpression(signature, parameter, actual, proven)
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
        local requiresNonEmpty
        expected, requiresNonEmpty = ls.vm.arrayParameter(expected, proven)
        if requiresNonEmpty and not proven then
            return ls.vm.canCast(actual, expected) == true, true
        end
        actual, complete = ls.vm.evaluateTableValue(
            context, uri, ast, actual, call.tableValueNodes, nil, callee
        )
        if not complete then
            return nil, requiresNonEmpty
        end
        local compatible = ls.vm.canCast(actual, expected, { matchGeneric = true })
        if compatible and hasUnknownRecordField(actual, expected, {}) then
            return nil, requiresNonEmpty
        end
        return compatible, requiresNonEmpty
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
    local selected = selectOverloadSignatures(
        projected or signatures, call.arguments, checkExpression, resolveGeneric, strict, call.incompleteTail,
        call.contextArgument, context.vm.graphs[uri]?.flowReads[callee]?.nonEmptyArguments, call.integerLiterals
    )
    if originals and selected then
        for index, signature in ipairs(selected) do
            selected[index] = originals[signature] or signature
        end
    end
    return selected
end

--- 查询调用实参对应的签名参数值。
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param callNode integer
---@param argumentIndex integer
---@param incompleteArgument? integer
---@param completionCallable? VM.Value
---@return VM.ValuePack? values
---@return boolean complete
local function evaluateCallParameterValues(context, uri, ast, callNode, argumentIndex, incompleteArgument, completionCallable)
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
            ---@cast value VM.OverloadSet
            groups[#groups+1] = value.signatures
        elseif ls.vm.isSignature(value) then
            ---@cast value VM.Signature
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
            integerLiterals = call.integerLiterals,
            tableValueNodes = call.tableValueNodes,
        }
        for _, group in ipairs(groups) do
            local signatures = ls.vm.selectCallOverloadSignatures(context, uri, ast, callee, group, candidate)
            if not signatures then
                return nil, false
            end
            for _, signature in ipairs(signatures) do
                local active = ls.vm.forwardedSignature(context, uri, ast, callee, signature, candidate)
                local full = ls.vm.signatureForCall(context.vm, active, false)
                local entry = ls.vm.signatureParameterAt(full, argumentIndex)
                if entry then
                    local value = entryValue(entry)
                    local constraint = entry.generic and signature.generics[entry.type]
                    if incompleteArgument and signature.uri and (entry.expression or constraint == true) then
                        local inferred, resolved = ls.vm.inferExpectedParameter(
                            context, uri, ast, signature, entry, candidate, incompleteArgument
                        )
                        if resolved then
                            value = inferred
                        end
                    elseif incompleteArgument and type(constraint) == 'number' and signature.uri then
                        local complete
                        value, complete = ls.vm.evaluateType(
                            context.vm, signature.uri, constraint, nil, signature.outerBindings
                        )
                        if not complete then
                            return nil, false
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

--- 合并返回槽并保留各条返回路径。
---@param packs VM.ValuePack[]
---@return VM.ValuePack
function ls.vm.mergeReturnPacks(packs)
    local alternatives = {}
    local emptyAlternatives = {}
    ---@param pack VM.ValuePack
    local function append(pack)
        if pack.alternatives then
            for _, alternative in ipairs(pack.alternatives) do
                append(alternative)
            end
        else
            for index = 1, pack.variadic and pack.n - 1 or pack.n do
                if ls.vm.asType(pack[index])?.type == 'never' then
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

--- 根据可选调用目标合并正常返回与短路路径。
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param nodeId integer
---@param signature? VM.Value
---@return VM.ValuePack? results
---@return boolean complete
function ls.vm.evaluateOptionalCall(context, uri, ast, nodeId, signature)
    local hasValue, hasNil, complete
    signature, hasValue, hasNil, complete = ls.vm.splitNil(signature)
    if not complete then
        return nil, false
    end
    if not hasValue then
        return { n = 1 }, true
    end
    local callee = ast.first[nodeId]
    local signatures = ls.vm.asUnion(signature) or { signature, n = 1 }
    local packs = {}
    for index = 1, signatures.n do
        local member = signatures[index]
        local results
        if ls.vm.isOverloadSet(member) then
            ---@cast member VM.OverloadSet
            results, complete = ls.vm.evaluateOverloadCall(context, uri, ast, nodeId, member)
        elseif ls.vm.isSignature(member) then
            ---@cast member VM.Signature
            results, complete = ls.vm.evaluateSignatureCall(context, uri, ast, callee, member)
        else
            local overloads, ok = ls.vm.classCallOverloads(context.vm, member)
            if not ok or not overloads then
                return nil, false
            end
            results, complete = ls.vm.evaluateOverloadCall(context, uri, ast, nodeId, overloads)
        end
        if not complete or not results then
            return nil, false
        end
        packs[#packs+1] = results
    end
    if hasNil then
        packs[#packs+1] = { n = 1 }
    end
    if #packs == 1 then
        return packs[1], true
    end
    return ls.vm.mergeReturnPacks(packs), true
end

---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param callee? integer
---@param callable? VM.Value
---@param call VM.CallArguments
---@return VM.ValuePack? results
---@return boolean complete
local function evaluateCallableValue(context, uri, ast, callee, callable, call)
    local overloads
    if ls.vm.isOverloadSet(callable) then
        ---@cast callable VM.OverloadSet
        overloads = callable.signatures
    elseif not ls.vm.isSignature(callable) then
        return nil, false
    end
    local packs = {}
    for _, alternative in ipairs(call.arguments.alternatives or { call.arguments }) do
        ---@type VM.Signature[]
        local signatures
        if overloads then
            local selected = ls.vm.selectCallOverloadSignatures(context, uri, ast, callee, overloads, {
                arguments = alternative,
                tableLiterals = call.tableLiterals,
                integerLiterals = call.integerLiterals,
                tableValueNodes = call.tableValueNodes,
            })
            if not selected then
                return nil, false
            end
            signatures = selected
        else
            ---@cast callable VM.Signature
            signatures = { callable }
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
                    tableLiterals = call.tableLiterals,
                    integerLiterals = call.integerLiterals,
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
    local call, complete = ls.vm.evaluateCallArguments(context, uri, ast, callee)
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
        local iterator = alternative[1]
        if ls.vm.asType(iterator)?.aliases then
            iterator = ls.vm.resolveCallable(context.vm, iterator)
        end
        if not ls.vm.isFunctionSignature(iterator) then
            return nil, true
        end
        local state = alternative[2]
        inferred = ls.vm.iterationTable(context, uri, ast, tableValueNodes[state], state, iterator)
        local call = {
            arguments = {
                n = 2,
                [1] = inferred or state,
                [2] = alternative[3],
            },
            tableLiterals = {
                [1] = not inferred and tableLiterals[2] or nil,
                [2] = tableLiterals[3],
            },
            tableValueNodes = tableValueNodes,
        }
        local results, complete = evaluateCallableValue(context, uri, ast, nil, iterator, call)
        if not complete or not results then
            return nil, false
        end
        if results.alternatives then
            for _, branch in ipairs(results.alternatives) do
                if ls.vm.selectPackValue(branch, 1) ~= nil then
                    packs[#packs+1] = branch
                end
            end
        else
            packs[#packs+1] = results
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
---@field evaluateCallParameterValues fun(context: VM.Evaluation, uri: Uri, ast: LuaParser.Ast, callNode: integer, argumentIndex: integer, incompleteArgument?: integer, completionCallable?: VM.Value): VM.ValuePack?, boolean
return {
    evaluateCallParameterValues = evaluateCallParameterValues,
}
