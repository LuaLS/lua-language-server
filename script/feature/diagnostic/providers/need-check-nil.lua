local guide = require 'parser.guide'
local newCheckpoint = require 'feature.diagnostic.checkpoint'

--- 判断值是否显式包含 `nil` 成员。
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

    -- 接收者求值远比枚举节点昂贵，单独限制连续求值次数。
    local beforeQuery = newCheckpoint(16)
    ---@async
    ---@param read integer
    local function check(read)
        if ast.kind[read] ~= 'read' or not (graph and graph.definitions[read]) then
            return
        end
        local declaration = graph.definitions[read]
        beforeQuery()
        local value, valueComplete = vm:evaluate(uri, read)
        if not valueComplete then
            return
        end
        if value == nil
        and graph.initializers[declaration] == nil
        and graph.declaredInitializers[declaration] == nil
        and (graph.parameters[declaration]
        or  graph.loopVariables[declaration]
        or  graph.varargParameters[declaration]
        or  graph.namedVarargParameters[declaration]) then
            return
        end
        if explicitlyNilable(value) then
            local start, finish = guide.getRange(ast, read)
            callback {
                code    = 'need-check-nil',
                level   = 0,
                start   = start,
                finish  = finish,
                message = 'Need check nil.',
            }
        end
    end

    local checkpoint = newCheckpoint(500)
    for node, kind in ipairs(ast.kind) do
        checkpoint()
        if kind == 'call' then
            local callee = ast.first[node]
            if callee then
                check(callee)
            end
        elseif kind == 'field' or kind == 'method' or kind == 'index' then
            local receiver = ast.first[node]
            if receiver then
                check(receiver)
            end
        end
    end
end

ls.feature.provider.diagnostic(needCheckNilProvider)
