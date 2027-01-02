local available, formatter = pcall(require, 'code_format')
if not available then
    return
end

local guide = require 'parser.guide'
local formatEdits = require 'language-server.format-edits'

formatter.set_nonstandard_symbol()

ls.capability.registerCapability.documentFormattingProvider = true
ls.capability.registerCapability.documentRangeFormattingProvider = true
ls.capability.registerCapability.documentOnTypeFormattingProvider = { firstTriggerCharacter = '\n' }

local loaded = {}

---@param scope Scope
---@param uri Uri
local function configure(scope, uri)
    formatter.set_default_config(scope.config:get(uri, 'Lua.format.defaultConfig'))
    local current = ls.fs.parent(uri)
    while current and current ~= '' do
        local file = current / '.editorconfig'
        local content = ls.fs.read(file)
        if loaded[current] ~= content then
            if loaded[current] then
                formatter.update_config(3, current, ls.uri.decode(file))
            end
            if content then
                formatter.update_config(1, current, ls.uri.decode(file))
            end
            loaded[current] = content
        end
        local parent = ls.fs.parent(current)
        if current == scope.uri or parent == current then
            break
        end
        current = parent
    end
end

---@param snapshot LuaParser.Ast
---@param text string
---@return boolean
local function supportsSyntax(snapshot, text)
    if snapshot.hasLineDirectives then
        return false
    end
    for _, err in ipairs(snapshot.errors) do
        if err.code == 'nonstandard-symbol' then
            return false
        end
    end
    if text:find('//', 1, true) then
        for _, comment in ipairs(snapshot.comments) do
            local start = guide.getRange(snapshot, comment)
            if text:sub(start + 1, start + 2) == '//' then
                return false
            end
        end
    end
    return true
end

---@async
local function format(server, params, task)
    local uri = params.textDocument.uri
    local document, scope = ls.scope.findDocument(uri)
    if not document or not scope or not scope.config:get(uri, 'Lua.format.enable') then
        return
    end
    local snapshot = scope:awaitSyntaxSnapshot(uri)
    if not snapshot then
        return
    end
    local text = document.text
    local supported = supportsSyntax(snapshot, text)
    if supported then
        configure(scope, uri)
    elseif not params.ch then
        return
    end
    local converter = document:makeLSPConverter(server.positionEncoding)
    local options = params.options
    if params.ch then
        if params.ch ~= '\n' then
            return
        end
        local utf16 = document:makeLSPConverter('utf-16')
        local pos = utf16:position(converter:at(params.position))
        local ok, edit
        if supported then
            ok, edit = formatter.type_format(uri, text, pos.line, pos.character, options, scope.config:get(uri, 'Lua.typeFormat.config'))
        end
        if ok and edit and edit.range then
            local range = converter:range(utf16:at(edit.range.start), utf16:at(edit.range['end']))
            task:resolve { { range = range, newText = edit.newText } }
        elseif pos.line > 0 and scope.config:get(uri, 'Lua.language.fixIndent') then
            local start = converter:at { line = pos.line, character = 0 }
            local previous = converter:at { line = pos.line - 1, character = 0 }
            local before = text:sub(previous + 1, start):gsub('%s+$', '')
            local now = text:sub(start + 1, converter:at(params.position))
            local word = before:match('(%a+)$')
            if now:match('^[ \t]*$') and (word == 'then' or word == 'do' or word == 'repeat' or word == 'else'
            or before:match('function%s*.-%)$') or before:match('{$')) then
                local indent = before:match('^[ \t]*') or ''
                indent = indent .. (options.insertSpaces and (' '):rep(math.min(options.tabSize, 32)) or '\t')
                if indent ~= now then
                    task:resolve { { range = converter:range(start, start + #now), newText = indent } }
                end
            end
        end
        return
    end
    local ok, result, first, last
    local start, finish = 0, #text
    if params.range then
        local range = params.range
        local line = range['end'].line
        if line > range.start.line and range['end'].character == 0 then
            line = line - 1
        end
        ok, result, first, last = formatter.range_format(uri, text, range.start.line, line, options)
        if ok then
            start = converter:at { line = first, character = 0 }
            finish = converter:at { line = last + 1, character = 0 }
        end
    else
        ok, result = formatter.format(uri, text, options)
    end
    if ok and type(result) == 'string' then
        if text:find('\r\n', 1, true) then
            result = result:gsub('\r?\n', '\r\n')
        end
        local edits = formatEdits(converter, start, text:sub(start + 1, finish), result)
        if edits then
            task:resolve(edits)
        end
    end
end

ls.capability.register('textDocument/formatting', format)
ls.capability.register('textDocument/rangeFormatting', format)
ls.capability.register('textDocument/onTypeFormatting', format)
