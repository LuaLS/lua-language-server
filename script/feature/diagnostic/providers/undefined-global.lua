local guide = require 'parser.guide'
local globalScope = require 'feature.diagnostic.global-scope'
local newCheckpoint = require 'feature.diagnostic.checkpoint'

---@param vm VM
---@param name string
---@return boolean
local function isDefined(vm, name)
    for uri, nodes in pairs(vm:getDeclarations('global:' .. name) or {}) do
        local graph = assert(vm:getGraph(uri))
        local ast = assert(vm.files[uri])
        for _, node in ipairs(nodes) do
            if graph.globalWrites?[node] or graph.globalFieldWritesByNode?[node] then
                return true
            end
            if  graph.fieldWritesByNode[node]
            and ast.kind[node] == 'read'
            and not graph.definitions[node]
            then
                local environment, complete = vm:withEvaluation(ls.vm.evaluateReadEnvironment, uri, node)
                if complete and environment == vm.environment then
                    return true
                end
            end
        end
    end
    return false
end

---@param vm VM
---@param uri Uri
---@param graph VM.Graph
---@param node integer
---@return boolean?
local function isSharedAtRead(vm, uri, graph, node)
    local environment, complete = vm:withEvaluation(ls.vm.evaluateReadEnvironment, uri, node)
    return complete and environment == vm.environment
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
    local checkpoint = newCheckpoint(500)
    for node, kind in ipairs(ast.kind) do
        checkpoint()
        if kind == 'cat-cast' and ast.first[node] then
            castTargets[ast.first[node]] = true
        end
    end
    for node, kind in ipairs(ast.kind) do
        checkpoint()
        if kind ~= 'read'
        or not isSharedAtRead(vm, param.uri, graph, node)
        or graph.globalWrites[node]
        or graph.fieldWritesByNode[node]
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

---@async
---@param param Feature.Diagnostic.Param
---@param callback fun(diag: Feature.Diagnostic)
local function undefinedEnvChildProvider(param, callback)
    local ast = param.ast
    local vm = param.scope.vm
    local graph = vm:getGraph(param.uri)
    if not graph then
        return
    end
    local targets = {}
    local checkpoint = newCheckpoint(500)
    local beforeQuery = newCheckpoint(1)
    for node, kind in ipairs(ast.kind) do
        checkpoint()
        if kind == 'assign' then
            local target = ast.first[node]
            for _ = 1, ast.data[node] do
                checkpoint()
                if not target then
                    break
                end
                targets[target] = true
                target = ast.next[target]
            end
        elseif kind == 'function-declaration' or kind == 'global-function' or kind == 'cat-cast' then
            local target = ast.first[node]
            if target then
                targets[target] = true
            end
        end
    end
    for node, kind in ipairs(ast.kind) do
        checkpoint()
        local binding = graph.environmentBindings[node]
        local annotation = binding and (graph.declaredTypes[binding] or graph.classTypes[binding])
        local sources = binding and graph.valueReads[node] or nil
        if not binding then
            sources = graph.implicitEnvironmentReads[node]
        end
        if kind == 'read' and sources == false then
            annotation = nil
        elseif kind == 'read' and sources and #sources > 0 then
            local missing = true
            local firstAnnotation
            for _, source in ipairs(sources) do
                local annotationNode = source == binding and annotation
                                    or graph.declaredTypes[source] or graph.classTypes[source]
                if source == 0 or not annotationNode then
                    missing = false
                    break
                end
                firstAnnotation = firstAnnotation or annotationNode
                beforeQuery()
                local declared, resolved = ls.vm.evaluateType(vm, param.uri, annotationNode)
                local _, _, status = ls.vm.evaluateTypeField(vm, declared, ast.data[node], param.uri)
                if not resolved or status ~= 'missing' then
                    missing = false
                    break
                end
            end
            annotation = missing and firstAnnotation or nil
        end
        if kind == 'read' and annotation and not targets[node] then
            beforeQuery()
            local base, complete = vm:withEvaluation(ls.vm.evaluateReadEnvironment, param.uri, node)
            if complete and base ~= vm.environment then
                local value, resolved = ls.vm.evaluateType(vm, param.uri, annotation)
                if resolved then
                    local _, _, status = ls.vm.evaluateTypeField(vm, value, ast.data[node], param.uri)
                    if status == 'missing' then
                        local _, _, actualStatus = vm:withEvaluation(
                            ls.vm.evaluateEnvironmentMember, param.uri, ast, node, base, true
                        )
                        if actualStatus ~= 'missing' then
                            goto continue
                        end
                        local start, finish = guide.getRange(ast, node)
                        callback {
                            code = 'undefined-env-child',
                            level = 0,
                            start = start,
                            finish = finish,
                            message = 'Undefined environment field `{}`.' % { ast.data[node] },
                        }
                    end
                end
            end
        end
        ::continue::
    end
end

ls.feature.provider.diagnostic(undefinedGlobalProvider)
ls.feature.provider.diagnostic(undefinedEnvChildProvider)
