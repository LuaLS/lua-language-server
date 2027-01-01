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

--- 只取绑定给当前函数的注解，同一行可包含多个函数。
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param node integer
---@return integer?
function M.functionGroup(ast, graph, node)
    return ast.annotationGroups[graph.signatures[node]]
end

---@param ast LuaParser.Ast
---@param node? integer
---@return number
local function spreadWidth(ast, node)
    if not node then return math.huge end
    local kind = ast.kind[node]
    local child = ast.first[node]
    if kind == 'cat-paren' then return spreadWidth(ast, child) end
    if kind == 'cat-union' and child then
        return math.max(spreadWidth(ast, child), spreadWidth(ast, ast.next[child]))
    end
    if kind ~= 'cat-tuple' then return math.huge end
    local width = 0
    while child do
        width = width + 1
        child = ast.next[child]
    end
    return width
end

--- 计算返回注解覆盖的最大槽数，无法确定展开宽度时不报告缺少文档。
---@param ast LuaParser.Ast
---@param entry integer
---@return number
function M.returnWidth(ast, entry)
    if ast.data[entry] == 'variadic' then return math.huge end
    if ast.data[entry] ~= 'spread' then return 1 end
    local value = ast.first[entry]
    if ast.kind[value] == 'cat-entry-name' then value = ast.next[value] end
    return spreadWidth(ast, value)
end

return M
