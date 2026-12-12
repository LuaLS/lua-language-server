local guide = require 'parser.guide'
local newCheckpoint = require 'feature.diagnostic.checkpoint'

---@class Feature.Diagnostic.BlockInfo
---@field node integer
---@field start integer
---@field finish integer

---@class Feature.Diagnostic.BlockScope
---@field list Feature.Diagnostic.BlockInfo[]
---@field parent table<integer, integer?>
---@field boundary table<integer, true>

local M = {}

--- 按嵌套关系收集块、外层块与函数边界。
---@async
---@param ast LuaParser.Ast
---@return Feature.Diagnostic.BlockScope
function M.build(ast)
    local checkpoint = newCheckpoint(500)
    local list = {}
    for node, kind in ipairs(ast.kind) do
        checkpoint()
        if kind == 'block' or kind == 'do' then
            local start, finish = guide.getRange(ast, node)
            list[#list+1] = {
                node   = node,
                start  = start,
                finish = finish,
            }
        end
    end
    local rootStart, rootFinish = guide.getRange(ast, ast.root)
    list[#list+1] = {
        node   = ast.root,
        start  = rootStart,
        finish = rootFinish,
    }
    table.sort(list, function (a, b)
        if a.start == b.start then
            return a.finish > b.finish
        end
        return a.start < b.start
    end)
    local parent = {}
    local stack = {}
    for _, info in ipairs(list) do
        checkpoint()
        while #stack > 0 do
            local top = stack[#stack]
            if top.start <= info.start and info.finish <= top.finish then
                break
            end
            stack[#stack] = nil
        end
        parent[info.node] = stack[#stack] and stack[#stack].node
        stack[#stack+1] = info
    end
    local boundary = { [ast.root] = true }
    for node, kind in ipairs(ast.kind) do
        checkpoint()
        if kind == 'function' then
            local parameters = ast.first[node]
            local body = parameters and ast.next[parameters]
            if body then
                boundary[body] = true
            end
        end
    end
    return {
        list     = list,
        parent   = parent,
        boundary = boundary,
    }
end

--- 返回包含指定范围的最内层块。
---@param blockScope Feature.Diagnostic.BlockScope
---@param start integer
---@param finish integer
---@return integer?
function M.ownerOf(blockScope, start, finish)
    local owner
    for _, info in ipairs(blockScope.list) do
        if info.start <= start and finish <= info.finish then
            owner = info.node
        end
    end
    return owner
end

return M
