local valueCache = require 'vm.value-cache'
local guide = require 'parser.guide'
local classInitializer = require 'vm.class-initializer'
local classCall = require 'vm.generic-class-call'
local classExport = require 'vm.class-export'

---@class VM
local M = Class 'VM'

---@param ast LuaParser.Ast
---@param parent integer
---@return integer?
local function firstReturn(ast, parent)
    local statement = ast.first[parent]
    while statement do
        if ast.kind[statement] == 'return' then
            return statement
        end
        if ast.kind[statement] == 'do' then
            local nested = firstReturn(ast, statement)
            if nested then
                return nested
            end
        end
        statement = ast.next[statement]
    end
end

--- 求取文件主块的第一个返回值。
---@async
---@param uri Uri
---@return VM.Value? value
---@return boolean complete
function M:getMainReturn(uri)
    local ast = self.files[uri]
    if not ast then
        return nil, false
    end
    local statement = firstReturn(ast, ast.root)
    local result = statement and ast.first[statement]
    if not result then
        return nil, false
    end
    return self:evaluate(uri, result)
end

local moduleReturnGuard = {
    __close = function (guard)
        guard.active[guard.uri] = nil
    end,
}

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param node integer
---@param asModule boolean
---@return VM.Value?
---@return boolean
local function returnValue(context, uri, ast, node, asModule)
    if asModule and ast.kind[node] == 'read' then
        local vm = context.vm
        local graph = assert(vm:getBindings(uri))
        local name = ls.vm.sharedGlobalName(graph, ast, node)
        local target = name and vm:getSoleGlobalWrite(uri, name)
        if target and graph.classTypes[target] and not graph.declaredTypes[target]
        and graph.globalWrites[target].finish <= guide.getRange(ast, node) then
            local class = classInitializer.globalTableClass(ast, graph, target)
            if class then
                local value, ready = classCall.tableType(vm, uri, class)
                local named = ready and ls.vm.asType(value)
                if named then
                    named = classExport.global(context, uri, node, name, target, named)
                    return classExport.apply(vm, uri, node, target, named), true
                end
                return value, ready
            end
        end
    end
    local value, complete = ls.vm.evaluateNode(context, uri, node)
    if complete then value, complete = ls.vm.expandAliases(value) end
    if not complete and asModule then
        value, complete = ls.vm.partialTable(context, uri, ast, node, true)
    end
    if not complete then return nil, false end
    if asModule then
        return ls.vm.evaluateModuleValue(context, uri, ast, value, node)
    end
    return ls.vm.evaluateTableValue(context, uri, ast, value, nil, nil, node)
end

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param statement integer
---@param single boolean
---@return VM.ValuePack?
local function fileReturnPack(context, uri, ast, statement, single)
    local values = { n = 0 }
    local node = ast.first[statement]
    while node do
        local tail = not ast.next[node]
        local kind = ast.kind[node]
        if tail and kind == 'varargs' then
            return ls.vm.appendCallTail(values, { ls.vm.typeValue('any'), n = 1, variadic = true })
        end
        if tail and ls.vm.isCall(kind) then
            local pack, complete = ls.vm.evaluateNode(context, uri, node, 0)
            if not complete or not pack then return nil end
            ---@cast pack VM.ValuePack
            return ls.vm.appendCallTail(values, pack)
        end
        local value, complete = returnValue(context, uri, ast, node, single and values.n == 0)
        if not complete then return nil end
        values.n = values.n + 1
        values[values.n] = value
        node = ast.next[node]
    end
    return ls.vm.projectPackReads(context.vm, uri, ast, ast.first[statement], 0, values)
end

--- 按主块可达的返回路径求取文件的完整返回序列。
---@async
---@param uri Uri
---@return VM.Value?
function M:getFileReturns(uri)
    self.observedModules[uri] = self.observedModules[uri] or true
    local ast = self:getCurrentSnapshot(uri)
    if not ast or ast.binary or ast.errors[1] then return nil end
    return self:withEvaluation(function (context) ---@async
        local active = context.activeModules
        if active[uri] then
            ls.vm.markRecursion(context)
            return nil
        end
        active[uri] = true
        local guard <close> = setmetatable({ active = active, uri = uri }, moduleReturnGuard)
        local flow = self:getNodeGraph(uri, ast.root)?.returnFlows[ast.root]
        if not flow then return nil end
        local result = ls.vm.createUnion()
        local single = not flow.fallsThrough and #flow.returns == 1
        for _, statement in ipairs(flow.returns) do
            local pack = fileReturnPack(context, uri, ast, statement, single)
            if not pack then return nil end
            for _, branch in ipairs(pack.alternatives or { pack }) do
                result:add(ls.vm.createTuple(branch))
            end
        end
        if flow.fallsThrough then result:add(ls.vm.createTuple { n = 0 }) end
        return result:result()
    end)
end

---@param graph? VM.Graph
---@param root integer
---@return boolean
local function usesChunkArguments(graph, root)
    if not graph then return false end
    for _, owner in pairs(graph.varargs) do
        if owner == root then return true end
    end
    return false
end

--- 求取当前模块快照的首返回值，保留具名字段来源。
---@async
---@param uri Uri
---@param name? string # 本次模块加载使用的名称，按路径读取文件时省略
---@return VM.Value? value
---@return boolean complete
function M:getModuleReturn(uri, name)
    -- 即使暂时取不到返回值，调用方也可能缓存了回退结果。
    self.observedModules[uri] = self.observedModules[uri] or true
    local ast = self:getCurrentSnapshot(uri)
    if not ast or ast.binary then
        return nil, false
    end
    if name and not usesChunkArguments(self:getBindings(uri), ast.root) then name = nil end
    local cache = valueCache.current(self)
    local root = cache.moduleLoad?.root or cache
    local observed
    if name then
        observed = root.namedModules?[uri]?[name]
    else
        observed = root.observedModules[uri]
    end
    if observed and observed ~= true then
        return observed, true
    end
    return self:withEvaluation(function (context) ---@async
        local active = context.activeModules
        if active[uri] then
            ls.vm.markRecursion(context)
            return nil, false
        end
        active[uri] = true
        local guard <close> = setmetatable({ active = active, uri = uri }, moduleReturnGuard)
        local flow = self:getNodeGraph(uri, ast.root)?.returnFlows[ast.root]
        if not flow or flow.fallsThrough or #flow.returns ~= 1 then
            return nil, false
        end
        local result = ast.first[flow.returns[1]]
        if not result then
            return nil, false
        end
        local load <close> = valueCache.enterModule(context, uri, name)
        return returnValue(context, uri, ast, result, true)
    end)
end
