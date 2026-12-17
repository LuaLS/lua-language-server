local guide = require 'parser.guide'

local tag = {}

--- 按源码顺序返回函数的同名标签、参数原文和参数范围，无参数时定位标签名。
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param functionNode integer
---@param name string
---@return fun(): integer?, string?, integer?, integer?
function tag.each(ast, graph, functionNode, name)
    local tags = graph.functionTags[functionNode]
    local index = 0
    return function ()
        while tags and index < #tags do
            index = index + 1
            local annotation = tags[index]
            if ast.data[annotation] == name then
                local key = ast.first[annotation]
                local payload = ast.next[key]
                return annotation, ast.data[payload] or '', guide.getRange(ast, payload or key)
            end
        end
        return nil
    end
end

return tag
