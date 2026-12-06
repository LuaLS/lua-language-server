local guide = require 'parser.guide'
local blockScope = require 'feature.diagnostic.block-scope'

local TAG_DEPRECATED = ls.spec.DiagnosticTag.Deprecated

--- 判断语句是否为注解。
---@param kind string
---@return boolean
local function isAnnotation(kind)
    return kind == 'class' or kind:sub(1, 3) == 'cat'
end

--- 收集标记了 `deprecated` 的声明名。
---@param ast LuaParser.Ast
---@param blocks Feature.Diagnostic.BlockScope
---@return table<integer, true> locals
---@return table<string, true> globals
---@return table<integer, true> fields
local function collectDeprecated(ast, blocks)
    local locals = {}
    local globals = {}
    local fields = {}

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
        local statement = ast.first[info.node]
        local group, deprecated
        while statement do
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
---@param ast LuaParser.Ast
---@return table<integer, true>
local function writeTargets(ast)
    local targets = {}
    for node, kind in ipairs(ast.kind) do
        if kind == 'assign' then
            local target = ast.first[node]
            for _ = 1, ast.data[node] do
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
    local graph = param.scope.vm:getGraph(param.uri)
    local blocks = blockScope.build(ast)
    local locals, globals, fields = collectDeprecated(ast, blocks)
    local targets = writeTargets(ast)
    for node, kind in ipairs(ast.kind) do
        if (kind == 'read' or kind == 'field' or kind == 'method') and not targets[node] then
            local declaration = graph?.definitions?[node]
            local deprecated
            if declaration then
                deprecated = locals[declaration]
            elseif kind == 'read' then
                deprecated = globals[ast.data[node]]
            end
            if not deprecated and kind ~= 'read' then
                local definitions = param.scope.vm:getFieldDefinitions(param.uri, node)
                if definitions then
                    for source, nodes in pairs(definitions) do
                        for _, definition in ipairs(nodes) do
                            if fields[definition] then
                                deprecated = true
                                break
                            end
                            if source == param.uri then
                                goto NEXT_DEPRECATED_DEFINITION
                            end
                            local sourceAst = param.scope.vm.files[source]
                            if sourceAst then
                                for sourceNode, sourceKind in ipairs(sourceAst.kind) do
                                    if sourceKind == 'cat-field' then
                                        local entry = sourceAst.first[sourceNode]
                                        local name = entry and sourceAst.first[entry]
                                        if name == definition then
                                            local group = sourceAst.annotationGroups[sourceNode]
                                            if group then
                                                for previous, previousKind in ipairs(sourceAst.kind) do
                                                    if previousKind == 'cat-deprecated'
                                                    and sourceAst.annotationGroups[previous] == group then
                                                        deprecated = true
                                                        break
                                                    end
                                                end
                                            end
                                        end
                                    elseif sourceKind == 'function-declaration'
                                    or sourceKind == 'global-function' then
                                        local target = sourceAst.first[sourceNode]
                                        if target and (sourceAst.kind[target] == 'field' or sourceAst.kind[target] == 'method') then
                                            local receiver = sourceAst.first[target]
                                            local name = receiver and sourceAst.next[receiver]
                                            if name == definition then
                                                local group = sourceAst.annotationGroups[sourceNode]
                                                if group then
                                                    for previous, previousKind in ipairs(sourceAst.kind) do
                                                        if previousKind == 'cat-deprecated'
                                                        and sourceAst.annotationGroups[previous] == group then
                                                            deprecated = true
                                                            break
                                                        end
                                                    end
                                                end
                                            end
                                        end
                                    end
                                    if deprecated then
                                        break
                                    end
                                end
                            end
                            ::NEXT_DEPRECATED_DEFINITION::
                        end
                        if deprecated then
                            break
                        end
                    end
                end
                if not deprecated then
                    local receiver = ast.first[node]
                    local key = receiver and ast.next[receiver]
                    local root, path = ls.vm.fieldPathRoot(ast, node)
                    local rootName = root and ast.data[root]
                    local keyName = key and ast.data[key]
                    if rootName and keyName then
                        for source, sourceAst in pairs(param.scope.vm.files) do
                            if source ~= param.uri then
                                for sourceNode, sourceKind in ipairs(sourceAst.kind) do
                                    if sourceKind == 'function-declaration'
                                    or sourceKind == 'global-function' then
                                        local target = sourceAst.first[sourceNode]
                                        if target and (sourceAst.kind[target] == 'field' or sourceAst.kind[target] == 'method') then
                                            local methodReceiver = sourceAst.first[target]
                                            local name = methodReceiver and sourceAst.next[methodReceiver]
                                            if name and sourceAst.data[name] == keyName then
                                                local methodRoot = sourceAst.data[methodReceiver]
                                                if methodRoot == rootName then
                                                    for previous, previousKind in ipairs(sourceAst.kind) do
                                                        if previousKind == 'cat-deprecated'
                                                        and sourceAst.next[previous] == sourceNode then
                                                            deprecated = true
                                                            break
                                                        end
                                                    end
                                                end
                                            end
                                        end
                                    end
                                end
                            end
                            if deprecated then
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
