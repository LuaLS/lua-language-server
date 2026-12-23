local metadata = require 'feature.completion.metadata'
local view = require 'scope.completion-view'

local M = {}
local serial = 0
local limit = 4
---@type table<LanguageServer, table<integer, Completion.Batch>>
local batches = ls.util.weakKTable()

---@param batch Completion.Batch
---@return boolean
local function sameSession(batch)
    return ls.scope.findDocument(batch.uri) == batch.document
       and batch.document.file.clientSession == batch.session
       and batch.scope.configRevision == batch.configRevision
end

---@param batch Completion.Batch
---@param stable Completion.View
---@return boolean
local function sameWord(batch, stable)
    if batch.start then
        return batch.start == stable.start
    end
    return batch.offset == stable.anchor and batch.offset >= stable.start
end

---@param batch Completion.Batch
---@return boolean
local function matchesSnapshot(batch)
    local document = batch.document
    if batch.scope.vm.generation ~= batch.generation then
        return false
    end
    if document.version == batch.version and document.file.clientVersion == batch.clientVersion then
        return true
    end
    local stable = view.current(document)
    if not stable or stable.version ~= batch.baseVersion
    or stable.replacedEnd and not stable.receiverId then
        return false
    end
    return sameWord(batch, stable)
end

---@param batch Completion.Batch
---@return boolean
local function keepAfterEdit(batch)
    if not sameSession(batch) then return false end
    local stable = view.current(batch.document)
    if stable and not stable.trigger and sameWord(batch, stable) then
        if stable.start == stable.finish then return false end
        batch.start = stable.start
        batch.wordEnd = stable.finish
        return true
    end
    return matchesSnapshot(batch)
end

-- 同一 URI 关闭再打开时，版本号和内容都可能与上一会话相同。
local function invalidate(uri, keepCurrent)
    for _, recent in pairs(batches) do
        for i = #recent, 1, -1 do
            if recent[i].uri == uri and not (keepCurrent and keepAfterEdit(recent[i])) then
                table.remove(recent, i)
            end
        end
    end
end

ls.file.onDidChange:on(function (uri)
    invalidate(uri, true)
end)
ls.file.onDidRemove:on(invalidate)

---@class Completion.Batch
---@field uri Uri
---@field id integer
---@field document Document
---@field scope Scope
---@field version integer
---@field offset integer
---@field session integer
---@field baseVersion integer
---@field start? integer
---@field wordEnd? integer
---@field refresh? Feature.Completion.Refresh
---@field clientVersion? integer
---@field generation integer
---@field configRevision integer
---@field entries table<integer, { label: string, info: Feature.Completion.Metadata }>
---@field detail boolean
---@field documentation boolean
---@field markdown boolean
---@field labelDetails boolean

---@param server LanguageServer
---@param document Document
---@param scope Scope
---@param offset integer
---@return Completion.Batch
function M.begin(server, document, scope, offset)
    local item = server.client.capabilities.textDocument?.completion?.completionItem
    local properties = item?.resolveSupport?.properties or {}
    local detail = ls.util.arrayHas(properties, 'detail')
    local documentation = ls.util.arrayHas(properties, 'documentation')
    local stable = view.current(document)
    serial = serial + 1
    ---@type Completion.Batch
    local batch = {
        id = serial,
        uri = document.file.uri,
        document = document,
        scope = scope,
        version = document.version,
        baseVersion = stable?.version or document.version,
        start = stable?.start,
        wordEnd = stable and not stable.trigger and stable.finish == offset and offset or nil,
        offset = offset,
        session = document.file.clientSession,
        clientVersion = document.file.clientVersion,
        generation = scope.vm.generation,
        configRevision = scope.configRevision,
        entries = {},
        detail = detail,
        documentation = documentation,
        markdown = item?.documentationFormat?[1] == 'markdown',
        labelDetails = item?.labelDetailsSupport == true,
    }
    if detail or documentation then
        local recent = batches[server] or {}
        batches[server] = recent
        table.insert(recent, 1, batch)
        recent[limit + 1] = nil
    end
    return batch
end

---@param batch Completion.Batch
---@param item LSP.CompletionItem
local function formatDocumentation(batch, item)
    local text = item.documentation
    if batch.markdown and type(text) == 'string' then
        ---@cast text string
        item.documentation = { kind = 'markdown', value = text }
    end
end

--- 保留 provider 自带的 data。编辑、排序和插入内容在首次响应中确定。
---@async
---@param batch Completion.Batch
---@param item LSP.CompletionItem
---@param index integer
---@param info? Feature.Completion.Metadata
function M.prepare(batch, item, index, info)
    if info then
        if batch.labelDetails and not item.labelDetails then
            local description = metadata.labelDescription(info)
            if description then item.labelDetails = { description = description } end
        end
        if batch.markdown and info.symbol and #info.values > 0 then
            info.preview = metadata.previewValue(info)
        end
        local detail = item.data == nil and batch.detail and #info.values > 0
        local documentation = item.data == nil and batch.documentation and (info.preview ~= nil or next(info.sources) ~= nil)
        metadata.resolve(batch.scope, info, not detail, not documentation, batch.markdown, batch.uri)
        item.detail = info.detail
        item.documentation = info.documentation
        if detail or documentation then
            batch.entries[index] = { label = item.label, info = info }
            item.data = { luaCompletion = batch.id, index = index }
        end
    end
    formatDocumentation(batch, item)
end

---@async
---@param batch Completion.Batch
---@param previous Feature.Completion.Metadata
---@return Feature.Completion.Metadata?
local function refresh(batch, previous)
    local document = batch.document
    local start, finish = batch.start, batch.wordEnd
    if not previous.memberName and not previous.localName and not previous.globalName then return nil end
    if previous.memberName or not start or not finish then
        if batch.version ~= document.version or batch.clientVersion ~= document.file.clientVersion then return nil end
        local scanner = New 'Feature.TextScanner' (document.text, batch.offset)
        local _, first = scanner:getWordBack()
        start, finish = first - 1, batch.offset
    end
    local version = document.version
    local stable = view.current(document)
    local snapshot = stable?.snapshot or document.ast or batch.scope:awaitSnapshot(batch.uri)
    if not snapshot or version ~= document.version or not sameSession(batch) then return nil end
    local vm = batch.scope.vm
    local cache = batch.refresh
    if not cache or cache.version ~= version or cache.generation ~= vm.generation or cache.epoch ~= vm.metaEpoch then
        cache = { version = version, generation = vm.generation, epoch = vm.metaEpoch, items = {} }
        batch.refresh = cache
    end
    local info = metadata.refresh(cache, document, snapshot, start, finish, previous, stable?.anchor)
    if info and batch.markdown and not info.documentation then
        info.preview = metadata.previewValue(info)
    end
    return info
end

---@async
---@param server LanguageServer
---@param item LSP.CompletionItem
function M.resolve(server, item)
    local data = item.data
    if type(data) ~= 'table' or type(data.index) ~= 'number' then
        return
    end
    for _, batch in ipairs(batches[server] or {}) do
        if batch.id == data.luaCompletion then
            local entry = batch.entries[data.index]
            if not entry or entry.label ~= item.label or not sameSession(batch) then return end
            local info = entry.info
            if not matchesSnapshot(batch) then
                info = refresh(batch, info)
                if not info then return end
            end
            metadata.resolve(batch.scope, info, batch.detail, batch.documentation, batch.markdown, batch.uri)
            if batch.detail then
                item.detail = info.detail
            end
            if batch.documentation then
                item.documentation = info.documentation
                formatDocumentation(batch, item)
            end
            return
        end
    end
end

return M
