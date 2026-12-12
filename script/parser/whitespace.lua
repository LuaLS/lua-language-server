local guide = require 'parser.guide'

--- 只在分隔符仍然存在，或单字节标点不可能与相邻词元合并时复用。
--- 同一行内不得改变 shebang 的识别，也不尝试推断复合运算符和长括号。
---@param text string
---@param first integer
---@param last integer
---@param inserted string
---@return boolean
local function sameTokens(text, first, last, inserted)
    local left = text:sub(first, first)
    local right = text:sub(last + 1, last + 1)
    if first == 0 and right == '#'
    or left == '\r' and right == '\n'
    or left == '?' and right == '(' then
        return false
    end
    if first == 0 or last == #text or left:match('%s') or right:match('%s')
    or first < last and inserted ~= '' then
        return true
    end
    return left:match('[,;(){}]') ~= nil or right:match('[,;(){}]') ~= nil
        or left == '=' and right:match('[%w_]') ~= nil
        or right == '=' and left:match('[%w_]') ~= nil
end

--- 新旧快照只共享只读结构。词元的起点随右侧移动，终点留在左侧。
--- 块起点属于前一个关键字或右括号的末端，空块的两端必须一起移动。
---@param ast LuaParser.Ast
---@param text string
---@param first integer
---@param last integer
---@param inserted string
---@return LuaParser.Ast?
return function (ast, text, first, last, inserted)
    if #ast.errors > 0 or first < 0 or first > last or last > #text
    or inserted:find('[^ \t]') or text:sub(first + 1, last):find('[^ \t]')
    or not sameTokens(text, first, last, inserted) then
        return nil
    end
    local delta = first + #inserted - last
    local copy = {}
    for key, value in pairs(ast) do
        copy[key] = value
    end
    ---@cast copy LuaParser.Ast
    copy.positions = {}
    for node, kind in ipairs(ast.kind) do
        local start, finish = guide.getRange(ast, node)
        if node == ast.root then
            finish = finish + delta
        else
            if start < first and (kind == 'comment' and first <= finish
                or kind == 'string' and first < finish) then
                return nil
            end
            if start > first or start == first and kind ~= 'block' then
                start = start + delta
            end
            if finish > first then
                finish = finish + delta
            end
        end
        if not guide.setRange(copy, node, start, finish) then
            return nil
        end
    end
    return copy
end
