local guide = require 'parser.guide'
local declarations = require 'vm.declarations'
local identifier = require 'feature.identifier'
local targets = require 'feature.write-targets'
local navigation = require 'feature.navigation'

---@class Feature.Outline
local M = {}
ls.feature.outline = M

local blocks = ls.util.arrayToHash {
    'if', 'do', 'while', 'repeat', 'for-in', 'for-numeric', 'function', 'table', 'string',
}

---@alias Feature.Symbol { name: string, sourceName?: string, kind: integer, start: integer, finish: integer, selection: Range }

---@param ast LuaParser.Ast
---@param node integer
---@return string?
local function targetName(ast, node)
    local kind = ast.kind[node]
    if kind == 'name' or kind == 'read' then return ast.data[node] end
    local root, path = ls.vm.fieldPathRoot(ast, node)
    if not root or not path then return nil end
    local name = ast.data[root]
    for i, key in ipairs(path) do
        if type(key) ~= 'string' or not identifier.valid(key, ast.version, true) then return nil end
        local method = i == #path and (kind == 'method' or kind == 'safe-method')
        name = name .. (method and ':' or '.') .. key
    end
    return name
end

---@param ast LuaParser.Ast
---@param node integer
---@return string?
local function tableKey(ast, node)
    if ast.kind[node] == 'table-name' then return ast.data[node] end
    if ast.kind[node] == 'table-index' then
        local key = ast.first[node]
        if ast.kind[key] == 'string' and identifier.valid(ast.data[key], ast.version, true) then
            return ast.data[key]
        end
    end
end

---@param ast LuaParser.Ast
---@param node integer
---@param prefix string
---@param names table<integer, string>
local function qualifyFields(ast, node, prefix, names)
    local field = ast.first[node]
    while field do
        local key = tableKey(ast, field)
        if key then
            local name = prefix .. '.' .. key
            names[field] = name
            local value = ast.first[field]
            if ast.kind[field] == 'table-index' then value = ast.next[value] end
            while ast.kind[value] == 'paren' do value = ast.first[value] end
            if ast.kind[value] == 'table' then
                qualifyFields(ast, value, name, names)
            end
        end
        field = ast.next[field]
    end
end

---@param ast LuaParser.Ast
---@param statement integer
---@param names table<integer, string>
local function indexTables(ast, statement, names)
    local target = declarations.firstLocalName(ast, statement)
    local value = target
    if ast.kind[statement] == 'assign' then
        for _ = 1, ast.data[statement] do value = ast.next[value] end
    else
        while ast.kind[value] == 'name' do value = ast.next[value] end
    end
    local firstValue = value
    while target and value and target ~= firstValue do
        local node = value
        while ast.kind[node] == 'paren' do node = ast.first[node] end
        if ast.kind[node] == 'table' then
            local prefix = targetName(ast, target)
            if prefix then qualifyFields(ast, node, prefix, names) end
        end
        target, value = ast.next[target], ast.next[value]
    end
end

---@param ast LuaParser.Ast
---@return table<integer, integer>
---@return table<integer, string>
local function symbolIndex(ast)
    local parents, names = {}, {}
    for node, child in pairs(ast.first) do
        local kind = ast.kind[node]
        if kind == 'local' or kind == 'global' or kind == 'assign' then
            indexTables(ast, node, names)
        end
        while child do
            parents[child] = node
            child = ast.next[child]
        end
    end
    return parents, names
end

---@type table<LuaParser.Ast, Feature.Symbol[]>
local cache = ls.util.weakKTable()

---@type table<LuaParser.Ast, boolean>
local escaped = ls.util.weakKTable()

---@param document Document
---@return boolean
local function mayEscapeKey(document)
    local offset = document.text:find('\\', 1, true)
    if not offset then return false end
    local ast = document.ast
    if not ast then return true end
    if escaped[ast] == nil then
        escaped[ast] = document.text:find('\\[%dxuz]', offset) ~= nil
    end
    return escaped[ast]
end

--- 路径可以分段书写，带转义的字符串键还可能缺少原文片段。
---@param document Document
---@param query string
---@return boolean
function M.mayContainSymbol(document, query)
    if query == '' then return true end
    local text = document.text:lower()
    for part in query:gmatch('[^.:]+') do
        if not text:find(part, 1, true) then
            return mayEscapeKey(document)
        end
    end
    return true
end

--- 收集可导航声明，按源码顺序排列，同起点的外层声明在前。
---@param ast LuaParser.Ast
---@param text string
---@return Feature.Symbol[]
function M.symbols(ast, text)
    if cache[ast] then
        return cache[ast]
    end
    local map, names = symbolIndex(ast)
    local writes = targets.get(ast)
    local symbols = {}
    for node, kind in ipairs(ast.kind) do
        local category, name, width
        local owner, selection = node, node
        local parent = map[node]
        if writes.functions[node] or writes.localFunctions[node] then
            name = targetName(ast, node)
            category = navigation.fieldKinds[kind] and 6 or 12
            owner = parent
        elseif kind == 'name' or writes.assignments[node] then
            name = targetName(ast, node)
            category = kind == 'name' and 13 or navigation.fieldKinds[kind] and 8 or 13
            if parent and ast.first[parent] == node then
                owner = parent
                local value = ast.next[node]
                if ast.kind[value] == 'function' then
                    category = 12
                elseif ast.kind[value] == 'table' then
                    category = 19
                end
            end
        elseif kind == 'class' then
            category = 5
            name = ast.data[node]
            if name then width = #name end
        elseif kind == 'cat-entry-name' and ast.kind[parent] == 'cat-alias' then
            local body = ast.kind[ast.next[node]]
            category = (body == 'cat-enum-keys' or body == 'cat-enum-values') and 10 or 5
            owner = parent
        elseif kind == 'table-name' or kind == 'table-index' then
            name = names[node] or tableKey(ast, node)
            if name then
                local value = ast.first[node]
                if kind == 'table-index' and value then
                    selection = value
                    value = ast.next[value]
                else
                    width = #ast.data[node]
                end
                category = ast.kind[value] == 'function' and 6 or 8
            end
        elseif kind == 'cat-entry-name' and ast.kind[parent] == 'cat-field-entry' then
            category = 8
        end
        if category then
            local first, last = guide.getRange(ast, selection)
            if width then last = first + width end
            if last <= first then goto continue end
            local from, to = guide.getRange(ast, owner)
            local original = text:sub(first + 1, last)
            symbols[#symbols+1] = {
                name = name or original,
                sourceName = name and name ~= original and kind ~= 'table-name' and original or nil,
                kind = category, start = from, finish = to, selection = { first, last },
            }
        end
        ::continue::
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

---@param name string
---@param query string
---@param exactOnly boolean
---@return boolean? exact
local function matchName(name, query, exactOnly)
    if #name < #query or exactOnly and #name ~= #query then return nil end
    local lower = name:lower()
    if lower:find(query, 1, true)
    or lower:find(':', 1, true) and lower:gsub(':', '.'):find(query, 1, true) then
        return #name == #query
    end
    return nil
end

---@alias Feature.SymbolMatch { symbol: Feature.Symbol, uri: Uri, document: Document, version: integer }

--- 按工作区和源码顺序收集符号，优先保留完整名称匹配。
---@async
---@param scopes Scope[]
---@param query string
---@return Feature.SymbolMatch[]
function M.workspaceSymbols(scopes, query)
    query = query:lower()
    local limit = query == '' and 200 or 1000
    ---@type Feature.SymbolMatch[], Feature.SymbolMatch[]
    local exact, partial = {}, {}
    local checkpoint = ls.await.step(512)
    for _, scope in ipairs(scopes) do
        ls.scope.waitReady(scope.uri)
        for _, uri in ipairs(ls.util.getTableKeys(scope.documents, true)) do
            checkpoint()
            local candidate = scope.documents[uri]
            if not candidate or not M.mayContainSymbol(candidate, query)
            or ls.scope.find(uri) ~= scope or scope:testUri(uri) ~= 'workspace' then
                goto continue
            end
            local ast, document = ls.feature.helper.awaitSnapshot(uri)
            if ast and document then
                local version = document.version
                for _, symbol in ipairs(M.symbols(ast, document.text)) do
                    checkpoint()
                    local exactOnly = #exact + #partial >= limit
                    local full = query == '' or matchName(symbol.name, query, exactOnly)
                    if full == nil and symbol.sourceName then
                        full = matchName(symbol.sourceName, query, exactOnly)
                    end
                    if full ~= nil then
                        local matches = full and exact or partial
                        matches[#matches+1] = { symbol = symbol, uri = uri, document = document, version = version }
                        if #exact == limit then return exact end
                    end
                end
            end
            checkpoint(512)
            ::continue::
        end
    end
    for i = 1, math.min(#partial, limit - #exact) do
        exact[#exact+1] = partial[i]
    end
    return exact
end

---@param text string
---@param start integer
---@return boolean
local function followsCode(text, start)
    for i = start, 1, -1 do
        local c = text:byte(i)
        if c == 10 or c == 13 then return false end
        if c ~= 32 and c ~= 9 and c ~= 11 and c ~= 12 then return true end
    end
    return false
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
    local aliases = {}
    for node, kind in ipairs(ast.kind) do
        if blocks[kind] then
            add(guide.getRange(ast, node))
        elseif kind == 'cat-alias' then
            local comment = ast.annotationComments[node]
            if comment then
                local _, finish = guide.getRange(ast, node)
                aliases[comment] = finish
            end
        end
    end
    local stack = {}
    local first, last, aliasEnd
    for _, node in ipairs(ast.comments) do
        local start, finish = guide.getRange(ast, node)
        local marker = text:sub(start + 1, finish):match('^%-%-+%s*#?(%a+)')
        if marker == 'region' or marker == 'endregion' then
            add(first, last, 'comment')
            first, last, aliasEnd = nil, nil, nil
            if marker == 'region' then
                stack[#stack+1] = start
            elseif #stack > 0 then
                add(table.remove(stack), finish, 'region')
            end
        elseif ast.data[node] == 'line' and not aliases[node] and followsCode(text, start) then
            add(first, last, 'comment')
            first, last, aliasEnd = nil, nil, nil
        else
            if not last or aliases[node] or aliasEnd and start >= aliasEnd
            or not text:sub(last + 1, start):match('^[ \t]*\r?\n[ \t]*$') then
                add(first, last, 'comment')
                first, aliasEnd = start, aliases[node]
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

local semantic = require 'feature.semantic'
M.legend = semantic.legend
M.modifiers = semantic.modifiers
M.tokens = semantic.tokens
