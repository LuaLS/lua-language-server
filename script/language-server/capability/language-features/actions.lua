local clientOptions = require 'language-server.initialization-options'
local referenceLocations = require 'language-server.reference-locations'
local workspaceEdit = require 'language-server.workspace-edit'
local template = require 'config.template'
local compatibility = require 'config.compatibility'
local edits = ls.feature.edits
local commands = { 'lua.removeSpace', 'lua.solve', 'lua.jsonToLua', 'lua.setConfig', 'lua.getConfig', 'lua.autoRequire', 'lua.workspaceContexts', 'lua.selectWorkspace', 'lua.clearMetaprogramError', 'lua.clearMetaprogramErrors' }
ls.capability.registerCapability.executeCommandProvider = { commands = commands }
ls.capability.registerCapability.codeActionProvider = { codeActionKinds = { 'quickfix', 'refactor.rewrite' } }
ls.capability.registerCapability.codeLensProvider = { resolveProvider = true }

local function invalid(task)
    task:reject { code = ls.spec.ErrorCodes.InvalidParams, message = 'Invalid Lua command or arguments.' }
end

local function configure(server, task, args)
    local changes = {}
    for _, data in ipairs(args) do
        if type(data) ~= 'table' or not template[data.key] or data.value == nil then
            return invalid(task)
        end
        local scope = data.uri and ls.scope.find(data.uri) or server.scopes[1]
        if not scope then
            return invalid(task)
        end
        local values = changes[scope] or {}
        local value = data.value
        if data.action == 'add' or data.action == 'prop' then
            value = values[data.key] or ls.util.deepCopy(scope.config:get(data.uri or scope.uri, data.key))
            if type(value) ~= 'table' then
                return invalid(task)
            end
            if data.action == 'add' then
                value[#value+1] = data.value
            elseif type(data.prop) == 'string' then
                value[data.prop] = data.value
            else
                return invalid(task)
            end
        elseif data.action and data.action ~= 'set' then
            return invalid(task)
        end
        if not template[data.key]:checker(value) then
            return invalid(task)
        end
        values[data.key] = value
        changes[scope] = values
    end
    for scope, values in pairs(changes) do
        for key, value in pairs(compatibility.canonicalize(compatibility.keys, values)) do
            scope.config:setClient(key, value)
        end
        scope:reload({})
    end
    task:resolve(true)
end

ls.capability.register('workspace/executeCommand', function (server, params, task) ---@async
    local command = type(params.command) == 'string' and params.command:match('^[^:]+')
    local data = params.arguments?[1]
    if not command or not ls.util.arrayHas(commands, command) or type(data) ~= 'table' then
        return invalid(task)
    end
    if command == 'lua.setConfig' then
        return configure(server, task, params.arguments)
    end
    local uri = data.uri
    if command == 'lua.clearMetaprogramError' or command == 'lua.clearMetaprogramErrors' then
        local scope = type(uri) == 'string' and ls.scope.find(uri)
        if not scope then return invalid(task) end
        local faults = require 'metaprogram.faults'
        local cleared
        if command == 'lua.clearMetaprogramErrors' then
            cleared = faults.clear(scope.vm)
        elseif math.type(data.offset) == 'integer' then
            cleared = faults.clear(scope.vm, uri, data.offset)
        else
            return invalid(task)
        end
        task:resolve(cleared)
        return
    end
    if command == 'lua.workspaceContexts' and type(uri) == 'string' then
        local choices = {}
        for _, scope in ipairs(server.scopes) do
            if scope:testUri(uri) == 'include' then
                choices[#choices+1] = { name = scope.name, uri = scope.uri, selected = scope == ls.scope.find(uri) }
            end
        end
        task:resolve(choices)
        return
    end
    if command == 'lua.selectWorkspace' and type(uri) == 'string' then
        if not ls.scope.selectContext(uri, data.workspace) then
            return invalid(task)
        end
        server:refreshLanguageConfiguration()
        local scope = ls.scope.find(uri)
        local document = scope?:getDocument(uri)
        if document and scope then
            local diagnostic = document.diagnostic or New 'Feature.Diagnostic.File' (scope, uri)
            document.diagnostic = diagnostic
            diagnostic.lastResults = nil
            diagnostic:refreshNow()
        end
        if server.pullDiagnostics and server.client.capabilities.workspace?.diagnostics?.refreshSupport then
            server.client:request('workspace/diagnostic/refresh', nil, function () end)
        end
        task:resolve(true)
        return
    end
    if command == 'lua.getConfig' then
        local scope = uri and ls.scope.find(uri) or server.scopes[1]
        if not scope or not template[data.key] then
            return invalid(task)
        end
        task:resolve(scope.config:get(uri or scope.uri, data.key))
        return
    end
    if type(uri) ~= 'string' then
        return invalid(task)
    end
    local ast, document, scope = ls.feature.helper.awaitSnapshot(uri)
    if not ast or not document or not scope or data.version and data.version ~= document.file.clientVersion then
        return invalid(task)
    end
    local converter = document:makeLSPConverter(server.positionEncoding)
    local changes = {}
    if command == 'lua.jsonToLua' and not data.range and math.type(data.start) == 'integer' and math.type(data.finish) == 'integer' then
        local bytes = document:makeLSPConverter('utf-8')
        local function offset(packed)
            return bytes:at { line = packed // 10000, character = packed % 10000 }
        end
        data.range = converter:range(offset(data.start), offset(data.finish))
    end
    if command == 'lua.removeSpace' then
        for _, range in ipairs(edits.spaces(ast, document.text)) do
            changes[#changes+1] = { range = converter:range(range), newText = '' }
        end
    elseif command == 'lua.autoRequire' then
        local offset, text = edits.import(scope, document, data)
        if offset and text then
            changes[1] = { range = converter:range(offset, offset), newText = text }
        end
    elseif data.range?.start and data.range?['end'] then
        local first = converter:at(data.range.start)
        local last = converter:at(data.range['end'])
        if command == 'lua.jsonToLua' then
            local text = edits.json(document.text:sub(first + 1, last))
            if text then
                changes[1] = { range = data.range, newText = text }
            end
        else
            local range = edits.solve(ast, first, last)
            if range then
                changes[1] = {
                    range = converter:range(range),
                    newText = '(' .. document.text:sub(range[1] + 1, range[2]) .. ')',
                }
            end
        end
    end
    if not changes[1] then
        return invalid(task)
    end
    task:resolve(workspaceEdit.apply(server, command, { [uri] = changes }))
    return
end)

ls.capability.register('textDocument/codeAction', function (server, params, task) ---@async
    local uri = params.textDocument.uri
    local ast, document, owner = ls.feature.helper.awaitSnapshot(uri)
    if not ast or not document then
        return
    end
    local converter = document:makeLSPConverter(server.positionEncoding)
    local first, last = converter:at(params.range.start), converter:at(params.range['end'])
    local actions = {}
    local only = params.context?.only
    local function add(title, kind, range, text, diagnostic)
        if only and not ls.util.arrayHas(only, kind) and not (kind == 'refactor.rewrite' and ls.util.arrayHas(only, 'refactor')) then
            return
        end
        actions[#actions+1] = {
            title = title, kind = kind, diagnostics = diagnostic and { diagnostic } or nil,
            edit = workspaceEdit.make(server, { [uri] = { { range = range, newText = text } } }),
        }
    end
    local allErrors, disable
    local quickfix = not only or ls.util.arrayHas(only, 'quickfix')
    for _, diag in ipairs(params.context?.diagnostics or {}) do
        if not quickfix then break end
        if type(diag.code) ~= 'string' or diag.source and diag.source ~= 'Lua' then goto continue end
        local start, finish = converter:at(diag.range.start), converter:at(diag.range['end'])
        if start > last or finish < first then goto continue end
        if owner and diag.code == 'undefined-global' then
            for _, item in ipairs(edits.moduleImport.fixes(owner, document, ast, start, finish)) do
                local title = ~'Import {} from {}' % { item.name, item.path }
                add(title, 'quickfix', converter:range(item.offset, item.offset), item.text, diag)
            end
        end
        if owner and diag.code == 'metaprogram' then
            local at = start
            require 'metaprogram.faults'.diagnostics(owner.vm, uri, function (item)
                if item.start ~= at or item.message ~= diag.message then return end
                local function offer(title, command)
                    actions[#actions+1] = {
                        title = title, kind = 'quickfix', diagnostics = { diag },
                        command = { title = title, command = command, arguments = { { uri = uri, offset = at } } },
                    }
                end
                offer('清除此异常', 'lua.clearMetaprogramError')
                if not allErrors then
                    offer('清除所有元编程运行时异常', 'lua.clearMetaprogramErrors')
                    allErrors = true
                end
            end)
        end
        if diag.code == 'trailing-space' and document.text:sub(start + 1, finish):match('^[ \t]+$') then
            add('删除行末空白', 'quickfix', diag.range, '', diag)
        end
        disable = disable or edits.diagnosticDisables(ast, document)
        disable(diag.code, start, function (title, offset, text)
            add(title, 'quickfix', converter:range(offset, offset), text, diag)
        end)
        ::continue::
    end
    if owner and (not only or ls.util.arrayHas(only, 'refactor') or ls.util.arrayHas(only, 'refactor.rewrite')) then
        local offset, text = edits.functionAnnotations.edit(owner.vm, uri, ast, document, first, last)
        if offset and text then
            add(~'Add function annotations', 'refactor.rewrite', converter:range(offset, offset), text)
        end
        local range, replacement, toBlock = edits.conditionalAssignment.edit(owner.vm, uri, ast, document, first, last)
        if range and replacement then
            local title = toBlock and ~'Expand to if/else' or ~'Combine into and/or assignment'
            add(title, 'refactor.rewrite', converter:range(range), replacement)
        end
    end
    if last > first then
        local selected = document.text:sub(first + 1, last)
        if selected:match('^%s*[%[{]') then
            local text = edits.json(selected)
            if text then
                add('将 JSON 转为 Lua 表', 'refactor.rewrite', params.range, text)
            end
        end
        local range = edits.solve(ast, first, last)
        if range then
            add('为默认值添加括号', 'refactor.rewrite', converter:range(range), '(' .. document.text:sub(range[1]+1, range[2]) .. ')')
        end
    end
    task:resolve(actions)
end)

ls.capability.register('textDocument/codeLens', function (server, params, task) ---@async
    local uri = params.textDocument.uri
    local ast, document, scope = ls.feature.helper.awaitSnapshot(uri)
    if not scope or not document or not ast then
        return
    end
    local converter = document:makeLSPConverter(server.positionEncoding)
    local results = {}
    local performance, configUri = ls.feature.helper.enabled(scope, uri, 'Lua.codeLens.metaprogram')
    if performance then
        require 'metaprogram.registry'.get(scope.vm)
        require 'metaprogram.performance'.lenses(scope.vm, uri, function (offset, title)
            results[#results+1] = {
                range = converter:range { offset, offset },
                command = { title = title, command = '' },
            }
        end)
    end
    if not scope.config:get(configUri, 'Lua.codeLens.enable') then
        if #results > 0 then task:resolve(results) end
        return
    end
    for _, symbol in ipairs(ls.feature.outline.symbols(ast, document.text)) do
        if symbol.kind == 12 or symbol.kind == 6 then
            local offset = symbol.selection[2]
            results[#results+1] = {
                range = converter:range(symbol.selection),
                data = { uri = uri, at = offset, version = document.version, session = document.file.clientSession },
            }
        end
    end
    task:resolve(results)
end)

ls.capability.register('codeLens/resolve', function (server, lens, task) ---@async
    local data = lens.data
    local document, scope = ls.scope.findDocument(data.uri)
    if not scope or not document or data.version ~= document.version or data.session ~= document.file.clientSession then
        task:reject { code = ls.spec.ErrorCodes.ContentModified, message = 'Stale code lens.' }
        return
    end
    local locations = referenceLocations(scope, document, data.at, false, server.positionEncoding, task)
    if not locations then return end
    lens.command = {
        title = '{} 个引用' % { #locations },
        command = clientOptions(server.client.params)?.codeLensViewReferences and 'lua.showReferences' or 'editor.action.showReferences',
        arguments = { data.uri, lens.range.start, locations },
    }
    task:resolve(lens)
end)
