local guide = require 'parser.guide'
local M = {}

-- 这些错误可以出现在尚未打完的局部声明和成员访问中。
local incomplete = {
    ['expected-expression'] = true,
    ['expected-field-name'] = true,
    ['expected-call-arguments'] = true,
}

--- 末尾最多增加、移除或改写一条局部声明，只允许一个简单的读取链。
--- 直接检查节点布局，排除解析恢复产生的孤立节点、注解和额外表达式。
---@param ast LuaParser.Ast
---@param limit integer
---@param statement? integer
---@return boolean
---@return string? receiver
local function readTail(ast, limit, statement)
    if not statement then
        return #ast.kind == limit and #ast.errors == 0
    end
    if statement ~= #ast.kind or ast.kind[statement] ~= 'local' or ast.next[statement] then
        return false
    end
    local start = guide.getRange(ast, statement)
    for _, problem in ipairs(ast.errors) do
        if problem.start < start or not incomplete[problem.code] then
            return false
        end
    end
    local name = ast.first[statement]
    if name ~= limit + 1 or ast.kind[name] ~= 'name' or ast.data[name] == '_ENV' then
        return false
    end
    local value = ast.next[name]
    if not value then
        return statement == name + 1
    end
    if ast.next[value] or value ~= statement - 1 then
        return false
    end
    while ast.kind[value] == 'field' or ast.kind[value] == 'method' do
        local receiver = ast.first[value]
        local key = ast.next[receiver]
        if key then
            if ast.kind[key] ~= 'field-name' or ast.next[key] or key ~= value - 1 or receiver ~= key - 1 then
                return false
            end
        elseif receiver ~= value - 1 then
            return false
        end
        value = receiver
    end
    if ast.kind[value] ~= 'read' or value ~= name + 1 or ast.data[value] == '_ENV' then
        return false
    end
    return true, ast.data[value]
end

--- 新增的局部函数或局部表读取可能改变闭包初始化证明和逃逸分析。
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param locals table<string, integer>
---@param name? string
---@return boolean
local function stableReceiver(ast, graph, locals, name)
    local declaration = name and locals[name]
    if not declaration then
        return true
    end
    local initializer = graph.declaredInitializers[declaration]
    return not graph.reassignedLocals[declaration] and not graph.capturedWrites[declaration]
       and not graph.castTargets[declaration] and ast.kind[initializer] ~= 'function'
       and ast.kind[initializer] ~= 'table'
end

--- 局部名称和引用索引服务于查找位置，不参与其他文件的取值。
--- 文件私有类和别名也有自己的节点身份，保守地与公开声明一起失效。
---@param ast LuaParser.Ast
---@param declarations table<string, integer[]>
---@return boolean
local function privateFile(ast, declarations)
    for key in pairs(declarations) do
        if key:find(':', 1, true) and key:sub(1, 9) ~= 'name-use:' and key:sub(1, 9) ~= 'type-use:' then
            return false
        end
    end
    for _, kind in ipairs(ast.kind) do
        if kind == 'class' or kind == 'cat-alias' then
            return false
        end
    end
    return true
end

-- 前一语句不能是待绑定到新声明的注解、标签或控制流边界。
local boundary = {
    ['local'] = true,
    ['local-function'] = true,
    ['function-declaration'] = true,
    ['global-function'] = true,
    ['assign'] = true,
}

--- 返回可保留的最大节点号。0 仅清本文件，nil 清整个工作区。
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param declarations table<string, integer[]>
---@param limit integer
---@param before? integer
---@param after? integer
---@return integer?
function M.keepThrough(vm, uri, ast, declarations, limit, before, after)
    local old = assert(vm.files[uri])
    if vm.observedModules[uri] then
        return nil
    end
    if limit > 0 and boundary[old.kind[limit]] and (before or after) then
        local left, removed = readTail(old, limit, before)
        local right, added = readTail(ast, limit, after)
        if left and right then
            local graph = vm:getBindings(uri)
            local _, finish = guide.getRange(old, limit)
            local locals = vm:getVisibleLocals(uri, finish + 1)
            if graph and not graph.fieldScopeHasJumps[old.root] and not locals._ENV
            and not next(graph.implicitEnvironmentWrites)
            and stableReceiver(old, graph, locals, removed)
            and stableReceiver(old, graph, locals, added) then
                return limit
            end
        end
    end
    local previous = vm.fileDeclarations[uri]
    if previous and privateFile(old, previous) and privateFile(ast, declarations) then
        return 0
    end
    return nil
end

---@param vm VM
---@param uri Uri
---@param limit integer
function M.discardAfter(vm, uri, limit)
    local steps = vm.optionalSteps
    if steps and steps[uri] then
        if limit == 0 then
            steps[uri] = nil
        else
            for node in pairs(steps[uri]) do
                if node > limit then steps[uri][node] = nil end
            end
        end
    end
    local values = vm.values[uri]
    if not values then
        return
    end
    for node, value in pairs(values) do
        if node > limit then
            local source = vm.tableSources[value]
            if source and source.uri == uri and source.node == node then
                vm.tableSources[value] = nil
            end
            values[node] = nil
        end
    end
    if limit == 0 then
        vm.values[uri] = nil
    end
end

return M
