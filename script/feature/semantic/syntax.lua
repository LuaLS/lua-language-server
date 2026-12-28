local guide = require 'parser.guide'
local lexer = require 'parser.lexer'
local ranges = require 'feature.keyword-ranges'
local mods = require 'feature.semantic.modifiers'.masks

local declarations = {
    ['local'] = 'local', ['local-function'] = 'local', ['global'] = 'global', ['global-function'] = 'global',
}
local statements = ls.util.arrayToHash { 'return', 'break', 'goto', 'continue' }

---@param add Feature.Semantic.Add
---@param raw string
---@param base integer
---@param invalid table<integer, true>
local function literal(add, raw, base, invalid)
    local multiline = raw:find('[\r\n]') ~= nil
    local function segment(first, last, flags)
        if not multiline then
            add(base + first, base + last, 'string', flags)
            return
        end
        for at, line in raw:sub(first + 1, last):gmatch('()([^\r\n]+)') do
            local start = base + first + at - 1
            add(start, start + #line, 'string', flags)
        end
    end
    local previous = 0
    if raw:sub(1, 1) ~= '[' and raw:find('\\', 1, true) then
        local spans = lexer.stringSpans(raw)
        for i = 2, #spans do
            local span = spans[i]
            segment(previous, span.start)
            segment(span.start, span.finish, invalid[base + span.start] and mods.deprecated or mods.modification)
            previous = span.finish
        end
    end
    segment(previous, #raw)
end

--- 用快照节点和词法转义边界定位可选的关键字、运算符与字面量。
---@async
---@param ast LuaParser.Ast
---@param text string
---@param parents table<integer, integer>
---@param add Feature.Semantic.Add
return function (ast, text, parents, add)
    local invalid = {}
    for _, err in ipairs(ast.errors) do
        if err.code == 'invalid-string-escape' then invalid[err.start] = true end
    end
    local step = ls.await.step(500)
    for node, kind in ipairs(ast.kind) do
        step()
        if ast.unpackings then
            if (kind == 'integer' or kind == 'string')
            and ast.kind[ast.first[parents[node]]] == 'unpack-source' then goto continue end
            local unpacking = ast.unpackings[node]
            if unpacking then add(unpacking.keyword, unpacking.keyword + 2, 'keyword') end
        end
        local hits = ranges.keywords(ast, text, node)
        if hits then
            for _, hit in ipairs(hits) do
                add(hit.range[1], hit.range[2], 'keyword')
            end
        end
        local start, finish = guide.getRange(ast, node)
        local declaration = declarations[kind]
        if declaration then
            add(start, start + #declaration, 'keyword', mods.declaration)
        elseif statements[kind] then
            add(start, start + #kind, 'keyword')
        elseif kind == 'attribute' or kind == 'prefix-attribute' then
            local _, at = text:find('^<%s*', start + 1)
            local name = ast.data[node]
            if at and name then add(at, at + #name, 'typeParameter') end
        elseif kind == 'label-name' then
            add(start, finish, 'struct', ast.kind[parents[node]] == 'label' and mods.declaration or 0)
        elseif kind == 'integer' then
            add(start, finish, 'number', mods.static)
        elseif kind == 'float' or kind == 'number' then
            add(start, finish, 'number')
        elseif kind == 'nil' or kind == 'boolean' then
            add(start, finish, 'keyword', mods.readonly)
        elseif kind == 'string' then
            literal(add, text:sub(start + 1, finish), start, invalid)
        elseif kind == 'assignment-operator' then
            add(start, finish, 'operator')
        elseif kind == 'unary' or kind == 'binary' then
            local op = ast.data[node]
            if kind == 'binary' then
                local child = ast.first[node]
                if not child then goto continue end
                local _, left = guide.getRange(ast, child)
                start = ranges.afterTrivia(ast, text, left)
            end
            if start and text:sub(start + 1, start + #op) == op then
                add(start, start + #op, 'operator')
            end
        end
        ::continue::
    end
end
