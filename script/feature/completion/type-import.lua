local guide = require 'parser.guide'

---@param param Feature.Completion.Param
---@param action Feature.ProviderActions<CompletionItem>
local function complete(param, action)
    if not param.inLuaDoc then return end
    local body = param.lineLeft:match('^%s*%-%-%-@import%s+(.*)$')
    if not body then return end
    local kinds = ls.spec.CompletionItemKind
    local text = param.document.text
    local function offer(label, kind, prefix, suffix)
        if label:sub(1, #prefix) ~= prefix then return end
        action.push {
            label = label,
            kind = kind,
            textEdit = { start = param.offset - #prefix, finish = param.offset + #suffix, newText = label },
        }
    end
    local suffix = text:match('^[%w_%.%-]*', param.offset + 1) or ''
    if body:match('^[%w_%.%-]*$') then
        for name in pairs(param.vm.typeLibraries or {}) do
            offer(name, kinds.Module, body, suffix)
        end
        return
    end
    local library, quote, partial = body:match([[^([%w_%.%-]*)%s*(['"])([^'"]*)$]])
    if partial then
        suffix = text:match('^[^' .. quote .. '\r\n]*', param.offset + 1) or ''
        if library == '' then
            for _, match in ipairs(param.scope:searchFilesByPartial(partial, param.uri)) do
                offer(match.name, kinds.Module, partial, suffix)
            end
        else
            local base = param.vm.typeLibraries?[library]?.uri
            if not base then return end
            for _, root in ipairs(param.scope.roots) do
                if root.uri == base then
                    local prefix = ls.uri.decode(base):gsub('[/\\]+$', '') .. '/'
                    for file in pairs(root.uriSet) do
                        local path = ls.uri.decode(file):gsub('\\', '/')
                        if path:sub(1, #prefix) == prefix:gsub('\\', '/') and param.scope:findRoot(file) == root then
                            offer(path:sub(#prefix + 1), kinds.File, partial, suffix)
                        end
                    end
                end
            end
        end
        return
    end
    local prefix = body:match('{[^}]*$') and body:match('[{,]%s*([%w_%.%-]*)$')
    if not prefix then return end
    local ast, vm = param.snapshot, param.vm
    for _, node in ipairs(vm.fileDeclarations[param.uri]?['type-import'] or {}) do
        local first = guide.getRange(ast, node)
        if first >= param.offset - #param.lineLeft and first <= param.offset then
            local source = vm:getTypeImport(param.uri, node)
            local names = vm:getImportNames(source, true)
            local item = source.first
            while item do
                local _, last = guide.getRange(ast, item)
                if last < param.offset - #prefix then names[ast.data[item]] = nil end
                item = ast.next[item]
            end
            for name in pairs(names) do
                offer(name, kinds.Class, prefix, suffix)
            end
            return
        end
    end
end

return complete
