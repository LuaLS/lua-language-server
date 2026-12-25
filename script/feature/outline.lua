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

local semantic = require 'feature.semantic'
M.legend = semantic.legend
M.modifiers = semantic.modifiers
M.tokens = semantic.tokens
