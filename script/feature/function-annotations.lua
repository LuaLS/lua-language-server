local guide = require 'parser.guide'
local assignment = require 'feature.diagnostic.assignment'
local M = {}

---@param ast LuaParser.Ast
---@param offset integer
---@param single boolean
---@return integer? node
---@return boolean? implicitSelf
local function findFunction(ast, offset, single)
    for statement, kind in ipairs(ast.kind) do
        if kind == 'function-declaration' or kind == 'local-function' or kind == 'global-function' then
            if guide.getRange(ast, statement) ~= offset then goto continue end
            local target = ast.first[statement]
            local node = target and ast.next[target]
            if ast.kind[node] == 'function' and ast.first[node] then
                return node, ast.kind[target] == 'method'
            end
        elseif kind == 'local' or kind == 'global' or kind == 'assign' then
            if guide.getRange(ast, statement) ~= offset then goto continue end
            local targets, values = assignment.split(ast, statement)
            if single and (#targets ~= 1 or #values ~= 1) then return nil end
            local node = values[1]
            while ast.kind[node] == 'paren' do
                node = ast.first[node]
            end
            if ast.kind[node] == 'function' and ast.first[node] then
                return node, false
            end
        end
        ::continue::
    end
end

---@param ast LuaParser.Ast
---@param annotation? integer
---@return boolean
local function hasSignatureDoc(ast, annotation)
    if not annotation then return false end
    if ast.kind[annotation] == 'cat-function' or ast.kind[annotation] == 'cat-reference' then return true end
    local group = ast.annotationGroups[annotation]
    while annotation and group and ast.annotationGroups[annotation] == group do
        local kind = ast.kind[annotation]
        if kind == 'cat-param' or kind == 'cat-vararg' or kind == 'cat-return'
        or kind == 'cat-generic' or kind == 'cat-overload' then
            return true
        end
        annotation = ast.next[annotation]
    end
    return false
end

---@async
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param start integer
---@param pad string
---@param snippet boolean
---@param finish? integer
---@param text? string
---@return string[]?
local function generate(vm, uri, ast, start, pad, snippet, finish, text)
    local node, implicitSelf = findFunction(ast, start, not snippet)
    if not node then return nil end
    if finish and text then
        local parameters = ast.first[node]
        if not parameters then return nil end
        local _, closing = guide.getRange(ast, parameters)
        if finish > closing or text:sub(closing, closing) ~= ')' then return nil end
    end
    local graph = vm:getBindings(uri)
    if not graph or hasSignatureDoc(ast, graph.signatures[node]) then return nil end
    if graph.callbackContexts[node] then return nil end
    local signature, complete = vm:evaluate(uri, node)
    if not complete or not ls.vm.isSignature(signature) then return nil end
    local field = signature.projectedField
    local projected = field and signature.returns[1]?.type
    local lines = {}
    if snippet then lines[1] = '${1:comment}' end
    local generics = {}
    local function render(typeText)
        if signature.generics[typeText] == true and not ls.util.arrayHas(generics, typeText) then
            generics[#generics+1] = typeText
        end
        if not snippet then return typeText end
        local escaped = typeText:gsub('[\\$}]', '\\%0')
        return '${' .. (#lines + 1) .. ':' .. escaped .. '}'
    end
    for index, entry in ipairs(signature.parameters) do
        if entry.name and not (implicitSelf and index == 1 and entry.name == 'self') then
            lines[#lines+1] = '---' .. pad .. '@param ' .. entry.name .. ' ' .. render(projected or entry.type)
        end
    end
    if signature.variadic then
        lines[#lines+1] = '---' .. pad .. '@param ... ' .. render(signature.variadicType or 'any')
    end
    if not signature.canInferReturns or signature.returnsInferred then
        for _, entry in ipairs(signature.returns) do
            local result = projected and "{}['{}']" % { projected, field } or entry.type
            lines[#lines+1] = '---' .. pad .. '@return ' .. render(result)
        end
    end
    if generics[1] then
        table.insert(lines, snippet and 2 or 1, '---' .. pad .. '@generic ' .. table.concat(generics, ', '))
    end
    return lines
end

--- 生成三横线补全的函数签名片段。
---@async
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param start integer
---@param indent string
---@param pad string
---@return string?
function M.snippet(vm, uri, ast, start, indent, pad)
    local lines = generate(vm, uri, ast, start, pad, true)
    if not lines then return nil end
    return table.concat(lines, '\n' .. indent)
end

--- 在函数头生成保留原缩进和换行的注解编辑。
---@async
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param document Document
---@param first integer
---@param last integer
---@return integer? start
---@return string? text
function M.edit(vm, uri, ast, document, first, last)
    local text = document.text
    local _, column = document.positionConverter:offsetToPosition(first)
    local line = first - column
    if line == 0 and text:sub(1, 3) == '\xEF\xBB\xBF' then line = 3 end
    local head = text:match('^[^\r\n]*', line + 1)
    if not head or not head:find('function', 1, true) then return nil end
    local indent = head:match('^[ \t]*') or ''
    local start = line + #indent
    local lines = generate(vm, uri, ast, start, '', false, last, text)
    if not lines or not lines[1] then return nil end
    local newline = text:match('^\r?\n', line + #head + 1)
                 or text:match('\r?\n') or text:match('\r') or '\n'
    local separator = newline .. indent
    return start, table.concat(lines, separator) .. separator
end

return M
