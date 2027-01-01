local guide = require 'parser.guide'
local meta = require 'feature.diagnostic.meta'

--- 判断值是否显式包含 `nil` 成员。
---@async
---@param value? VM.Value
---@return boolean
local function explicitlyNilable(value)
    local expanded, complete = ls.vm.expandAliases(value)
    if not complete then
        return false
    end
    local union = ls.vm.asUnion(expanded)
    if union then
        for index = 1, union.n do
            if union[index] == nil then
                return true
            end
        end
        return false
    end
    return expanded == nil
end

---@async
---@param param Feature.Diagnostic.Param
---@param callback fun(diag: Feature.Diagnostic)
local function needCheckNilProvider(param, callback)
    local ast, uri = param.ast, param.uri
    local vm = param.scope.vm
    local graph = vm:getGraph(uri)

    if not graph then return end
    -- 接收者求值远比枚举节点昂贵，单独限制连续求值次数。
    local beforeQuery = ls.await.step(16)

    ---@type table<string, boolean>
    local declaredGlobals = {}
    ---@param name string
    ---@return boolean
    local function hasDeclaredType(name)
        if declaredGlobals[name] ~= nil then return declaredGlobals[name] end
        for source, nodes in pairs(vm:getDeclarations('global:' .. name) or {}) do
            local binding = vm:getBindings(source)
            for _, target in ipairs(nodes) do
                if binding?.declaredTypes[target] then
                    declaredGlobals[name] = true
                    return true
                end
            end
        end
        declaredGlobals[name] = false
        return false
    end

    ---@async
    ---@param read integer
    ---@param access integer
    local function check(read, access)
        local expression = read
        while ast.kind[expression] == 'paren' do expression = ast.first[expression] end
        local called = ls.vm.isCall(ast.kind[expression])
        local kind = ast.kind[read]
        local direct = kind == 'read'
        local declaration
        if called then
            if expression == read and ls.vm.hasSafeChain(ast, read) then return end
        else
            if not direct and kind ~= 'field' and kind ~= 'method' then return end
            local root = direct and read or ast.first[read]
            if not root or ast.kind[root] ~= 'read' then return end
            declaration = graph.definitions[root]
            if not declaration then
                local name = direct and ls.vm.sharedGlobalName(graph, ast, root)
                if not name or not hasDeclaredType(name) then return end
                if graph.globalFieldWritesByNode?[access] and meta.isFile(param.scope, uri) then return end
            elseif not direct and ls.vm.getFixedFieldKey(ast, root) == nil then
                return
            end
        end
        beforeQuery()
        local value, valueComplete = vm:evaluate(uri, read)
        if not valueComplete then
            return
        end
        if direct and declaration and value == nil
        and graph.initializers[declaration] == nil
        and graph.declaredInitializers[declaration] == nil
        and (graph.parameters[declaration] and not graph.valueReads[read]
        or  graph.loopVariables[declaration]
        or  graph.varargParameters[declaration]
        or  graph.namedVarargParameters[declaration]) then
            return
        end
        if not direct and not called and value == nil and vm:getFieldStatus(uri, read) ~= 'found' then return end
        if explicitlyNilable(value) then
            local start, finish = guide.getRange(ast, read)
            callback {
                code    = 'need-check-nil',
                level   = 0,
                start   = start,
                finish  = finish,
                message = ~'Need check nil.',
            }
        end
    end

    local checkpoint = ls.await.step(500)
    for _, node in ipairs(param.nodes.accesses) do
        local kind = ast.kind[node]
        checkpoint()
        if kind == 'call' then
            local callee = ast.first[node]
            if callee then
                check(callee, node)
            end
        elseif kind == 'field' or kind == 'method' or kind == 'index' then
            local receiver = ast.first[node]
            if ast.kind[receiver] == 'unpack-source' then receiver = ast.first[receiver] end
            if receiver then
                check(receiver, node)
            end
        end
    end
end

ls.feature.provider.diagnostic(needCheckNilProvider)

---@async
---@param param Feature.Diagnostic.Param
---@param callback fun(diag: Feature.Diagnostic)
local function assumedInitializedProvider(param, callback)
    local vm = param.scope.vm
    local graph = vm:getGraph(param.uri)
    if not graph then return end
    for declaration in pairs(graph.assumedInitializations or {}) do
        local start, finish = guide.getRange(param.ast, declaration)
        callback {
            code    = 'type-assumed-initialized',
            level   = 0,
            start   = start,
            finish  = finish,
            message = ~'LuaLS assumes `{}` is initialized when the closure runs.' % { param.ast.data[declaration] },
        }
    end
    if not next(graph.implicitMethodReads) then return end
    local checkpoint = ls.await.step(64)
    for _, write in ipairs(graph.fieldWrites) do
        checkpoint()
        local name = vm:getAssumedFieldName(param.uri, write)
        if name then
            local start, finish = guide.getRange(param.ast, name)
            callback {
                code    = 'type-assumed-initialized',
                level   = 0,
                start   = start,
                finish  = finish,
                message = ~'LuaLS assumes `{}` is non-nil in other methods. Declare the field as optional to check those reads.' % { param.ast.data[name] },
            }
        end
    end
end

ls.feature.provider.diagnostic(assumedInitializedProvider, 'type-assumed-initialized')
