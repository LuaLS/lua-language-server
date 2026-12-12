local guide = require 'parser.guide'
local blockScope = require 'feature.diagnostic.block-scope'
local newCheckpoint = require 'feature.diagnostic.checkpoint'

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
    local checkpoint = newCheckpoint(500)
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

return M
