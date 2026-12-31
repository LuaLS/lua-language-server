local converter = require 'feature.diagnostic.converter'
local M = {}
local methods = {
    hover = 'textDocument/hover',
    definition = 'textDocument/definition',
    references = 'textDocument/references',
    symbols = 'workspace/symbol',
}

local function refresh(server) ---@async
    local path = ls.args.SERVE_PATH
    if path and server.scopes[1]?.standalone then
        local uri = server.scopes[1].uri
        local text = ls.util.loadFile(path)
        if not text then return false, 'Cannot read ' .. path end
        local file = ls.file.get(uri)
        if file and file.clientText ~= text then
            file:setServerText(text)
            file:setClientText(text, file.clientVersion + 1)
        end
    end
    ls.scope.flushWatchers()
    for _, scope in ipairs(server.scopes) do
        ls.scope.waitReady(scope.uri)
        if not IsValid(scope) or scope.loadCancelled then return false, 'Workspace changed or cancelled.' end
    end
    return true
end

--- 在当前会话的文档版本上执行语言查询。
---@async
---@param server LanguageServer
---@param request table
---@return table?
---@return string?
function M.query(server, request)
    local method = methods[request.command]
    if not method and request.command ~= 'completion' then return nil, 'Unknown session command.' end
    local ok, err = refresh(server)
    if not ok then return nil, err end
    local params = {}
    local unsaved = false
    if request.command == 'symbols' then
        params.query = request.query or ''
    else
        local uri = ls.uri.encode(request.path)
        local file = ls.file.get(uri)
        if not file or not ls.scope.find(uri) then
            return nil, 'File is not indexed. Use luals open <file>.'
        end
        unsaved = file.clientText ~= nil and file.clientText ~= file.serverText
        params.textDocument = { uri = uri }
        params.position = { line = request.line - 1, character = request.character - 1 }
        if request.command == 'completion' then
            local items, reason = require 'service.completion'.query(uri, params.position, server.positionEncoding, request)
            if not items then return nil, reason end
            return { result = items, unsaved = unsaved, encoding = server.positionEncoding }
        end
        params.context = { includeDeclaration = true }
    end
    local task = ls.task.create { method = method, params = params }
    server:resolveTask(task)
    local result, reason = task:await()
    if reason then return nil, type(reason) == 'table' and reason.message or tostring(reason) end
    return { result = result, unsaved = unsaved, encoding = server.positionEncoding }
end

local function targets(server, path, file)
    local uris, seen = {}, {}
    local target = path and ls.uri.encode(path)
    if file then
        if target and ls.file.get(target) and ls.scope.find(target) then return { target } end
        return {}
    end
    for _, scope in ipairs(server.scopes) do
        local function add(uri)
            if seen[uri] or target and uri ~= target and not ls.uri.relativePath(uri, target) then return end
            local kind = scope:findRoot(uri)?.kind
            if (scope.standalone or kind == 'workspace' or kind == 'shared') and ls.file.get(uri) then
                seen[uri] = true
                uris[#uris+1] = uri
            end
        end
        if scope.standalone then
            add(scope.uri)
        else
            for _, uri in ipairs(scope.uris) do add(uri) end
            for uri in pairs(scope.documents) do add(uri) end
        end
    end
    table.sort(uris)
    return uris
end

--- 按请求范围逐文件检查当前快照，发送进度和诊断事件。
---@async
---@param server LanguageServer
---@param request table
---@param progress table
---@param emit fun(event: table)
---@return table?
---@return string?
function M.diagnostic(server, request, progress, emit)
    local ok, err = refresh(server)
    if not ok then return nil, err end
    local uris = targets(server, request.path, request.file)
    if #uris == 0 and request.file then return nil, 'File is not indexed. Use luals open <file>.' end
    local output = { files = #uris, count = 0, unsaved = false }
    if not request.jsonl then output.diagnostics = ls.json.createEmptyObject() end
    progress.total = #uris
    local function report()
        if request.jsonl or request.interactive then
            emit { type = 'progress', current = progress.current, total = #uris }
        end
    end
    ---@type Feature.ReportSink
    local function submit(uri, document, diagnostics)
        local items = converter.convert(document, diagnostics, 'utf-16')
        if #items > 0 then
            if request.jsonl then
                for _, item in ipairs(items) do
                    emit { type = 'diagnostic', uri = uri, diagnostic = item }
                end
            else
                output.diagnostics[uri] = items
            end
            output.count = output.count + #items
        end
    end
    local changed = 'Document changed during diagnosis. Retry the request.'
    local Scan = require 'feature.diagnostic.scan'
    ---@type table<Scope, Feature.Diagnostic.Scan>
    local scans = {}
    report()
    for i, uri in ipairs(uris) do
        local document, scope = ls.scope.findDocument(uri)
        if document and scope then
            local file = document.file
            if file.clientText and file.clientText ~= file.serverText then output.unsaved = true end
            local cached = document.diagnostic
            local results = cached?.fullResults
            if cached and results and cached:isCurrent(document) then
                submit(uri, document, results)
            elseif #uris == 1 then
                local version = document.version
                local items = ls.feature.diagnostic(uri)
                if not IsValid(document) or document.version ~= version then return nil, changed end
                submit(uri, document, items)
            else
                local scan = scans[scope] or Scan.new(scope)
                scans[scope] = scan
                if not scan:visit(uri, document, submit) then return nil, changed end
            end
        end
        if i == #uris then
            for _, scan in pairs(scans) do
                if not scan:finish(submit) then return nil, changed end
            end
        end
        progress.current = i
        report()
        ls.await.sleep(0)
    end
    return output
end

return M
