local guide = require 'parser.guide'
local globalScope = require 'feature.diagnostic.global-scope'

---@param vm VM
---@param name string
---@return boolean
local function isDefined(vm, name)
    for uri, nodes in pairs(vm:getDeclarations('global:' .. name) or {}) do
        local graph = vm:getGraph(uri)
        for _, node in ipairs(nodes) do
            if graph?.globalWrites?[node] or graph?.globalFieldWritesByNode?[node] then
                return true
            end
        end
    end
    return false
end

---@async
---@param param Feature.Diagnostic.Param
---@param callback fun(diag: Feature.Diagnostic)
local function undefinedGlobalProvider(param, callback)
    local ast = param.ast
    local vm = param.scope.vm
    local graph = vm:getGraph(param.uri)
    if not graph then
        return
    end
    local globals = globalScope.build(ast)
    local allowed = ls.util.arrayToHash(param.scope.config:get(param.uri, 'Lua.diagnostics.globals') or {})
    local patterns = param.scope.config:get(param.uri, 'Lua.diagnostics.globalsRegex') or {}
    local castTargets = {}
    for node, kind in ipairs(ast.kind) do
        if kind == 'cat-cast' and ast.first[node] then
            castTargets[ast.first[node]] = true
        end
    end
    for node, kind in ipairs(ast.kind) do
        if kind ~= 'read'
        or graph.environments[node] ~= true
        or graph.globalWrites[node]
        or castTargets[node] then
            goto continue
        end
        local name = ast.data[node]
        if  name == '_ENV'
        or  allowed[name]
        or  not globalScope.isNewGlobal(ast, globals, graph.definitions, node, name)
        or  isDefined(vm, name) then
            goto continue
        end
        for _, pattern in ipairs(patterns) do
            if name:match(pattern) then
                goto continue
            end
        end
        local start, finish = guide.getRange(ast, node)
        callback {
            code    = 'undefined-global',
            level   = 0,
            start   = start,
            finish  = finish,
            message = 'Undefined global `{}`.' % { name },
        }
        ::continue::
    end
end

ls.feature.provider.diagnostic(undefinedGlobalProvider)
