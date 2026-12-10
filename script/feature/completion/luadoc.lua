local guide = require 'parser.guide'
local assignment = require 'feature.diagnostic.assignment'

---@param ast LuaParser.Ast
---@param offset integer
---@return integer? node
---@return boolean? implicitSelf
local function findFunction(ast, offset)
    for statement, kind in ipairs(ast.kind) do
        if guide.getRange(ast, statement) == offset then
            if kind == 'function-declaration' or kind == 'local-function' or kind == 'global-function' then
                local target = ast.first[statement]
                local node = target and ast.next[target]
                if ast.kind[node] == 'function' and ast.first[node] then
                    return node, ast.kind[target] == 'method'
                end
            elseif kind == 'local' or kind == 'global' or kind == 'assign' then
                local _, values = assignment.split(ast, statement)
                local node = values[1]
                while ast.kind[node] == 'paren' do
                    node = ast.first[node]
                end
                if ast.kind[node] == 'function' and ast.first[node] then
                    return node, false
                end
            end
        end
    end
end

---@param ast LuaParser.Ast
---@param annotation? integer
---@return boolean
local function hasSignatureDoc(ast, annotation)
    local group = ast.annotationGroups[annotation]
    while annotation and group and ast.annotationGroups[annotation] == group do
        local kind = ast.kind[annotation]
        if kind == 'cat-param' or kind == 'cat-vararg' or kind == 'cat-return' then
            return true
        end
        annotation = ast.next[annotation]
    end
    return false
end

ls.feature.provider.completion(function (param, action)
    if not param.inComment or not param.inLuaDoc then
        return
    end
    local ast, text = param.snapshot, param.document.text
    local line = text:sub(1, param.offset):match('[^\r\n]*$') or ''
    local indent, pad = line:match('^([ \t]*)%-%-%-( ?)$')
    if not indent or not pad then
        return
    end
    local following = text:match('^\r?\n[ \t]*()', param.offset + 1)
    if not following then
        return
    end
    local commentStart = param.offset - #line + #indent
    local opener
    for _, source in ipairs(param.sources) do
        if ast.kind[source] == 'comment' and ast.data[source] == 'line'
        and guide.getRange(ast, source) == commentStart then
            opener = source
            break
        end
    end
    if not opener then
        return
    end
    local node, implicitSelf = findFunction(ast, following - 1)
    if not node or hasSignatureDoc(ast, param.vm:getGraph(param.uri)?.signatures[node]) then
        return
    end
    local signature, complete = param.vm:evaluate(param.uri, node)
    if not complete or not ls.vm.isSignature(signature) then
        return
    end
    ---@cast signature VM.Signature
    local lines = { '${1:comment}' }
    local function placeholder(typeText)
        local escaped = typeText:gsub('[\\$}]', '\\%0')
        return '${' .. (#lines + 1) .. ':' .. escaped .. '}'
    end
    for index, entry in ipairs(signature.parameters) do
        if entry.name and not (implicitSelf and index == 1 and entry.name == 'self') then
            lines[#lines+1] = '---' .. pad .. '@param ' .. entry.name .. ' ' .. placeholder(entry.type)
        end
    end
    if signature.variadic then
        lines[#lines+1] = '---' .. pad .. '@param ... ' .. placeholder(signature.variadicType or 'any')
    end
    if not signature.canInferReturns or signature.returnsInferred then
        for _, entry in ipairs(signature.returns) do
            lines[#lines+1] = '---@return ' .. placeholder(entry.type)
        end
    end
    action.push {
        label = '@param;@return',
        kind = ls.spec.CompletionItemKind.Snippet,
        filterText = '---',
        insertTextFormat = 2,
        textEdit = {
            start = param.offset,
            finish = param.offset,
            newText = table.concat(lines, '\n' .. indent),
        },
    }
end)
