local blockScope = require 'feature.diagnostic.block-scope'
local fieldKey = require 'vm.field-key'
local M = {}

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

--- 收集标记了 `deprecated` 的声明名。
---@async
---@param ast LuaParser.Ast
---@param blocks Feature.Diagnostic.BlockScope
---@return table<integer, Feature.Deprecation> locals
---@return table<integer, Feature.Deprecation> globals
---@return table<integer, Feature.Deprecation> fields
---@return table<integer, Feature.Deprecation> assignments
local function collectDeprecated(ast, blocks)
    local checkpoint = ls.await.step(500)
    local locals = {}
    local globals = {}
    local fields = {}
    local assignments = {}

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
                elseif ast.kind[target] == 'field' or ast.kind[target] == 'index' then
                    local name = fieldKey.writeName(ast, target)
                    if name then assignments[name] = detail end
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
    return locals, globals, fields, assignments
end

---@alias Feature.DeprecatedIndex {
---    locals: table<integer, Feature.Deprecation>,
---    globals: table<integer, Feature.Deprecation>,
---    fields: table<integer, Feature.Deprecation>,
---    assignments: table<integer, Feature.Deprecation>,
---    methods: table<string, table<string, true>>,
---}

---@type table<LuaParser.Ast, Feature.DeprecatedIndex>
local bySnapshot = setmetatable({}, { __mode = 'k' })

--- 读取已为当前快照建立的弃用标记索引。
---@param ast LuaParser.Ast
---@return Feature.DeprecatedIndex?
function M.cached(ast)
    return bySnapshot[ast]
end

--- 只为含弃用标记的快照构建块作用域并索引声明。
---@async
---@param ast LuaParser.Ast
---@param marks integer[]
---@param checkpoint async fun()
---@return Feature.DeprecatedIndex
function M.declarations(ast, marks, checkpoint)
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
    local locals, globals, fields, assignments = collectDeprecated(ast, blockScope.build(ast))
    local index = { locals = locals, globals = globals, fields = fields, methods = methods, assignments = assignments }
    bySnapshot[ast] = index
    return index
end

return M
