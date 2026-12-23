---@alias VM.BodySignature { field?: string, guard?: integer, probe?: integer, tag?: string }

---@class VM.Graph
---@field bodySignatures table<integer, VM.BodySignature>

---@class VM.Signature
---@field projectedField? string
---@field assertedType? VM.Value

local function unwrap(ast, node)
    while ast.kind[node] == 'paren' do node = ast.first[node] end
    return node
end

local function forwardedParameter(ast, graph, fn)
    local params = ast.first[fn]
    local annotation = graph.signatures[fn]
    if not annotation then
        local statement = ast.first[ast.next[params]]
        if ast.kind[statement] ~= 'return' or ast.next[statement] then return nil end
        local read = unwrap(ast, ast.first[statement])
        local param = graph.parameters[graph.definitions[read]]
        if param and param.functionNode == fn then return param.index end
        return nil
    end
    if ls.vm.hasOverloads(ast, annotation) then return nil end
    local group = ast.annotationGroups[annotation]
    local current = annotation
    while current and ast.annotationGroups[current] == group do
        if ast.kind[current] == 'cat-return' then
            local entry = ast.first[current]
            if ast.kind[entry] ~= 'cat-return-entry' or ast.data[entry] then return nil end
            local result = ast.first[entry]
            if ast.kind[result] == 'cat-entry-name' then result = ast.next[result] end
            if ast.kind[result] ~= 'cat-name' then return nil end
            local name = ast.data[result]
            if not ls.vm.collectSignatureGenerics(ast, annotation)[name] then return nil end
            local index
            local param = ast.first[params]
            while param do
                local info = graph.parameters[param]
                local node = info?.typeNode
                if info and ast.kind[node] == 'cat-name' and ast.data[node] == name then
                    if index then return nil end
                    index = info.index
                end
                param = ast.next[param]
            end
            return index
        end
        current = ast.next[current]
    end
end

--- 在词法绑定阶段找出局部包装函数原样返回的实参。
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param locals table<string, integer|false>
---@param call integer
---@return integer?
function ls.vm.wrappedFunctionArgument(ast, graph, locals, call)
    local callee = ast.first[call]
    local read = unwrap(ast, callee)
    if ast.kind[read] ~= 'read' then return nil end
    local binding = locals[ast.data[read]]
    for _ = 1, 12 do
        if not binding or graph.reassignedLocals[binding] or graph.capturedWrites[binding]
        or graph.declaredTypes[binding] or graph.castTargets[binding] then return nil end
        local init = unwrap(ast, graph.declaredInitializers[binding])
        if ast.kind[init] == 'function' then
            local index = forwardedParameter(ast, graph, init)
            if not index then return nil end
            local argument = callee
            for _ = 1, index do
                argument = ast.next[argument]
                if not argument then return nil end
            end
            return argument
        end
        if ast.kind[init] ~= 'read' then return nil end
        binding = graph.definitions[init]
    end
end

--- 记录未注解局部函数直接返回的字段或断言关系，不在绑定阶段解析调用目标。
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param fn integer
function ls.vm.bindBodySignature(ast, graph, fn)
    if graph.signatures[fn] or ast.kind[fn] ~= 'function' then
        return
    end
    local params = ast.first[fn]
    local first = ast.first[params]
    local second = ast.next[first]
    if ast.kind[first] ~= 'param' or second and (ast.kind[second] ~= 'param' or ast.next[second]) then
        return
    end
    local statement = ast.first[ast.next[params]]
    if ast.kind[statement] ~= 'return' or ast.next[statement] then
        return
    end
    local expr = ast.first[statement]
    if not expr or ast.next[expr] then
        return
    end
    local base = ast.first[expr]
    if ast.kind[base] ~= 'read' then
        return
    end
    local child = ast.next[base]
    if not second then
        if  ast.kind[expr] == 'field'
        and graph.definitions[base] == first
        and ast.kind[child] == 'field-name' then
            graph.bodySignatures[fn] = { field = ast.data[child] }
        end
        return
    end
    local message = ast.next[child]
    if  ast.kind[expr] ~= 'call'
    or  ast.kind[child] ~= 'binary' or ast.data[child] ~= '=='
    or  ast.kind[message] ~= 'read' or graph.definitions[message] ~= second or ast.next[message] then
        return
    end
    local test = ast.first[child]
    local tag = ast.next[test]
    local probe = ast.first[test]
    local argument = ast.next[probe]
    if  ast.kind[test] == 'call' and ast.kind[tag] == 'string'
    and ast.kind[probe] == 'read'
    and ast.kind[argument] == 'read' and graph.definitions[argument] == first
    and not ast.next[argument] then
        graph.bodySignatures[fn] = { guard = base, probe = probe, tag = ast.data[tag] }
    end
end

---@param vm VM
---@param callee? VM.Value
---@return boolean
local function forwardsTruthy(vm, callee)
    if not ls.vm.isOverloadSet(callee) then
        return false
    end
    ---@cast callee VM.OverloadSet
    if #callee.signatures ~= 2 then return false end
    local success, failure = false, false
    for _, signature in ipairs(callee.signatures) do
        if not signature.narrowArguments?[1]?.truthy then
            return false
        end
        local first, rest = signature.parameters[1], signature.parameters[2]
        local result, tail = signature.returns[1], signature.returns[2]
        if not first or not result then
            return false
        end
        if signature.noReturn and first.type == 'falsy' and result.type == 'never' then
            failure = true
        elseif first.generic and signature.uri and rest and tail and #signature.parameters == 2
        and rest.genericPack and rest.variadic and #signature.returns == 2
        and result.generic and result.type == first.type
        and tail.generic and tail.spread and tail.type == rest.type then
            local constraint = signature.generics[first.type]
            local source = vm.files[signature.uri]
            success = type(constraint) == 'number' and source?.kind?[constraint] == 'cat-name'
                  and source?.data?[constraint] == 'truly'
        end
    end
    return success and failure
end

--- 只在实际重载证明断言成功且尾参数原样转发时补充签名。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param body VM.BodySignature
---@param signature VM.Signature
---@return boolean
function ls.vm.inferBodySignature(context, uri, body, signature)
    if body.field then
        signature.projectedField = body.field
        signature.generics.T = true
        signature.returns = { { type = 'T', generic = true } }
    else
        local guard, ready = ls.vm.evaluateNode(context, uri, assert(body.guard))
        if not ready or not forwardsTruthy(context.vm, guard) then
            return false
        end
        local probe, complete = ls.vm.evaluateNode(context, uri, assert(body.probe))
        if not complete then
            return false
        end
        local constraint = ls.vm.uniqueLiteralParameter(probe, assert(body.tag))
        if not constraint then
            return false
        end
        signature.assertedType = constraint
        signature.generics.M = true
        signature.parameters[2] = { name = signature.parameters[2].name, type = 'M', generic = true, optional = true }
        signature.inferredParams = { [2] = true }
        signature.passthrough = { [2] = 2 }
        signature.returns = { { type = 'true', value = true }, { type = 'M', generic = true } }
    end
    signature.returnsInferred = true
    return true
end

--- 从实参的记录类型或本次调用的表构造中读取确定字段。
---@async
---@param vm VM
---@param value? VM.Value
---@param field string
---@param literal? boolean
---@return VM.Value?
function ls.vm.projectArgumentField(vm, value, field, literal)
    local expanded, ready = ls.vm.expandAliases(value)
    if ready then
        if literal and type(expanded) == 'table' and not getmetatable(expanded) then
            local member = rawget(expanded, field)
            if member ~= nil then return member end
        elseif ls.vm.asType(expanded) or ls.vm.asUnion(expanded) then
            local member, complete, status = ls.vm.evaluateTypeField(vm, expanded, field)
            if complete and status ~= 'missing' and member ~= nil then return member end
        end
    end
    return ls.vm.typeValue('any')
end

---@alias VM.ReturnCases { flow: VM.ReturnFlow, packs: VM.ValuePack[] }

--- 只求值返回分支依赖的实参，不要求其他实参已经可解。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param callee integer
---@param cases VM.ReturnCases
---@return VM.ValuePack
function ls.vm.bodyCallArguments(context, uri, ast, callee, cases)
    local guards = assert(cases.flow.guards)
    local method = ast.kind[callee] == 'method' or ast.kind[callee] == 'safe-method'
    local arguments = { n = method and 1 or 0 }
    local node = ast.next[callee]
    while node and arguments.n < guards.last do
        local following = ast.next[node]
        if not following and ls.vm.isCall(ast.kind[node]) then
            local tail, complete = ls.vm.evaluateNode(context, uri, node, 0)
            if complete and type(tail) == 'table' and tail.n then
                return ls.vm.appendCallTail(arguments, tail)
            end
            break
        end
        arguments.n = arguments.n + 1
        if guards.parameters[arguments.n] and (following or ast.kind[node] ~= 'varargs') then
            local value, complete = ls.vm.evaluateNode(context, uri, node)
            if complete then arguments[arguments.n] = value end
        end
        node = following
    end
    return arguments
end

---@param guards table<integer, VM.FlowComparisonRestriction>
---@param arguments VM.ValuePack
---@return boolean
local function acceptsArguments(guards, arguments)
    for index, restriction in pairs(guards) do
        local value = arguments[index]
        if value ~= nil and type(value) ~= 'table'
        and not (arguments.variadic and index >= arguments.n)
        and (restriction.excluded[value] or restriction.included and not restriction.included[value]) then
            return false
        end
    end
    return true
end

--- 用已知字面量实参排除不可能的返回路径，保留每条路径的整组结果。
---@param cases VM.ReturnCases
---@param arguments VM.ValuePack
---@return VM.ValuePack?
function ls.vm.filterBodyReturns(cases, arguments)
    local flow = cases.flow
    local guards = assert(flow.guards).byNode
    local selected
    for index, pack in ipairs(cases.packs) do
        local guard = guards[flow.returns[index] or 0]
        if guard and not acceptsArguments(guard, arguments) then
            selected = selected or table.move(cases.packs, 1, index - 1, 1, {})
        elseif selected then
            selected[#selected+1] = pack
        end
    end
    if not selected or #selected == 0 then return nil end
    if #selected == 1 then
        local pack = selected[1]
        return table.move(pack, 1, pack.n, 1, { n = pack.n, alternatives = pack.alternatives })
    end
    return ls.vm.mergeReturnPacks(selected)
end

--- 在已完成流分析的快照中分段预热尚未缓存的函数签名。
---@async
---@param vm VM
---@param uri Uri
---@param checkpoint async fun()
function ls.vm.prepareFunctionSignatures(vm, uri, checkpoint)
    local ast = vm.files[uri]
    local graph = vm.graphs[uri]
    if not ast or not graph or not graph.flowReady then return end
    local generation = vm.generation
    for fn, kind in ipairs(ast.kind) do
        if kind == 'function' and not graph.signatures[fn] and not vm.values[uri]?[fn] then
            checkpoint()
            if vm.generation ~= generation or vm.files[uri] ~= ast or vm.graphs[uri] ~= graph then
                return
            end
            vm:evaluate(uri, fn)
        end
    end
end
