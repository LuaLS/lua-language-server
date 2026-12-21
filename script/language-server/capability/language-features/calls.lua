local guide = require 'parser.guide'

ls.capability.registerCapability.signatureHelpProvider = {
    triggerCharacters = { '(', ',' },
    retriggerCharacters = { ',', ')' },
}
ls.capability.registerCapability.inlayHintProvider = { resolveProvider = true }

ls.capability.register('textDocument/signatureHelp', function (server, params, task) ---@async
    local uri = params.textDocument.uri
    local ast, document, scope = ls.feature.helper.awaitSnapshot(uri)
    if not scope or not document or not ast or not scope.config:get(uri, 'Lua.signatureHelp.enable') then
        return
    end
    local at = document:makeLSPConverter(server.positionEncoding):at(params.position)
    task:resolve(ls.feature.calls.help(scope, uri, ast, document.text, at))
end)

---@async
local function hints(server, params, task)
    local uri = params.textDocument.uri
    local ast, document, scope = ls.feature.helper.awaitSnapshot(uri)
    if not scope or not document or not ast or not scope.config:get(uri, 'Lua.hint.enable') then
        return
    end
    local converter = document:makeLSPConverter(server.positionEncoding)
    local first = converter:at(params.range.start)
    local last = converter:at(params.range['end'])
    local results = {}
    for _, hint in ipairs(ls.feature.calls.hints(scope, uri, ast, first, last, task)) do
        local position = converter:position(hint.offset)
        if task.context.method == '$/requestHint' then
            results[#results+1] = {
                pos = position,
                text = (hint.kind or hint.paddingRight == false) and hint.text or hint.text .. ' ',
                kind = hint.kind or 0,
            }
        else
            local target = hint.uri and scope:getDocument(hint.uri)
            local location
            local source = hint.source
            local snapshot = target?.ast
            if target and snapshot and source and snapshot.positions[source] then
                location = {
                    uri = hint.uri,
                    range = target:makeLSPConverter(server.positionEncoding):range(guide.getRange(snapshot, source)),
                }
            end
            results[#results+1] = {
                position = position, kind = hint.kind, tooltip = hint.tooltip,
                paddingRight = hint.kind ~= 1 and hint.paddingRight ~= false,
                label = location and { { value = hint.text, location = location } } or hint.text,
            }
        end
    end
    if document.ast == ast then
        task:resolve(results)
    end
end

ls.capability.register('textDocument/inlayHint', hints)
ls.capability.register('$/requestHint', hints)
ls.capability.register('inlayHint/resolve', function (_, hint, task)
    task:resolve(hint)
end)
