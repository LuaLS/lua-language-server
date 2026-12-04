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
    local node = ls.feature.helper.moduleNameArgument(scope, uri, snapshot, sourcesAtCursor, offset)
    if node then
        local start, finish, prefix, quote = ls.feature.helper.moduleNamePrefix(snapshot, node, text, offset)
        if start and finish and prefix then
            local items = {}
            for _, item in ipairs(scope:searchFilesByPartial(prefix, uri)) do
                local replacement = item.name
                if quote then
                    replacement = replacement:gsub('\\', '\\\\'):gsub(quote, '\\' .. quote)
                end
                items[#items+1] = {
                    label = item.name,
                    kind = ls.spec.CompletionItemKind.Module,
                    detail = scope:getRelativePath(item.uri) or item.uri,
                    documentation = {
                        kind = 'markdown',
                        value = ls.feature.helper.moduleNameDescription(scope, item.uri, item.searcher),
                    },
                    textEdit = { start = start, finish = finish, newText = replacement },
                }
            end
            return items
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
        local receiverOffset = objEnd - 1
        local receiverId = param.document:findSnapshotNode(receiverOffset, 'read')
                        or param.document:findSnapshotNode(receiverOffset, 'field')
                        or param.document:findSnapshotNode(receiverOffset, 'method')
                        or param.document:findSnapshotNode(receiverOffset, 'safe-field')
                        or param.document:findSnapshotNode(receiverOffset, 'safe-method')
        if receiverId then
            for name in pairs(param.vm:getFieldCompletionNames(param.uri, receiverId)) do
                if name:sub(1, #word) == word then
                    action.push {
                        label = name,
                        kind = 5,
                    }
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
        if name:sub(1, #prefix) == prefix then
            action.push {
                label = name,
                kind = 6,
                textEdit = { start = start, finish = finish, newText = name },
            }
        end
    end
end)
