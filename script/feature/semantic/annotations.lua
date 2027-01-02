local guide = require 'parser.guide'
local annotationTags = require 'parser.annotation-tags'
local mods = require 'feature.semantic.modifiers'.masks

local parameter = ls.util.arrayToHash {
    'cat-param', 'cat-param-entry', 'cat-return-entry', 'cat-return', 'cat-narrow',
}

---@param add Feature.Semantic.Add
---@param payload string
---@param offset integer
local function versionTokens(add, payload, offset)
    for start, value, finish in payload:gmatch('()([^,%s]+)()') do
        local op = value:match('^[<>=]+')
        local at = offset + start - 1
        if op then
            add(at, at + #op, 'operator')
            at = at + #op
        end
        add(at, offset + finish - 1, payload:find('^%d', at - offset + 1) and 'number' or 'type')
    end
end

---@param add Feature.Semantic.Add
---@param payload string
---@param offset integer
local function metaTokens(add, payload, offset)
    local separator = payload:find('[%s#@]') or #payload + 1
    if payload:sub(1, 2) == '--' then
        separator = 1
    end
    if separator > 1 then
        add(offset, offset + separator - 1, 'namespace')
    end
    local tail = payload:find('%S', separator)
    if tail then
        add(offset + tail - 1, offset + #payload, 'comment')
    end
end

---@param ast LuaParser.Ast
---@param parents table<integer, integer>
---@return fun(node: integer): boolean
---@async
local function generics(ast, parents)
    ---@type table<integer, table<string, true>>
    local declarations = {}
    local step = ls.await.step(500)
    for node, kind in ipairs(ast.kind) do
        step()
        if kind ~= 'cat-type-parameter' then goto continue end
        local parent = parents[node]
        local container = parents[parent]
        local owner = ast.annotationGroups[parent] or container
        if ast.kind[container] == 'class' then owner = ast.annotationGroups[container] or container end
        local name = ast.data[ast.first[node]]
        if owner and name then
            declarations[owner] = declarations[owner] or {}
            declarations[owner][name] = true
        end
        ::continue::
    end
    return function (node)
        local name = ast.data[node]
        local owner = parents[node]
        while owner do
            if declarations[owner]?[name] or declarations[ast.annotationGroups[owner]]?[name] then
                return true
            end
            if ast.annotationGroups[owner] then break end
            owner = parents[owner]
        end
        return false
    end
end

---@param ast LuaParser.Ast
---@param node integer
---@param owner string?
---@param generic fun(node: integer): boolean
---@return string?
---@return integer?
local function classify(ast, node, owner, generic)
    local kind = ast.kind[node]
    if kind == 'class' then return 'class', mods.declaration end
    if kind == 'cat-import-name' or kind == 'cat-see-name' then return 'class' end
    if kind == 'cat-import-as' then return 'class', mods.declaration end
    if kind == 'cat-import-namespace' or kind == 'cat-import-library' then return 'namespace' end
    if kind == 'cat-name' then
        if generic(node) then return 'type', mods.modification end
        if ast.data[node] == 'self' then return 'type', mods.readonly end
        if owner == 'class' then return 'class' end
        return 'type'
    end
    if kind == 'cat-async-param' then return 'parameter' end
    if kind == 'cat-attribute' or kind == 'cat-visibility' and not ast.first[node]
    or kind == 'cat-diagnostic-mode' then
        return 'keyword'
    end
    if kind == 'cat-entry-name' then
        if ast.data[node] == '...' then return 'operator' end
        if owner == 'cat-type-parameter' then return 'typeParameter', mods.declaration end
        if owner == 'cat-alias' or owner == 'cat-declareclass' then return 'class', mods.declaration end
        if owner == 'cat-reads' or owner == 'cat-writes' then return 'parameter' end
        if parameter[owner] then return 'parameter', mods.declaration end
        return 'property', mods.declaration
    end
    if kind == 'cat-tail' then return 'comment' end
    if kind == 'cat-import-source' then return 'string' end
    if kind == 'cat-string' then return 'string', mods.static end
    if kind == 'cat-integer' or kind == 'cat-float' then return 'number', mods.static end
    if kind == 'cat-boolean' then return 'keyword', mods.readonly end
    if kind == 'cat-operator-name' then return 'operator' end
    if kind == 'cat-diagnostic-name' then return 'event', mods.static end
    if kind == 'cat-payload' and owner == 'cat-module' then return 'string', mods.defaultLibrary end
end

--- 收集 LuaCats 注解的标签、声明、类型及有效载荷。
---@async
---@param ast LuaParser.Ast
---@param text string
---@param parents table<integer, integer>
---@param add Feature.Semantic.Add
return function (ast, text, parents, add)
    local tagged = {}
    local generic = generics(ast, parents)
    local step = ls.await.step(500)
    for node, kind in ipairs(ast.kind) do
        step()
        if kind ~= 'class' and kind:sub(1, 4) ~= 'cat-' then goto continue end
        local comment = ast.annotationComments[node]
        if comment then
            tagged[comment] = true
        end
        local start, finish = guide.getRange(ast, node)
        local owner = ast.kind[parents[node]]
        if kind == 'cat-array' then
            local _, inner = guide.getRange(ast, ast.first[node] or node)
            local opening = text:match('^%s*()%[', inner + 1)
            if opening and opening < finish and text:sub(finish, finish) == ']' then
                if opening + 1 == finish then
                    add(opening - 1, finish, 'operator')
                else
                    add(opening - 1, opening, 'operator')
                    add(finish - 1, finish, 'operator')
                end
            end
        elseif kind == 'cat-optional' or kind == 'cat-maybe' then
            add(finish - (ast.data[node] == '~' and 2 or 1), finish, 'operator')
        elseif kind == 'cat-union' then
            local _, inner = guide.getRange(ast, ast.first[node] or node)
            local separator = text:match('^[ \t]*()|', inner + 1)
            if separator and separator <= finish then
                add(separator - 1, separator, 'operator')
            end
        elseif kind == 'cat-payload' and owner == 'cat-version' then
            versionTokens(add, ast.data[node], start)
        elseif kind == 'cat-payload' and owner == 'cat-meta' then
            metaTokens(add, ast.data[node], start)
        elseif kind == 'cat-function' then
            if text:sub(start + 1, start + 5) == 'async' then
                add(start, start + 5, 'keyword', mods.async)
                start = (text:find('%S', start + 6) or finish + 1) - 1
            end
            if text:sub(start + 1, start + 3) == 'fun' then add(start, start + 3, 'keyword') end
        elseif kind == 'cat-cast-item' and ast.data[node] then
            add(start, start + 1, 'keyword')
        elseif kind == 'cat-described' then
            local _, childFinish = guide.getRange(ast, ast.first[node] or node)
            if finish > childFinish then
                add(math.max(childFinish, finish - #ast.data[node]), finish, 'comment')
            end
        else
            local token, flags = classify(ast, node, owner, generic)
            if token then
                if kind ~= 'cat-string' and kind ~= 'cat-import-source' and type(ast.data[node]) == 'string' then
                    finish = math.min(finish, start + #ast.data[node])
                end
                add(start, finish, token, flags)
            end
        end
        ::continue::
    end
    for _, comment in ipairs(ast.comments) do
        step()
        local start, finish = guide.getRange(ast, comment)
        local marker, afterTag = text:match('^%-%-%-[ \t]*()@[%w_]*()', start + 1)
        if marker and afterTag then
            add(start, marker - 1, 'comment')
            add(marker - 1, afterTag - 1, 'keyword', mods.documentation)
            goto continue
        end
        if tagged[comment] then
            local tag, offset = annotationTags.long(text, start)
            if tag and offset then
                add(start, offset - 1, 'comment')
                add(offset - 1, offset + #tag, 'keyword', mods.documentation)
                local closing = text:match('^%-%-(%[=*%[)', start + 1)
                if closing then add(finish - #closing, finish, 'comment') end
                goto continue
            end
            local nameStart, afterName = text:match('^%-%-%[=*%[@+[ \t]*()[%w_]+()', start + 1)
            if nameStart and afterName then
                add(start, nameStart - 1, 'comment', mods.documentation)
                add(nameStart - 1, afterName - 1, 'keyword')
            end
            goto continue
        end
        local _, prefix = text:find('^%-%-%-[ \t]*|', start + 1)
        if prefix then
            add(start, prefix, 'comment', mods.documentation)
        else
            for first, line in text:sub(start + 1, finish):gmatch('()([^\r\n]+)') do
                add(start + first - 1, start + first - 1 + #line, 'comment')
            end
        end
        ::continue::
    end
end
