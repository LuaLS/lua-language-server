local guide = require 'parser.guide'
local blockScope = require 'feature.diagnostic.block-scope'
local fieldWriteTarget = require 'vm.field-type'.fieldWriteTarget

local M = {}

---@class Feature.Diagnostic.GlobalScope
---@field blocks Feature.Diagnostic.BlockScope
---@field declarations table<integer, { name: string, start: integer }[]>
---@field checkpoint async fun()

--- 收集块内显式 `global` 声明。
---@async
---@param ast LuaParser.Ast
---@param block integer
---@param declarations table<integer, { name: string, start: integer }[]>
---@param checkpoint async fun()
local function collectBlockDeclarations(ast, block, declarations, checkpoint)
    local statement = ast.first[block]
    while statement do
        checkpoint()
        local kind = ast.kind[statement]
        local name
        if kind == 'global' then
            name = ast.first[statement]
            if ast.kind[name] == 'prefix-attribute' then
                name = ast.next[name]
            end
            while name do
                checkpoint()
                if ast.kind[name] ~= 'name' then
                    break
                end
                local list = declarations[block]
                if not list then
                    list = {}
                    declarations[block] = list
                end
                list[#list+1] = {
                    name  = ast.data[name],
                    start = guide.getRange(ast, name),
                }
                name = ast.next[name]
            end
        elseif kind == 'global-function' then
            name = ast.first[statement]
            if name and ast.kind[name] == 'read' then
                local list = declarations[block]
                if not list then
                    list = {}
                    declarations[block] = list
                end
                list[#list+1] = {
                    name  = ast.data[name],
                    start = guide.getRange(ast, name),
                }
            end
        end
        statement = ast.next[statement]
    end
end

--- 收集文件中显式全局声明及其词法块。
---@async
---@param param Feature.Diagnostic.Param
---@return Feature.Diagnostic.GlobalScope
function M.get(param)
    if param.globals then
        return param.globals
    end
    local ast = param.ast
    local checkpoint = ls.await.step(500)
    local blocks = blockScope.get(param)
    local declarations = {}
    for _, info in ipairs(blocks.list) do
        checkpoint()
        collectBlockDeclarations(ast, info.node, declarations, checkpoint)
    end
    ---@type Feature.Diagnostic.GlobalScope
    local globals = {
        blocks       = blocks,
        declarations = declarations,
        checkpoint   = checkpoint,
    }
    param.globals = globals
    return globals
end

--- 判断名字在指定位置之前是否已被显式声明为全局。
---@async
---@param scope Feature.Diagnostic.GlobalScope
---@param block? integer
---@param name string
---@param offset integer
---@return boolean
function M.isDeclared(scope, block, name, offset)
    local checkpoint = scope.checkpoint
    while block do
        checkpoint()
        for _, declaration in ipairs(scope.declarations[block] or {}) do
            checkpoint()
            if declaration.name == name and declaration.start < offset then
                return true
            end
        end
        block = scope.blocks.parent[block]
    end
    return false
end

--- 判断读取节点是否指向未声明的全局名。
---@async
---@param ast LuaParser.Ast
---@param scope Feature.Diagnostic.GlobalScope
---@param definitions table<integer, integer?>?
---@param node integer
---@param name string
---@return boolean
function M.isNewGlobal(ast, scope, definitions, node, name)
    if definitions and definitions[node] then
        return false
    end
    if not next(scope.declarations) then
        return true
    end
    local start, finish = guide.getRange(ast, node)
    return not M.isDeclared(scope, blockScope.ownerOf(scope.blocks, start, finish), name, start)
end

--- 判断裸名赋值是否新建全局，排除独立环境中已有的字段声明。
---@async
---@param param Feature.Diagnostic.Param
---@param graph? VM.Graph
---@param node integer
---@return boolean
function M.isNewGlobalWrite(param, graph, node)
    local ast = param.ast
    if not M.isNewGlobal(ast, M.get(param), graph?.definitions, node, ast.data[node]) then
        return false
    end
    if graph and graph.fieldWritesByNode[node]
    and (graph.environmentBindings[node] or type(graph.environments[node]) == 'number') then
        local broad
        local _, _, direction = fieldWriteTarget(param.scope.vm, param.uri, node, true, function ()
            broad = true
        end)
        if direction and direction ~= 'element' and not broad then
            return false
        end
    end
    return true
end

--- 查找转换目标中没有绑定或环境声明的根变量。
---@async
---@param param Feature.Diagnostic.Param
---@param target integer
---@return integer? missing
---@return boolean? unresolved
function M.missingCastTarget(param, target)
    local ast, vm, uri = param.ast, param.scope.vm, param.uri
    while ast.kind[target] == 'field' or ast.kind[target] == 'paren' or ast.kind[target] == 'index' do
        target = ast.first[target]
    end
    if ast.kind[target] ~= 'read' then
        return nil
    end
    local name = ast.data[target]
    local graph = vm:getGraph(uri)
    if name == '_ENV' or graph?.definitions[target] then
        return nil
    end
    local environment, complete = vm:withEvaluation(ls.vm.evaluateReadEnvironment, uri, target)
    if not complete then
        return nil, true
    end
    if environment == vm.environment then
        local writes = vm:getSharedEnvironmentWrites(uri, target, name)
        if writes and next(writes) then
            for source, node in pairs(writes) do
                if vm.files[source]?.kind[node] ~= 'name' or type(vm:getBindings(source)?.globalWrites?[node]?.initializer) == 'number' then
                    return nil
                end
            end
            return nil, true
        end
    elseif vm:getEnvironmentNameDeclarationStatus(uri, target) ~= 'missing' then
        return nil
    end
    if M.isNewGlobal(ast, M.get(param), graph?.definitions, target, name) then
        return target, true
    end
    return nil, true
end

return M
