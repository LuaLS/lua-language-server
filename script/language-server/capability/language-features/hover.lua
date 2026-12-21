ls.capability.registerCapability.hoverProvider = true

---@class LuaLS.HoverParams : LSP.HoverParams
---@field level? integer

---@async
ls.capability.register('textDocument/hover', function (server, params, task)
    ---@cast params LuaLS.HoverParams

    local uri = params.textDocument.uri
    -- 已打开的文件可能早于依赖文件发布。等初次索引完成后再读取跨文件类型。
    local file = ls.file.get(uri)
    local version = file?.clientVersion
    ls.scope.waitReady(uri)
    local document = ls.scope.findDocument(uri)
    if not document or document.file ~= file or document.file.clientVersion ~= version then
        return
    end
    local converter = document:makeLSPConverter(server.positionEncoding)
    local result, maxLevel = ls.feature.helper.hoverAtLevel(uri, converter:at(params.position), params.level)
    if not result then
        return
    end
    local formats = server.client?.capabilities?.textDocument?.hover?.contentFormat
    local plain = formats and formats[1] == 'plaintext'
    local value = result.value
    if plain then
        local parts = {}
        for _, item in ipairs(result.items) do
            if item.label ~= '' then parts[#parts+1] = item.label end
            if item.description then
                parts[#parts+1] = require 'metaprogram.markup'.description(item, true)
            end
        end
        value = table.concat(parts, '\n')
    end
    task:resolve {
        maxLevel = params.level ~= nil and maxLevel or nil,
        contents = { kind = plain and 'plaintext' or 'markdown', value = value },
        range = converter:range(result.start, result.finish),
    }
end)
