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

--- 返回跳过空白和注释后的首个符号位置。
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
        local low, high = 1, #ast.comments
        while low <= high do
            local mid = (low + high) // 2
            local start = guide.getRange(ast, ast.comments[mid])
            if start < first - 1 then
                low = mid + 1
            else
                high = mid - 1
            end
        end
        for i = low, #ast.comments do
            local start, finish = guide.getRange(ast, ast.comments[i])
            if start ~= first - 1 then break end
            first = text:find('%S', finish + 1)
            if not first then return nil end
        end
    end
    return first - 1
end

--- 返回同组关键字，指定位置时只返回命中的组。
---@param ast LuaParser.Ast
---@param text string
---@param node integer
---@param offset integer?
---@return Feature.DocumentHighlight[]?
local function keywords(ast, text, node, offset)
    local kind = ast.kind[node]
    local opening = openings[kind]
    if not opening then
        return nil
    end
    local start, finish = guide.getRange(ast, node)
    local selected = offset == nil
    local hits = {}
    local function add(first, keyword)
        if first and first >= start and first + #keyword <= finish
        and text:sub(first + 1, first + #keyword) == keyword
        and not text:find('^[%w_\128-\255]', first + #keyword + 1) then
            local last = first + #keyword
            hits[#hits+1] = { range = { first, last } }
            if offset and first <= offset and offset <= last then selected = true end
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

return { keywords = keywords, afterTrivia = afterTrivia }
