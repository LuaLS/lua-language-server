local guide = require 'parser.guide'

local keywords = require 'feature.keyword-ranges'.keywords

---@param ast LuaParser.Ast
---@param text string
---@param selected integer
---@return Feature.DocumentHighlight[]?
local function region(ast, text, selected)
    local stack = {}
    for _, comment in ipairs(ast.comments) do
        if ast.data[comment] == 'line' then
            local start, finish = guide.getRange(ast, comment)
            local marker = text:sub(start + 1, finish):lower():match('^%-%-%s*#?(%a+)')
            if marker == 'region' then
                stack[#stack+1] = comment
            elseif marker == 'endregion' and #stack > 0 then
                local opening = table.remove(stack)
                if selected == opening or selected == comment then
                    local first = guide.getRange(ast, opening)
                    return { { range = { first, finish } } }
                end
            end
        end
    end
end

--- 按最内层语法结构匹配关键字与区域注释。
---@param ast LuaParser.Ast
---@param text string
---@param offset integer
---@param sources integer[]
---@return Feature.DocumentHighlight[]
return function (ast, text, offset, sources)
    for _, node in ipairs(sources) do
        if ast.kind[node] == 'comment' then
            return region(ast, text, node) or {}
        end
        local hits = keywords(ast, text, node, offset)
        if hits then
            return hits
        end
    end
    return {}
end
