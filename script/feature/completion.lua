local guide = require 'parser.guide'
local fieldKey = require 'feature.completion.field-key'
local word = require 'feature.completion.word'
local metadata = require 'feature.completion.metadata'
local keywordSnippet = require 'feature.completion.keyword'
require 'feature.text-scanner'

---@class Feature.Completion.Options
---@field checkpoint? async fun(): boolean
---@field view? Completion.View
---@field context? LSP.CompletionContext
---@field deferMetadata? boolean
---@field onIncomplete? fun()
---@field snippetSupport? boolean

---@class Feature.Completion.Param
---@field checkpoint? async fun(): boolean
---@field interrupted? boolean
---@field onIncomplete? fun()
---@field argumentLiteral? boolean
---@field argumentDefaults? table<CompletionItem, integer>
---@field view? Completion.View
---@field context? LSP.CompletionContext
---@field snippetSupport boolean
---@field showParams boolean
---@field uri Uri
---@field offset integer
---@field realTextOffset integer
---@field sourceTextOffset integer
---@field textOffset integer
---@field scope Scope
---@field vm VM
---@field snapshot LuaParser.Ast
---@field document Document
---@field sources integer[] # 覆盖符号位置的快照节点，内层在前
---@field sourcesAtCursor integer[] # 覆盖原始光标位置的快照节点
---@field lineLeft string # 当前行起点到光标的文本
---@field scanner Feature.TextScanner
---@field privateEnvironment? boolean
---@field inComment boolean
---@field inLuaDoc boolean # 光标所在行是否为 LuaCats 文档注释行（以 `---` 开头）
---@field inString boolean

---@type Feature.Provider<Feature.Completion.Param>
local providers = ls.feature.helper.providers()
---@type Feature.Provider<Feature.Completion.Param>
local stableProviders = ls.feature.helper.providers()
---@type table<Feature.Completion.Param, table<CompletionItem, integer>>
local customOrders = setmetatable({}, { __mode = 'k' })

local identifier = require 'feature.identifier'
local keywords = identifier.keywords

---@param ch string
---@return boolean
local function isBlank(ch)
    return ch == ' ' or ch == '\t' or ch == '\n' or ch == '\r'
end

local isIdentChar = word.isIdentChar
local matchesWord = word.matchesWord

---@param name string
---@param version string
---@param unicodeName? boolean
---@return boolean
local function isBareFieldName(name, version, unicodeName)
    return identifier.valid(name, version, unicodeName) and (not unicodeName or utf8.len(name) ~= nil)
end

local quoteFieldName = fieldKey.quoted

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
---@param options? Feature.Completion.Options
---@return CompletionItem[]
function ls.feature.completion(uri, offset, options)
    local view = options?.view
    local snapshot, document, scope
    if view then
        document, scope = ls.scope.findDocument(uri)
        snapshot = view.snapshot
    else
        snapshot, document, scope = ls.feature.helper.awaitSnapshot(uri)
    end
    if not snapshot or not document or not scope then
        return {}
    end
    return ls.feature.helper.completionAt(document, snapshot, offset, options)
end

--- 从指定文档和语法快照生成编辑器与命令行共用的候选。
---@async
---@param document Document
---@param snapshot LuaParser.Ast
---@param offset integer
---@param options? Feature.Completion.Options
---@return CompletionItem[]
function ls.feature.helper.completionAt(document, snapshot, offset, options)
    if snapshot.binary then return {} end
    local view = options?.view
    local scope = assert(document.scope)
    local uri = document.file.uri
    local lines, configUri = ls.feature.helper.setting(scope, uri, 'Lua.completion.displayContext')
    local text = document.text
    -- 完整关键字的片段需要最新语法树来判断块是否闭合、函数是否为声明。
    if view and not view.trigger and options?.snippetSupport ~= false then
        local word = text:sub(view.start + 1, offset)
        if (word == 'then' or word == 'function')
        and scope.config:get(configUri, 'Lua.completion.keywordSnippet') ~= 'Disable' then
            return {}
        end
    end
    local zone <close> = ls.tracy and ls.tracy.zone('completion.candidates')
    local sourcesAtCursor = view and {} or ls.feature.helper.collectSources(snapshot, offset)
    local sourceTextOffset = view and offset or snapToSymbol(text, offset)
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
    local lineStart = offset
    while lineStart > 0 do
        local byte = text:byte(lineStart)
        if byte == 10 or byte == 13 then
            break
        end
        lineStart = lineStart - 1
    end
    local lineLeft = text:sub(lineStart + 1, offset)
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
    local comment = not view and inComment(snapshot, offset)
    if options?.context?.triggerCharacter == '/' and not inString and not comment
    and scope.config:get(configUri, 'Lua.completion.postfix') ~= '/' then
        return {}
    end
    ---@type Feature.Completion.Param
    local param = {
        uri = uri,
        offset = offset,
        context = options?.context,
        checkpoint = options?.checkpoint,
        onIncomplete = options?.onIncomplete,
        view = view,
        showParams = scope.config:get(configUri, 'Lua.completion.showParams'),
        snippetSupport = options?.snippetSupport ~= false,
        realTextOffset = offset,
        sourceTextOffset = sourceTextOffset,
        textOffset = offset,
        scope = scope,
        vm = scope.vm,
        snapshot = snapshot,
        document = document,
        sources = sources,
        sourcesAtCursor = sourcesAtCursor,
        lineLeft = lineLeft,
        scanner = New 'Feature.TextScanner' (text, offset),
        inComment = comment,
        inLuaDoc = lineLeft:match('^%s*%-%-%-') ~= nil,
        inString = inString,
    }
    local items = (view and stableProviders or providers).runner(param)
    if param.interrupted then return {} end
    if #items == 0 and not view then
        word.fallback(param, items)
    end
    if lines > 0 then
        for _, item in ipairs(items) do
            if item.metadata then item.metadata.contextLines = lines end
        end
    end
    if not options?.deferMetadata then
        for _, item in ipairs(items) do
            local info = item.metadata
            if info then
                metadata.resolve(scope, info, true, true)
                item.detail = info.detail
                item.documentation = info.documentation
                item.metadata = nil
            end
        end
    end
    local customOrder = customOrders[param] or param.argumentDefaults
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
    if items[1] and param.argumentDefaults?[items[1]] then
        items[1].preselect = true
    end
    return items
end

---@param callback async fun(param: Feature.Completion.Param, action: Feature.ProviderActions<CompletionItem>)
---@param priority integer?
---@return fun() disposable
function ls.feature.provider.completion(callback, priority)
    providers.queue:insert(callback, priority)
    return function ()
        providers.queue:remove(callback)
    end
end

ls.feature.provider.completion(function (param, action) ---@async
    local ast = param.snapshot
    local sources = param.sourcesAtCursor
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
    local source = ls.feature.sourceNode(ast, param.document.text, node)
    local items = callback(ls.feature.helper.customArgumentContext(param.scope, param.uri, ast.data[node], prefix, source))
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
---@param info Feature.Completion.Metadata
---@param param Feature.Completion.Param
---@param edit TextEdit
---@param kind? LSP.CompletionItemKind
---@param methodCall? boolean
local function pushCallSnippets(action, name, signatures, mode, info, param, edit, kind, methodCall)
    local showParams = param.showParams
    local labels = #signatures > 1 and mode ~= 'Replace' and {} or nil
    local snippets = #signatures > 1 and mode ~= 'Disable' and {} or nil
    for _, signature in ipairs(signatures) do
        local call = signature
        if methodCall ~= nil then
            call = ls.vm.signatureForCall(param.vm, signature, methodCall)
            kind = ls.vm.isMethodSignature(param.vm, signature) and ls.spec.CompletionItemKind.Method
                or ls.spec.CompletionItemKind.Function
        end
        local parameters = showParams and {} or nil
        local placeholders = mode ~= 'Disable' and {} or nil
        for index, entry in ipairs(call.parameters) do
            local parameter = entry.name or ('arg{}' % { index })
            if parameters then parameters[#parameters+1] = parameter end
            if placeholders then
                placeholders[#placeholders+1] = '${' .. index .. ':' .. parameter .. (entry.optional and '?' or '') .. '}'
            end
        end
        if call.variadic then
            if parameters then parameters[#parameters+1] = '...' end
            if placeholders then
                placeholders[#placeholders+1] = '${' .. (#placeholders + 1) .. ':...}'
            end
        end
        local label = parameters and name .. '(' .. table.concat(parameters, ', ') .. ')' or name
        if mode ~= 'Replace' and not labels?[label] then
            if labels then labels[label] = true end
            action.push {
                label = label,
                kind = kind or ls.spec.CompletionItemKind.Function,
                filterText = name,
                insertText = name,
                textEdit = edit,
                metadata = info,
            }
        end
        if placeholders then
            local snippet = name .. '(' .. table.concat(placeholders, ', ') .. ')'
            if not snippets?[snippet] then
                if snippets then snippets[snippet] = true end
                action.push {
                    label = label,
                    filterText = name,
                    kind = ls.spec.CompletionItemKind.Snippet,
                    insertText = snippet,
                    insertTextFormat = 2,
                    textEdit = { start = edit.start, finish = edit.finish, newText = snippet },
                    metadata = info,
                }
            end
        elseif not showParams then
            break
        end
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
    for _, node in ipairs(param.sourcesAtCursor) do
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

ls.feature.provider.completion(fieldKey.complete)
local completeArgument = require 'feature.completion.string'
ls.feature.provider.completion(completeArgument)
-- 连续输入只在实参起点复用旧调用，其他上下文由完整快照处理。
stableProviders.queue:insert(function (param, action) ---@async
    local view = param.view
    if not view or view.trigger then
        return
    end
    local text = param.document.text
    local prefix = text:sub(view.start + 1, view.finish)
    if ('function'):sub(1, #prefix) ~= prefix then
        return
    end
    local anchor = snapToSymbol(text, view.start)
    local delimiter = text:sub(anchor, anchor)
    if delimiter == '(' or delimiter == ',' then
        completeArgument(param, action, anchor)
    end
end)

--- 补全表构造式在当前位置可用的声明字段。
ls.feature.provider.completion(function (param, action) ---@async
    if param.inComment or param.inString then
        return
    end
    local tableNode
    local sources = param.sourcesAtCursor
    for _, source in ipairs(sources) do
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
        sources = beforeWord == param.sourceTextOffset and param.sources
               or ls.feature.helper.collectSources(param.snapshot, beforeWord)
        for _, source in ipairs(sources) do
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
    local ast = param.snapshot
    local names, optional, recordOnly = fieldKey.constructorChoices(param, sources, tableNode)
    if recordOnly then
        action.skip()
    else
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
    local unicodeName = param.scope.config:get(param.uri, 'Lua.runtime.unicodeName')
    for name in pairs(names) do
        if name:sub(1, #word) == word then
            local key = isBareFieldName(name, ast.version, unicodeName) and name
                     or '[' .. quoteFieldName(name) .. ']'
            action.push {
                label = optional[name] and name .. '?' or name,
                kind = ls.spec.CompletionItemKind.Property,
                textEdit = { start = start - 1, finish = finish, newText = key },
            }
        end
    end
end)

--- 只让能区分当前文本与语义位置的提供器读取稳定快照。
---@param callback async fun(param: Feature.Completion.Param, action: Feature.ProviderActions<CompletionItem>)
---@param priority? integer
local function stableProvider(callback, priority)
    providers.queue:insert(callback, priority)
    stableProviders.queue:insert(callback, priority)
end

stableProvider(require 'feature.completion.postfix', 25)

---@class Feature.Completion.Members
---@field receiver integer
---@field trigger string
---@field epoch integer
---@field names table<string, true>
---@field records table<string, VM.RecordField[]>
---@field numeric? table<number, true>

--- 同一输入序列只枚举一次成员。候选的前缀、编辑范围和可消费的详情按每次请求生成。
---@async
---@param param Feature.Completion.Param
---@param receiver integer
---@param trigger string
---@return table<string, true>, table<string, VM.RecordField[]>, table<number, true>?
local function members(param, receiver, trigger)
    local view = param.view
    local previous = view and view.members
    if previous and previous.receiver == receiver and previous.trigger == trigger
    and previous.epoch == param.vm.metaEpoch then
        return previous.names, previous.records, previous.numeric
    end
    local numeric = trigger == '.' and {} or nil
    local names, records = param.vm:getFieldCompletionList(param.uri, receiver, numeric)
    if view then
        view.members = {
            receiver = receiver,
            trigger = trigger,
            epoch = param.vm.metaEpoch,
            names = names,
            records = records,
            numeric = numeric,
        }
    end
    return names, records, numeric
end

ls.feature.provider.completion(function (param, action) ---@async
    local ast = param.snapshot
    if not ast.unpackings or param.inComment or param.inString then return end
    for _, node in ipairs(param.sourcesAtCursor) do
        local unpacking = ast.unpackings[node]
        if not unpacking or param.offset > unpacking.keyword then goto continue end
        local word, start = param.scanner:getWordBack()
        local finish = param.offset
        local used = {}
        local current
        for key in pairs(unpacking.fields) do
            local left, right = guide.getRange(ast, key)
            if left <= param.offset and param.offset <= right then
                current = key
                finish = right
            else
                used[ast.data[key]] = true
            end
        end
        if not current then
            local left = guide.getRange(ast, node)
            local prefix = param.document.text:sub(left + 1, start - 1)
            if word ~= '' or not (prefix:find(',%s*$') or prefix:find('^local%s+$')) then return end
        end
        local names, records = members(param, unpacking.source, 'in')
        local unicodeName = param.scope.config:get(param.uri, 'Lua.runtime.unicodeName')
        for name in pairs(names) do
            if not used[name] and name:sub(1, #word) == word and isBareFieldName(name, ast.version, unicodeName) then
                local info = metadata.getFieldCompletionMetadata(records[name], param.vm)
                info.memberName = name
                action.push {
                    label = name,
                    kind = ls.spec.CompletionItemKind.Field,
                    textEdit = { start = start - 1, finish = finish, newText = name },
                    metadata = info,
                }
            end
        end
        action.skip()
        break
        ::continue::
    end
end, 35)

--- 补全接收者字段和方法。
stableProvider(function (param, action) ---@async
    if param.inComment or param.inString then
        return
    end
    local trigger, objEnd, word = param.scanner:getFieldTriggerBack()
    if not trigger then
        return
    end
    do
        local receiverId = param.view?.receiverId
                        or metadata.receiver(param.document, param.snapshot, objEnd)
        if receiverId and param.view and not param.view.receiverId then
            local _, finish = guide.getRange(param.snapshot, receiverId)
            if finish ~= objEnd then
                return
            end
        end
        if receiverId then
            local names, records, numericKeys = members(param, receiverId, trigger)
            local finish = param.offset
            while isIdentChar(param.document.text:sub(finish + 1, finish + 1)) do
                finish = finish + 1
            end
            if numericKeys then
                local dot = param.document.text:find('%.', objEnd + 1)
                assert(dot)
                for key in pairs(numericKeys) do
                    local label = tostring(key)
                    if label:sub(1, #word) == word then
                        action.push {
                            label = label,
                            kind = ls.spec.CompletionItemKind.Field,
                            textEdit = { start = dot - 1, finish = finish, newText = '[' .. label .. ']' },
                        }
                    end
                end
            end
            local unicodeName = param.scope.config:get(param.uri, 'Lua.runtime.unicodeName')
            local mode = param.snippetSupport and param.scope.config:get(param.uri, 'Lua.completion.callSnippet') or 'Disable'
            local isFunctionWrite = param.vm:fieldCompletionPredicate(param.uri, receiverId)
            local root = ls.vm.fieldPathRoot(param.snapshot, receiverId)
            local global = root and param.snapshot.kind[root] == 'read'
                       and not param.vm:getGraph(param.uri)?.definitions[root]
            local prefix = trigger == ':' and '(method) ' or global and 'global ' or '(field) '
            local first, last = guide.getRange(param.snapshot, receiverId)
            local receiver = param.document.text:sub(first + 1, last)
            local path = prefix .. receiver .. '.'
            local writtenName, writtenFields = metadata.fieldWrite(param.vm, param.uri, param.snapshot, param.sourcesAtCursor, receiverId)
            for name in pairs(names) do
                if name:sub(1, #word) == word then
                    local bare = isBareFieldName(name, param.snapshot.version, unicodeName)
                    local quotedField = trigger == '.' and not bare
                    if trigger == ':' and not bare then
                        goto NEXT_COMPLETION_FIELD
                    end
                    local fields = name == writtenName and writtenFields or records[name]
                    local info, signatures = metadata.getFieldCompletionMetadata(fields, param.vm)
                    info.memberName = name
                    info.symbol = path .. name
                    local isFunction = not quotedField
                                   and (#signatures > 0
                                     or isFunctionWrite(name))
                    local declaredFunctionField = trigger == ':'
                                              and #signatures > 0
                                              and param.vm:getClassTypeDeclaration(param.uri, receiverId) ~= nil
                                              and not isFunctionWrite(name)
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
                            local preview = ls.vm.isSignature(field.value) and field.value?.completionWrite
                            if not preview and ls.vm.canCast(ls.vm.typeValue('function'), field.value) == false then
                                action.push {
                                    label = name,
                                    kind = ls.spec.CompletionItemKind.Field,
                                    textEdit = { start = param.offset - #word, finish = finish, newText = name },
                                    metadata = info,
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
                            filterText = ls.util.escapeInvalidUtf8(name),
                            kind = ls.spec.CompletionItemKind.Field,
                            textEdit = {
                                start = dot,
                                finish = finish,
                                newText = '[' .. quoted .. ']',
                            },
                            additionalTextEdits = {
                                { start = dot - 1, finish = dot, newText = '' },
                            },
                            metadata = info,
                        }
                    elseif declaredFunctionField then
                        action.push {
                            label = name,
                            kind = ls.spec.CompletionItemKind.Field,
                            textEdit = { start = param.offset - #word, finish = finish, newText = name },
                            metadata = info,
                        }
                    elseif #signatures > 0 then
                        ---@type TextEdit
                        local edit = { start = param.offset - #word, finish = finish, newText = name }
                        pushCallSnippets(action, name, signatures, mode, info, param, edit, nil, trigger == ':')
                    elseif isFunction then
                        if mode ~= 'Replace' then
                            action.push {
                                label = param.showParams and name .. '()' or name,
                                filterText = name,
                                kind = trigger == ':' and ls.spec.CompletionItemKind.Method
                                    or ls.spec.CompletionItemKind.Function,
                                insertText = name,
                                textEdit = {
                                    start = param.offset - #word,
                                    finish = finish,
                                    newText = name,
                                },
                                metadata = info,
                            }
                        end
                        if mode == 'Both' or mode == 'Replace' then
                            local snippet = name .. '()'
                            action.push {
                                label = param.showParams and snippet or name,
                                filterText = name,
                                kind = ls.spec.CompletionItemKind.Snippet,
                                insertText = snippet,
                                insertTextFormat = 2,
                                textEdit = {
                                    start = param.offset - #word,
                                    finish = finish,
                                    newText = snippet,
                                },
                                metadata = info,
                            }
                        end
                    elseif trigger == ':' and records[name] then
                        goto NEXT_COMPLETION_FIELD
                    else
                        action.push {
                            label = name,
                            kind = ls.spec.CompletionItemKind.Field,
                            textEdit = { start = param.offset - #word, finish = finish, newText = name },
                            metadata = info,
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
stableProvider(function (param, action) ---@async
    if param.inComment or param.inString or param.scanner:getFieldTriggerBack() then
        return
    end
    local start, finish = param.offset, param.offset
    if param.view then
        start, finish = param.view.start, param.view.finish
    else
        local nodeId = param.document:findSnapshotNode(param.offset, 'read')
        if nodeId then
            start, finish = guide.getRange(param.snapshot, nodeId)
        end
    end
    local prefix = param.document.text:sub(start + 1, param.offset)
    local locals, localStatements = param.vm:getVisibleLocals(param.uri, param.view?.anchor or param.offset)
    for name, declaration in pairs(locals) do
        if matchesWord(name, prefix) then
            local info, signatures = metadata.localInfo(param.vm, param.uri, name, declaration, localStatements[name])
            if signatures then
                local mode = param.snippetSupport and param.scope.config:get(param.uri, 'Lua.completion.callSnippet') or 'Disable'
                ---@type TextEdit
                local edit = { start = start, finish = finish, newText = name }
                local kind = mode == 'Disable' and ls.spec.CompletionItemKind.Variable or nil
                pushCallSnippets(action, name, signatures, mode, info, param, edit, kind)
            else
                action.push {
                    label = name,
                    kind = 6,
                    textEdit = { start = start, finish = finish, newText = name },
                    metadata = info,
                }
            end
        end
    end
end)

stableProvider(function (param, action) ---@async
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
    local locals, shadowed, environment = metadata.globalLocals(
        param.document, param.snapshot, start - 1, param.offset, param.view?.anchor
    )
    local version = param.snapshot.version
    local unicodeName = param.scope.config:get(param.uri, 'Lua.runtime.unicodeName')
    if not locals then
        param.privateEnvironment = true
        if not environment or not shadowed then return end
        local records = {}
        local names = ls.vm.getTypeFieldCompletionNames(param.vm, environment, param.uri, records)
        local mode = param.snippetSupport and param.scope.config:get(param.uri, 'Lua.completion.callSnippet') or 'Disable'
        for name in pairs(names) do
            if not shadowed[name] and matchesWord(name, word) and isBareFieldName(name, version, unicodeName) then
                local info, signatures = metadata.getFieldCompletionMetadata(records[name], param.vm)
                info.memberName = name
                info.symbol = '(field) _ENV.' .. name
                ---@type TextEdit
                local edit = { start = start - 1, finish = finish, newText = name }
                if #signatures > 0 then
                    pushCallSnippets(action, name, signatures, mode, info, param, edit)
                else
                    action.push { label = name, kind = ls.spec.CompletionItemKind.Field, textEdit = edit, metadata = info }
                end
            end
        end
        return
    end
    if param.onIncomplete and param.argumentLiteral and word == '' and finish == param.offset then
        param.onIncomplete()
        return
    end
    local names = param.vm:getGlobalCompletionNames()
    if word ~= '' then
        local fields = param.vm:getSharedEnvironmentFieldCompletionNames(param.uri, start - 1, word, function (name)
            return not isBareFieldName(name, version, unicodeName)
        end)
        for name in pairs(fields) do
            names[name] = true
        end
    end
    local mode = param.snippetSupport and param.scope.config:get(param.uri, 'Lua.completion.callSnippet') or 'Disable'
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
                        filterText = ls.util.escapeInvalidUtf8(name),
                        kind = ls.spec.CompletionItemKind.Field,
                        textEdit = { start = start - 1, finish = finish, newText = environmentName .. '[' .. quoted .. ']' },
                    }
                end
                goto NEXT_GLOBAL
            end
            if param.checkpoint and not param.checkpoint() then
                param.interrupted = true
                action.skip()
                return
            end
            local candidates = param.vm:getGlobalCompletionInfo(param.uri, param.offset, name)
            if #candidates == 0 then goto NEXT_GLOBAL end
            local info = metadata.getGlobalCompletionMetadata(candidates, name)
            local hasNonFunction = false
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
                elseif value and ls.vm.isSignature(value) then
                    if not seen[value] then
                        seen[value] = true
                        signatures[#signatures+1] = value
                    end
                else
                    hasNonFunction = true
                end
            end
            ---@type TextEdit
            local edit = { start = start - 1, finish = finish, newText = name }
            local showField = #signatures == 0
                           or mode == 'Replace' and hasNonFunction
                           or mode ~= 'Replace' and param.showParams
            if showField and not action.hasLabel(name) then
                action.push {
                    label = name,
                    kind = ls.spec.CompletionItemKind.Field,
                    textEdit = edit,
                    metadata = info,
                }
            end
            if #signatures > 0 then
                pushCallSnippets(action, name, signatures, mode, info, param, edit)
            end
        end
        ::NEXT_GLOBAL::
    end
end)

stableProvider(function (param, action)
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
    local mode = param.snippetSupport and param.scope.config:get(param.uri, 'Lua.completion.keywordSnippet') or 'Disable'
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
