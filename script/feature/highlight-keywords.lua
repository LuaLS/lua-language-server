local guide = require 'parser.guide'

local openings = {
    ['if'] = 'if',
    ['do'] = 'do',
    ['while'] = 'while',
    ['repeat'] = 'repeat',
    ['for-in'] = 'for',
    ['for-numeric'] = 'for',
    ['function'] = 'function',
    ['function-declaration'] = 'function',
    ['local-function'] = 'function',
    ['global-function'] = 'function',
}

---@param ast LuaParser.Ast
---@param text string
---@param offset integer
---@return integer?
local function afterTrivia(ast, text, offset)
    local first = text:find('%S', offset + 1)
    if not first then
        return nil
    end
    if text:sub(first, first):find('[-/]') then
        for _, node in ipairs(ast.comments) do
            local start, finish = guide.getRange(ast, node)
            if start == first - 1 then
                first = text:find('%S', finish + 1)
                if not first then
                    return nil
                end
            elseif start > first then
                break
            end
        end
    end
    return first - 1
end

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

---@param ast LuaParser.Ast
---@param text string
---@param node integer
---@param offset integer
---@return Feature.DocumentHighlight[]?
local function keywords(ast, text, node, offset)
    local kind = ast.kind[node]
    local opening = openings[kind]
    if not opening then
        return nil
    end
    local start, finish = guide.getRange(ast, node)
    local selected = false
    local hits = {}
    local function add(first, keyword)
        if first and first >= start and first + #keyword <= finish
        and text:sub(first + 1, first + #keyword) == keyword then
            local last = first + #keyword
            hits[#hits+1] = { range = { first, last } }
            selected = selected or first <= offset and offset <= last
        end
    end
    local child = ast.first[node]
    if kind == 'if' then
        while child do
            local keyword = ast.data[child]
            add(guide.getRange(ast, child), keyword)
            local body = ast.next[ast.first[child]]
            if body and ast.kind[body] == 'block' then
                add(guide.getRange(ast, body) - 4, 'then')
            end
            child = ast.next[child]
        end
    else
        if kind == 'local-function' or kind == 'global-function' then
            add(afterTrivia(ast, text, start + (kind == 'local-function' and 5 or 6)), opening)
        else
            add(start, opening)
        end
        if #hits == 0 then
            return nil
        end
        if kind == 'repeat' and child then
            local _, last = guide.getRange(ast, child)
            add(afterTrivia(ast, text, last), 'until')
        elseif kind == 'while' or opening == 'for' then
            while child do
                local nextNode = ast.next[child]
                if kind == 'for-in' and ast.kind[child] == 'name' and ast.kind[nextNode] ~= 'name' then
                    local _, last = guide.getRange(ast, child)
                    add(afterTrivia(ast, text, last), 'in')
                elseif ast.kind[child] == 'block' then
                    add(guide.getRange(ast, child) - 2, 'do')
                end
                child = nextNode
            end
        end
    end
    if kind ~= 'repeat' then
        local openingStart = start
        if opening == 'function' and kind ~= 'function' and child then
            local body = ast.next[child]
            if body then
                openingStart = guide.getRange(ast, body)
            end
        end
        for _, err in ipairs(ast.errors) do
            if err.code == 'expected-end' and err.related?.start == openingStart then
                return selected and hits or nil
            end
        end
        add(finish - 3, 'end')
    end
    if selected then
        return hits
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
