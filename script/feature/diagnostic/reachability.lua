local blocks = require 'feature.diagnostic.block-scope'
local signatures = require 'feature.diagnostic.signature-info'
local M = {}

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param node integer
---@return integer?
local function literalSource(ast, graph, node)
    while ast.kind[node] == 'paren' do
        node = ast.first[node]
    end
    if ast.kind[node] == 'read' then
        local binding = graph.definitions[node]
        if not binding or graph.reassignedLocals[binding] or graph.capturedWrites[binding]
        or graph.declaredReturnSlots[binding] or graph.castTargets[binding] then
            return nil
        end
        local initial = graph.declaredInitializers[binding]
        if type(initial) ~= 'number' then
            return nil
        end
        node = initial
    end
    local kind = ast.kind[node]
    if kind == 'nil' or kind == 'boolean' or kind == 'integer' or kind == 'float' or kind == 'string' then
        return node
    end
    return nil
end

---@async
---@param param Feature.Diagnostic.Param
---@param graph VM.Graph
---@param signature VM.Signature
---@param call integer
---@return boolean
local function excludesReturn(param, graph, signature, call)
    if signature.noReturn then
        return true
    end
    local narrow = signature.narrowArguments
    if not narrow or not signature.uri then
        return false
    end
    local vm, ast = param.scope.vm, param.ast
    local offset = signatures.parameterOffset(vm, signature, signatures.isMethodCall(ast, call))
    for index, node in ipairs(signatures.arguments(ast, call)) do
        local assertion = narrow[index + offset]
        local source = assertion and literalSource(ast, graph, node)
        if assertion and source then
            local value, complete = vm:evaluate(param.uri, source)
            if not complete then
                return false
            end
            if assertion.truthy then
                local _, matches = ls.vm.filterTruth(value, true)
                if matches == false then
                    return true
                end
            end
            for _, typeNode in ipairs(assertion.types or {}) do
                local target, resolved = ls.vm.evaluateType(vm, signature.uri, typeNode)
                if resolved then
                    local common, known = ls.vm.intersectTypes(value, target)
                    if known and ls.vm.asType(common)?.type == 'never' then
                        return true
                    end
                end
            end
        end
    end
    return false
end

---@param param Feature.Diagnostic.Param
---@param graph VM.Graph
---@param callee integer
---@return boolean
local function hasReplacement(param, graph, callee)
    local ast = param.ast
    if ast.kind[callee] ~= 'field' then return false end
    local receiver = ast.first[callee]
    local binding = graph.definitions[receiver]
    local key = ls.vm.getFixedFieldKey(ast, receiver)
    if not binding or type(key) ~= 'string' then return false end
    local targets = param.scope.vm:getDeclarations('field-write:' .. key)?[param.uri]
    for _, target in ipairs(targets or {}) do
        local write = graph.fieldWritesByNode[target]
        if  write and write.scope ~= ast.root and write.scope ~= graph.fieldReadScopes[callee]
        and graph.definitions[ast.first[target]] == binding and not write.castActions then
            return true
        end
    end
    return false
end

--- 在当前文件的诊断中复用语句可达性，与置灰提示的启用状态无关。
---@async
---@param param Feature.Diagnostic.Param
---@param graph VM.Graph
---@return table<integer, boolean>
function M.statements(param, graph)
    if param.unreachable then return param.unreachable end
    local ast = param.ast
    local checkpoint = ls.await.step(500)
    ---@async
    ---@param call integer
    ---@return boolean
    local function terminates(call)
        local callee = ast.first[call]
        if not callee then
            return false
        end
        local callable = param.getCallable(callee)
        local terminal = true
        local found = signatures.each(callable, function (signature)
            if not excludesReturn(param, graph, signature, call) then
                terminal = false
            end
        end)
        if not found or not terminal then
            return false
        end
        return not hasReplacement(param, graph, callee)
    end
    local scope = blocks.get(param)
    local unreachable = {}
    for root in pairs(scope.boundary) do
        checkpoint()
        ls.vm.findUnreachable(ast, graph, root, unreachable, terminates)
    end
    param.unreachable = unreachable
    return unreachable
end

--- 查询不可达语句里的局部读取，嵌套函数体由各自的控制流单独判断。
---@async
---@param param Feature.Diagnostic.Param
---@param graph VM.Graph
---@param read integer
---@return boolean
function M.isUnreachableRead(param, graph, read)
    if param.unreachableReads then return param.unreachableReads[read] == true end
    local statements = M.statements(param, graph)
    if not next(statements) then return false end
    local ast, reads = param.ast, {}
    local checkpoint = ls.await.step(500)
    ---@async
    ---@param node integer
    local function visit(node)
        checkpoint()
        if ast.kind[node] == 'function' then return end
        if ast.kind[node] == 'read' then
            reads[node] = true
            return
        end
        local child = ast.first[node]
        while child do
            if not statements[child] then visit(child) end
            child = ast.next[child]
        end
    end
    for statement in pairs(statements) do visit(statement) end
    param.unreachableReads = reads
    return reads[read] == true
end

return M
