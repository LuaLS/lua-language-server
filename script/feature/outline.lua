local guide = require 'parser.guide'
local targets = require 'feature.write-targets'
local navigation = require 'feature.navigation'

---@class Feature.Outline
local M = {}
ls.feature.outline = M

local blocks = ls.util.arrayToHash {
    'if', 'do', 'while', 'repeat', 'for-in', 'for-numeric', 'function', 'table', 'string',
}

---@alias Feature.Symbol { name: string, kind: integer, start: integer, finish: integer, selection: Range }

---@param ast LuaParser.Ast
---@return table<integer, integer>
local function parents(ast)
    local map = {}
    for node, child in pairs(ast.first) do
        while child do
            map[child] = node
            child = ast.next[child]
        end
    end
    return map
end

---@type table<LuaParser.Ast, Feature.Symbol[]>
local cache = ls.util.weakKTable()

--- 符号名均取自源码片段，先排除没有匹配文本的文档。
---@param document Document
---@param query string
---@return boolean
function M.mayContainSymbol(document, query)
    return query == '' or document.text:lower():find(query, 1, true) ~= nil
end

--- 收集可导航声明，按源码顺序排列，同起点的外层声明在前。
---@param ast LuaParser.Ast
---@param text string
---@return Feature.Symbol[]
function M.symbols(ast, text)
    if cache[ast] then
        return cache[ast]
    end
    local map = parents(ast)
    local writes = targets.get(ast)
    local symbols = {}
    for node, kind in ipairs(ast.kind) do
        local from, to = guide.getRange(ast, node)
        local first, last = from, to
        local category
        local parent = map[node]
        if writes.functions[node] or writes.localFunctions[node] then
            category = navigation.fieldKinds[kind] and 6 or 12
            from, to = guide.getRange(ast, parent)
        elseif kind == 'name' or writes.assignments[node] then
            category = kind == 'name' and 13 or navigation.fieldKinds[kind] and 8 or 13
            if parent and ast.first[parent] == node then
                from, to = guide.getRange(ast, parent)
                local value = ast.next[node]
                if ast.kind[value] == 'function' then
                    category = 12
                elseif ast.kind[value] == 'table' then
                    category = 19
                end
            end
        elseif kind == 'class' or kind == 'alias' or kind == 'enum' then
            category = kind == 'enum' and 10 or 5
            local name = ast.data[node]
            if type(name) == 'string' then
                last = first + #name
            end
        elseif kind == 'table-name' then
            category = ast.kind[ast.first[node]] == 'function' and 6 or 8
            last = first + #ast.data[node]
        elseif kind == 'cat-entry-name' and ast.kind[parent] == 'cat-field-entry' then
            category = 8
        end
        if category and last > first then
            symbols[#symbols+1] = {
                name = text:sub(first + 1, last), kind = category, start = from, finish = to, selection = { first, last },
            }
        end
    end
    table.sort(symbols, function (a, b)
        if a.start == b.start then
            return a.finish > b.finish
        end
        return a.start < b.start
    end)
    cache[ast] = symbols
    return symbols
end

--- 查找多行语法块、相邻注释以及成对的区域标记。
---@param ast LuaParser.Ast
---@param text string
---@return { start: integer, finish: integer, kind?: string }[]
function M.folds(ast, text)
    local result = {}
    local function add(first, last, kind)
        if first and last and first < last then
            result[#result+1] = { start = first, finish = last, kind = kind }
        end
    end
    for node, kind in ipairs(ast.kind) do
        if blocks[kind] then
            add(guide.getRange(ast, node))
        end
    end
    local stack = {}
    local first, last
    for _, node in ipairs(ast.comments) do
        local start, finish = guide.getRange(ast, node)
        local marker = text:sub(start + 1, finish):match('^%-%-+%s*#?(%a+)')
        if marker == 'region' or marker == 'endregion' then
            add(first, last, 'comment')
            first, last = nil, nil
            if marker == 'region' then
                stack[#stack+1] = start
            elseif #stack > 0 then
                add(table.remove(stack), finish, 'region')
            end
        else
            if not last or not text:sub(last + 1, start):match('^%s-\n[ \t]*$') then
                add(first, last, 'comment')
                first = start
            end
            last = finish
        end
    end
    add(first, last, 'comment')
    return result
end

--- 识别字符串字面量的 RGB 与 ARGB 颜色，保留引号。
---@param text string
---@return table?
function M.color(text)
    local hex = text:match('^#?(%x%x%x%x%x%x)$') or text:match('^(%x%x%x%x%x%x%x%x)$')
    if not hex then
        return nil
    end
    local argb = #hex == 6 and 'FF' .. hex or hex
    local function channel(i)
        return tonumber(argb:sub(i, i + 1), 16) / 255
    end
    return { alpha = channel(1), red = channel(3), green = channel(5), blue = channel(7) }
end

M.legend = { 'variable', 'parameter', 'property', 'function', 'method', 'class', 'type', 'keyword', 'typeParameter', 'operator', 'number' }

local kinds = {
    name = 0, read = 0, param = 1, ['field-name'] = 2, ['table-name'] = 2,
}
local keywords = ls.util.arrayToHash { 'local', 'if', 'while', 'for', 'repeat', 'do', 'return', 'break', 'goto', 'function' }

local parameter = ls.util.arrayToHash { 'cat-param', 'cat-param-entry', 'cat-return-entry', 'cat-return', 'cat-reads', 'cat-writes' }

---@param ast LuaParser.Ast
---@param node integer
---@param parent integer?
---@return integer?
---@return integer?
local function annotationToken(ast, node, parent)
    local kind = ast.kind[node]
    if kind == 'class' then return 5, 1 end
    if kind == 'cat-name' or kind == 'cat-see-name' then return 6 end
    if kind == 'cat-async-param' then return 1 end
    if kind == 'cat-attribute' or kind == 'cat-visibility' and not ast.first[node] then
        return 7
    end
    if kind == 'cat-entry-name' then
        local owner = ast.kind[parent]
        if ast.data[node] == '...' then return 9 end
        if owner == 'cat-type-parameter' then return 8, 1 end
        if owner == 'cat-alias' or owner == 'cat-declareclass' then return 5, 1 end
        if parameter[owner] then return 1, (owner == 'cat-writes' or owner == 'cat-reads') and 0 or 1 end
        return 2, 1
    end
    return nil
end

---@param tokens table[]
---@param payload string
---@param offset integer
---@param first integer
---@param last integer
local function versionTokens(tokens, payload, offset, first, last)
    for start, value, finish in payload:gmatch('()([^,%s]+)()') do
        local op = value:match('^[<>=]+')
        local at = offset + start - 1
        if op then
            if at >= first and at + #op <= last then
                tokens[#tokens+1] = { start = at, finish = at + #op, token = 9, mods = 0 }
            end
            at = at + #op
        end
        local ending = offset + finish - 1
        if at >= first and ending > at and ending <= last then
            tokens[#tokens+1] = {
                start = at, finish = ending, token = payload:find('^%d', at - offset + 1) and 10 or 6, mods = 0,
            }
        end
    end
end

--- 根据词法绑定分类标识符，保留绝对字节范围供协议层编码。
---@param scope Scope
---@param uri Uri
---@param ast LuaParser.Ast
---@param text string
---@param first integer
---@param last integer
---@return { start: integer, finish: integer, token: integer, mods: integer }[]
function M.tokens(scope, uri, ast, text, first, last)
    local config = scope.config
    local variable = config:get(uri, 'Lua.semantic.variable')
    local annotation = config:get(uri, 'Lua.semantic.annotation')
    local keyword = config:get(uri, 'Lua.semantic.keyword')
    local map = parents(ast)
    local writes = targets.get(ast)
    local graph = scope.vm:getBindings(uri)
    local tokens = {}
    for node, kind in ipairs(ast.kind) do
        local start, finish = guide.getRange(ast, node)
        if annotation and finish > first and (start < last or kind == 'class') then
            if kind == 'cat-payload' and ast.kind[map[node]] == 'cat-version' then
                versionTokens(tokens, ast.data[node], start, first, last)
            end
            local comment = ast.annotationComments[node]
            if comment then
                local at = guide.getRange(ast, comment)
                local _, tagStart = text:find('^%-%-%-[ \t]*@', at + 1)
                local tag = tagStart and text:match('^[%w_]+', tagStart + 1)
                if tag and tagStart >= first and tagStart + #tag <= last then
                    tokens[#tokens+1] = { start = tagStart, finish = tagStart + #tag, token = 7, mods = 0 }
                end
            end
        end
        if start < first or start >= last then
            goto continue
        end
        local token = kinds[kind]
        local parent = map[node]
        local mods = 0
        if token and variable then
            local declaration = graph?.definitions?[node]
            local target = kind == 'field-name' and parent or node
            if kind == 'table-name' then
                finish = start + #ast.data[node]
            end
            if kind == 'name' or kind == 'param' or kind == 'table-name' or writes.functions[target] then
                mods = 1
            elseif writes.assignments[target] then
                mods = 2
            end
            if ast.kind[declaration] == 'param' then
                token = 1
            elseif writes.localFunctions[node] or writes.localFunctions[declaration] or writes.functions[target]
            or ls.vm.isCall(ast.kind[map[target]]) and ast.first[map[target]] == target then
                token = kind == 'field-name' and 4 or 3
            end
        elseif annotation and (kind == 'class' or kind:sub(1, 4) == 'cat-') then
            token, mods = annotationToken(ast, node, parent)
            if not token then goto continue end
            if type(ast.data[node]) == 'string' then
                finish = math.min(finish, start + #ast.data[node])
            end
        elseif keyword and keywords[kind] and text:sub(start + 1, start + #kind) == kind then
            token, finish = 7, start + #kind
        else
            goto continue
        end
        if finish > start and finish <= last then
            tokens[#tokens+1] = { start = start, finish = finish, token = token, mods = mods or 0 }
        end
        ::continue::
    end
    table.sort(tokens, function (a, b) return a.start < b.start end)
    return tokens
end
