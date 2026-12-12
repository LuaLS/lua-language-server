local guide = require 'parser.guide'
local blockScope = require 'feature.diagnostic.block-scope'
local newCheckpoint = require 'feature.diagnostic.checkpoint'

local TAG_DEPRECATED = ls.spec.DiagnosticTag.Deprecated

---@type table<LuaParser.Ast, table<string, table<string, true>>>
local methodsBySnapshot = setmetatable({}, { __mode = 'k' })

---@async
---@param ast LuaParser.Ast
---@param checkpoint async fun()
---@return table<string, table<string, true>>
local function getDeprecatedMethods(ast, checkpoint)
    local methods = methodsBySnapshot[ast]
    if methods then
        return methods
    end
    methods = {}
    for node, kind in ipairs(ast.kind) do
        checkpoint()
        if kind == 'cat-deprecated' then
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
    end
    methodsBySnapshot[ast] = methods
    return methods
end

--- 判断语句是否为注解。
---@param kind string
---@return boolean
local function isAnnotation(kind)
    return kind == 'class' or kind:sub(1, 3) == 'cat'
end

--- 收集标记了 `deprecated` 的声明名。
---@async
---@param ast LuaParser.Ast
---@param blocks Feature.Diagnostic.BlockScope
---@return table<integer, true> locals
---@return table<string, true> globals
---@return table<integer, true> fields
local function collectDeprecated(ast, blocks)
    local checkpoint = newCheckpoint(500)
    local locals = {}
    local globals = {}
    local fields = {}

    ---@async
    ---@param statement integer
    local function mark(statement)
        local kind = ast.kind[statement]
        if kind == 'cat-field' then
            local entry = ast.first[statement]
            local name = entry and ast.first[entry]
            if name and ast.kind[name] == 'cat-entry-name' then
                fields[name] = true
            end
        elseif kind == 'local' or kind == 'global' then
            local name = ast.first[statement]
            if ast.kind[name] == 'prefix-attribute' then
                name = ast.next[name]
            end
            while name and ast.kind[name] == 'name' do
                checkpoint()
                if kind == 'local' then
                    locals[name] = true
                else
                    globals[ast.data[name]] = true
                end
                name = ast.next[name]
            end
        elseif kind == 'local-function' then
            locals[ast.first[statement]] = true
        elseif kind == 'function-declaration' or kind == 'global-function' then
            local target = ast.first[statement]
            if ast.kind[target] == 'read' then
                globals[ast.data[target]] = true
            elseif ast.kind[target] == 'field' or ast.kind[target] == 'method'
            or ast.kind[target] == 'safe-field' or ast.kind[target] == 'safe-method' then
                local receiver = ast.first[target]
                local name = receiver and ast.next[receiver]
                if name then
                    fields[name] = true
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
                    globals[ast.data[target]] = true
                end
                target = ast.next[target]
            end
        end
    end

    for _, info in ipairs(blocks.list) do
        checkpoint()
        local statement = ast.first[info.node]
        local group, deprecated
        while statement do
            checkpoint()
            local kind = ast.kind[statement]
            local statementGroup = ast.annotationGroups[statement]
            if isAnnotation(kind) then
                if statementGroup ~= group then
                    group = statementGroup
                    deprecated = nil
                end
                if kind == 'cat-deprecated' then
                    deprecated = true
                end
                if kind == 'cat-field' and deprecated and group then
                    mark(statement)
                    deprecated = nil
                end
            else
                if deprecated and group then
                    mark(statement)
                end
                group, deprecated = nil, nil
            end
            statement = ast.next[statement]
        end
    end
    return locals, globals, fields
end

--- 收集赋值目标，写点不算引用。
---@async
---@param ast LuaParser.Ast
---@return table<integer, true>
local function writeTargets(ast)
    local checkpoint = newCheckpoint(500)
    local targets = {}
    for node, kind in ipairs(ast.kind) do
        checkpoint()
        if kind == 'assign' then
            local target = ast.first[node]
            for _ = 1, ast.data[node] do
                checkpoint()
                if not target then
                    break
                end
                if ast.kind[target] ~= 'field' and ast.kind[target] ~= 'safe-field'
                and ast.kind[target] ~= 'method' and ast.kind[target] ~= 'safe-method' then
                    targets[target] = true
                end
                target = ast.next[target]
            end
        elseif kind == 'function-declaration' or kind == 'global-function' then
            local target = ast.first[node]
            if target then
                targets[target] = true
            end
        end
    end
    return targets
end

---@async
---@param param Feature.Diagnostic.Param
---@param callback fun(diag: Feature.Diagnostic)
local function deprecatedProvider(param, callback)
    local ast = param.ast
    local vm = param.scope.vm
    local graph = vm:getGraph(param.uri)
    local blocks = blockScope.build(ast)
    local locals, globals, fields = collectDeprecated(ast, blocks)
    local targets = writeTargets(ast)
    local deprecatedFieldsBySource = {}
    local deprecatedMethods = {}
    local checkpoint = newCheckpoint(500)
    local beforeQuery = newCheckpoint(1)
    local snapshots = {}
    for source, sourceAst in pairs(vm.files) do
        if source ~= param.uri then
            snapshots[#snapshots+1] = sourceAst
        end
    end
    for _, sourceAst in ipairs(snapshots) do
        checkpoint()
        local methods = getDeprecatedMethods(sourceAst, checkpoint)
        if next(methods) then
            deprecatedMethods[#deprecatedMethods+1] = methods
        end
    end
    for node, kind in ipairs(ast.kind) do
        checkpoint()
        if (kind == 'read' or kind == 'field' or kind == 'method') and not targets[node] then
            local declaration = graph?.definitions?[node]
            local deprecated
            if declaration then
                deprecated = locals[declaration]
            elseif kind == 'read' then
                deprecated = globals[ast.data[node]]
            end
            if not deprecated and kind ~= 'read' then
                beforeQuery()
                local definitions = vm:getFieldDefinitions(param.uri, node)
                if definitions then
                    local sources = {}
                    for source in pairs(definitions) do
                        sources[#sources+1] = source
                    end
                    for _, source in ipairs(sources) do
                        local nodes = definitions[source]
                        for _, definition in ipairs(nodes) do
                            checkpoint()
                            if fields[definition] then
                                deprecated = true
                                break
                            end
                            if source ~= param.uri then
                                local sourceAst = vm.files[source]
                                if sourceAst then
                                    local sourceFields = deprecatedFieldsBySource[source]
                                    if not sourceFields then
                                        local _, _, collectedFields = collectDeprecated(
                                            sourceAst, blockScope.build(sourceAst)
                                        )
                                        sourceFields = collectedFields
                                        deprecatedFieldsBySource[source] = sourceFields
                                    end
                                    if sourceFields[definition] then
                                        deprecated = true
                                        break
                                    end
                                end
                            end
                        end
                        if deprecated then
                            break
                        end
                    end
                end
                if not deprecated and #deprecatedMethods > 0 then
                    local receiver = ast.first[node]
                    local key = receiver and ast.next[receiver]
                    local root = ls.vm.fieldPathRoot(ast, node)
                    local rootName = root and ast.data[root]
                    local keyName = key and ast.data[key]
                    if rootName and keyName then
                        for _, methods in ipairs(deprecatedMethods) do
                            checkpoint()
                            if methods[rootName]?[keyName] then
                                deprecated = true
                                break
                            end
                        end
                    end
                end
            end
            if deprecated then
                local rangeNode = node
                if kind == 'field' or kind == 'method' then
                    rangeNode = ast.next[ast.first[node]]
                end
                local start, finish = guide.getRange(ast, rangeNode)
                callback {
                    code    = 'deprecated',
                    level   = 0,
                    start   = start,
                    finish  = finish,
                    message = 'Deprecated.',
                    tags    = { TAG_DEPRECATED },
                }
            end
        end
    end
end

ls.feature.provider.diagnostic(deprecatedProvider)
