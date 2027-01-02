local writeTargets = require 'feature.write-targets'
local guide = require 'parser.guide'
local globalSource = require 'vm.global-source'
local deprecation = require 'feature.deprecation'
local meta = require 'feature.diagnostic.meta'

local TAG_DEPRECATED = ls.spec.DiagnosticTag.Deprecated

---@param previous? Feature.Deprecation
---@param current Feature.Deprecation
---@return Feature.Deprecation
local function combine(previous, current)
    if previous and previous ~= current then return true end
    return current
end

--- 节点编号只在定义所属的 AST 内有效。
---@async
---@param definitions VM.Declarations
---@param fieldsBySource table<Uri, table<integer, Feature.Deprecation>>
---@param checkpoint async fun()
---@return Feature.Deprecation?
local function fieldDeprecation(definitions, fieldsBySource, checkpoint)
    local found
    local unmarked = false
    for source, nodes in pairs(definitions) do
        local fields = fieldsBySource[source]
        for _, node in ipairs(nodes) do
            checkpoint()
            local detail = fields?[node]
            if detail then
                found = combine(found, detail)
            else
                unmarked = true
            end
            if found == true or found and unmarked then return true end
        end
    end
    return found
end

---@class Feature.WorkspaceDeprecated
---@field generation integer
---@field fields table<Uri, table<integer, Feature.Deprecation>>
---@field names table<string, true>
---@field globals table<string, table<Uri, table<integer, Feature.Deprecation>>>
---@field methods table<string, table<string, Uri|true>>

---@type table<VM, Feature.WorkspaceDeprecated>
local workspaceIndexes = ls.util.weakKTable()

---@async
---@param vm VM
---@param checkpoint async fun()
---@return Feature.WorkspaceDeprecated
local function workspaceIndex(vm, checkpoint)
    local cached = workspaceIndexes[vm]
    local generation = vm.generation
    if cached and cached.generation == generation then return cached end
    local deprecatedMethods = {}
    local globals = {}
    local fieldsBySource = {}
    local fieldNames = {}
    -- 让出前复制快照引用，避免遍历期间 VM 发布或撤销文件。
    local snapshots = {}
    for source, marks in pairs(vm.declarations.deprecated or {}) do
        snapshots[source] = { ast = assert(vm.files[source]), marks = marks }
    end
    for source, snapshot in pairs(snapshots) do
        checkpoint()
        local sourceAst = snapshot.ast
        local index = deprecation.declarations(sourceAst, snapshot.marks, checkpoint)
        for node in pairs(index.globals) do
            local name = sourceAst.data[node]
            local sources = globals[name] or {}
            sources[source] = index.globals
            globals[name] = sources
        end
        if next(index.fields) then
            fieldsBySource[source] = index.fields
            for node in pairs(index.fields) do
                local name = sourceAst.data[node]
                if type(name) == 'string' then
                    fieldNames[name] = true
                end
            end
        end
        for root, methods in pairs(index.methods) do
            local names = deprecatedMethods[root] or {}
            for name in pairs(methods) do
                names[name] = names[name] and true or source
            end
            deprecatedMethods[root] = names
        end
    end
    local index = { generation = generation, fields = fieldsBySource, names = fieldNames, methods = deprecatedMethods, globals = globals }
    if generation == vm.generation then workspaceIndexes[vm] = index end
    return index
end

---@type Feature.DeprecatedIndex
local emptyIndex = { locals = {}, globals = {}, fields = {}, methods = {}, assignments = {} }

---@async
---@param ast LuaParser.Ast
---@param checkpoint async fun()
---@return table<integer, true>
local function declarationReads(ast, checkpoint)
    local reads = {}
    local statement = ast.first[ast.root]
    while statement do
        checkpoint()
        local kind = ast.kind[statement]
        local target = ast.first[statement]
        if kind == 'return' and ast.kind[target] == 'read' and not ast.next[target] then
            reads[target] = true
        elseif kind == 'function-declaration' or kind == 'global-function' or kind == 'assign' then
            for _ = 1, kind == 'assign' and ast.data[statement] or 1 do
                if not target then break end
                local root = ls.vm.fieldPathRoot(ast, target)
                if root and root ~= target then reads[root] = true end
                target = ast.next[target]
            end
        end
        statement = ast.next[statement]
    end
    return reads
end

---@async
---@param vm VM
---@param uri Uri
---@param node integer
---@param name string
---@param sources table<Uri, table<integer, Feature.Deprecation>>
---@return boolean|string
local function deprecatedGlobal(vm, uri, node, name, sources)
    local ast = vm.files[uri]
    if not ast then return false end
    local offset = guide.getRange(ast, node)
    local writes = vm:getSharedEnvironmentWrites(uri, node, name, offset)
    if not writes then return false end
    local found
    for source, target in pairs(writes) do
        local graph = vm:getBindings(source)
        if not graph then return false end
        local binding = target
        if globalSource.isMember(graph, target, name) then
            local declarations = vm:getDeclarations('global:' .. name)
            local _, root = globalSource.rootAt(vm, source, graph, name, declarations?[source], target, source == uri and offset or nil)
            binding = root
        end
        if binding then
            local detail = sources[source]?[binding]
            if not detail then return false end
            found = combine(found, detail)
        end
    end
    return found or false
end

---@async
---@param param Feature.Diagnostic.Param
---@param callback fun(diag: Feature.Diagnostic)
local function deprecatedProvider(param, callback)
    local ast = param.ast
    local vm = param.scope.vm
    if not vm.declarations.deprecated then return end
    local checkpoint = ls.await.step(500)
    local workspace = workspaceIndex(vm, checkpoint)
    local current = deprecation.cached(ast) or emptyIndex
    local deprecatedMethods = workspace.methods
    local fieldsBySource = workspace.fields
    local fieldNames = workspace.names
    local hasFields = next(fieldsBySource) ~= nil
    if not hasFields and not next(deprecatedMethods) and not next(current.locals) and not next(workspace.globals) then
        return
    end
    local graph = vm:getGraph(param.uri)
    local targets = writeTargets.getAsync(ast, checkpoint)
    local ignoredReads
    if (next(current.locals) or next(current.globals)) and meta.isFile(param.scope, param.uri) then
        ignoredReads = declarationReads(ast, checkpoint)
    end
    local beforeQuery = ls.await.step(1)
    for node, kind in ipairs(ast.kind) do
        checkpoint()
        -- 弃用字段的赋值也需要报告，函数声明名和普通变量写入除外。
        if  (kind == 'read' or kind == 'field' or kind == 'method')
        and not targets.functions[node]
        and not (kind == 'read' and (targets.assignments[node] or ignoredReads?[node])) then
            local declaration = graph?.definitions?[node]
            local deprecated
            if declaration then
                deprecated = current.locals[declaration]
            elseif kind == 'read' then
                local name = ast.data[node]
                local sources = workspace.globals[name]
                if sources and graph and ls.vm.sharedGlobalName(graph, ast, node) then
                    beforeQuery()
                    deprecated = deprecatedGlobal(vm, param.uri, node, name, sources)
                end
            end
            if not deprecated and kind ~= 'read' then
                local receiver = ast.first[node]
                local key = receiver and ast.next[receiver]
                local keyName = key and ast.data[key]
                -- 仅排除不匹配的静态名称。下标表达式交给 VM 求值，重名仍需核对来源。
                if hasFields and (ast.kind[key] ~= 'field-name' or fieldNames[keyName]) then
                    beforeQuery()
                    local definitions = vm:getFieldDefinitions(param.uri, node)
                    deprecated = definitions and fieldDeprecation(definitions, fieldsBySource, checkpoint)
                end
                if not deprecated and next(deprecatedMethods) then
                    local root = ls.vm.fieldPathRoot(ast, node)
                    local rootName = root and ast.data[root]
                    if rootName and keyName then
                        local source = deprecatedMethods[rootName]?[keyName]
                        deprecated = source and source ~= param.uri
                    end
                end
            end
            if deprecated then
                local rangeNode = node
                if kind == 'field' or kind == 'method' then
                    rangeNode = ast.next[ast.first[node]] or node
                end
                local start, finish = guide.getRange(ast, rangeNode)
                local message = ~'Deprecated.'
                if type(deprecated) == 'string' then message = message .. ' ' .. deprecated end
                callback {
                    code    = 'deprecated',
                    level   = 0,
                    start   = start,
                    finish  = finish,
                    message = message,
                    tags    = { TAG_DEPRECATED },
                }
            end
        end
    end
end

ls.feature.provider.diagnostic(deprecatedProvider)
