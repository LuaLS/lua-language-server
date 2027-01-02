local guide = require 'parser.guide'
local argumentChoices = require 'feature.argument-choices'
local assignment = require 'feature.diagnostic.assignment'
local isIdentChar = (require 'feature.completion.word').isIdentChar

---@param literal string
---@param prefix string
---@param option? Feature.ArgumentChoice
---@return boolean
local function matches(literal, prefix, option)
    if literal:sub(1, #prefix) == prefix then return true end
    if not option?.notes then return false end
    local search = prefix:lower()
    for note in pairs(option.notes) do
        if note:lower():find(search, 1, true) then return true end
    end
    return false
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
    local preferred = 0
    ---@param item CompletionItem
    ---@param choice? Feature.ArgumentChoice
    ---@param filter? string
    local function pushChoice(item, choice, filter)
        if choice?.preferred then
            preferred = preferred + 1
            param.argumentDefaults = param.argumentDefaults or {}
            param.argumentDefaults[item] = preferred
        end
        local note = argumentChoices.notes(choice)
        item.documentation = note
        if filter and note then
            item.filterText = filter .. ' ' .. note:gsub('%s+', ' ')
        end
        action.push(item)
    end
    local bareStart, phrase
    local appendRequested = false
    local bitOperand = false
    ---@param expanded? VM.Value
    ---@param fromFieldOverload? boolean
    ---@param choices? Feature.ArgumentChoices
    local function collectExpanded(expanded, fromFieldOverload, choices)
        local union = ls.vm.asUnion(expanded)
        if phrase and not union and type(expanded) ~= 'string' then return end
        local code = ls.vm.asType(expanded)?.completionCode
        if view and not union and not code and not ls.vm.isSignature(expanded) then
            return
        end
        if bitOperand and not union and not code and math.type(expanded) ~= 'integer' then
            return
        end
        local choice = code and choices?.codes[code]
        if not stringNode and choices
        and (type(expanded) == 'number' and (choices.numeric or choices.hasDefault)
        or type(expanded) == 'boolean' and choices.hasDefault) then
            choice = choices.literals[expanded]
            code = choice?.spelling or tostring(expanded)
        end
        if code and not stringNode and not seen[code] and code:sub(1, #codePrefix) == codePrefix then
            seen[code] = true
            param.argumentCodes = seen
            pushChoice({
                label = code,
                kind = ls.spec.CompletionItemKind.EnumMember,
                textEdit = { start = codeStart - 1, finish = codeFinish, newText = code },
            }, choice)
        elseif union then
            for _, member in union:each() do
                collectExpanded(member, fromFieldOverload, choices)
            end
        elseif ls.vm.isSignature(expanded) and not stringNode
        and ('function'):sub(1, #codePrefix) == codePrefix then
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
                    filterText = 'function',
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
        elseif type(expanded) == 'string' then
            local escaped = expanded:gsub('[%c\\\\' .. quote .. ']', function (char)
                if char == '\\' or char == quote then
                    return '\\' .. char
                end
                return '\\{%03d}' % { char:byte() }
            end)
            escaped = ls.util.escapeInvalidUtf8(escaped)
            local label = quote .. escaped .. quote
            if seen[label] then return end
            local option = choices?.literals[expanded]
            local append = stringNode and option?.append
            if append then
                if not appendRequested then
                    appendRequested = true
                    param.onIncomplete?()
                end
                if ast.data[stringNode]:find(expanded, 1, true) then return end
            elseif not matches(escaped, phrase or bareStart and codePrefix or prefix, option) then
                return
            end
            seen[label] = true
            if choices and not stringNode and not tableNode and codePrefix == '' then
                param.argumentLiteral = true
            end
            ---@type TextEdit
            local edit
            if append then
                edit = {
                    start = param.offset,
                    finish = param.offset,
                    newText = not closed and param.offset == finish and escaped .. quote or escaped,
                }
            else
                edit = {
                    start = stringNode and start + 1 or bareStart or start,
                    finish = stringNode and (closed and finish - 1 or finish) or bareStart and codeFinish or finish,
                    newText = stringNode and (closed and escaped or escaped .. quote) or label,
                }
            end
            pushChoice({
                label = label,
                kind = ls.spec.CompletionItemKind.EnumMember,
                textEdit = edit,
            }, option, not append and escaped or nil)
        end
    end
    ---@async
    ---@param value? VM.Value
    local function collect(value)
        local expanded, resolved = ls.vm.expandAliases(value)
        if resolved then collectExpanded(expanded) end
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
    ---@param node? integer
    ---@return boolean
    local function editingCode(node)
        if not node or stringNode or codePrefix == '' then
            return false
        end
        local kind = ast.kind[node]
        if kind == 'function' and codePrefix == 'function' then
            local first, last = guide.getRange(ast, node)
            return first == codeStart - 1 and last == param.offset and not ast.first[node]
        end
        return (kind == 'read' or kind == 'field') and guide.getRange(ast, node) == codeStart - 1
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
                if value and (value == stringNode or value == tableNode or editingCode(value)) then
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
                if valueNode == stringNode or tableNode and valueNode == tableNode or editingCode(valueNode) then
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
    ---@param node? integer
    ---@return boolean
    local function editingBits(node)
        if stringNode then return false end
        while node and ast.kind[node] == 'binary' do
            local op = ast.data[node]
            if op ~= '|' and op ~= '&' and op ~= '~' then return false end
            local left = ast.first[node]
            local right = left and ast.next[left]
            if not right then
                local _, last = guide.getRange(ast, node)
                local cursor = view and view.start or param.offset
                return last <= cursor and param.document.text:sub(last + 1, cursor):match('^%s*$') ~= nil
            end
            if guide.getRange(ast, right) > param.offset then
                node = left
            else
                while right and ast.kind[right] == 'paren' do right = ast.first[right] end
                if right and (ast.kind[right] == 'read' or ast.kind[right] == 'field') and editingCode(right) then
                    return true
                end
                node = right
            end
        end
        return false
    end
    if not stringNode and not tableNode and not callAnchor and not view then
        phrase = param.lineLeft:match('[(,][ \t]*([%a_][%w_]*[ \t]+[%a_][%w_ \t]*)$')
        if phrase then callAnchor = param.offset - #phrase + 1 end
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
                if phrase and ast.kind[expression] == 'read' and guide.getRange(ast, expression) == param.offset - #phrase then
                    bareStart = param.offset - #phrase
                    matched = true
                    break
                end
                if expression == tableNode and tableNode or stringNode and expression == stringNode
                or editingCode(expression) then
                    if not stringNode and not tableNode and ast.kind[expression] == 'read' then
                        bareStart = codeStart - 1
                    end
                    matched = true
                    break
                end
                if editingBits(expression) then
                    bitOperand = true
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
            if not stringNode and not matched and not phrase then
                local _, calleeFinish = guide.getRange(ast, callee)
                local before = param.document.text:sub(calleeFinish + 1, view and view.start or param.offset)
                matched = before:match('^%s*%($') ~= nil or before:match(',%s*$') ~= nil
            end
            if matched then
                if phrase and not bareStart then return end
                if view and not tableNode and not bitOperand and codePrefix:match('^[%a_][%w_]*$') then
                    bareStart = codeStart - 1
                end
                local values, choices, fromFieldOverload = argumentChoices.atCall(param, call, index, true, path)
                if not values then return end
                for position = 1, values.n do
                    collectExpanded(values[position], fromFieldOverload, choices)
                end
                return
            end
        end
    end
end
