local guide = require 'parser.guide'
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
    local lineLeft = text:sub(1, offset):match('[^\r\n]*$') or ''
    local inString = false
    for _, nodeId in ipairs(sources) do
        if snapshot.kind[nodeId] == 'string' then
            inString = true
            break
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

--- 内置可见局部补全。
ls.feature.provider.completion(function (param, action)
    if param.inComment then
        return
    end
    local trigger, objEnd, word = param.scanner:getFieldTriggerBack()
    if trigger then
        local receiverId
        for delta = 0, 2 do
            local receiverOffset = objEnd - 1 - delta
            receiverId = param.document:findSnapshotNode(receiverOffset, 'read')
                      or param.document:findSnapshotNode(receiverOffset, 'field')
                      or param.document:findSnapshotNode(receiverOffset, 'method')
                      or param.document:findSnapshotNode(receiverOffset, 'safe-field')
                      or param.document:findSnapshotNode(receiverOffset, 'safe-method')
            if receiverId then
                break
            end
        end
        if receiverId then
            for name in pairs(param.vm:getFieldCompletionNames(param.uri, receiverId)) do
                if name:sub(1, #word) == word then
                    if trigger == '.' and name:find('.', 1, true) then
                        local dot = param.document.text:find('%.', objEnd + 1)
                        assert(dot)
                        local finish = param.offset
                        while isIdentChar(param.document.text:sub(finish + 1, finish + 1)) do
                            finish = finish + 1
                        end
                        local quoted = "'" .. name:gsub("[%c\\']", function (char)
                            if char == '\\' or char == "'" then
                                return '\\' .. char
                            end
                            return '\\{%03d}' % { char:byte() }
                        end) .. "'"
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
                        }
                    elseif param.vm:isFieldCompletionFunction(param.uri, receiverId, name) then
                        action.push {
                            label = name .. '()',
                            kind = trigger == ':' and ls.spec.CompletionItemKind.Method
                                or ls.spec.CompletionItemKind.Function,
                            textEdit = {
                                start = param.sourceTextOffset,
                                finish = param.offset,
                                newText = name,
                            },
                        }
                    else
                        action.push {
                            label = name,
                            kind = ls.spec.CompletionItemKind.Field,
                        }
                    end
                end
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
    for name in pairs(param.vm:getVisibleLocals(param.uri, param.offset)) do
        if matchesWord(name, prefix) then
            action.push {
                label = name,
                kind = 6,
                textEdit = { start = start, finish = finish, newText = name },
            }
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
    local word, start = param.scanner:getWordBack()
    if word == '' then
        return
    end
    local locals = param.vm:getVisibleLocals(param.uri, param.offset)
    for name in pairs(param.vm:getGlobalCompletionNames()) do
        if not locals[name] and matchesWord(name, word)
        and param.vm:isGlobalCompletionFunction(param.uri, param.offset, name) then
            action.push {
                label = name .. '()',
                kind = ls.spec.CompletionItemKind.Function,
                textEdit = {
                    start = start - 1,
                    finish = param.offset,
                    newText = name,
                },
            }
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
    local word = param.scanner:getWordBack()
    if word == '' then
        return
    end
    local keywords = {
        'and', 'break', 'do', 'else', 'elseif', 'end', 'false', 'for',
        'function', 'goto', 'if', 'in', 'local', 'nil', 'not', 'or',
        'repeat', 'return', 'then', 'true', 'until', 'while',
    }
    for _, keyword in ipairs(keywords) do
        if keyword:sub(1, #word) == word then
            action.push {
                label = keyword,
                kind = ls.spec.CompletionItemKind.Keyword,
            }
        end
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
