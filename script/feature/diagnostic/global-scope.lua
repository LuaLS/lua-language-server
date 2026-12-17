local guide = require 'parser.guide'
local blockScope = require 'feature.diagnostic.block-scope'

---@class Feature.Diagnostic.GlobalScope
---@field blocks Feature.Diagnostic.BlockScope
---@field declarations table<integer, { name: string, start: integer }[]>

local M = {}

--- 收集块内显式 `global` 声明。
---@param ast LuaParser.Ast
---@param block integer
---@param declarations table<integer, { name: string, start: integer }[]>
local function collectBlockDeclarations(ast, block, declarations)
    local statement = ast.first[block]
    while statement do
        local kind = ast.kind[statement]
        local name
        if kind == 'global' then
            name = ast.first[statement]
            if ast.kind[name] == 'prefix-attribute' then
                name = ast.next[name]
            end
            while name do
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
---@param ast LuaParser.Ast
---@return Feature.Diagnostic.GlobalScope
function M.build(ast)
    local blocks = blockScope.build(ast)
    local declarations = {}
    for _, info in ipairs(blocks.list) do
        collectBlockDeclarations(ast, info.node, declarations)
    end
    return {
        blocks       = blocks,
        declarations = declarations,
    }
end

--- 判断名字在指定位置之前是否已被显式声明为全局。
---@param scope Feature.Diagnostic.GlobalScope
---@param block? integer
---@param name string
---@param offset integer
---@return boolean
function M.isDeclared(scope, block, name, offset)
    while block do
        for _, declaration in ipairs(scope.declarations[block] or {}) do
            if declaration.name == name and declaration.start < offset then
                return true
            end
        end
        block = scope.blocks.parent[block]
    end
    return false
end

--- 判断读取节点是否指向未声明的全局名。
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
    local start, finish = guide.getRange(ast, node)
    return not M.isDeclared(scope, blockScope.ownerOf(scope.blocks, start, finish), name, start)
end

return M
