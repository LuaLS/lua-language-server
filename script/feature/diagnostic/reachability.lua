local guide = require 'parser.guide'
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
    local narrow, uri = signature.narrowArguments, signature.uri
    if not narrow or not uri then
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
                local target, resolved = ls.vm.evaluateType(vm, uri, typeNode)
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

local runtimeChecks = {
    ['type-assign-mismatch'] = true,
    ['type-param-mismatch'] = true,
    ['type-return-mismatch'] = true,
    ['type-missing-return-value'] = true,
    ['type-redundant-return-value'] = true,
    ['type-missing-fields'] = true,
    ['type-undefined-field'] = true,
    ['type-inject-field'] = true,
    ['type-need-check-nil'] = true,
    ['type-not-indexable'] = true,
    ['type-not-callable'] = true,
    ['type-invalid-operator'] = true,
    ['type-invalid-format'] = true,
    ['missing-parameter'] = true,
    ['redundant-parameter'] = true,
    ['unbalanced-assignments'] = true,
    ['redundant-value'] = true,
    ['undefined-global'] = true,
    ['global-in-nil-env'] = true,
    ['undefined-env-child'] = true,
    ['close-non-object'] = true,
    ['discard-returns'] = true,
    ['await-in-sync'] = true,
    ['not-yieldable'] = true,
    ['invisible'] = true,
    ['deprecated'] = true,
    ['version-mismatch'] = true,
}

---@param param Feature.Diagnostic.Param
---@param index table<integer, integer[]>
---@param diag Feature.Diagnostic
---@return boolean
local function inside(param, index, diag)
    local dead = param.unreachable
    if not dead or not param.blocks then return false end
    local block = blocks.ownerOf(param.blocks, diag.start, diag.finish)
    if not block then return false end
    local ast = param.ast
    local nodes = index[block]
    if not nodes then
        nodes = {}
        index[block] = nodes
        local node = ast.first[block]
        while node do
            if dead[node] and not ast.annotationGroups[node] then
                nodes[#nodes+1] = node
            end
            node = ast.next[node]
        end
    end
    local left, right = 1, #nodes
    while left <= right do
        local mid = (left + right) // 2
        local start, finish = guide.getRange(ast, nodes[mid])
        if diag.start < start then
            right = mid - 1
        elseif diag.start >= finish then
            left = mid + 1
        else
            return diag.finish <= finish
        end
    end
    return false
end

--- 同步接收诊断，首次需要控制流时等当前规则结束再异步计算并推送。
---@param param Feature.Diagnostic.Param
---@param submit fun(diag: Feature.Diagnostic)
---@return fun(diag: Feature.Diagnostic)
---@return async fun()
function M.reporter(param, submit)
    local index = {}
    local hasDead
    local pending
    ---@param diag Feature.Diagnostic
    local function report(diag)
        if pending then
            pending[#pending+1] = diag
        elseif not runtimeChecks[diag.code] then
            submit(diag)
        elseif not param.unreachable then
            pending = { diag }
        else
            if hasDead == nil then hasDead = next(param.unreachable) ~= nil end
            if not hasDead or not inside(param, index, diag) then
                submit(diag)
            end
        end
    end
    ---@async
    local function flush()
        if not pending then return end
        local graph = param.scope.vm:getGraph(param.uri)
        if graph then
            M.statements(param, graph)
        else
            param.unreachable = {}
        end
        local batch = pending
        pending = nil
        for _, diag in ipairs(batch) do report(diag) end
    end
    return report, flush
end

return M
