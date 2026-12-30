local valueCache = require 'vm.value-cache'
local comparisonFlow = require 'vm.flow-comparison'

---@alias VM.BodySignature { field?: string, guard?: integer, probe?: integer, tag?: string }

---@class VM.Graph
---@field bodySignatures table<integer, VM.BodySignature>

---@class VM.Signature
---@field projectedField? string
---@field assertedType? VM.Value

--- 提取稳定包装函数的内层形参注解，保留外层声明的返回槽位。
---@param ast LuaParser.Ast
---@param fn integer
---@param outer? integer
---@return table<string, integer>?
---@return integer? vararg
function ls.vm.argumentParameterEntries(ast, fn, outer)
    local current = ast.argumentSignatures?[fn]
    if not current or not outer or current == outer or ast.argumentReturns[fn] then return nil end
    local entries = {}
    local vararg
    while current do
        local kind = ast.kind[current]
        if kind == 'cat-param' then
            local entry = ast.first[current]
            local key = ast.first[entry]
            if ast.kind[key] == 'cat-entry-name' and ast.next[key] then
                entries[ast.data[key]] = entry
            end
        elseif kind == 'cat-vararg' then
            vararg = ast.first[current]
        end
        current = ast.next[current]
    end
    return entries, vararg
end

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

---@alias VM.LogicalReturn { index: integer, whenTrue?: VM.Value, whenFalse?: VM.Value, passthrough?: boolean }
---@alias VM.ReturnCases { flow: VM.ReturnFlow, packs: VM.ValuePack[], logical?: VM.LogicalReturn }

--- 为直接返回的短路表达式保留两支的值。中间结果可能为假时，真分支仍包含兜底值。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param owner integer
---@param expr integer
---@param combined? VM.Value
---@return VM.LogicalReturn?
function ls.vm.logicalReturn(context, uri, ast, graph, owner, expr, combined)
    expr = unwrap(ast, expr)
    if ast.kind[expr] ~= 'binary' then return nil end
    local operator = ast.data[expr]
    local isOr = operator == 'or' or operator == '||'
    if not isOr and operator ~= 'and' and operator ~= '&&' then return nil end
    local left = ast.first[expr]
    local test = unwrap(ast, left)
    local middle
    if isOr and ast.kind[test] == 'binary' and (ast.data[test] == 'and' or ast.data[test] == '&&') then
        local first = ast.first[test]
        test = unwrap(ast, first)
        middle = ast.next[first]
    end
    if ast.kind[test] ~= 'read' then return nil end
    local index = comparisonFlow.returnParameter(graph, owner, graph.definitions[test])
    if not index then return nil end
    local right = ast.next[left]
    if not right then return nil end
    local fallback, complete = ls.vm.evaluateNode(context, uri, right)
    if not complete then return nil end
    if not middle then
        if isOr then return { index = index, whenFalse = fallback, passthrough = true } end
        return { index = index, whenTrue = fallback, passthrough = false }
    end
    local value, ready = ls.vm.evaluateNode(context, uri, middle)
    if not ready then return nil end
    local _, canFail = ls.vm.filterTruth(value, false)
    if canFail == nil then return nil end
    if canFail then value = combined end
    return { index = index, whenTrue = value, whenFalse = fallback }
end

--- 只求值返回分支依赖的实参，不要求其他实参已经可解。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param callee integer
---@param cases VM.ReturnCases
---@return VM.ValuePack
function ls.vm.bodyCallArguments(context, uri, ast, callee, cases)
    local guards = cases.flow.guards
    local index = cases.logical?.index
    local last = index or assert(guards).last
    local method = ast.kind[callee] == 'method' or ast.kind[callee] == 'safe-method'
    local arguments = { n = method and 1 or 0 }
    if method and (index == 1 or guards?.parameters[1]) then
        local receiver, complete = ls.vm.evaluateNode(context, uri, ast.first[callee])
        if not complete then receiver = ls.vm.typeValue('any') end
        arguments[1] = receiver
    end
    local node = ast.next[callee]
    while node and arguments.n < last do
        local following = ast.next[node]
        if not following and ls.vm.isCall(ast.kind[node]) then
            local tail, complete = ls.vm.evaluateNode(context, uri, node, 0)
            if complete and type(tail) == 'table' and tail.n then
                return ls.vm.appendCallTail(arguments, tail)
            end
            arguments.variadic = true
            break
        end
        arguments.n = arguments.n + 1
        if not following and ast.kind[node] == 'varargs' then
            arguments.variadic = true
        elseif index == arguments.n or guards?.parameters[arguments.n] then
            local value, complete = ls.vm.evaluateNode(context, uri, node)
            if not complete then value = ls.vm.typeValue('any') end
            arguments[arguments.n] = value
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

---@async
---@param arguments VM.ValuePack
---@param index integer
---@return boolean?
local function argumentTruth(arguments, index)
    if index > arguments.n or arguments.variadic and index >= arguments.n then return nil end
    local value = arguments[index]
    if type(value) ~= 'table' then return value ~= nil and value ~= false end
    local _, yes = ls.vm.filterTruth(value, true)
    local _, no = ls.vm.filterTruth(value, false)
    if yes == nil or no == nil or yes == no then return nil end
    return yes
end

--- 用已知实参排除不可能的返回路径，保留每条路径的整组结果。
---@async
---@param cases VM.ReturnCases
---@param arguments VM.ValuePack
---@return VM.ValuePack?
function ls.vm.filterBodyReturns(cases, arguments)
    local logical = cases.logical
    if logical then
        local truth = argumentTruth(arguments, logical.index)
        if truth == nil then return nil end
        if truth == logical.passthrough then return { n = 1, arguments[logical.index] } end
        if truth then return { n = 1, logical.whenTrue } end
        return { n = 1, logical.whenFalse }
    end
    local flow = cases.flow
    local guards = assert(flow.guards)
    local truth
    if guards.truthIndex then truth = argumentTruth(arguments, guards.truthIndex) end
    local selected
    for index, pack in ipairs(cases.packs) do
        local node = flow.returns[index] or 0
        local guard = guards.byNode[node]
        local expected = guards.truth?[node]
        if truth ~= nil and expected ~= nil and truth ~= expected
        or guard and not acceptsArguments(guard, arguments) then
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
        if kind == 'function' and not graph.signatures[fn] and not valueCache.current(vm).values[uri]?[fn] then
            checkpoint()
            if vm.generation ~= generation or vm.files[uri] ~= ast or vm.graphs[uri] ~= graph then
                return
            end
            vm:evaluate(uri, fn)
        end
    end
end
