local parser = require 'parser'
local guide = require 'parser.guide'
local cats = require 'parser.cats'
local options = { version = 'Lua 5.5' }

--- 将原文中的元编程块解析到同一个独立快照，保留块间词法边界。
---@param entries table[]
---@return LuaParser.Ast
local function snapshot(entries)
    local ast = parser.parse('', options)
    local last, ending = nil, 0
    local function add(kind, first, finish, data)
        local id = #ast.kind + 1
        ast.kind[id], ast.data[id] = kind, data
        guide.setRange(ast, id, first, finish)
        return id
    end
    local function append(id)
        if last then
            ast.next[last] = id
        else
            ast.first[ast.root] = id
        end
        last = id
    end
    local function report(code, token, start)
        ast.errors[#ast.errors+1] = { code = code, start = start, finish = start + #(token or ''), annotation = true }
    end
    local group
    local function annotation(tag, text, pos)
        local id = cats.parse(tag .. ' ' .. text, pos - #tag - 1, ast, add, report, 5, function () return nil end)
        if id then
            ast.annotationGroups[id] = group
            append(id)
        end
    end
    for _, entry in ipairs(entries) do
        local b = entry.block
        if b.problem then goto continue end
        local base = b.bodyStart
        local finish = base + #b.body
        ending = math.max(ending, finish)
        local params = add('params', b.finish, base)
        group = params
        local prev
        for i, name in ipairs(b.parameters or {}) do
            local start = b.parameterStarts[i]
            local pos = b.signatureStart + start - 1
            local following = b.parameterStarts[i+1]
            local part = b.signature:sub(start, following and following-1 or -1):gsub(',%s*$', '')
            if part:find(':', 1, true) then
                annotation('param', (part:gsub(':', ' ', 1)), pos)
            end
            local parameter = add('param', pos, pos + #name, name)
            if prev then ast.next[prev] = parameter else ast.first[params] = parameter end
            prev = parameter
        end
        if b.returns then annotation('return', b.returns, b.returnsStart) end
        local statement = add('function-declaration', b.start, finish)
        local fn = add('function', b.start, finish)
        if b.kind == 'function' then
            local target = add('read', b.start, b.finish, b.name)
            ast.first[statement] = target
            ast.next[target] = fn
        else
            ast.first[statement] = fn
        end
        append(statement)
        local body = add('block', base, finish)
        ast.first[fn], ast.next[params] = params, body
        entry.editorFunction = fn
        local root, errors = ast.root, #ast.errors
        ast.root = body
        parser.parse(b.body, options, nil, ast)
        ast.root = root
        for id = body + 1, #ast.kind do
            local start, stop = guide.getRange(ast, id)
            guide.setRange(ast, id, base + start, base + stop)
        end
        for i = errors + 1, #ast.errors do
            local e = ast.errors[i]
            e.start, e.finish = e.start + base, e.finish + base
            if e.related then
                e.related.start, e.related.finish = e.related.start + base, e.related.finish + base
            end
        end
        ::continue::
    end
    guide.setRange(ast, ast.root, 0, ending)
    return ast
end

return snapshot
