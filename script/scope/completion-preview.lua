local parser = require 'parser'
local registry = require 'metaprogram.registry'
local M = {}

---@param vm VM
---@param original VM
---@param uri Uri
local function includeWorkspace(vm, original, uri)
    for source, ast in pairs(original.files) do
        if source ~= uri then
            vm.files[source] = ast
            vm.parseStates[source] = original.parseStates[source]
            vm.fileStates[source] = original.fileStates[source]
            vm.fileDeclarations[source] = original.fileDeclarations[source]
            vm.memberPermissions[source] = original.memberPermissions[source]
            vm.trustedCustomSnapshots[ast] = original.trustedCustomSnapshots[ast]
            if ast.metaBlocks then registry.update(vm, source, ast) end
        end
    end
    local old = original.fileDeclarations[uri]
    for key, sources in pairs(original.declarations) do
        local updated = vm.declarations[key]
        if updated or old?[key] then
            for source, nodes in pairs(sources) do
                if source ~= uri then
                    updated = updated or {}
                    updated[source] = nodes
                end
            end
            vm.declarations[key] = updated
        else
            vm.declarations[key] = sources
        end
    end
end

--- 用独立的文档、声明增量和求值缓存预览临时文本，不注册到会话。
---@param original Document
---@param text string
---@return Document
---@return LuaParser.Ast
function M.create(original, text)
    local base = assert(original.scope)
    local uri = original.file.uri
    local ast = parser.parse(text, base:makeCompileOptions(uri))
    local vm = ls.vm.create(base.vm.enableCustomAliases, function (name, caller)
        return base:searchFiles(name, caller)[1]
    end)
    local scope = setmetatable({
        vm = vm, documents = setmetatable({}, { __index = base.documents }),
    }, { __index = base })
    ---@cast scope Scope
    local document = setmetatable({ text = text, ast = ast, scope = scope }, { __index = original })
    ---@cast document Document
    scope.documents[uri] = document
    vm.metaScope = scope
    vm.resolveTypeRoot = base.vm.resolveTypeRoot
    vm.typeLibraries = base.vm.typeLibraries
    vm:setParseState(uri, original.version, base.configRevision, nil, original.file.clientSession)
    vm:publish(uri, ast)
    vm.fileStates[uri] = vm.parseStates[uri]
    includeWorkspace(vm, base.vm, uri)
    return document, ast
end

return M
