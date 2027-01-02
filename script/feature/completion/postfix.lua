local guide = require 'parser.guide'

---@param expr string
---@return string?
local function methodSnippet(expr)
    local owner, method = expr:match('^([%w_.]+)[.:]([%w_]+)$')
    if owner then
        return 'function ' .. owner .. ':' .. method .. '($1)\n\t$0\nend'
    end
end

local templates = {
    ['function'] = function (expr)
        return 'function ' .. expr .. '($1)\n\t$0\nend'
    end,
    ['local'] = function (expr)
        return 'local $1 = ' .. expr .. '$0'
    end,
    ['ipairs'] = function (expr)
        return 'for ${1:i}, ${2:v} in ipairs(' .. expr .. ') do\n\t$0\nend'
    end,
    ['pairs'] = function (expr)
        return 'for ${1:k}, ${2:v} in pairs(' .. expr .. ') do\n\t$0\nend'
    end,
    ['unpack'] = function (expr)
        return 'unpack(' .. expr .. ')'
    end,
    ['insert'] = function (expr)
        return 'table.insert(' .. expr .. ', $0)'
    end,
    ['remove'] = function (expr)
        return 'table.remove(' .. expr .. ', $0)'
    end,
    ['concat'] = function (expr)
        return 'table.concat(' .. expr .. ', $0)'
    end,
    ['pcall'] = function (expr)
        local fn, args = expr:match('^([%w_.:]+)%((.*)%)$')
        if fn then
            return 'pcall(' .. fn .. (args == '' and '' or ', ' .. args) .. ')'
        end
        return 'pcall(' .. expr .. '$1)$0'
    end,
    ['xpcall'] = function (expr)
        local fn, args = expr:match('^([%w_.:]+)%((.*)%)$')
        if fn then
            return 'xpcall(' .. fn .. ', ${1:debug.traceback}' .. (args == '' and '' or ', ' .. args) .. ')$0'
        end
        return 'xpcall(' .. expr .. ', ${1:debug.traceback}$2)$0'
    end,
    ['ifcall'] = function (expr)
        local fn, args = expr:match('^([%w_.:]+)%((.*)%)$')
        fn, args = fn or expr, args or '$1'
        return 'if ' .. fn .. ' then ' .. fn .. '(' .. args .. ') end$0'
    end,
    ['method'] = methodSnippet,
}

---@param ast LuaParser.Ast
---@param node integer
---@return boolean
local function repeatablePath(ast, node)
    while ast.kind[node] == 'field' do
        node = ast.first[node]
        local key = ast.kind[ast.next[node]]
        if key ~= 'field-name' and key ~= 'read' and key ~= 'string' and key ~= 'integer' and key ~= 'number' then
            return false
        end
    end
    return ast.kind[node] == 'read'
end

---@param param Feature.Completion.Param
---@param field integer
---@return boolean append
---@return boolean addEquals
local function indexUsage(param, field)
    local ast = param.snapshot
    for _, parent in ipairs(param.sourcesAtCursor) do
        local kind = ast.kind[parent]
        if kind == 'chunk' or kind == 'block' or kind == 'do' then goto continue end
        local child = ast.first[parent]
        local count = kind == 'assign' and ast.data[parent] or 0
        ---@cast count integer
        while child do
            if child == field then return count > 0, false end
            child = ast.next[child]
            count = count - 1
        end
        ::continue::
    end
    return true, true
end

---@param param Feature.Completion.Param
---@param action Feature.ProviderActions<CompletionItem>
local function completeLength(param, action)
    local ast, text = param.snapshot, param.document.text
    for _, field in ipairs(param.sourcesAtCursor) do
        if ast.kind[field] ~= 'field' then goto continue end
        local receiver = ast.first[field]
        if not receiver then goto continue end
        local key = ast.next[receiver]
        if not key or ast.kind[key] ~= 'unary' or ast.data[key] ~= '#' then goto continue end
        local hash, keyFinish = guide.getRange(ast, key)
        local _, finish = guide.getRange(ast, field)
        if hash >= param.offset or keyFinish > param.offset or not repeatablePath(ast, receiver) then return end
        local tail = text:sub(param.offset + 1, finish)
        if not tail:match('^[ \t]*%]$')
        and (tail ~= '' or text:find('%S', finish + 1)) then return end
        local start, last = guide.getRange(ast, receiver)
        if start < param.offset - #param.lineLeft then return end
        local expr = text:sub(start + 1, last)
        local prefix, written = text:sub(hash + 1, param.offset):match('^(#[ \t]*)(.*)$')
        if not written or expr:sub(1, #written) ~= written then return end
        local append, addEquals = indexUsage(param, field)
        local label = prefix .. expr .. (append and '+1]' or ']')
        local escaped = label:gsub('[\\$}]', '\\%0')
        action.push {
            label = label,
            kind = ls.spec.CompletionItemKind.Snippet,
            insertTextFormat = 2,
            textEdit = { start = hash, finish = finish, newText = escaped .. (addEquals and ' = ' or '') },
        }
        break
        ::continue::
    end
end

---@param param Feature.Completion.Param
---@param action Feature.ProviderActions<CompletionItem>
return function (param, action)
    if not param.snippetSupport or param.inComment or param.inString then
        return
    end
    local line = param.lineLeft
    if line:find('#', 1, true) then
        completeLength(param, action)
    end
    local postfix = param.scope.config:get(param.uri, 'Lua.completion.postfix')
    local indent, expr, name
    if postfix ~= '' then
        local pattern = postfix:gsub('(%W)', '%%%1')
        indent, expr, name = line:match('^([ \t]*)(.-)' .. pattern .. '([%w_]*)$')
    end
    if not name then
        indent, expr = line:match('^([ \t]*)(.-)%+%+$')
        name = '++'
    end
    if not expr or not expr:find('%S') then
        return
    end
    local start = param.offset - #line + #indent
    local finish = start + #expr
    local escaped = expr:gsub('[\\$}]', '\\%0')
    local function push(label, snippet)
        action.push {
            label = label,
            kind = ls.spec.CompletionItemKind.Snippet,
            insertTextFormat = 2,
            textEdit = { start = finish, finish = param.offset, newText = snippet },
            additionalTextEdits = { { start = start, finish = finish, newText = '' } },
        }
    end
    if name == '++' then
        action.skip()
        push('++', escaped .. ' = ' .. escaped .. ' + 1')
        push('++?', escaped .. ' = (' .. escaped .. ' or 0) + 1')
        return
    end
    local matched = false
    for label, template in pairs(templates) do
        if label:sub(1, #name) == name then
            local snippet = template(escaped)
            if snippet then
                if not matched then
                    action.skip()
                    matched = true
                end
                push(label, snippet)
            end
        end
    end
end
