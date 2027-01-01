local writeTargets = require 'feature.write-targets'
local guide = require 'parser.guide'
local globalSource = require 'vm.global-source'
local blockScope = require 'feature.diagnostic.block-scope'
local meta = require 'feature.diagnostic.meta'

local TAG_DEPRECATED = ls.spec.DiagnosticTag.Deprecated

--- 判断语句是否为注解。
---@param kind string
---@return boolean
local function isAnnotation(kind)
    return kind == 'class' or kind:sub(1, 3) == 'cat'
end

---@alias Feature.Deprecation true|string

---@param ast LuaParser.Ast
---@param node integer
---@return Feature.Deprecation
local function deprecation(ast, node)
    local payload = ast.first[node]
    if ast.kind[payload] ~= 'cat-payload' then return true end
    local text = ast.data[payload]:gsub('^#[ \t]+', ''):gsub('[ \t]+$', '')
    if text == '' or text == '#' then return true end
    return text
end

---@param previous? Feature.Deprecation
---@param current Feature.Deprecation
---@return Feature.Deprecation
local function combine(previous, current)
    if previous and previous ~= current then return true end
    return current
end

--- 收集标记了 `deprecated` 的声明名。
---@async
---@param ast LuaParser.Ast
---@param blocks Feature.Diagnostic.BlockScope
---@return table<integer, Feature.Deprecation> locals
---@return table<integer, Feature.Deprecation> globals
---@return table<integer, Feature.Deprecation> fields
local function collectDeprecated(ast, blocks)
    local checkpoint = ls.await.step(500)
    local locals = {}
    local globals = {}
    local fields = {}

    ---@async
    ---@param statement integer
    ---@param detail Feature.Deprecation
    local function mark(statement, detail)
        local kind = ast.kind[statement]
        if kind == 'cat-field' then
            local entry = ast.first[statement]
            local name = entry and ast.first[entry]
            if name and ast.kind[name] == 'cat-entry-name' then
                fields[name] = detail
            end
        elseif kind == 'local' or kind == 'global' then
            local name = ast.first[statement]
            if ast.kind[name] == 'prefix-attribute' then
                name = ast.next[name]
            end
            while name and ast.kind[name] == 'name' do
                checkpoint()
                if kind == 'local' then
                    locals[name] = detail
                else
                    globals[name] = detail
                end
                name = ast.next[name]
            end
        elseif kind == 'local-function' then
            locals[ast.first[statement]] = detail
        elseif kind == 'function-declaration' or kind == 'global-function' then
            local target = ast.first[statement]
            if ast.kind[target] == 'read' then
                globals[target] = detail
            elseif ast.kind[target] == 'field' or ast.kind[target] == 'method'
            or ast.kind[target] == 'safe-field' or ast.kind[target] == 'safe-method' then
                local receiver = ast.first[target]
                local name = receiver and ast.next[receiver]
                if name then
                    fields[name] = detail
                end
            end
        elseif kind == 'assign' then
            local target = ast.first[statement]
            for _ = 1, ast.data[statement] do
                checkpoint()
                if not target then
                    break
                end
                if ast.kind[target] == 'read' then
                    globals[target] = detail
                end
                target = ast.next[target]
            end
        end
    end

    for _, info in ipairs(blocks.list) do
        checkpoint()
        local statement = ast.first[info.node]
        local group, deprecated, deprecatedClass
        while statement do
            checkpoint()
            local kind = ast.kind[statement]
            local statementGroup = ast.annotationGroups[statement]
            if isAnnotation(kind) then
                if statementGroup ~= group then
                    group = statementGroup
                    deprecated, deprecatedClass = nil, nil
                end
                if kind == 'cat-deprecated' then
                    deprecated = deprecation(ast, statement)
                elseif kind == 'class' then
                    deprecatedClass, deprecated = deprecated, nil
                elseif kind == 'cat-field' and deprecated and group then
                    mark(statement, deprecated)
                    deprecated = nil
                end
            else
                local detail = deprecated or not ast.detachedStatements?[statement] and deprecatedClass
                if group and detail then
                    mark(statement, detail)
                end
                group, deprecated, deprecatedClass = nil, nil, nil
            end
            statement = ast.next[statement]
        end
    end
    return locals, globals, fields
end

---@alias Feature.DeprecatedIndex {
---    locals: table<integer, Feature.Deprecation>,
---    globals: table<integer, Feature.Deprecation>,
---    fields: table<integer, Feature.Deprecation>,
---    methods: table<string, table<string, true>>,
---}

---@type table<LuaParser.Ast, Feature.DeprecatedIndex>
local bySnapshot = setmetatable({}, { __mode = 'k' })

--- 大部分文件没有弃用标记，只有含标记的快照需要构建块作用域。
---@async
---@param ast LuaParser.Ast
---@param marks integer[]
---@param checkpoint async fun()
---@return Feature.DeprecatedIndex
local function declarations(ast, marks, checkpoint)
    local cached = bySnapshot[ast]
    if cached then
        return cached
    end
    local methods = {}
    for _, node in ipairs(marks) do
        checkpoint()
        local statement = ast.next[node]
        local statementKind = statement and ast.kind[statement]
        if statementKind == 'function-declaration' or statementKind == 'global-function' then
            local target = ast.first[statement]
            local targetKind = target and ast.kind[target]
            if targetKind == 'field' or targetKind == 'method' then
                local receiver = ast.first[target]
                local key = receiver and ast.next[receiver]
                local rootName = receiver and ast.data[receiver]
                local keyName = key and ast.data[key]
                if type(rootName) == 'string' and type(keyName) == 'string' then
                    local keys = methods[rootName]
                    if not keys then
                        keys = {}
                        methods[rootName] = keys
                    end
                    keys[keyName] = true
                end
            end
        end
    end
    local locals, globals, fields = collectDeprecated(ast, blockScope.build(ast))
    local index = { locals = locals, globals = globals, fields = fields, methods = methods }
    bySnapshot[ast] = index
    return index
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
        local index = declarations(sourceAst, snapshot.marks, checkpoint)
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
local emptyIndex = { locals = {}, globals = {}, fields = {}, methods = {} }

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
    local current = bySnapshot[ast] or emptyIndex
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
