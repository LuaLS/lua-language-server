local guide = require 'parser.guide'
local outline = ls.feature.outline
local capabilities = ls.capability.registerCapability

capabilities.documentSymbolProvider = true
capabilities.workspaceSymbolProvider = { workDoneProgress = true }
capabilities.foldingRangeProvider = true
capabilities.colorProvider = true
capabilities.semanticTokensProvider = {
    legend = { tokenTypes = outline.legend, tokenModifiers = outline.modifiers },
    range = true, full = true,
}

local function flat(symbol, uri, converter)
    return {
        name = symbol.name, kind = symbol.kind,
        location = { uri = uri, range = converter:range(symbol.selection) },
    }
end

ls.capability.register('textDocument/documentSymbol', function (server, params, task) ---@async
    local uri = params.textDocument.uri
    local ast, document = ls.feature.helper.awaitSnapshot(uri)
    if not ast or not document then
        return
    end
    local converter = document:makeLSPConverter(server.positionEncoding)
    local hierarchy = server.client.capabilities.textDocument?.documentSymbol?.hierarchicalDocumentSymbolSupport
    local result, stack = {}, {}
    for _, symbol in ipairs(outline.symbols(ast, document.text)) do
        if hierarchy then
            while #stack > 0 and symbol.finish > stack[#stack].finish do
                stack[#stack] = nil
            end
            local item = {
                name = symbol.name, kind = symbol.kind,
                range = converter:range(symbol.start, symbol.finish),
                selectionRange = converter:range(symbol.selection),
            }
            local parent = stack[#stack]
            if parent then
                local children = parent.item.children or {}
                children[#children+1] = item
                parent.item.children = children
            else
                result[#result+1] = item
            end
            stack[#stack+1] = { finish = symbol.finish, item = item }
        else
            result[#result+1] = flat(symbol, uri, converter)
        end
    end
    task:resolve(result)
end)

ls.capability.register('workspace/symbol', function (server, params, task) ---@async
    local progress <close> = ls.progress.request(task, nil, '查找工作区符号', 0.5)
    local query = params.query:lower()
    local result = {}
    for _, scope in ipairs(server.scopes) do
        ls.scope.waitReady(scope.uri)
        local checkpoint = ls.await.step(512)
        for _, uri in ipairs(ls.util.getTableKeys(scope.documents, true)) do
            checkpoint()
            local candidate = scope.documents[uri]
            if candidate and outline.mayContainSymbol(candidate, query)
            and ls.scope.find(uri) == scope and scope:testUri(uri) == 'workspace' then
                local ast, document = ls.feature.helper.awaitSnapshot(uri)
                if ast and document then
                    local converter = document:makeLSPConverter(server.positionEncoding)
                    for _, symbol in ipairs(outline.symbols(ast, document.text)) do
                        if symbol.name:lower():find(query, 1, true) then
                            result[#result+1] = flat(symbol, uri, converter)
                        end
                    end
                end
                task:delay()
            end
        end
    end
    task:resolve(result)
end)

ls.capability.register('textDocument/foldingRange', function (server, params, task) ---@async
    local ast, document = ls.feature.helper.awaitSnapshot(params.textDocument.uri)
    if not ast or not document then
        return
    end
    local options = server.client.capabilities.textDocument?.foldingRange
    local converter = document:makeLSPConverter(server.positionEncoding)
    local result = {}
    for _, fold in ipairs(outline.folds(ast, document.text)) do
        local first = converter:position(fold.start)
        local last = converter:position(fold.finish)
        local finish = last.line
        if not fold.kind and options?.lineFoldingOnly then
            finish = finish - 1
        end
        if finish > first.line then
            local range = { startLine = first.line, endLine = finish, kind = fold.kind }
            if not options?.lineFoldingOnly then
                range.startCharacter = first.character
                range.endCharacter = last.character
            end
            result[#result+1] = range
            if options?.rangeLimit and #result >= options?.rangeLimit then
                break
            end
        end
    end
    task:resolve(result)
end)

ls.capability.register('textDocument/documentColor', function (server, params, task) ---@async
    local ast, document = ls.feature.helper.awaitSnapshot(params.textDocument.uri)
    if not ast or not document then
        return
    end
    local converter = document:makeLSPConverter(server.positionEncoding)
    local result = {}
    for node, kind in ipairs(ast.kind) do
        if kind == 'string' then
            local start, finish = guide.getRange(ast, node)
            local color = outline.color(document.text:sub(start + 2, finish - 1))
            if color then
                result[#result+1] = { range = converter:range(start + 1, finish - 1), color = color }
            end
        end
    end
    task:resolve(result)
end)

ls.capability.register('textDocument/colorPresentation', function (server, params, task)
    local document = ls.scope.findDocument(params.textDocument.uri)
    if not document then
        return
    end
    local converter = document:makeLSPConverter(server.positionEncoding)
    local range = params.range
    local old = document.text:sub(converter:at(range.start) + 1, converter:at(range['end']))
    if not outline.color(old) then
        return
    end
    local function hex(value)
        return '{%02X}' % { math.floor(math.min(1, math.max(0, value)) * 255 + 0.5) }
    end
    local color = params.color
    local prefix = #old == 8 and hex(color.alpha) or old:sub(1, 1) == '#' and '#' or ''
    local label = prefix .. hex(color.red) .. hex(color.green) .. hex(color.blue)
    task:resolve { { label = label, textEdit = { range = range, newText = label } } }
end)

---@async
local function tokens(server, params, task)
    local uri = params.textDocument.uri
    local ast, document, scope = ls.feature.helper.awaitSnapshot(uri)
    local data = {}
    if ast and document and scope and scope.config:get(uri, 'Lua.semantic.enable') then
        local converter = document:makeLSPConverter(server.positionEncoding)
        local first = params.range and converter:at(params.range.start) or 0
        local last = params.range and converter:at(params.range['end']) or #document.text
        local version = document.version
        local result = outline.tokens(scope, uri, ast, document.text, first, last)
        if version ~= document.version or document.ast ~= ast then return end
        local line, char, offset = 0, 0, 0
        for _, token in ipairs(result) do
            local start = converter:position(token.start)
            local finish = converter:position(token.finish)
            if start.line == finish.line and token.start >= offset then
                data[#data+1] = start.line - line
                data[#data+1] = start.line == line and start.character - char or start.character
                data[#data+1] = finish.character - start.character
                data[#data+1] = token.token
                data[#data+1] = token.mods
                line, char, offset = start.line, start.character, token.finish
            end
        end
    end
    task:resolve { data = data }
end

ls.capability.register('textDocument/semanticTokens/full', tokens)
ls.capability.register('textDocument/semanticTokens/range', tokens)
