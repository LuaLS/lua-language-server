local writeTargets = require 'feature.write-targets'
local guide = require 'parser.guide'
local builtinVersion = require 'feature.diagnostic.builtin-version'
local globalScope = require 'feature.diagnostic.global-scope'

---@param vm VM
---@param name string
---@return boolean
local function isDefined(vm, name)
    if ls.vm.signatureGlobals(vm, name, '') then return true end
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
    local globals = globalScope.get(param)
    local allowed = ls.util.arrayToHash(param.scope.config:get(param.uri, 'Lua.diagnostics.globals') or {})
    local patterns = param.scope.config:get(param.uri, 'Lua.diagnostics.globalsRegex') or {}
    local checkpoint = ls.await.step(500)
    local targets = writeTargets.getAsync(ast, checkpoint)
    for _, node in ipairs(param.nodes['read'] or {}) do
        checkpoint()
        if  not isSharedAtRead(vm, param.uri, graph, node)
        or graph.globalWrites[node]
        or graph.fieldWritesByNode[node]
        or targets.casts[node] then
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
            message = builtinVersion.global(param.scope, name)
                   or ~'Undefined global `{}`.' % { name },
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
    local checkpoint = ls.await.step(500)
    local targets = writeTargets.getAsync(ast, checkpoint)
    local beforeQuery = ls.await.step(1)
    for _, node in ipairs(param.nodes['read'] or {}) do
        checkpoint()
        local binding = graph.environmentBindings[node]
        local annotation = binding and (graph.declaredTypes[binding] or graph.classTypes[binding])
        local sources = binding and graph.valueReads[node] or nil
        if not binding then
            sources = graph.implicitEnvironmentReads[node]
        end
        if sources == false then
            annotation = nil
        elseif sources and #sources > 0 then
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
        if  annotation
        and not targets.assignments[node] and not targets.functions[node] and not targets.casts[node] then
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
                            message = ~'Undefined environment field `{}`.' % { ast.data[node] },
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
