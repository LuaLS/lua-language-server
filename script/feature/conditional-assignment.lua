local guide = require 'parser.guide'
local M = {}

---@param ast LuaParser.Ast
---@param statement? integer
---@return integer? target
---@return integer? value
local function assignment(ast, statement)
    if not statement or ast.kind[statement] ~= 'assign'
    or ast.data[statement] ~= 1 or ast.unpackings?[statement] then return nil end
    local target = ast.first[statement]
    if not target or ast.kind[target] ~= 'read' then return nil end
    local value = ast.next[target]
    if value and not ast.next[value] then return target, value end
end

---@param ast LuaParser.Ast
---@param body? integer
---@return integer? target
---@return integer? value
local function branchAssignment(ast, body)
    local statement = body and ast.first[body]
    if statement and not ast.next[statement] then return assignment(ast, statement) end
end

---@param ast LuaParser.Ast
---@param node integer
---@return boolean
local function truthyLiteral(ast, node)
    while ast.kind[node] == 'paren' and ast.first[node] do
        node = ast.first[node]
    end
    local kind = ast.kind[node]
    return kind == 'integer' or kind == 'float' or kind == 'string' or kind == 'table'
        or kind == 'boolean' and ast.data[node] == true
end

---@param ast LuaParser.Ast
---@param node integer
---@param text string
---@return string
local function expression(ast, node, text)
    local start, finish = guide.getRange(ast, node)
    local source = text:sub(start + 1, finish)
    local op = ast.kind[node] == 'binary' and ast.data[node]
    if op == 'or' or op == '||' or op == '??' then return '(' .. source .. ')' end
    return source
end

---@param ast LuaParser.Ast
---@param node integer
---@return integer? target
---@return integer? condition
---@return integer? yes
---@return integer? no
---@return integer? otherTarget
local function parts(ast, node)
    if ast.kind[node] == 'if' then
        local branch = ast.first[node]
        local other = branch and ast.next[branch]
        if not branch or not other or ast.data[other] ~= 'else' or ast.next[other] then return nil end
        local condition = ast.first[branch]
        if not condition then return nil end
        local target, yes = branchAssignment(ast, ast.next[condition])
        local fallback, no = branchAssignment(ast, ast.first[other])
        return target, condition, yes, no, fallback
    end
    local target, value = assignment(ast, node)
    if not value or ast.kind[value] ~= 'binary' or ast.data[value] ~= 'or' then return nil end
    local choice = ast.first[value]
    if not choice or ast.kind[choice] ~= 'binary' or ast.data[choice] ~= 'and' then return nil end
    local condition = ast.first[choice]
    return target, condition, condition and ast.next[condition], ast.next[choice]
end

---@param ast LuaParser.Ast
---@param first integer
---@param last integer
---@return integer?
local function conditionalAt(ast, first, last)
    local candidate
    local node = ast.first[ast.root]
    while node do
        local start, finish = guide.getRange(ast, node)
        if start <= first and last <= finish then
            if ast.kind[node] == 'if' or ast.kind[node] == 'assign' and parts(ast, node) then
                candidate = node
            end
            node = ast.first[node]
        else
            node = ast.next[node]
        end
    end
    return candidate
end

--- 在相同局部绑定的条件赋值和短路赋值之间转换。
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param document Document
---@param first integer
---@param last integer
---@return Range?
---@return string? text
---@return boolean? toBlock
function M.edit(vm, uri, ast, document, first, last)
    local node = conditionalAt(ast, first, last)
    if not node then return nil end
    local target, condition, yes, no, fallback = parts(ast, node)
    if not target or not condition or not yes or not no or not truthyLiteral(ast, yes) then return nil end
    local start, finish = guide.getRange(ast, node)
    local text = document.text
    local _, column = document.positionConverter:offsetToPosition(start)
    local indent = text:sub(start - column + 1, start)
    if indent:find('[^ \t]') or text:find('^[ \t]*[^ \t\r\n]', finish + 1) then return nil end
    for _, err in ipairs(ast.errors) do
        if err.finish >= start and err.start <= finish then return nil end
    end
    for _, comment in ipairs(ast.comments) do
        local offset = guide.getRange(ast, comment)
        if offset >= start and offset < finish then return nil end
    end
    local graph = vm:getBindings(uri)
    if not graph or not graph.localWriteTargets[target] then return nil end
    local name = ast.data[target]
    local test = expression(ast, condition, text)
    local positive = expression(ast, yes, text)
    local negative = expression(ast, no, text)
    if fallback then
        if graph.definitions[target] ~= graph.definitions[fallback] then return nil end
        local following = ast.next[node]
        if following and text:find('^%(', guide.getRange(ast, following) + 1) then return nil end
        return { start, finish }, '{} = {} and {} or {}' % { name, test, positive, negative }, false
    end
    local newline = text:match('\r?\n') or text:match('\r') or '\n'
    local pad = indent:find('\t') and '\t' or '    '
    local prefix = pad .. name .. ' = '
    return { start, finish }, table.concat({
        'if ' .. test .. ' then',
        prefix .. positive,
        'else',
        prefix .. negative,
        'end',
    }, newline .. indent), true
end

return M
