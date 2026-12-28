local guide = require 'parser.guide'

---@class LuaParser.Unpacking
---@field source integer
---@field keyword integer
---@field fields table<integer, integer>

---@param ast LuaParser.Ast
---@param target integer
---@return integer?
local function unpackKey(ast, target)
    local kind = ast.kind[target]
    if kind == 'name' or kind == 'read' then return target end
    if kind ~= 'field' then return nil end
    local key = ast.next[ast.first[target]]
    local keyKind = ast.kind[key]
    if keyKind == 'field-name' or keyKind == 'string' or keyKind == 'integer' then
        return key
    end
end

--- 将解包目标连接到按键读取的初值，来源表达式只归第一个接收者所有。
---@param ast LuaParser.Ast
---@param add fun(kind: string, start: integer, finish: integer, data?: string|number|boolean): integer
---@param first? integer
---@param last? integer
---@param source integer
---@param keyword integer
---@param invalid fun(node: integer)
---@return LuaParser.Unpacking
local function unpackFields(ast, add, first, last, source, keyword, invalid)
    local start, finish = guide.getRange(ast, source)
    local fields = {}
    local previous = last
    local target = first
    while target and previous do
        local key = unpackKey(ast, target)
        local left, right = guide.getRange(ast, key or target)
        local receiver = add('unpack-source', start, finish, source)
        if target == first then ast.first[receiver] = source end
        if key then
            local kind = ast.kind[key]
            if kind == 'name' or kind == 'read' then kind = 'field-name' end
            ast.next[receiver] = add(kind, left, right, ast.data[key])
        else
            invalid(target)
        end
        local field = add('field', left, right)
        ast.first[field] = receiver
        ast.next[previous] = field
        if key then fields[key] = field end
        if target == last then break end
        target = ast.next[target]
        previous = field
    end
    return { source = source, keyword = keyword, fields = fields }
end

return unpackFields
