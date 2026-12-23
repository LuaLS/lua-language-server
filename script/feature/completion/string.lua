local guide = require 'parser.guide'
local signatureOverload = require 'vm.signature-overload'
local assignment = require 'feature.diagnostic.assignment'
local isIdentChar = (require 'feature.completion.word').isIdentChar

---@param ast LuaParser.Ast
---@param node? integer
---@param values table<string, true>
---@param descriptions table<string, table<string, true>>
local function collectDescribedStrings(ast, node, values, descriptions)
    if not node then
        return
    end
    local kind = ast.kind[node]
    if kind == 'cat-described' then
        local valueNode = ast.first[node]
        local value = ast.kind[valueNode] == 'cat-string' and ast.data[valueNode]
        local description = ast.data[node]
        if type(value) == 'string' and values[value] and type(description) == 'string' then
            local set = descriptions[value]
            if not set then
                set = {}
                descriptions[value] = set
            end
            set[description] = true
        end
        return
    end
    if kind ~= 'cat-union'
    and kind ~= 'cat-intersection'
    and kind ~= 'cat-subtract'
    and kind ~= 'cat-optional'
    and kind ~= 'cat-maybe'
    and kind ~= 'cat-paren' then
        return
    end
    local child = ast.first[node]
    while child do
        collectDescribedStrings(ast, child, values, descriptions)
        child = ast.next[child]
    end
end

---@param scope Scope
---@param callable? VM.Value
---@param argumentIndex integer
---@param values VM.ValuePack
---@return table<string, string>
local function getStringCompletionDocumentation(scope, callable, argumentIndex, values)
    local available = {}
    ---@param value? VM.Value
    local function collectValue(value)
        if type(value) == 'string' then
            available[value] = true
            return
        end
        local union = ls.vm.asUnion(value)
        if union then
            for _, member in union:each() do
                collectValue(member)
            end
        end
    end
    for index = 1, values.n do
        collectValue(values[index])
    end
    if not next(available) then
        return {}
    end

    local signatures
    if ls.vm.isOverloadSet(callable) then
        ---@cast callable VM.OverloadSet
        signatures = callable.signatures
    elseif ls.vm.isSignature(callable) then
        ---@cast callable VM.Signature
        signatures = { callable }
    else
        return {}
    end
    local descriptions = {}
    for _, signature in ipairs(signatures) do
        local full = ls.vm.signatureForCall(scope.vm, signature, false)
        local parameter = ls.vm.signatureParameterAt(full, argumentIndex)
        local ast = signature.uri and scope.vm.files[signature.uri]
        if ast and parameter?.sourceType then
            collectDescribedStrings(ast, parameter.sourceType, available, descriptions)
        end
    end
    local documentation = {}
    for value, notes in pairs(descriptions) do
        local ordered = {}
        for note in pairs(notes) do
            ordered[#ordered+1] = note
        end
        table.sort(ordered)
        documentation[value] = table.concat(ordered, '\n\n')
    end
    return documentation
end

--- 按上下文声明类型补全枚举和回调。
---@param param Feature.Completion.Param
---@param action Feature.ProviderActions<CompletionItem>
---@param callAnchor? integer 连续输入时，旧快照中实参前的分隔符位置
return function (param, action, callAnchor) ---@async
    if param.inComment then
        return
    end
    local view = param.view
    local ast = param.snapshot
    local stringNode
    for _, node in ipairs(param.sources) do
        if ast.kind[node] == 'string' then
            local start, finish = guide.getRange(ast, node)
            local quote = param.document.text:sub(start + 1, start + 1)
            local closed = finish > start + 1 and param.document.text:sub(finish, finish) == quote
            if start < param.offset and (param.offset < finish or param.offset == finish and not closed) then
                stringNode = node
                break
            end
        end
    end
    local start, finish, quote, prefix, closed
    if stringNode then
        start, finish = guide.getRange(ast, stringNode)
        quote = param.document.text:sub(start + 1, start + 1)
        if quote ~= "'" and quote ~= '"' then
            return
        end
        closed = finish > start + 1 and param.document.text:sub(finish, finish) == quote
        prefix = param.document.text:sub(start + 2, param.offset)
    elseif param.inString then
        return
    else
        start, finish = param.offset, param.offset
        quote, prefix = '"', ''
    end
    local seen = {}
    local functionSnippetSeen = false
    local tableNode
    local path = {}
    local codePrefix, codeStart = param.scanner:getWordBack()
    if not stringNode then
        local codeEnd = param.offset
        local first = codeEnd
        while first > 0 do
            local char = param.document.text:sub(first, first)
            if not isIdentChar(char) and char ~= '.' then
                break
            end
            first = first - 1
        end
        local candidate = param.document.text:sub(first + 1, codeEnd)
        if candidate:match('^[%a_][%w_%.]*$') then
            codePrefix, codeStart = candidate, first + 1
        end
    end
    local codeFinish = param.offset
    while isIdentChar(param.document.text:sub(codeFinish + 1, codeFinish + 1)) do
        codeFinish = codeFinish + 1
    end
    ---@async
    local function collect(value, fromFieldOverload, documentationByValue)
        local expanded, resolved = ls.vm.expandAliases(value)
        if not resolved then
            return
        end
        local union = ls.vm.asUnion(expanded)
        if view and not union and not ls.vm.isSignature(expanded) then
            return
        end
        local code = ls.vm.asType(expanded)?.completionCode
        if code and not stringNode and not seen[code] and code:sub(1, #codePrefix) == codePrefix then
            seen[code] = true
            action.push {
                label = code,
                kind = ls.spec.CompletionItemKind.EnumMember,
                textEdit = { start = codeStart - 1, finish = codeFinish, newText = code },
            }
        elseif union then
            for _, member in union:each() do
                collect(member, fromFieldOverload, documentationByValue)
            end
        elseif ls.vm.isSignature(expanded) and not stringNode
        and ('function'):sub(1, #codePrefix) == codePrefix then
            ---@cast expanded VM.Signature
            local parameters, documentationParameters, labels = {}, {}, {}
            for index, entry in ipairs(expanded.parameters) do
                local name = (entry.variadic or entry.spread) and '...' or entry.name or ('arg{}' % { index })
                parameters[index] = name == '...' and name or '${' .. index .. ':' .. name .. '}'
                documentationParameters[index] = name
                labels[index] = name .. ': ' .. entry.type
            end
            if expanded.variadic then
                parameters[#parameters+1] = '...'
                documentationParameters[#documentationParameters+1] = '...'
                labels[#labels+1] = '...: ' .. (expanded.variadicType or 'any')
            end
            local label = 'fun(' .. table.concat(labels, ', ') .. ')'
            if #expanded.returns > 0 then
                local returns = {}
                for _, entry in ipairs(expanded.returns) do
                    returns[#returns+1] = entry.type
                end
                label = label .. ':' .. table.concat(returns, ', ')
            end
            if not seen[label] then
                seen[label] = true
                local namedTableField = tableNode and type(path[#path]) == 'string'
                if fromFieldOverload or namedTableField then
                    action.skip()
                end
                local documentation = '```lua\nfunction ({})\n{}\nend\n```'
                    % { table.concat(documentationParameters, ', '), '\t' }
                action.push {
                    label = label,
                    kind = ls.spec.CompletionItemKind.Function,
                    insertTextFormat = 2,
                    textEdit = {
                        start = codeStart - 1,
                        finish = codeFinish,
                        newText = 'function (' .. table.concat(parameters, ', ') .. ')\n\t$0\nend',
                    },
                    documentation = documentation,
                }
                if not fromFieldOverload and not namedTableField and not functionSnippetSeen then
                    functionSnippetSeen = true
                    action.push {
                        label = 'function ()',
                        kind = ls.spec.CompletionItemKind.Snippet,
                    }
                end
            end
        elseif type(expanded) == 'string' and not seen[expanded] then
            local escaped = expanded:gsub('[%c\\\\' .. quote .. ']', function (char)
                if char == '\\' or char == quote then
                    return '\\' .. char
                end
                return '\\{%03d}' % { char:byte() }
            end)
            escaped = ls.util.escapeInvalidUtf8(escaped)
            if escaped:sub(1, #prefix) ~= prefix then
                return
            end
            seen[expanded] = true
            if documentationByValue and not stringNode and not tableNode and codePrefix == '' then
                param.argumentLiteral = true
            end
            local label = quote .. escaped .. quote
            action.push {
                label = label,
                kind = ls.spec.CompletionItemKind.EnumMember,
                textEdit = {
                    start = stringNode and start + 1 or start,
                    finish = stringNode and (closed and finish - 1 or finish) or finish,
                    newText = stringNode and (closed and escaped or escaped .. quote) or label,
                },
                documentation = documentationByValue?[expanded],
            }
        end
    end
    local sources = param.sources
    ---@async
    local function targetValue(target)
        local graph = param.vm:getBindings(param.uri)
        local declaration = target and (graph?.definitions[target] or target)
        local declared = declaration and graph?.declaredTypes[declaration]
        if declared then
            return ls.vm.evaluateType(param.vm, param.uri, declared)
        end
        if ast.kind[target] == 'field' or ast.kind[target] == 'index' then
            return ls.vm.getFieldExpectedValue(param.vm, param.uri, target)
        end
        return nil, false
    end
    ---@async
    local function collectTarget(target)
        local value, complete = targetValue(target)
        if complete then
            collect(value)
        end
    end
    ---@async
    local function collectCompared(node)
        local value, complete = ls.vm.comparedCallResults(param.vm, param.uri, node)
        if not complete then
            value, complete = param.vm:evaluate(param.uri, node)
        end
        if complete then
            collect(value)
        end
    end
    local tableSources = stringNode and sources or param.sourcesAtCursor
    for _, source in ipairs(tableSources) do
        if ast.kind[source] == 'table' then
            if not stringNode and not tableNode then
                local tableStart, tableFinish = guide.getRange(ast, source)
                local before = param.document.text:sub(tableStart + 2, param.offset)
                if param.offset <= tableFinish and (before:match('^%s*$') or before:match('[,;]%s*$')) then
                    local sequence = 0
                    local field = ast.first[source]
                    while field do
                        local _, fieldFinish = guide.getRange(ast, field)
                        if fieldFinish > param.offset then
                            break
                        end
                        if ast.kind[field] == 'table-item' then
                            sequence = sequence + 1
                        end
                        field = ast.next[field]
                    end
                    tableNode = source
                    path[1] = sequence + 1
                    goto continueTable
                end
            end
            local sequence = 0
            local field = ast.first[source]
            while field do
                local kind = ast.kind[field]
                local key, value
                if kind == 'table-item' then
                    sequence = sequence + 1
                    key, value = sequence, ast.first[field]
                elseif kind == 'table-name' then
                    key, value = ast.data[field], ast.first[field]
                    if not stringNode and not tableNode and not value then
                        local _, fieldFinish = guide.getRange(ast, field)
                        if fieldFinish <= param.offset
                        and param.document.text:sub(fieldFinish + 1, param.offset):match('^%s*$') then
                            tableNode = source
                            path[1] = key
                            break
                        end
                    end
                elseif kind == 'table-index' then
                    local keyNode = ast.first[field]
                    if ast.kind[keyNode] == 'string' or ast.kind[keyNode] == 'integer'
                    or ast.kind[keyNode] == 'float' or ast.kind[keyNode] == 'boolean' then
                        key, value = ast.data[keyNode], ast.next[keyNode]
                        if not stringNode and not tableNode and not value then
                            local _, fieldFinish = guide.getRange(ast, field)
                            if fieldFinish <= param.offset
                            and param.document.text:sub(fieldFinish + 1, param.offset):match('^%s*$') then
                                tableNode = source
                                path[1] = key
                                break
                            end
                        end
                    end
                end
                if value and (value == stringNode or value == tableNode
                    or not stringNode and codePrefix ~= ''
                    and (ast.kind[value] == 'read' or ast.kind[value] == 'field')
                    and guide.getRange(ast, value) == codeStart - 1) then
                    table.insert(path, 1, key)
                    tableNode = source
                    break
                end
                field = ast.next[field]
            end
            ::continueTable::
        end
    end
    for _, source in ipairs(sources) do
        if ast.kind[source] == 'binary' and (ast.data[source] == '==' or ast.data[source] == '~=') then
            local left = ast.first[source]
            local right = left and ast.next[left]
            local _, sourceFinish = guide.getRange(ast, source)
            local atMissingRight = not stringNode and not right
                and param.document.text:sub(sourceFinish + 1, param.offset):match('^%s*$') ~= nil
            if left and (right == stringNode and stringNode or atMissingRight
                or not stringNode and right and (ast.kind[right] == 'read' or ast.kind[right] == 'field')
                and guide.getRange(ast, right) == codeStart - 1) then
                collectCompared(left)
                return
            end
            if stringNode and left == stringNode and right then
                collectCompared(right)
                return
            end
        elseif ast.kind[source] == 'assign' or ast.kind[source] == 'local' then
            local targets, values = assignment.split(ast, source)
            if not stringNode and #values < #targets then
                local _, sourceFinish = guide.getRange(ast, source)
                local gap = param.document.text:sub(sourceFinish + 1, param.offset)
                local before = param.lineLeft
                if gap:match('^%s*$') and before:match('=%s*$') then
                    collectTarget(targets[#values + 1])
                    return
                end
            end
            for index, valueNode in ipairs(values) do
                if valueNode == stringNode or tableNode and valueNode == tableNode
                or not stringNode and codePrefix ~= '' and (ast.kind[valueNode] == 'read' or ast.kind[valueNode] == 'field')
                and guide.getRange(ast, valueNode) == codeStart - 1 then
                    local value, complete = targetValue(targets[index])
                    if tableNode then
                        for _, key in ipairs(path) do
                            if not complete then
                                break
                            end
                            value, complete = ls.vm.evaluateTypeField(param.vm, value, key, param.uri)
                        end
                    end
                    if complete then
                        collect(value)
                    end
                    return
                end
            end
        end
    end
    local calls = callAnchor and ls.feature.helper.collectSources(ast, callAnchor) or sources
    for _, call in ipairs(calls) do
        if ls.vm.isCall(ast.kind[call]) then
            local callee = assert(ast.first[call])
            local index = (ast.kind[callee] == 'method' or ast.kind[callee] == 'safe-method') and 2 or 1
            local argument = ast.next[callee]
            local matched = false
            while argument do
                local expression = argument
                while ast.kind[expression] == 'paren' do
                    expression = ast.first[expression]
                end
                if expression == tableNode and tableNode or stringNode and expression == stringNode
                or not stringNode and codePrefix ~= '' and expression
                and (ast.kind[expression] == 'read' or ast.kind[expression] == 'field')
                and guide.getRange(ast, expression) == codeStart - 1 then
                    matched = true
                    break
                end
                local _, argumentFinish = guide.getRange(ast, argument)
                if not stringNode and argumentFinish <= (view and view.anchor or param.offset) then
                    index = index + 1
                elseif not stringNode then
                    break
                else
                    index = index + 1
                end
                argument = ast.next[argument]
            end
            if not stringNode and not matched then
                local _, calleeFinish = guide.getRange(ast, callee)
                local before = param.document.text:sub(calleeFinish + 1, view and view.start or param.offset)
                matched = before:match('^%s*%($') ~= nil or before:match(',%s*$') ~= nil
            end
            if matched then
                local values, complete = param.vm:withEvaluation(
                    signatureOverload.evaluateCallParameterValues, param.uri, ast, call, index, index
                )
                local callable, callableComplete = param.vm:evaluate(param.uri, callee)
                local fromFieldOverload = index >= 2
                    and (ast.kind[callee] == 'field' or ast.kind[callee] == 'method'
                      or ast.kind[callee] == 'safe-field' or ast.kind[callee] == 'safe-method')
                    and ls.vm.isOverloadSet(callable)
                local completionCallable = callable
                if (not callableComplete or not ls.vm.isFunctionSignature(callable))
                and (not complete or values?.n == 0)
                and (ast.kind[callee] == 'field' or ast.kind[callee] == 'method'
                  or ast.kind[callee] == 'safe-field' or ast.kind[callee] == 'safe-method') then
                    local receiver = ast.first[callee]
                    local key = receiver and ast.next[receiver]
                    local classUri, classNode
                    if receiver then
                        classUri, classNode = param.vm:getClassTypeDeclaration(param.uri, receiver)
                    end
                    if classUri and classNode and ast.kind[key] == 'field-name' then
                        local classValue = ls.vm.createType('class', { {
                            uri = classUri,
                            node = classNode,
                            filename = classUri:match('[^/\\]+$') or classUri,
                        } })
                        local fieldCallable, resolved = ls.vm.evaluateTypeField(param.vm, classValue, ast.data[key], param.uri)
                        if resolved then
                            completionCallable = fieldCallable
                            fromFieldOverload = fromFieldOverload or index >= 2
                                and ls.vm.isOverloadSet(fieldCallable)
                            values, complete = param.vm:withEvaluation(
                                signatureOverload.evaluateCallParameterValues,
                                param.uri, ast, call, index, index, fieldCallable
                            )
                        end
                    end
                end
                if not complete or not values then
                    return
                end
                local documentationByValue = getStringCompletionDocumentation(
                    param.scope, completionCallable, index, values
                )
                for position = 1, values.n do
                    local value, resolved = values[position], true
                    if tableNode then
                        for _, key in ipairs(path) do
                            value, resolved = ls.vm.evaluateTypeField(param.vm, value, key, param.uri)
                            if not resolved then
                                break
                            end
                        end
                    end
                    if resolved then
                        collect(value, fromFieldOverload, documentationByValue)
                    end
                end
                return
            end
        end
    end
end
