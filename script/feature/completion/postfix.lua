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

ls.feature.provider.completion(function (param, action)
    if param.inComment or param.inString then
        return
    end
    local line = param.document.text:sub(1, param.offset):match('[^\r\n]*$')
    local indent, expr, name = line:match('^([ \t]*)(.-)@([%w_]+)$')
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
    local template = templates[name]
    local snippet = template and template(escaped)
    if snippet then
        action.skip()
        push(name, snippet)
    end
end, 25)
