local preview = require 'scope.completion-preview'
local metadata = require 'feature.completion.metadata'
local view = require 'scope.completion-view'
local M = {}

---@async
---@param scope Scope
---@param uri Uri
---@param items CompletionItem[]
---@param selected? string
---@return table[]
local function describe(scope, uri, items, selected)
    local result = {}
    local descriptions = {}
    for _, item in ipairs(items) do
        if not selected or item.label == selected or item.filterText == selected then
            local info = item.metadata
            local description = item.labelDetails?.description
            if not description and info then
                description = descriptions[info] or metadata.labelDescription(info)
                if selected then descriptions[info] = description end
            end
            local row = { label = item.label, kind = item.kind, type = description }
            if selected then
                if info then
                    if info.symbol then info.preview = metadata.previewValue(info) end
                    metadata.resolve(scope, info, true, true, true, uri)
                end
                row.detail = info?.detail or item.detail
                local docs = info?.documentation or item.documentation
                row.documentation = type(docs) == 'table' and docs.value or docs
            end
            result[#result+1] = row
        end
    end
    return result
end

--- 在会话原文或临时插入后的光标位置查询补全，不注册编辑器候选批次。
---@async
---@param uri Uri
---@param position LSP.Position
---@param encoding Encoder.Encoding
---@param request { input?: string, item?: string }
---@return table[]?
---@return string?
function M.query(uri, position, encoding, request)
    local document, scope = ls.scope.findDocument(uri)
    if not document or not scope then return nil, 'File is not indexed.' end
    if not scope.config:get(uri, 'Lua.completion.enable') then return {} end
    local converter = document:makeLSPConverter(encoding)
    local offset = converter:at(position)
    local actual = converter:position(offset)
    if actual.line ~= position.line or actual.character ~= position.character then
        return nil, 'Position is outside the document.'
    end
    local foreground <close> = scope:beginCompletion()
    local original, version, revision = document, document.version, scope.configRevision
    local ast, stable
    local input = request.input
    if input then
        local text = document.text
        document, ast = preview.create(document, text:sub(1, offset) .. input .. text:sub(offset + 1))
        offset = offset + #input
    else
        stable = view.at(document, offset)
        ast = stable?.snapshot or scope:awaitSnapshot(uri)
    end
    if not ast or original.version ~= version or scope.configRevision ~= revision then
        return nil, 'Document changed during completion. Retry the request.'
    end
    local items = ls.feature.helper.completionAt(document, ast, offset, {
        context = { triggerKind = 1 },
        snippetSupport = true,
        deferMetadata = true,
        view = stable,
    })
    return describe(assert(document.scope), uri, items, request.item)
end

return M
