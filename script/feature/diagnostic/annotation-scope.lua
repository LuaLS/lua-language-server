local guide = require 'parser.guide'
local textUtil = require 'feature.diagnostic.text'

---@class Feature.Diagnostic.AnnotationScope
---@field groups table<integer, integer[]>
---@field groupLastRow table<integer, integer>

local M = {}

--- 按注释分组收集顶层注解及其结束行。
---@param ast LuaParser.Ast
---@param text string
---@return Feature.Diagnostic.AnnotationScope
function M.build(ast, text)
    local groups = {}
    for node, group in pairs(ast.annotationGroups) do
        local list = groups[group]
        if not list then
            list = {}
            groups[group] = list
        end
        list[#list+1] = node
    end
    local groupLastRow = {}
    for group, list in pairs(groups) do
        table.sort(list, function (a, b)
            return guide.getRange(ast, a) < guide.getRange(ast, b)
        end)
        local last = list[#list]
        local start, finish = guide.getRange(ast, last)
        groupLastRow[group] = textUtil.rowOf(text, math.max(finish - 1, start))
    end
    return {
        groups       = groups,
        groupLastRow = groupLastRow,
    }
end

--- 返回紧贴指定行上方结束的注解分组。
---@param scope Feature.Diagnostic.AnnotationScope
---@param row integer
---@return integer?
function M.groupAbove(scope, row)
    for group, lastRow in pairs(scope.groupLastRow) do
        if lastRow == row - 1 then
            return group
        end
    end
end

return M
