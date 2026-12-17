---@alias VM.BodySignature { field?: string, guard?: integer, probe?: integer, tag?: string }

---@class VM.Graph
---@field bodySignatures table<integer, VM.BodySignature>

---@class VM.Signature
---@field projectedField? string
---@field assertedType? VM.Value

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
