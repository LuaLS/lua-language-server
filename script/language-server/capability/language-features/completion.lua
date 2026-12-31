local time = require 'bee.time'
local view = require 'scope.completion-view'
local resolve = require 'language-server.capability.language-features.completion-resolve'
local options = require 'language-server.capability.language-features.completion-options'

ls.capability.registerCapability.completionProvider = options.options()

--- 只允许触发符后新增同一个名称的前缀。接收者、行尾及其他位置必须完全未变。
---@param original string
---@param current string
---@param offset integer
---@param trigger? string
---@return integer?
local function prefixGrowth(original, current, offset, trigger)
    if (trigger ~= '.' and trigger ~= ':') or original:sub(offset, offset) ~= trigger then
        return nil
    end
    local added = #current - #original
    if added <= 0 or not current:sub(offset + 1, offset + added):match('^[%a_][%w_]*$')
    or original:sub(1, offset) ~= current:sub(1, offset)
    or original:sub(offset + 1) ~= current:sub(offset + added + 1) then
        return nil
    end
    return added
end

---@param items CompletionItem[]
---@param snippets boolean
---@return TextEdit?
local function sharedEdit(items, snippets)
    local first
    local count = 0
    for _, item in ipairs(items) do
        if snippets or item.insertTextFormat ~= 2 then
            local edit = item.textEdit
            if not edit or item.textEditText then return nil end
            if first and (first.start ~= edit.start or first.finish ~= edit.finish) then
                return nil
            end
            first = edit
            count = count + 1
        end
    end
    if count > 1 then return first end
end

---@async
ls.capability.register('textDocument/completion', function (server, params, task)
    ---@cast params LSP.CompletionParams

    local uri = params.textDocument.uri
    local document, scope = ls.scope.findDocument(uri)
    if not document or not scope then return end
    local enabled, configUri = ls.feature.helper.enabled(scope, uri, 'Lua.completion.enable')
    if not enabled then return end

    local trigger = params.context?.triggerCharacter
    if (trigger == '\n' or trigger == '{' or trigger == ',')
    and scope.config:get(configUri, 'editor.acceptSuggestionOnEnter') ~= 'off' then
        return
    end
    local completion = server.client.capabilities.textDocument?.completion
    local capabilities = completion?.completionItem
    local snippets = capabilities?.snippetSupport == true
    local incomplete = false
    local onIncomplete
    if params.context and capabilities?.labelDetailsSupport
    and ls.util.arrayHas(capabilities.resolveSupport?.properties or {}, 'documentation') then
        onIncomplete = function ()
            incomplete = true
        end
    end
    local converter = document:makeLSPConverter(server.positionEncoding)
    local offset = converter:at(params.position)
    local original = document.text
    local version = document.version
    local revision = scope.configRevision
    local session = document.file.clientSession
    local foreground <close> = scope:beginCompletion()
    if ls.tracy then
        ls.tracy.message('completion.request ' .. version)
    end
    -- 让已经排队的编辑和取消先到达，再取当前快照。
    ls.await.sleep(0)
    local added = 0
    local interrupted = false
    local function current()
        return not task.resolved and ls.scope.findDocument(uri) == document
           and scope.configRevision == revision and document.file.clientSession == session
    end
    ---@async
    local function collect(stable)
        local zone <close> = ls.tracy and ls.tracy.zone('completion.response')
        local vm = scope.vm
        local generation, input = vm.generation, vm.inputRevision
        local deadline = time.monotonic() + 8
        ---@async
        local function checkpoint()
            if time.monotonic() < deadline then return true end
            task:delay()
            deadline = time.monotonic() + 8
            interrupted = not current() or document.version ~= version or scope.vm ~= vm
                       or vm.generation ~= generation or vm.inputRevision ~= input
            return not interrupted
        end
        incomplete = false
        return ls.feature.completion(uri, offset, {
            onIncomplete = onIncomplete,
            checkpoint = checkpoint,
            context = params.context,
            snippetSupport = snippets,
            deferMetadata = true,
            view = stable,
        })
    end
    local items
    while true do
        if not current() then return end
        if version ~= document.version then
            local growth = prefixGrowth(original, document.text, offset, trigger)
            if not growth or growth <= added then
                return
            end
            added = growth
            version = document.version
        end
        local stable = view.at(document, offset + added)
        if stable then
            items = collect(stable)
            if interrupted then return end
            if #items > 0 then
                if ls.tracy then
                    ls.tracy.message('completion.reuse ' .. stable.version)
                end
                break
            end
        end
        if scope:awaitSnapshot(uri) then
            items = collect(nil)
            break
        end
        if version == document.version then
            return
        end
    end
    if #items == 0 or not current() or document.version ~= version then
        return
    end
    local batch = resolve.begin(server, document, scope, offset + added)

    -- 客户端会自行跟踪输入中的前缀。编辑范围要投影回请求发出时的文本。
    ---@param first integer
    ---@param last integer
    ---@return LSP.Range
    local function projectRange(first, last)
        if added == 0 or last <= offset then
            return converter:range(first, last)
        end
        local start = converter:position(first)
        local finish = converter:position(last)
        if start.line == params.position.line and first > offset then
            start.character = math.max(params.position.character, start.character - added)
        end
        if finish.line == params.position.line then
            finish.character = math.max(params.position.character, finish.character - added)
        end
        return { start = start, ['end'] = finish }
    end
    local previousFirst, previousLast, previousRange
    ---@param first integer
    ---@param last integer
    ---@return LSP.Range
    local function range(first, last)
        if previousRange and previousFirst == first and previousLast == last then
            return previousRange
        end
        local projected = projectRange(first, last)
        previousFirst, previousLast, previousRange = first, last, projected
        return projected
    end

    local defaults = completion?.completionList?.itemDefaults
    local edit = defaults and ls.util.arrayHas(defaults, 'editRange') and sharedEdit(items, snippets) or nil

    -- 将 CompletionItem[] 转换为 LSP.CompletionItem[]（用正确编码的 range 替换字节偏移）
    ---@param item CompletionItem
    ---@return LSP.CompletionItem
    local function toLSPItem(item)
        local te   = item.textEdit
        local ates = item.additionalTextEdits

        ---@type LSP.TextEdit?
        local lspTE
        local insertText = item.insertText
        local textEditText = item.textEditText
        if edit and te then
            insertText = nil
            if te.newText ~= item.label then textEditText = te.newText end
        elseif te then
            lspTE = { range = range(te.start, te.finish), newText = te.newText }
        end

        ---@type LSP.TextEdit[]?
        local lspAtes
        if ates then
            lspAtes = {}
            for j, ate in ipairs(ates) do
                lspAtes[j] = { range = range(ate.start, ate.finish), newText = ate.newText }
            end
        end

        ---@type LSP.CompletionItem
        return {
            label               = item.label,
            labelDetails        = item.labelDetails,
            kind                = item.kind,
            tags                = item.tags,
            detail              = item.detail,
            documentation       = item.documentation,
            preselect           = item.preselect,
            sortText            = item.sortText,
            filterText          = item.filterText,
            insertText          = insertText,
            insertTextFormat    = item.insertTextFormat,
            insertTextMode      = item.insertTextMode,
            textEdit            = lspTE,
            textEditText        = textEditText,
            additionalTextEdits = lspAtes,
            commitCharacters    = item.commitCharacters,
            command             = item.command,
            data                = item.data,
        }
    end

    ---@type LSP.CompletionItem[]
    local lspItems = {}
    for i, item in ipairs(items) do
        if snippets or item.insertTextFormat ~= 2 then
            local result = toLSPItem(item)
            result.sortText = result.sortText or ('%06d'):format(i)
            resolve.prepare(batch, result, i, item.metadata)
            lspItems[#lspItems+1] = result
        end
    end

    if #lspItems == 0 then
        return
    end

    local retrigger = batch.labelDetails and batch.documentation
                  and (incomplete or trigger == '.' or trigger == ':' or params.context?.triggerKind == 3)
    if edit or retrigger then
        task:resolve {
            items = lspItems,
            isIncomplete = retrigger,
            itemDefaults = edit and { editRange = range(edit.start, edit.finish) } or nil,
        }
    else
        task:resolve(lspItems)
    end
end)

---@async
ls.capability.register('completionItem/resolve', function (server, params, task)
    ---@cast params LSP.CompletionItem

    resolve.resolve(server, params)
    task:resolve(params)
end)
