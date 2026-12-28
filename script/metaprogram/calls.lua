local tag = require 'metaprogram.tag'
local M = {}

---@alias Meta.WrapNode fun(uri: Uri, nodeId: integer, slot?: integer): table
---@alias Meta.CallNode async fun(uri: Uri, nodeId: integer, slot?: integer): table
---@alias Meta.WrapRange fun(uri: Uri, start: integer, finish: integer): table

---@async
---@param vm VM
---@param uri Uri
---@param id integer
---@param seen table<VM.ReturnFlow, boolean>
---@return integer min
---@return number max
local function bounds(vm, uri, id, seen)
    local pack = vm:evaluateReturns(uri, id)
    if not pack then
        return 0, math.huge
    end
    local signature = pack.signature
    if signature?.inferredReturnCount == 0 then
        return 0, 0
    end
    if signature?.canInferReturns and signature.uri then
        local file = signature.uri
        local ast = vm.files[file]
        local flow = vm:getGraph(file)?.returnFlows[signature.node]
        if flow and ast then
            if seen[flow] then
                return 0, math.huge
            end
            seen[flow] = true
            local low, high = flow.fallsThrough and 0 or math.maxinteger, 0
            for _, statement in ipairs(flow.returns) do
                local value = ast.first[statement]
                local count = 0
                while ast.next[value] do
                    value = ast.next[value]
                    count = count + 1
                end
                local min, max = 0, 0
                if value then
                    if ls.vm.isCall(ast.kind[value]) then
                        min, max = bounds(vm, file, value, seen)
                    elseif ast.kind[value] == 'varargs' then
                        max = math.huge
                    else
                        min, max = 1, 1
                    end
                end
                low = math.min(low, count + min)
                high = math.max(high, count + max)
            end
            seen[flow] = nil
            if low <= high then
                return low, high
            end
        end
    end
    local min = pack.n
    for _, path in ipairs(pack.alternatives or { pack }) do
        min = math.min(min, path.variadic and math.max(0, path.n - 1) or path.n)
    end
    return min, pack.variadic and math.huge or pack.n
end

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param fn integer
---@param name string
---@return integer?
local function parameter(ast, graph, fn, name)
    local index = 0
    if graph.methodSignatures[fn] then
        if name == 'self' then
            return 1
        end
        index = 1
    end
    local param = ast.first[ast.first[fn]]
    while param do
        index = index + 1
        if ast.data[param] == name then
            return index
        end
        param = ast.next[param]
    end
    return nil
end

---@param vm VM
---@param signature VM.Signature
---@param name string
---@return integer?
local function signatureParameter(vm, signature, name)
    local file, target = signature.uri, signature.node
    if file and target then
        local source = vm.files[file]
        if source and source.kind[target] == 'function' then
            local graph = vm:getBindings(file)
            local index = graph and parameter(source, graph, target, name)
            if index then return index end
        end
    end
    local offset = ls.vm.hasImplicitReceiver(vm, signature) and 1 or 0
    if offset == 1 and name == 'self' then return 1 end
    for i, slot in ipairs(signature.parameters) do
        if slot.name == name then return i + offset end
    end
    if signature.variadicName == name then return #signature.parameters + offset + 1 end
    return nil
end

---@async
---@param param Feature.Diagnostic.Param
---@param id integer
---@param node Meta.CallNode
---@param parameterIndex fun(name: string): integer?
---@return table
local function wrapCall(param, id, node, parameterIndex)
    local uri, ast = param.uri, param.ast
    local call = node(uri, id)
    local callee = ast.first[id]
    local args = {}
    if ast.kind[callee] == 'method' or ast.kind[callee] == 'safe-method' then
        args[1] = ast.first[callee]
    end
    local tail
    local arg = ast.next[callee]
    while arg do
        if not ast.next[arg] and (ls.vm.isCall(ast.kind[arg]) or ast.kind[arg] == 'varargs') then
            tail = arg
            break
        end
        args[#args+1] = arg
        arg = ast.next[arg]
    end

    local min, max
    --- 无法确定上界时，max 为 math.huge，请勿直接用作 for 循环上限。
    ---@async
    ---@return integer min
    ---@return number max
    function call:argCount()
        if not min then
            min, max = #args, #args
            if tail then
                if ast.kind[tail] == 'varargs' then
                    max = math.huge
                else
                    local low, high = bounds(param.scope.vm, uri, tail, {})
                    min, max = min + low, max + high
                end
            end
        end
        return min, max
    end

    --- 按实际下标或声明形参名查找实参及其位置。
    ---@async
    ---@param key string|integer
    ---@return table?
    ---@return integer?
    function call:arg(key)
        local index
        if type(key) == 'string' then
            index = parameterIndex(key)
        elseif math.type(key) == 'integer' and key >= 1 then
            index = key
        end
        if not index then
            return nil, nil
        end
        if args[index] then
            return node(uri, args[index]), index
        end
        if tail then
            local _, upper = call:argCount()
            if index <= upper then
                local slot = ls.vm.isCall(ast.kind[tail]) and index - #args or nil
                return node(uri, tail, slot), index
            end
        end
        return nil, index
    end
    return call
end

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param id integer
---@return integer?
local function taggedFunction(ast, graph, id)
    if graph.functionTags[id] then
        return id
    end
    if ast.kind[id] == 'cat-function' then
        for fn in pairs(graph.functionTags) do
            local annotation = graph.signatures[fn]
            local group = ast.annotationGroups[annotation]
            while group and ast.annotationGroups[annotation] == group do
                if ast.kind[annotation] == 'cat-overload' and ast.first[annotation] == id then
                    return fn
                end
                annotation = ast.next[annotation]
            end
        end
    end
    return nil
end

---@param vm VM
---@param value? VM.Value
---@return { uri: Uri, ast: LuaParser.Ast, graph: VM.Graph, fn: integer }[]
local function declarations(vm, value)
    local results = {}
    local seen = {}
    if not ls.vm.isFunctionSignature(value) then
        return results
    end
    for _, signature in ipairs(value.signatures or { value }) do
        local uri = signature.uri
        local ast = vm.files[uri]
        local graph = ast and vm:getBindings(uri)
        if graph and signature.node then
            local fn = taggedFunction(ast, graph, signature.node)
            if fn and not seen[graph.functionTags[fn]] then
                seen[graph.functionTags[fn]] = true
                results[#results+1] = { uri = uri, ast = ast, graph = graph, fn = fn }
            end
        end
    end
    return results
end

--- 向当前文件的元编程环境安装按标签查询声明和调用点的迭代器。
---@param env table
---@param param Feature.Diagnostic.Param
---@param node Meta.CallNode
---@param range Meta.WrapRange
---@param declaration? Uri
function M.install(env, param, node, range, declaration)
    local vm, ast, uri = param.scope.vm, param.ast, param.uri
    local tagged
    ---@async
    local function taggedCalls()
        if tagged then return tagged end
        tagged = {}
        local checkpoint = ls.await.step(500)
        local indexed = param.nodes?.calls
        for index, item in ipairs(indexed or ast.kind) do
            checkpoint()
            local id = indexed and item or ls.vm.isCall(ast.kind[index]) and index
            local callee = id and ast.first[id]
            if callee then
                for _, decl in ipairs(declarations(vm, param.getCallable(callee))) do
                    tagged[#tagged+1] = { id = id, target = decl }
                end
            end
        end
        return tagged
    end
    ---@async
    local function query(name, calls)
        local matches = {}
        ---@async
        local function collect(id, file, source, graph, fn)
            local function parameterIndex(key)
                return parameter(source, graph, fn, key)
            end
            local nextTag = tag.each(source, graph, fn, name)
            while true do
                local annotation, text, start, finish = nextTag()
                if not annotation or not start or not finish then
                    break
                end
                local item = range(file, start, finish)
                if item then
                    item.text = text
                    local target = calls and wrapCall(param, id, node, parameterIndex) or node(uri, id)
                    if not calls then
                        target.paramIndex = function (_, key)
                            return parameterIndex(key)
                        end
                    end
                    matches[#matches+1] = { target, item }
                end
            end
        end
        local checkpoint = ls.await.step(500)
        if calls then
            for _, item in ipairs(taggedCalls()) do
                checkpoint()
                local decl = item.target
                collect(item.id, decl.uri, decl.ast, decl.graph, decl.fn)
            end
        else
            local localGraph = vm:getBindings(uri)
            for id in ipairs(ast.kind) do
                checkpoint()
                if localGraph?.functionTags[id] then
                    collect(id, uri, ast, localGraph, id)
                end
            end
        end
        local index = 0
        return function ()
            index = index + 1
            local match = matches[index]
            if match then
                return match[1], match[2]
            end
            return nil
        end
    end
    ---@async
    env.callsWithType = function (name)
        local types = {}
        if type(name) == 'string' then
            for _, def in ipairs(vm:getTypeDeclarations(declaration or uri, name)) do
                types[def.uri] = types[def.uri] or {}
                types[def.uri][def.node] = true
            end
        end
        local results, seen = {}, {}
        if next(types) then
            local lastId, lastSignature, call
            require 'metaprogram.typed-calls'.each(vm, uri, ast, types, function (id, position, _, signature)
                local key = id .. '#' .. position
                if seen[key] then return end
                seen[key] = true
                if id ~= lastId or signature ~= lastSignature then
                    lastId, lastSignature = id, signature
                    call = wrapCall(param, id, node, function (name)
                        return signatureParameter(vm, signature, name)
                    end)
                end
                results[#results+1] = { call, position }
            end, param.getCallable, param.nodes?.calls)
        end
        local index = 0
        return function ()
            index = index + 1
            local match = results[index]
            if match then return match[1], match[2] end
            return nil
        end
    end
    ---@async
    env.functionsWithTag = function (name)
        return query(name, false)
    end
    ---@async
    env.callsWithTag = function (name)
        return query(name, true)
    end
end

return M
