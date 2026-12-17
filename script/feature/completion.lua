local guide = require 'parser.guide'
local word = require 'feature.completion.word'
local metadata = require 'feature.completion.metadata'
local keywordSnippet = require 'feature.completion.keyword'
require 'feature.text-scanner'

---@class Feature.Completion.Param
---@field uri Uri
---@field offset integer
---@field realTextOffset integer
---@field sourceTextOffset integer
---@field textOffset integer
---@field scope Scope
---@field vm VM
---@field snapshot LuaParser.Ast
---@field document Document
---@field sources integer[] # 覆盖位置的快照节点，内层在前
---@field scanner Feature.TextScanner
---@field inComment boolean
---@field inLuaDoc boolean # 光标所在行是否为 LuaCats 文档注释行（以 `---` 开头）
---@field inString boolean

---@type Feature.Provider<Feature.Completion.Param>
local providers = ls.feature.helper.providers()
---@type table<Feature.Completion.Param, table<CompletionItem, integer>>
local customOrders = setmetatable({}, { __mode = 'k' })

local keywords = {
    'and', 'break', 'do', 'else', 'elseif', 'end', 'false', 'for',
    'function', 'goto', 'if', 'in', 'local', 'nil', 'not', 'or',
    'repeat', 'return', 'then', 'true', 'until', 'while',
}

---@param ch string
---@return boolean
local function isBlank(ch)
    return ch == ' ' or ch == '\t' or ch == '\n' or ch == '\r'
end

local isIdentChar = word.isIdentChar
local matchesWord = word.matchesWord

---@param name string
---@param version string
---@param unicodeName boolean?
---@return boolean
local function isBareFieldName(name, version, unicodeName)
    if not (unicodeName and name:match('^[%a_\128-\255][%w_\128-\255]*$')
         or name:match('^[%a_][%w_]*$')) then
        return false
    end
    for _, keyword in ipairs(keywords) do
        if name == keyword and (name ~= 'goto' or version ~= 'Lua 5.1') then
            return false
        end
    end
    return true
end

---@param name string
---@return string
local function quoteFieldName(name)
    return "'" .. name:gsub("[%c\\']", function (char)
        if char == '\\' or char == "'" then
            return '\\' .. char
        end
        return '\\{%03d}' % { char:byte() }
    end) .. "'"
end

--- 向左吸附到非空白符号，限定补全替换的起点。
---@param text string
---@param offset integer
---@return integer
local function snapToSymbol(text, offset)
    local pos = offset
    while pos >= 1 and isBlank(text:sub(pos, pos)) do
        pos = pos - 1
    end
    if pos < 1 or isIdentChar(text:sub(pos, pos)) then
        return offset
    end
    return pos
end

--- 判断位置是否落在注释内。
---@param ast LuaParser.Ast
---@param offset integer
---@return boolean
local function inComment(ast, offset)
    for _, comment in ipairs(ast.comments) do
        local start, finish = guide.getRange(ast, comment)
        if start <= offset and offset <= finish then
            return true
        end
    end
    return false
end

---查询补全候选。
---@async
---@param uri Uri
---@param offset integer # 从零开始的字节偏移
---@return CompletionItem[]
function ls.feature.completion(uri, offset)
    local snapshot, document, scope = ls.feature.helper.awaitSnapshot(uri)
    if not snapshot or not document or not scope then
        return {}
    end
    local text = document.text
    local sourcesAtCursor = ls.feature.helper.collectSources(snapshot, offset)
    local sourceTextOffset = snapToSymbol(text, offset)
    local sources = sourceTextOffset == offset and sourcesAtCursor
                 or ls.feature.helper.collectSources(snapshot, sourceTextOffset)
    if sourceTextOffset ~= offset then
        for _, nodeId in ipairs(sourcesAtCursor) do
            if snapshot.kind[nodeId] == 'string' then
                local start, finish = guide.getRange(snapshot, nodeId)
                local quote = text:sub(start + 1, start + 1)
                local closed = finish > start + 1 and text:sub(finish, finish) == quote
                if start < offset and (offset < finish or offset == finish and not closed) then
                    sources = sourcesAtCursor
                    sourceTextOffset = offset
                    break
                end
            end
        end
    end
    local lineLeft = text:sub(1, offset):match('[^\r\n]*$') or ''
    local inString = false
    for _, nodeId in ipairs(sourcesAtCursor) do
        if snapshot.kind[nodeId] == 'string' then
            local start, finish = guide.getRange(snapshot, nodeId)
            local quote = text:sub(start + 1, start + 1)
            local closed = finish > start + 1 and text:sub(finish, finish) == quote
            if start < offset and (offset < finish or offset == finish and not closed) then
                inString = true
                break
            end
        end
    end
    ---@type Feature.Completion.Param
    local param = {
        uri = uri,
        offset = offset,
        realTextOffset = offset,
        sourceTextOffset = sourceTextOffset,
        textOffset = offset,
        scope = scope,
        vm = scope.vm,
        snapshot = snapshot,
        document = document,
        sources = sources,
        scanner = New 'Feature.TextScanner' (text, offset),
        inComment = inComment(snapshot, offset),
        inLuaDoc = lineLeft:match('^%s*%-%-%-') ~= nil,
        inString = inString,
    }
    local items = providers.runner(param)
    local customOrder = customOrders[param]
    table.sort(items, function (left, right)
        if customOrder then
            local leftOrder = customOrder[left]
            local rightOrder = customOrder[right]
            if leftOrder or rightOrder then
                return (leftOrder or math.huge) < (rightOrder or math.huge)
            end
        end
        return left.label < right.label
    end)
    return items
end

---@param callback fun(param: Feature.Completion.Param, action: Feature.ProviderActions<CompletionItem>)
---@param priority integer?
---@return fun() disposable
function ls.feature.provider.completion(callback, priority)
    providers.queue:insert(callback, priority)
    return function ()
        providers.queue:remove(callback)
    end
end

ls.feature.provider.completion(function (param, action)
    local ast = param.snapshot
    local sources = param.sourceTextOffset == param.offset and param.sources
                 or ls.feature.helper.collectSources(ast, param.offset)
    local node, callback = ls.feature.helper.customArgument(
        param.scope, param.uri, ast, sources, param.offset, 'completion'
    )
    if not node or not callback then
        return
    end
    local start, finish, prefix, quote = ls.feature.helper.moduleNamePrefix(
        ast, node, param.document.text, param.offset
    )
    if not start or not finish or not prefix then
        return
    end
    local items = callback(ls.feature.helper.customArgumentContext(param.scope, param.uri, ast.data[node], prefix))
    if not items then
        return
    end
    local order = {}
    customOrders[param] = order
    for index, item in ipairs(items) do
        local replacement = item.label
        if quote then
            replacement = replacement:gsub('\\', '\\\\'):gsub(quote, '\\' .. quote)
        end
        item.textEdit = { start = start, finish = finish, newText = replacement }
        order[item] = index
        action.push(item)
    end
end, 1)

--- 生成函数调用候选和参数片段。
---@param action Feature.ProviderActions<CompletionItem>
---@param name string
---@param signatures VM.Signature[]
---@param mode string
---@param detail? string
---@param documentation? string
local function pushCallSnippets(action, name, signatures, mode, detail, documentation)
    for _, signature in ipairs(signatures) do
        local parameters, placeholders = {}, {}
        for index, entry in ipairs(signature.parameters) do
            local parameter = entry.name or ('arg{}' % { index })
            parameters[#parameters+1] = parameter
            placeholders[#placeholders+1] = '${' .. index .. ':' .. parameter .. (entry.optional and '?' or '') .. '}'
        end
        if signature.variadic then
            parameters[#parameters+1] = '...'
            placeholders[#placeholders+1] = '${' .. (#placeholders + 1) .. ':...}'
        end
        local label = name .. '(' .. table.concat(parameters, ', ') .. ')'
        if mode == 'Both' then
            action.push {
                label = label,
                kind = ls.spec.CompletionItemKind.Function,
                insertText = name,
                detail = detail,
                documentation = documentation,
            }
        end
        action.push {
            label = label,
            kind = ls.spec.CompletionItemKind.Snippet,
            insertText = name .. '(' .. table.concat(placeholders, ', ') .. ')',
            insertTextFormat = 2,
            detail = detail,
            documentation = documentation,
        }
    end
end

require 'feature.completion.comment'

--- 根据注解补全函数参数声明。
ls.feature.provider.completion(function (param, action)
    if param.inComment or param.inString then
        return
    end
    local ast = param.snapshot
    local params
    for _, node in ipairs(ls.feature.helper.collectSources(ast, param.offset)) do
        if ast.kind[node] == 'params' then
            params = node
            break
        end
    end
    if not params then
        return
    end
    local functionNode
    for node, kind in ipairs(ast.kind) do
        if kind == 'function' and ast.first[node] == params then
            functionNode = node
            break
        end
    end
    if not functionNode then
        return
    end
    local prefix, wordStart = param.scanner:getWordBack()
    local finish = param.offset
    while isIdentChar(param.document.text:sub(finish + 1, finish + 1)) do
        finish = finish + 1
    end
    local names = param.vm:getFunctionAnnotationParameterNames(param.uri, functionNode)
    if prefix == '' and #names > 0 then
        action.skip()
    end
    if #names > 1 then
        action.push {
            label = table.concat(names, ', '),
            kind = ls.spec.CompletionItemKind.Snippet,
            insertText = table.concat(names, ', '),
        }
    end
    for _, name in ipairs(names) do
        if name:sub(1, #prefix) == prefix then
            action.push {
                label = name,
                kind = ls.spec.CompletionItemKind.Interface,
                textEdit = { start = wordStart - 1, finish = finish, newText = name },
            }
        end
    end
end)

require 'feature.completion.string'

--- 补全调用实参表的声明字段。
ls.feature.provider.completion(function (param, action)
    if param.inComment or param.inString then
        return
    end
    local tableNode
    for _, source in ipairs(ls.feature.helper.collectSources(param.snapshot, param.offset)) do
        if param.snapshot.kind[source] == 'table' then
            tableNode = source
            break
        end
    end
    local word, start = param.scanner:getWordBack()
    if not tableNode then
        local beforeWord = start - 1
        while beforeWord > 0 and isBlank(param.document.text:sub(beforeWord, beforeWord)) do
            beforeWord = beforeWord - 1
        end
        for _, source in ipairs(ls.feature.helper.collectSources(param.snapshot, beforeWord)) do
            if param.snapshot.kind[source] == 'table' then
                local _, finish = guide.getRange(param.snapshot, source)
                if param.document.text:sub(finish + 1, start - 1):match('^%s*$') then
                    tableNode = source
                    break
                end
            end
        end
    end
    if not tableNode then
        return
    end
    local tableStart = guide.getRange(param.snapshot, tableNode)
    local before = param.document.text:sub(tableStart + 2, start - 1)
    if not (before:match('^%s*$') or before:match('[,;]%s*$')) then
        if word == '' then
            local field = param.snapshot.first[tableNode]
            while field do
                local _, fieldFinish = guide.getRange(param.snapshot, field)
                if param.snapshot.kind[field] == 'table-item'
                and param.snapshot.kind[param.snapshot.first[field]] == 'read'
                and fieldFinish < param.offset
                and param.document.text:sub(fieldFinish + 1, param.offset):match('^%s+$') then
                    local _, _, recordOnly = param.vm:getTableArgumentCompletionFields(param.uri, tableNode, param.offset)
                    if recordOnly then
                        action.skip()
                    end
                    break
                end
                field = param.snapshot.next[field]
            end
        end
        return
    end
    local finish = param.offset
    while isIdentChar(param.document.text:sub(finish + 1, finish + 1)) do
        finish = finish + 1
    end
    local names, optional, recordOnly = param.vm:getTableArgumentCompletionFields(param.uri, tableNode, param.offset)
    if recordOnly then
        action.skip()
    end
    local ast = param.snapshot
    local sources = ls.feature.helper.collectSources(ast, param.offset)
    if not recordOnly then
        for _, parent in ipairs(sources) do
            if ast.kind[parent] == 'table' and parent ~= tableNode then
                local field = ast.first[parent]
                while field do
                    if ast.kind[field] == 'table-item' and ast.first[field] == tableNode then
                        local _, _, parentRecordOnly = param.vm:getTableArgumentCompletionFields(
                            param.uri, parent, param.offset
                        )
                        if parentRecordOnly then
                            action.skip()
                        end
                        break
                    end
                    field = ast.next[field]
                end
            end
        end
    end
    local expected, complete = ls.feature.helper.getTableAssignmentType(param.vm, param.uri, ast, sources, tableNode)
    if complete then
        for _, field in ipairs(ls.vm.getNamedRecordFields(param.vm, expected) or {}) do
            names[field.name] = true
            optional[field.name] = field.optional == true and optional[field.name] ~= false
        end
    end
    local field = ast.first[tableNode]
    while field do
        local fieldStart, fieldFinish = guide.getRange(ast, field)
        if not (fieldStart <= param.offset and param.offset <= fieldFinish) then
            if ast.kind[field] == 'table-name' then
                names[ast.data[field]] = nil
            elseif ast.kind[field] == 'table-index' then
                local key = ast.first[field]
                if ast.kind[key] == 'string' then
                    names[ast.data[key]] = nil
                end
            end
        end
        field = ast.next[field]
    end
    for name in pairs(names) do
        if name:sub(1, #word) == word then
            action.push {
                label = optional[name] and name .. '?' or name,
                kind = ls.spec.CompletionItemKind.Property,
                textEdit = { start = start - 1, finish = finish, newText = name },
            }
        end
    end
end)

--- 补全接收者字段和方法。
ls.feature.provider.completion(function (param, action)
    if param.inComment or param.inString then
        return
    end
    local trigger, objEnd, word = param.scanner:getFieldTriggerBack()
    if not trigger then
        return
    end
    do
        local receiverId
        for delta = 0, 2 do
            local receiverOffset = objEnd - 1 - delta
            local read = param.document:findSnapshotNode(receiverOffset, 'read')
            local field = param.document:findSnapshotNode(receiverOffset, 'field')
            if field then
                local _, fieldFinish = guide.getRange(param.snapshot, field)
                if fieldFinish > objEnd then
                    field = nil
                end
            end
            receiverId = field
                      or param.document:findSnapshotNode(receiverOffset, 'index')
                      or read
                      or param.document:findSnapshotNode(receiverOffset, 'method')
                      or param.document:findSnapshotNode(receiverOffset, 'safe-field')
                      or param.document:findSnapshotNode(receiverOffset, 'safe-method')
            if not receiverId then
                local parenthesized = param.document:findSnapshotNode(receiverOffset, 'paren')
                if parenthesized then
                    local _, finish = guide.getRange(param.snapshot, parenthesized)
                    if finish == objEnd then
                        receiverId = parenthesized
                    end
                end
            end
            if receiverId then
                break
            end
        end
        if receiverId then
            if trigger == '.' then
                local dot = param.document.text:find('%.', objEnd + 1)
                assert(dot)
                for key in pairs(param.vm:getNumericFieldCompletionKeys(param.uri, receiverId)) do
                    local label = tostring(key)
                    if label:sub(1, #word) == word then
                        action.push {
                            label = label,
                            kind = ls.spec.CompletionItemKind.Field,
                            textEdit = { start = dot - 1, finish = param.offset, newText = '[' .. label .. ']' },
                        }
                    end
                end
            end
            local finish = param.offset
            while isIdentChar(param.document.text:sub(finish + 1, finish + 1)) do
                finish = finish + 1
            end
            local names, records = param.vm:getFieldCompletionNames(param.uri, receiverId)
            local unicodeName = param.scope.config:get(param.uri, 'Lua.runtime.unicodeName')
            for name in pairs(names) do
                if name:sub(1, #word) == word then
                    local bare = isBareFieldName(name, param.snapshot.version, unicodeName)
                    local quotedField = trigger == '.' and not bare
                    if trigger == ':' and not bare then
                        goto NEXT_COMPLETION_FIELD
                    end
                    local detail, documentation = metadata.getFieldCompletionMetadata(param.scope, records[name])
                    local signatures = {}
                    for _, field in ipairs(records[name] or {}) do
                        if ls.vm.isSignature(field.value) then
                            signatures[#signatures+1] = field.value
                        elseif ls.vm.isOverloadSet(field.value) then
                            for _, signature in ipairs(field.value.signatures) do
                                signatures[#signatures+1] = signature
                            end
                        end
                    end
                    local isFunction = not quotedField
                                   and (#signatures > 0
                                     or param.vm:isFieldCompletionFunction(param.uri, receiverId, name))
                    local declaredFunctionField = trigger == ':'
                                              and #signatures > 0
                                              and param.vm:getClassTypeDeclaration(param.uri, receiverId) ~= nil
                                              and not param.vm:isFieldCompletionFunction(param.uri, receiverId, name)
                    if declaredFunctionField then
                        for _, signature in ipairs(signatures) do
                            local ast = signature.uri and param.vm.files[signature.uri]
                            if ast?.kind[signature.node] ~= 'cat-function'
                            or ls.vm.isMethodSignature(param.vm, signature) then
                                declaredFunctionField = false
                                break
                            end
                        end
                    end
                    if trigger == '.' and not quotedField and isFunction then
                        for _, field in ipairs(records[name] or {}) do
                            if ls.vm.canCast(ls.vm.typeValue('function'), field.value) == false then
                                action.push {
                                    label = name,
                                    kind = ls.spec.CompletionItemKind.Field,
                                    textEdit = { start = param.offset - #word, finish = finish, newText = name },
                                    detail = detail,
                                    documentation = documentation,
                                }
                                break
                            end
                        end
                    end
                    if quotedField then
                        local dot = param.document.text:find('%.', objEnd + 1)
                        assert(dot)
                        local quoted = quoteFieldName(name)
                        action.push {
                            label = quoted,
                            filterText = name,
                            kind = ls.spec.CompletionItemKind.Field,
                            textEdit = {
                                start = dot,
                                finish = finish,
                                newText = '[' .. quoted .. ']',
                            },
                            additionalTextEdits = {
                                { start = dot - 1, finish = dot, newText = '' },
                            },
                            detail = detail,
                            documentation = documentation,
                        }
                    elseif declaredFunctionField then
                        action.push {
                            label = name,
                            kind = ls.spec.CompletionItemKind.Field,
                            textEdit = { start = param.offset - #word, finish = finish, newText = name },
                            detail = detail,
                            documentation = documentation,
                        }
                    elseif #signatures > 0 then
                        local mode = param.scope.config:get(param.uri, 'Lua.completion.callSnippet')
                        for _, signature in ipairs(signatures) do
                            local method = ls.vm.isMethodSignature(param.vm, signature)
                            local parameters, placeholders = {}, {}
                            if method and trigger == '.' then
                                parameters[#parameters+1] = 'self'
                                placeholders[#placeholders+1] = '${1:self}'
                            end
                            for index, entry in ipairs(signature.parameters) do
                                if method or trigger == '.' or index > 1 then
                                    local parameter = entry.name or ('arg{}' % { index })
                                    parameters[#parameters+1] = parameter
                                    placeholders[#placeholders+1] = '${'
                                        .. (#placeholders + 1)
                                        .. ':'
                                        .. parameter
                                        .. (entry.optional and '?' or '')
                                        .. '}'
                                end
                            end
                            if signature.variadic then
                                parameters[#parameters+1] = '...'
                                placeholders[#placeholders+1] = '${' .. (#placeholders + 1) .. ':...}'
                            end
                            local label = '{}({})' % { name, table.concat(parameters, ', ') }
                            if mode ~= 'Replace' then
                                action.push {
                                    label = label,
                                    kind = method and ls.spec.CompletionItemKind.Method
                                        or ls.spec.CompletionItemKind.Function,
                                    insertText = name,
                                    textEdit = { start = param.offset - #word, finish = finish, newText = name },
                                    detail = detail,
                                    documentation = documentation,
                                }
                            end
                            if mode == 'Both' or mode == 'Replace' then
                                local snippet = '{}({})' % { name, table.concat(placeholders, ', ') }
                                action.push {
                                    label = label,
                                    kind = ls.spec.CompletionItemKind.Snippet,
                                    insertText = snippet,
                                    insertTextFormat = 2,
                                    textEdit = { start = param.offset - #word, finish = finish, newText = snippet },
                                    detail = detail,
                                    documentation = documentation,
                                }
                            end
                        end
                    elseif isFunction then
                        local mode = param.scope.config:get(param.uri, 'Lua.completion.callSnippet')
                        if mode ~= 'Replace' then
                            action.push {
                                label = name .. '()',
                                kind = trigger == ':' and ls.spec.CompletionItemKind.Method
                                    or ls.spec.CompletionItemKind.Function,
                                insertText = name,
                                textEdit = {
                                    start = param.offset - #word,
                                    finish = finish,
                                    newText = name,
                                },
                                detail = detail,
                                documentation = documentation,
                            }
                        end
                        if mode == 'Both' or mode == 'Replace' then
                            local snippet = name .. '()'
                            action.push {
                                label = snippet,
                                kind = ls.spec.CompletionItemKind.Snippet,
                                insertText = snippet,
                                insertTextFormat = 2,
                                textEdit = {
                                    start = param.offset - #word,
                                    finish = finish,
                                    newText = snippet,
                                },
                                detail = detail,
                                documentation = documentation,
                            }
                        end
                    elseif trigger == ':' and records[name] then
                        goto NEXT_COMPLETION_FIELD
                    else
                        action.push {
                            label = name,
                            kind = ls.spec.CompletionItemKind.Field,
                            textEdit = { start = param.offset - #word, finish = finish, newText = name },
                            detail = detail,
                            documentation = documentation,
                        }
                    end
                end
                ::NEXT_COMPLETION_FIELD::
            end
        end
        return
    end
end)

--- 补全可见局部名称。
ls.feature.provider.completion(function (param, action)
    if param.inComment or param.inString or param.scanner:getFieldTriggerBack() then
        return
    end
    local nodeId = param.document:findSnapshotNode(param.offset, 'read')
    local start, finish = param.offset, param.offset
    if nodeId then
        start, finish = guide.getRange(param.snapshot, nodeId)
    end
    local prefix = param.document.text:sub(start + 1, param.offset)
    local locals, localStatements = param.vm:getVisibleLocals(param.uri, param.offset)
    for name, declaration in pairs(locals) do
        if matchesWord(name, prefix) then
            local value, complete = param.vm:evaluateDeclaration(param.uri, declaration)
            local signatures = ls.vm.isOverloadSet(value) and value?.signatures
                            or ls.vm.isSignature(value) and { value }
            local mode = param.scope.config:get(param.uri, 'Lua.completion.callSnippet')
            if complete and signatures and mode ~= 'Disable' then
                pushCallSnippets(action, name, signatures, mode)
            else
                local values = {}
                if complete and value ~= nil then
                    values[1] = value
                end
                local detail, documentation = metadata.getLocalCompletionMetadata(
                    param.scope, param.uri, localStatements[name] or declaration, values
                )
                action.push {
                    label = name,
                    kind = 6,
                    textEdit = { start = start, finish = finish, newText = name },
                    detail = detail,
                    documentation = documentation,
                }
            end
        end
    end
end)

ls.feature.provider.completion(function (param, action)
    if param.inComment or param.inString then
        return
    end
    local trigger = param.scanner:getFieldTriggerBack()
    if trigger then
        return
    end
    local text = param.document.text
    local start = param.offset + 1
    while start > 1 and text:sub(start - 1, start - 1):match('[%w_\128-\255]') do
        start = start - 1
    end
    local word = text:sub(start, param.offset)
    local finish = param.offset
    while text:sub(finish + 1, finish + 1):match('[%w_\128-\255]') do
        finish = finish + 1
    end
    local locals = param.vm:getVisibleLocals(param.uri, param.offset)
    local read = param.document:findSnapshotNode(start - 1, 'read')
    local graph = param.vm:getGraph(param.uri)
    if read then
        local readStart, readFinish = guide.getRange(param.snapshot, read)
        if graph?.definitions[read] or readStart ~= start - 1 or readFinish < param.offset
        or locals._ENV and graph?.environmentBindings[read] ~= locals._ENV
        or not locals._ENV and next(graph?.implicitEnvironmentWrites or {})
        and graph?.implicitEnvironmentReads[read] == nil then
            read = nil
        end
    end
    local environment, environmentComplete
    if read then
        environment, environmentComplete = param.vm:withEvaluation(ls.vm.evaluateReadEnvironment, param.uri, read)
    elseif not locals._ENV then
        if not next(graph?.implicitEnvironmentWrites or {}) then
            environment, environmentComplete = param.vm.environment, true
        end
    end
    if not environmentComplete or environment ~= param.vm.environment then
        return
    end
    local version = param.snapshot.version
    local unicodeName = param.scope.config:get(param.uri, 'Lua.runtime.unicodeName')
    local names = param.vm:getGlobalCompletionNames()
    if word ~= '' then
        local fields = param.vm:getSharedEnvironmentFieldCompletionNames(param.uri, start - 1, word, function (name)
            return not isBareFieldName(name, version, unicodeName)
        end)
        for name in pairs(fields) do
            names[name] = true
        end
    end
    local environmentName
    local checkedEnvironmentName = false
    for name in pairs(names) do
        if not locals[name] and matchesWord(name, word) then
            if not isBareFieldName(name, version, unicodeName) then
                if not checkedEnvironmentName then
                    checkedEnvironmentName = true
                    if version ~= 'Lua 5.1' then
                        environmentName = '_ENV'
                    elseif not locals._G and param.vm:isSharedEnvironmentGlobal(param.uri, start - 1, '_G') then
                        environmentName = '_G'
                    end
                end
                if environmentName then
                    local quoted = quoteFieldName(name)
                    action.push {
                        label = quoted,
                        filterText = name,
                        kind = ls.spec.CompletionItemKind.Field,
                        textEdit = { start = start - 1, finish = finish, newText = environmentName .. '[' .. quoted .. ']' },
                    }
                end
                goto NEXT_GLOBAL
            end
            local candidates = param.vm:getGlobalCompletionInfo(param.uri, param.offset, name)
            local detail, documentation = metadata.getGlobalCompletionMetadata(param.scope, candidates)
            if not action.hasLabel(name) then
                action.push {
                    label = name,
                    kind = ls.spec.CompletionItemKind.Field,
                    textEdit = { start = start - 1, finish = finish, newText = name },
                    detail = detail,
                    documentation = documentation,
                }
            end
            local signatures = {}
            local seen = {}
            for _, candidate in ipairs(candidates) do
                local value = candidate.value
                if value and ls.vm.isOverloadSet(value) then
                    for _, signature in ipairs(value.signatures) do
                        if not seen[signature] then
                            seen[signature] = true
                            signatures[#signatures+1] = signature
                        end
                    end
                elseif value and ls.vm.isSignature(value) and not seen[value] then
                    seen[value] = true
                    signatures[#signatures+1] = value
                end
            end
            if #signatures > 0 then
                action.push {
                    label = name .. '()',
                    kind = ls.spec.CompletionItemKind.Function,
                    insertText = name,
                    textEdit = {
                        start = start - 1,
                        finish = finish,
                        newText = name,
                    },
                    detail = detail,
                    documentation = documentation,
                }
                local mode = param.scope.config:get(param.uri, 'Lua.completion.callSnippet')
                if mode ~= 'Disable' then
                    pushCallSnippets(action, name, signatures, mode, detail, documentation)
                end
            end
        end
        ::NEXT_GLOBAL::
    end
end)

ls.feature.provider.completion(function (param, action)
    if param.inComment or param.inString then
        return
    end
    local trigger = param.scanner:getFieldTriggerBack()
    if trigger then
        return
    end
    local word, start = param.scanner:getWordBack()
    if word == '' then
        return
    end
    local finish = param.offset
    while isIdentChar(param.document.text:sub(finish + 1, finish + 1)) do
        finish = finish + 1
    end
    local mode = param.scope.config:get(param.uri, 'Lua.completion.keywordSnippet')
    for _, keyword in ipairs(keywords) do
        if keyword:sub(1, #word) == word then
            local label, snippet
            if mode ~= 'Disable' and (keyword == 'then' or keyword == 'function') then
                label, snippet = keywordSnippet(param, keyword, start - 1, finish)
            end
            if label and snippet and not action.hasLabel(label) then
                action.push {
                    label = label,
                    kind = ls.spec.CompletionItemKind.Snippet,
                    insertTextFormat = 2,
                    textEdit = { start = start - 1, finish = finish, newText = snippet },
                }
                if mode == 'Replace' then
                    goto continueKeyword
                end
            end
            action.push {
                label = keyword,
                kind = ls.spec.CompletionItemKind.Keyword,
                textEdit = { start = start - 1, finish = finish, newText = keyword },
            }
        end
        ::continueKeyword::
    end
end)

ls.feature.provider.completion(function (param, action)
    if param.inComment or param.inString then
        return
    end
    if param.scope.config:get(param.uri, 'Lua.completion.showWord') ~= 'Enable' then
        return
    end
    if not param.scope.config:get(param.uri, 'Lua.completion.workspaceWord') then
        return
    end
    local trigger = param.scanner:getFieldTriggerBack()
    if trigger then
        return
    end
    local word, start = param.scanner:getWordBack()
    for name in pairs(param.document.words) do
        if name:sub(1, #word) == word then
            action.push {
                label = name,
                kind = ls.spec.CompletionItemKind.Text,
                textEdit = {
                    start = start - 1,
                    finish = param.offset,
                    newText = name,
                },
            }
        end
    end
end)
