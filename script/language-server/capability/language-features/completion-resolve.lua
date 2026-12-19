local metadata = require 'feature.completion.metadata'
local view = require 'scope.completion-view'

local M = {}
local serial = 0
local limit = 4
---@type table<LanguageServer, table<integer, Completion.Batch>>
local batches = ls.util.weakKTable()

---@param batch Completion.Batch
---@return boolean
local function current(batch)
    local document = batch.document
    local scope = batch.scope
    if ls.scope.findDocument(batch.uri) ~= document
    or document.file.clientSession ~= batch.session
    or scope.configRevision ~= batch.configRevision
    or scope.vm.generation ~= batch.generation then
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
    if batch.start then
        return batch.start == stable.start
    end
    return batch.offset == stable.anchor and batch.offset >= stable.start
end

-- 同一 URI 关闭再打开时，版本号和内容都可能与上一会话相同。
local function invalidate(uri, keepCurrent)
    for _, recent in pairs(batches) do
        for i = #recent, 1, -1 do
            if recent[i].uri == uri and not (keepCurrent and current(recent[i])) then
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
        if item.data == nil and batch.documentation and batch.markdown and #info.values == 1 then
            local preview = ls.vm.asType(info.values[1])
            if preview?.classes then info.preview = preview end
        end
        local detail = item.data == nil and batch.detail and #info.values > 0
        local documentation = item.data == nil and batch.documentation and (info.preview ~= nil or next(info.sources) ~= nil)
        metadata.resolve(batch.scope, info, not detail, not documentation, batch.markdown)
        item.detail = info.detail
        item.documentation = info.documentation
        if detail or documentation then
            batch.entries[index] = { label = item.label, info = info }
            item.data = { luaCompletion = batch.id, index = index }
        end
    end
    formatDocumentation(batch, item)
end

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
            if not entry or entry.label ~= item.label or not current(batch) then
                return
            end
            local info = entry.info
            metadata.resolve(batch.scope, info, batch.detail, batch.documentation, batch.markdown)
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
