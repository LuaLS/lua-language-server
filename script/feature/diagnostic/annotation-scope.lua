local guide = require 'parser.guide'
local textUtil = require 'feature.diagnostic.text'

local M = {}

---@class Feature.Diagnostic.AnnotationScope
---@field groups table<integer, integer[]>
---@field groupByLastRow table<integer, integer>

--- 同一轮文件诊断的各条规则共用分组和行号索引。
---@param param Feature.Diagnostic.Param
---@return Feature.Diagnostic.AnnotationScope
function M.get(param)
    if param.annotations then
        return param.annotations
    end
    local ast = param.ast
    local groups = {}
    for node, group in pairs(ast.annotationGroups) do
        local list = groups[group]
        if not list then
            list = {}
            groups[group] = list
        end
        list[#list+1] = node
    end
    local groupByLastRow = {}
    for group, list in pairs(groups) do
        table.sort(list, function (a, b)
            return guide.getRange(ast, a) < guide.getRange(ast, b)
        end)
        local last = list[#list]
        local start, finish = guide.getRange(ast, last)
        local row = textUtil.rowOf(param, math.max(finish - 1, start))
        groupByLastRow[row] = groupByLastRow[row] or group
    end
    ---@type Feature.Diagnostic.AnnotationScope
    local scope = { groups = groups, groupByLastRow = groupByLastRow }
    param.annotations = scope
    return scope
end

--- 返回紧贴指定行上方结束的注解分组。
---@param scope Feature.Diagnostic.AnnotationScope
---@param row integer
---@return integer?
function M.groupAbove(scope, row)
    return scope.groupByLastRow[row - 1]
end

return M
