local guide = require 'parser.guide'
local signatureOverload = require 'vm.signature-overload'
local assignment = require 'feature.diagnostic.assignment'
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

---@param ch string
---@return boolean
local function isIdentChar(ch)
    return ch == '_'
        or (ch >= 'a' and ch <= 'z')
        or (ch >= 'A' and ch <= 'Z')
        or (ch >= '0' and ch <= '9')
end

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

---@param name string
---@param prefix string
---@return boolean
local function matchesWord(name, prefix)
    name = name:lower()
    prefix = prefix:lower()
    if prefix == '' or name:sub(1, #prefix) == prefix then
        return true
    end
    local index = 1
    for i = 1, #prefix do
        local char = prefix:sub(i, i)
        local found = name:find(char, index, true)
        if not found then
            return false
        end
        index = found + 1
    end
    return true
end

---@param gap string
---@return boolean
local function isAdjacentCommentGap(gap)
    return gap:gsub('\r\n', '\n'):match('^[ \t]*\n[ \t]*$') ~= nil
end

---@param gap string
---@return boolean
local function isCommentBeforeFunction(gap)
    gap = gap:gsub('\r\n', '\n')
    return gap:match('^[ \t]*\n[ \t]*function[ \t]+$') ~= nil
end

---@param ast LuaParser.Ast
---@param document Document
---@param node integer
---@return string?
local function getRawCommentBlock(ast, document, node)
    local nodeStart = guide.getRange(ast, node)
    local comments = ast.comments
    local low, high = 1, #comments + 1
    while low < high do
        local middle = (low + high) // 2
        local commentStart = guide.getRange(ast, comments[middle])
        if commentStart <= nodeStart then
            low = middle + 1
        else
            high = middle
        end
    end
    local lastIndex = low - 1
    if lastIndex == 0 then
        return nil
    end
    local _, lastFinish = guide.getRange(ast, comments[lastIndex])
    if lastFinish <= nodeStart then
        local gap = document.text:sub(lastFinish + 1, nodeStart)
        if not isAdjacentCommentGap(gap) and not isCommentBeforeFunction(gap) then
            return nil
        end
    end
    local firstIndex = lastIndex
    while firstIndex > 1 do
        local currentStart = guide.getRange(ast, comments[firstIndex])
        local _, previousFinish = guide.getRange(ast, comments[firstIndex - 1])
        if not isAdjacentCommentGap(document.text:sub(previousFinish + 1, currentStart)) then
            break
        end
        firstIndex = firstIndex - 1
    end
    local commentStart = guide.getRange(ast, comments[firstIndex])
    local _, commentFinish = guide.getRange(ast, comments[lastIndex])
    return document.text:sub(commentStart + 1, commentFinish)
end

---@param sources VM.Declarations
---@param uri Uri
---@param node integer
local function addCompletionSource(sources, uri, node)
    local nodes = sources[uri]
    if not nodes then
        nodes = {}
        sources[uri] = nodes
    end
    nodes[#nodes+1] = node
end

---@param scope Scope
---@param values VM.Value[]
---@param sources VM.Declarations
---@return string? detail
---@return string? documentation
local function getCompletionMetadata(scope, values, sources)
    local detailSet = {}
    for _, value in ipairs(values) do
        if ls.vm.isOverloadSet(value) then
            ---@cast value VM.OverloadSet
            for _, signature in ipairs(value.signatures) do
                detailSet[ls.vm.viewSignature(signature)] = true
            end
        elseif ls.vm.isSignature(value) then
            ---@cast value VM.Signature
            detailSet[ls.vm.viewSignature(value)] = true
        else
            detailSet[ls.vm.viewValue(value)] = true
        end
    end
    local details = {}
    for detail in pairs(detailSet) do
        details[#details+1] = detail
    end
    table.sort(details)

    local documentationSet = {}
    for uri, nodes in pairs(sources) do
        local ast = scope.vm.files[uri]
        local document = ls.scope.findDocument(uri)
        if ast and document then
            for _, node in ipairs(nodes) do
                local comment = getRawCommentBlock(ast, document, node)
                if comment then
                    documentationSet[comment] = true
                end
            end
        end
    end
    local documentation = {}
    for comment in pairs(documentationSet) do
        documentation[#documentation+1] = comment
    end
    table.sort(documentation)
    return #details > 0 and table.concat(details, ' | ') or nil,
        #documentation > 0 and table.concat(documentation, '\n\n') or nil
end

---@param scope Scope
---@param fields VM.RecordField[]?
---@return string? detail
---@return string? documentation
local function getFieldCompletionMetadata(scope, fields)
    local values = {}
    local sources = {}
    for _, field in ipairs(fields or {}) do
        if field.value ~= nil then
            values[#values+1] = field.value
        end
        for uri, nodes in pairs(field.sources or {}) do
            for _, node in ipairs(nodes) do
                addCompletionSource(sources, uri, node)
            end
        end
    end
    return getCompletionMetadata(scope, values, sources)
end

---@param scope Scope
---@param candidates { uri: Uri, node: integer, value?: VM.Value }[]
---@return string? detail
---@return string? documentation
local function getGlobalCompletionMetadata(scope, candidates)
    local values = {}
    local sources = {}
    for _, candidate in ipairs(candidates) do
        if candidate.value ~= nil then
            values[#values+1] = candidate.value
        end
        addCompletionSource(sources, candidate.uri, candidate.node)
    end
    return getCompletionMetadata(scope, values, sources)
end

---@param scope Scope
---@param uri Uri
---@param sourceStatement integer
---@param values VM.Value[]
---@return string? detail
---@return string? documentation
local function getLocalCompletionMetadata(scope, uri, sourceStatement, values)
    local sources = {}
    addCompletionSource(sources, uri, sourceStatement)
    local seen = {}
    ---@param value VM.Value
    local function collectTypeSources(value)
        if type(value) ~= 'table' or seen[value] then
            return
        end
        seen[value] = true
        local union = ls.vm.asUnion(value)
        if union then
            for _, member in union:each() do
                collectTypeSources(member)
            end
            return
        end
        local abstract = ls.vm.asType(value)
        if not abstract then
            return
        end
        for _, source in ipairs(abstract.classes or {}) do
            addCompletionSource(sources, source.uri, source.node)
        end
        for _, source in ipairs(abstract.aliases or {}) do
            addCompletionSource(sources, source.uri, source.node)
        end
        for sourceUri, nodes in pairs(abstract.typeSources or {}) do
            for _, node in ipairs(nodes) do
                addCompletionSource(sources, sourceUri, node)
            end
        end
    end
    for _, value in ipairs(values) do
        collectTypeSources(value)
    end
    return getCompletionMetadata(scope, values, sources)
end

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
        local parameter = signature.parameters[argumentIndex]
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
    local node, callback = ls.feature.helper.customArgument(scope, uri, snapshot, sourcesAtCursor, offset, 'completion')
    if node and callback then
        local start, finish, prefix, quote = ls.feature.helper.moduleNamePrefix(snapshot, node, text, offset)
        if start and finish and prefix then
            local items = callback(ls.feature.helper.customArgumentContext(scope, uri, snapshot.data[node], prefix))
            if items then
                for _, item in ipairs(items) do
                    local replacement = item.label
                    if quote then
                        replacement = replacement:gsub('\\', '\\\\'):gsub(quote, '\\' .. quote)
                    end
                    item.textEdit = { start = start, finish = finish, newText = replacement }
                end
                return items
            end
        end
    end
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
    table.sort(items, function (left, right)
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

ls.feature.provider.completion(function (param, action)
    if not param.inComment or param.inLuaDoc then
        return
    end
    local line = param.document.text:sub(1, param.offset):match('[^\r\n]*$') or ''
    local prefix = line:match('^%s*%-%-([#%a]*)$')
    if not prefix then
        return
    end
    local lineComment
    for _, source in ipairs(param.sources) do
        if param.snapshot.kind[source] == 'comment' and param.snapshot.data[source] == 'line' then
            lineComment = true
            break
        end
    end
    if not lineComment then
        return
    end
    local finish = param.offset
    while param.document.text:sub(finish + 1, finish + 1):match('[#%a]') do
        finish = finish + 1
    end
    for _, marker in ipairs { '#region', '#endregion' } do
        if marker:sub(1, #prefix) == prefix then
            action.push {
                label = marker,
                kind = ls.spec.CompletionItemKind.Snippet,
                textEdit = { start = param.offset - #prefix, finish = finish, newText = marker },
            }
        end
    end
end)

ls.feature.provider.completion(function (param, action)
    if not param.inLuaDoc then
        return
    end
    local line = param.document.text:sub(1, param.offset):match('[^\r\n]*$') or ''
    local prefix = line:match('^%s*%-%-%-@([%a%-]*)$')
    if not prefix then
        return
    end
    local finish = param.offset
    while param.document.text:sub(finish + 1, finish + 1):match('[%a%-]') do
        finish = finish + 1
    end
    local tags = {
        'alias', 'as', 'async', 'cast', 'class', 'deprecated', 'diagnostic',
        'enum', 'field', 'generic', 'meta', 'module', 'nodiscard', 'noreturn',
        'overload', 'param', 'return', 'see', 'type', 'vararg', 'version',
    }
    for _, tag in ipairs(tags) do
        if tag:sub(1, #prefix) == prefix then
            action.push {
                label = tag,
                kind = ls.spec.CompletionItemKind.Event,
                textEdit = {
                    start = param.offset - #prefix,
                    finish = finish,
                    newText = tag,
                },
            }
        end
    end
end)

--- 补全 LuaDoc 中的类名和别名。
ls.feature.provider.completion(function (param, action)
    if not param.inLuaDoc then
        return
    end
    local line = param.document.text:sub(1, param.offset):match('[^\r\n]*$') or ''
    local owner, expression = line:match('^%s*%-%-%-@class%s+([%w_%.]+)%s*:%s*(.*)$')
    local seeExpression = line:match('^%s*%-%-%-@see%s+([%w_%.]*)$')
    if not expression then
        expression = line:match('^%s*%-%-%-@type%s+(.*)$')
                  or line:match('^%s*%-%-%-@param%s+[%w_%.]+%??%s+(.*)$')
                  or seeExpression
    end
    local lastSegment = expression and (expression:match('([^|,<>]*)$') or expression)
    local prefix = lastSegment and not expression:find('#', 1, true)
               and not lastSegment:find('[\'"`]') and lastSegment:match('([%w_%.]*)$')
    if not prefix then
        return
    end
    local finish = param.offset
    while isIdentChar(param.document.text:sub(finish + 1, finish + 1)) do
        finish = finish + 1
    end
    local typeNames = param.vm:getTypeCompletionNames(param.uri)
    for name in pairs(typeNames) do
        if name ~= owner and name:sub(1, #prefix) == prefix then
            action.push {
                label = name,
                kind = ls.spec.CompletionItemKind.Class,
                textEdit = { start = param.offset - #prefix, finish = finish, newText = name },
            }
        end
    end
    if seeExpression then
        local typeName, fieldPrefix = seeExpression:match('^(.*)%.([%w_]*)$')
        if typeName and typeNames[typeName] then
            local value, complete = ls.vm.evaluateNamedType(param.vm, param.uri, typeName)
            if complete then
                for name in pairs(ls.vm.getTypeFieldCompletionNames(param.vm, value, param.uri)) do
                    if name:sub(1, #fieldPrefix) == fieldPrefix then
                        action.push {
                            label = name,
                            kind = ls.spec.CompletionItemKind.Field,
                            textEdit = {
                                start = param.offset - #fieldPrefix,
                                finish = finish,
                                newText = name,
                            },
                        }
                    end
                end
            end
        end
    end
end)

--- 补全 cast 注解的变量与字段目标。
ls.feature.provider.completion(function (param, action)
    if not param.inLuaDoc then
        return
    end
    local line = param.document.text:sub(1, param.offset):match('[^\r\n]*$') or ''
    local indexedReceiver, indexedPrefix = line:match("^%s*%-%-%-@cast%s+(.+)%[['\"]([%w_]*)$")
    if indexedReceiver then
        local receiverOffset = param.offset - #indexedPrefix - 3
        local receiverId
        for node, kind in ipairs(param.snapshot.kind) do
            if kind == 'read' or kind == 'field' or kind == 'index' then
                local _, nodeFinish = guide.getRange(param.snapshot, node)
                if nodeFinish == receiverOffset + 1 then
                    receiverId = node
                end
            end
        end
        local finish = param.offset
        while isIdentChar(param.document.text:sub(finish + 1, finish + 1)) do
            finish = finish + 1
        end
        if receiverId then
            local names, records = param.vm:getFieldCompletionNames(param.uri, receiverId)
            for name in pairs(names) do
                if name:sub(1, #indexedPrefix) == indexedPrefix then
                    local detail, documentation = getFieldCompletionMetadata(param.scope, records[name])
                    action.push {
                        label = name,
                        kind = ls.spec.CompletionItemKind.Field,
                        textEdit = { start = param.offset - #indexedPrefix, finish = finish, newText = name },
                        detail = detail,
                        documentation = documentation,
                    }
                end
            end
        end
        return
    end
    local target = line:match('^%s*%-%-%-@cast%s+(.-)$')
    if not target then
        return
    end
    local finish = param.offset
    while isIdentChar(param.document.text:sub(finish + 1, finish + 1)) do
        finish = finish + 1
    end
    local receiver, prefix = target:match('^(.*)%.([%w_]*)$')
    if receiver then
        local receiverOffset = param.offset - #prefix - 1
        local receiverId = param.document:findSnapshotNode(receiverOffset, 'field')
                        or param.document:findSnapshotNode(receiverOffset, 'index')
                        or param.document:findSnapshotNode(receiverOffset, 'read')
        if receiverId then
            local names, records = param.vm:getFieldCompletionNames(param.uri, receiverId)
            for name in pairs(names) do
                if name:sub(1, #prefix) == prefix then
                    local detail, documentation = getFieldCompletionMetadata(param.scope, records[name])
                    action.push {
                        label = name,
                        kind = ls.spec.CompletionItemKind.Field,
                        textEdit = { start = param.offset - #prefix, finish = finish, newText = name },
                        detail = detail,
                        documentation = documentation,
                    }
                end
            end
        end
        return
    end
    local locals = param.vm:getVisibleLocals(param.uri, param.offset)
    for name in pairs(locals) do
        if matchesWord(name, target) then
            action.push {
                label = name,
                kind = ls.spec.CompletionItemKind.Variable,
                textEdit = { start = param.offset - #target, finish = finish, newText = name },
            }
        end
    end
    local globalNames
    if locals._ENV then
        local value, complete = param.vm:evaluateDeclaration(param.uri, locals._ENV)
        globalNames = {}
        if complete and type(value) == 'table' and getmetatable(value) == nil then
            for name in pairs(value) do
                if type(name) == 'string' then
                    globalNames[name] = true
                end
            end
        end
        if complete then
            for name in pairs(ls.vm.getTypeFieldCompletionNames(param.vm, value, param.uri)) do
                globalNames[name] = true
            end
            local graph = param.vm:getGraph(param.uri)
            for _, write in ipairs(graph?.fieldWrites or {}) do
                if param.snapshot.kind[write.target] == 'read'
                and graph?.environmentBindings[write.target] == locals._ENV
                and write.finish <= param.offset then
                    local environment = graph?.environments[write.target]
                    if type(environment) == 'number' then
                        local writtenBase, resolved = param.vm:evaluate(param.uri, environment)
                        if resolved and rawequal(writtenBase, value) then
                            globalNames[param.snapshot.data[write.target]] = true
                        end
                    end
                end
            end
        end
    else
        globalNames = param.vm:getGlobalCompletionNames()
    end
    for name in pairs(globalNames) do
        if not locals[name] and matchesWord(name, target) then
            local candidates = param.vm:getGlobalCompletionInfo(param.uri, param.offset, name)
            local detail, documentation = getGlobalCompletionMetadata(param.scope, candidates)
            action.push {
                label = name,
                kind = ls.spec.CompletionItemKind.Variable,
                textEdit = { start = param.offset - #target, finish = finish, newText = name },
                detail = detail,
                documentation = documentation,
            }
        end
    end
end)

--- 补全 LuaDoc 参数名。
ls.feature.provider.completion(function (param, action)
    if not param.inLuaDoc then
        return
    end
    local line = param.document.text:sub(1, param.offset):match('[^\r\n]*$') or ''
    local prefix = line:match('^%s*%-%-%-@param%s+([%w_%.]*)$')
    if not prefix then
        return
    end
    local annotation
    for node, kind in ipairs(param.snapshot.kind) do
        if kind == 'cat-param' then
            local start, finish = guide.getRange(param.snapshot, node)
            if start <= param.offset and finish <= param.offset
            and param.document.text:sub(finish + 1, param.offset):match('^%s*$') then
                annotation = node
            elseif start <= param.offset and param.offset <= finish then
                annotation = node
            end
        end
    end
    if not annotation then
        return
    end
    local finish = param.offset
    while isIdentChar(param.document.text:sub(finish + 1, finish + 1)) do
        finish = finish + 1
    end
    local names, hasSelf = param.vm:getAnnotationParameterNames(param.uri, annotation)
    if hasSelf and ('self'):sub(1, #prefix) == prefix then
        action.push {
            label = 'self',
            kind = ls.spec.CompletionItemKind.Interface,
            textEdit = { start = param.offset - #prefix, finish = finish, newText = 'self' },
        }
    end
    if prefix == '' and #names > 0 then
        local lines = {}
        for index, name in ipairs(names) do
            lines[index] = name .. ' ${' .. index .. ':any}'
            if index > 1 then
                lines[index] = '---@param ' .. lines[index]
            end
        end
        action.push {
            label = table.concat(names, ', '),
            kind = ls.spec.CompletionItemKind.Snippet,
            insertText = table.concat(lines, '\n'),
            insertTextFormat = 2,
        }
    end
    for _, name in ipairs(names) do
        if name:sub(1, #prefix) == prefix then
            action.push {
                label = name,
                kind = ls.spec.CompletionItemKind.Interface,
                textEdit = { start = param.offset - #prefix, finish = finish, newText = name },
            }
        end
    end
end)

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

--- 按上下文声明类型补全字符串枚举。
ls.feature.provider.completion(function (param, action)
    if param.inComment then
        return
    end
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
    local function collect(value, fromFieldOverload, documentationByValue)
        local expanded, resolved = ls.vm.expandAliases(value)
        if not resolved then
            return
        end
        local union = ls.vm.asUnion(expanded)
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
            if escaped:sub(1, #prefix) ~= prefix then
                return
            end
            seen[expanded] = true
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
    local sources = stringNode and param.sources or ls.feature.helper.collectSources(ast, param.sourceTextOffset)
    local function targetValue(target)
        local graph = param.vm:getGraph(param.uri)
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
    local function collectTarget(target)
        local value, complete = targetValue(target)
        if complete then
            collect(value)
        end
    end
    local tableSources = stringNode and sources or ls.feature.helper.collectSources(ast, param.offset)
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
                local value, complete = param.vm:evaluate(param.uri, left)
                if complete then
                    collect(value)
                end
                return
            end
            if stringNode and left == stringNode and right then
                local value, complete = param.vm:evaluate(param.uri, right)
                if complete then
                    collect(value)
                end
                return
            end
        elseif ast.kind[source] == 'assign' or ast.kind[source] == 'local' then
            local targets, values = assignment.split(ast, source)
            if not stringNode and #values < #targets then
                local _, sourceFinish = guide.getRange(ast, source)
                local gap = param.document.text:sub(sourceFinish + 1, param.offset)
                local before = param.document.text:sub(1, param.offset):match('[^\r\n]*$') or ''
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
    for _, call in ipairs(sources) do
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
                if not stringNode and argumentFinish <= param.offset then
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
                local before = param.document.text:sub(calleeFinish + 1, param.offset)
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
end)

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

--- 内置可见局部补全。
ls.feature.provider.completion(function (param, action)
    if param.inComment or param.inString then
        return
    end
    local trigger, objEnd, word = param.scanner:getFieldTriggerBack()
    if trigger then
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
                    local detail, documentation = getFieldCompletionMetadata(param.scope, records[name])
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
                local detail, documentation = getLocalCompletionMetadata(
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
            local detail, documentation = getGlobalCompletionMetadata(param.scope, candidates)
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
