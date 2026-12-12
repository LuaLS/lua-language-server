local guide = require 'parser.guide'

---@class Feature.Structure
local M = {}
ls.feature.structure = M

--- 从新快照构造编辑器的语法树视图，范围使用文档字节偏移。
---@param ast LuaParser.Ast
---@param text string
---@return table
function M.tree(ast, text)
    local function visit(node, depth)
        local start, finish = guide.getRange(ast, node)
        local item = {
            name = ast.kind[node],
            attr = { range = { start = start, ['end'] = finish } },
        }
        local child = ast.first[node]
        if child and depth < 80 then
            local children = {}
            while child do
                children[#children+1] = visit(child, depth + 1)
                child = ast.next[child]
            end
            item.children = children
        elseif finish > start then
            item.name = item.name .. ' ' .. text:sub(start + 1, finish):sub(1, 100)
        end
        return item
    end
    return visit(ast.root, 0)
end
