---@class VM.Graph
---@field capturedListUses? table<integer, VM.CapturedListUse[]|false>

---@class VM.CapturedListUse
---@field callee integer
---@field factory? boolean

---@async
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@return table<integer, VM.CapturedListUse[]|false>
local function indexUses(ast, graph)
    local step = ls.await.step(500)
    local pending = {}
    for read, binding in pairs(graph.definitions) do
        step()
        local source = graph.declaredInitializers[binding]
        if ast.kind[source] == 'table' and ast.kind[ast.first[source]] == 'table-item' then
            pending[read] = binding
        end
    end
    ---@type table<integer, VM.CapturedListUse[]|false>
    local uses = {}
    ---@param input? integer
    ---@param callee integer
    ---@param factory? boolean
    local function accept(input, callee, factory)
        while ast.kind[input] == 'paren' do input = ast.first[input] end
        local binding = pending[input]
        if not binding or uses[binding] == false then return end
        pending[input] = nil
        local calls = uses[binding] or {}
        if #calls == 32 then
            uses[binding] = false
            return
        end
        calls[#calls+1] = { callee = callee, factory = factory }
        uses[binding] = calls
    end
    ---@param call integer
    ---@param factory? boolean
    local function argument(call, factory)
        if ast.kind[call] ~= 'call' then return end
        local callee = ast.first[call]
        if not callee then return end
        local input = ast.next[callee]
        if input and not ast.next[input] then accept(input, callee, factory) end
    end
    for parent, first in pairs(ast.first) do
        step()
        local kind = ast.kind[parent]
        if kind == 'for-in' then
            local iterator = graph.loopVariables[first]?.iterator
            if iterator then
                local state = ast.next[iterator]
                if ast.kind[state] == 'block' then
                    argument(iterator, true)
                else
                    accept(state, iterator)
                end
            end
        elseif kind == 'block' or parent == ast.root then
            local statement = first
            while statement do
                argument(statement)
                statement = ast.next[statement]
            end
        elseif kind == 'unary' and ast.data[parent] == '#'
        or (kind == 'index' or kind == 'field') and not graph.fieldWritesByNode[parent] then
            pending[first] = nil
        end
    end
    for _, binding in pairs(pending) do uses[binding] = false end
    graph.capturedListUses = uses
    return uses
end

---@param value? VM.Value
---@return VM.Signature?
local function readonly(value)
    if ls.vm.isSignature(value) and not ls.vm.isSpeculative(value)
    and not value.effects and value.parameters[1]?.readonly then return value end
end

--- 仅在外层列表的全部引用都能证明为读取时保留迭代字面量。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param binding integer
---@return boolean
local function stable(context, uri, ast, graph, binding)
    if graph.castTargets[binding] or graph.declaredTypes[binding] then return false end
    local uses = graph.capturedListUses or indexUses(ast, graph)
    local calls = uses[binding]
    if not calls then return false end
    local recursion = context.recursionCount
    for _, use in ipairs(calls) do
        local kind = ast.kind[use.callee]
        if kind ~= 'read' and kind ~= 'field' then return false end
        local value, ready = ls.vm.evaluateNode(context, uri, use.callee)
        if not ready then return false end
        local signature = readonly(value)
        if not signature then return false end
        if use.factory and not readonly(ls.vm.declaredReturnAt(context.vm, signature, 1)) then return false end
    end
    return recursion == context.recursionCount
end

return stable
