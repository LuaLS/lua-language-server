local assignment = require 'feature.diagnostic.assignment'
local writeTargets = require 'feature.write-targets'
local M = {}

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param node? integer
---@return integer? binding
---@return integer? varargIndex
local function origin(ast, graph, node)
    for _ = 1, 12 do
        while ast.kind[node] == 'paren' do node = ast.first[node] end
        if graph.varargs[node] then return node, 1 end
        if ast.kind[node] ~= 'read' then return nil end
        local binding = graph.definitions[node]
        if not binding or graph.capturedWrites[binding] then return nil end
        local sources = graph.valueReads[node]
        if sources == false or sources and sources[2] then return nil end
        if graph.reassignedLocals[binding] and not sources then return nil end
        local source = sources?[1] or binding
        if source == binding and (graph.parameters[binding] or ast.kind[binding] == 'cat-entry-name') then
            return binding
        end
        local slot = graph.declaredReturnSlots[source]
        if slot and graph.varargs[slot.call] then return slot.call, slot.index end
        local init = graph.declaredInitializers[source]
        if not init then return nil end
        node = init
    end
    return nil
end

--- 检查对只读形参的直接写入和签名声明的写入，返回已经报告的赋值目标。
---@async
---@param param Feature.Diagnostic.Param
---@param graph VM.Graph
---@param callback fun(diag: Feature.Diagnostic)
---@return table<integer, true>?
function M.check(param, graph, callback)
    local ast, vm, uri = param.ast, param.scope.vm, param.uri
    local attributes = param.nodes['cat-attribute']
    if not attributes then return end
    local checkpoint = ls.await.step(500)
    local enabled
    for _, attribute in ipairs(attributes) do
        checkpoint()
        if ast.data[attribute] == 'readonly' then
            enabled = true
            break
        end
    end
    if not enabled then return end
    local targets = writeTargets.getAsync(ast, checkpoint)
    local checked, blocked = {}, {}
    ---@async
    local function parameter(node)
        local binding, index = origin(ast, graph, node)
        if not binding then return nil end
        if index then
            if ls.vm.isReadonlyParameter(vm, uri, ast, graph, binding, index) then return '...' end
            return nil
        end
        if checked[binding] == nil then
            checked[binding] = ls.vm.isReadonlyParameter(vm, uri, ast, graph, binding)
        end
        if checked[binding] then return ast.data[binding] end
    end
    ---@async
    local function report(node, name)
        local message = ~'Cannot modify read-only parameter `{}`.' % { name }
        callback(assignment.mismatch(ast, 'assign-type-mismatch', node, message))
    end
    for _, write in ipairs(graph.fieldWrites) do
        checkpoint()
        local node = write.target
        if targets.assignments[node] or targets.functions[node] then
            local receiver = ast.first[node]
            local name = parameter(receiver)
            if name then
                report(ast.next[receiver] or node, name)
                blocked[node] = true
            end
        end
    end
    ---@async
    local function checkArgument(callee, arg, slot)
        local name = parameter(arg)
        if name and ls.vm.writesArgument(vm, uri, ast, callee, slot) then
            report(arg, name)
        end
    end
    for _, node in ipairs(param.nodes.calls) do
        checkpoint()
        local callee = ast.first[node]
        local method = ast.kind[callee] == 'method' or ast.kind[callee] == 'safe-method'
        if method then checkArgument(callee, ast.first[callee], 1) end
        local arg, slot = ast.next[callee], method and 2 or 1
        while arg do
            checkpoint()
            checkArgument(callee, arg, slot)
            arg, slot = ast.next[arg], slot + 1
        end
    end
    return blocked
end

return M
