---@alias VM.SnapshotDeclarations { lists: table<string, integer[]>, permissions?: VM.MemberPermissions, patterns?: string }

local memberNames = require 'vm.member-names'
local mergeVisibility = require 'parser.visibility'

--- 读取首个局部名称，跳过前置属性。
---@param ast LuaParser.Ast
---@param statement integer
---@return integer?
local function firstLocalName(ast, statement)
    local first = ast.first[statement]
    return ast.kind[first] == 'prefix-attribute' and ast.next[first] or first
end

--- 读取类或别名及其文件内可见性。
---@param ast LuaParser.Ast
---@param nodeId integer
---@param nameNode? integer
---@return string? name
---@return boolean fileLocal
local function annotationName(ast, nodeId, nameNode)
    local attributes = ast.first[nodeId]
    local fileLocal = false
    if ast.kind[attributes] == 'cat-attributes' then
        local attribute = ast.first[attributes]
        while attribute do
            if ast.data[attribute] == 'local' then
                fileLocal = true
            end
            attribute = ast.next[attribute]
        end
        if not nameNode then
            nameNode = ast.next[attributes]
        end
    end
    return ast.data[nameNode or attributes], fileLocal
end

--- 判断目标是否由下标或字段名定位。
---@param kind string
---@return boolean
local function isFieldTarget(kind)
    return kind == 'field' or kind == 'safe-field' or kind == 'index'
end

--- 识别裸名称与显式环境字段。
---@param ast LuaParser.Ast
---@param nodeId integer
---@return string? name
---@return integer? receiver
local function environmentName(ast, nodeId)
    local kind = ast.kind[nodeId]
    if kind == 'read' then
        return ast.data[nodeId]
    end
    if kind == 'field' then
        local receiver = ast.first[nodeId]
        local field = ast.next[receiver]
        if  ast.kind[receiver] == 'read'
        and ast.data[receiver] == '_ENV'
        and ast.kind[field] == 'field-name' then
            return ast.data[field], receiver
        end
    end
end

--- 拆出静态字段路径的裸名根与字面量键。
---@param ast LuaParser.Ast
---@param nodeId integer
---@return integer? root
---@return (string|number|boolean)[]? path
local function environmentRoot(ast, nodeId)
    local path = {}
    local node = nodeId
    while ast.kind[node] == 'field' or ast.kind[node] == 'safe-field'
    or ast.kind[node] == 'method' or ast.kind[node] == 'safe-method'
    or ast.kind[node] == 'index' do
        local receiver = ast.first[node]
        local keyNode = receiver and ast.next[receiver]
        local kind = ast.kind[keyNode]
        local key
        if kind == 'field-name' or kind == 'string' or kind == 'integer'
        or kind == 'float' or kind == 'boolean' then
            key = ast.data[keyNode]
        end
        if key == nil then
            return
        end
        table.insert(path, 1, key)
        node = assert(receiver)
    end
    if ast.kind[node] == 'read' then
        return node, path
    end
end

--- 收集快照对跨文件声明索引的贡献。
---@param ast LuaParser.Ast
---@param matchName? VM.MemberMatcher
---@return table<string, integer[]>
---@return VM.MemberPermissions?
local function collect(ast, matchName)
    local declarations = {}
    local permissions, explicitMethods
    ---@param name string
    ---@param nodeId integer
    local function add(name, nodeId)
        local nodes = declarations[name] or {}
        nodes[#nodes+1] = nodeId
        declarations[name] = nodes
    end
    for nodeId, kind in ipairs(ast.kind) do
        if kind == 'class' then
            local name, fileLocal = annotationName(ast, nodeId, nodeId)
            if name and not fileLocal then
                add('class:' .. name, nodeId)
            end
        elseif kind == 'cat-name' or kind == 'cat-see-name' then
            local name = ast.data[nodeId]
            if type(name) == 'string' then add('type-use:' .. name, nodeId) end
        elseif kind == 'cat-field' then
            local entry, visibility = memberNames.field(ast, nodeId)
            local key = ast.first[entry]
            if type(ast.data[key]) == 'string' then
                local name = ast.data[key]
                if not visibility and matchName and ast.kind[key] == 'cat-entry-name' then
                    visibility = matchName(name)
                    if visibility then
                        permissions = permissions or {}
                        permissions[entry] = visibility
                    end
                end
                if visibility and visibility ~= 'public' then add('restricted:' .. name, nodeId) end
            end
        elseif kind == 'cat-private' or kind == 'cat-protected' or kind == 'cat-package'
        or matchName and kind == 'cat-public' then
            local statement = ast.next[nodeId]
            while statement and ast.annotationGroups[statement] do
                statement = ast.next[statement]
            end
            local member = ast.first[statement]
            local assigned = ast.kind[statement] == 'assign' and ast.data[statement] == 1 and ast.kind[member] == 'field'
            if assigned or ast.kind[statement] == 'function-declaration' or ast.kind[statement] == 'global-function' then
                local name = ast.data[ast.next[ast.first[member]]]
                if assigned and type(name) == 'string' then
                    permissions = permissions or {}
                    permissions[member] = mergeVisibility(permissions[member], kind:sub(5))
                end
                if matchName and member then
                    explicitMethods = explicitMethods or {}
                    explicitMethods[member] = true
                end
                if kind ~= 'cat-public' and type(name) == 'string' then
                    add('restricted:' .. name, member)
                end
            end
        elseif kind == 'cat-operator' and ast.data[nodeId] then
            add('operator:' .. ast.data[nodeId], nodeId)
        elseif kind == 'cat-version' then
            local payload = ast.data[ast.first[nodeId]]
            if type(payload) == 'string' and payload:find('^%s*[%a_][%w_.%-]*%s+') then
                add('version:declaration', nodeId)
            end
        elseif kind == 'cat-writes' then
            add('writes:declaration', nodeId)
        elseif kind == 'call' then
            if not declarations['writes:call'] then add('writes:call', nodeId) end
            local first = ast.next[ast.first[nodeId]]
            if ast.next[first] then
                local arg = first
                while arg do
                    if ast.kind[arg] == 'string' and type(ast.data[arg]) == 'string' then
                        add('write-key:' .. ast.data[arg], nodeId)
                    end
                    arg = ast.next[arg]
                end
            end
        elseif kind == 'cat-declareclass' then
            add('factory:declaration', nodeId)
        elseif kind == 'local' then
            local binding = firstLocalName(ast, nodeId)
            local value = binding
            while ast.kind[value] == 'name' do
                value = ast.next[value]
            end
            while value and ast.kind[binding] == 'name' do
                if ast.kind[value] == 'call' then
                    local argument = ast.next[ast.first[value]]
                    while argument do
                        if ast.kind[argument] == 'string' and type(ast.data[argument]) == 'string' then
                            add('factory-call:' .. ast.data[argument], binding)
                        end
                        argument = ast.next[argument]
                    end
                end
                binding = ast.next[binding]
                value = ast.next[value]
            end
        elseif kind == 'cat-deprecated' then
            add('deprecated', nodeId)
        elseif kind == 'cat-alias' then
            local name, fileLocal = annotationName(ast, nodeId)
            if name and not fileLocal then
                add('alias:' .. name, nodeId)
            end
        elseif kind == 'assign' or kind == 'compound-assign' then
            local target = ast.first[nodeId]
            if kind == 'compound-assign' then target = ast.next[target] end
            for _ = 1, ast.data[nodeId] do
                if not target then
                    break
                end
                local name = environmentName(ast, target)
                if not name then
                    local root = environmentRoot(ast, target)
                    name = root and ast.data[root]
                end
                if name then
                    add('global:' .. name, target)
                    add('write-alias:' .. name, target)
                end
                local receiver = ast.first[target]
                local key = receiver and ast.next[receiver]
                if isFieldTarget(ast.kind[target])
                and (ast.kind[key] == 'field-name' or ast.kind[key] == 'string')
                and type(ast.data[key]) == 'string' then
                    add('field-write:' .. ast.data[key], target)
                end
                target = ast.next[target]
            end
        elseif kind == 'read' then
            local name = ast.data[nodeId]
            if type(name) == 'string' then
                add('name-use:' .. name, nodeId)
            end
        elseif kind == 'global' then
            local name = firstLocalName(ast, nodeId)
            while name and ast.kind[name] == 'name' do
                add('global:' .. ast.data[name], name)
                add('name-use:' .. ast.data[name], name)
                name = ast.next[name]
            end
        elseif kind == 'function-declaration' or kind == 'global-function' then
            local target = ast.first[nodeId]
            if target then
                local name = environmentName(ast, target)
                if name then
                    add('global:' .. name, target)
                else
                    local root = environmentRoot(ast, target)
                    if root and ast.data[root] then
                        add('global-member:' .. ast.data[root], target)
                    end
                end
                local receiver = ast.first[target]
                local key = receiver and ast.next[receiver]
                if (ast.kind[target] == 'field' or ast.kind[target] == 'method')
                and type(ast.data[key]) == 'string' then
                    local name = ast.data[key]
                    add('field-write:' .. name, target)
                    if matchName and not explicitMethods?[target] then
                        local visibility = matchName(name)
                        if visibility then
                            permissions = permissions or {}
                            permissions[target] = visibility
                            add('restricted:' .. name, target)
                        end
                    end
                end
            end
        end
    end
    local statement = ast.first[ast.root]
    while statement do
        local kind = ast.kind[statement]
        if kind == 'cat-meta' then
            add('meta:file', statement)
            if ast.first[statement] then
                add('meta:module', ast.first[statement])
            end
        elseif kind == 'local' then
            local name = firstLocalName(ast, statement)
            while name and ast.kind[name] == 'name' do
                add(ast.data[name], name)
                name = ast.next[name]
            end
        end
        statement = ast.next[statement]
    end
    return declarations, permissions
end

return {
    firstLocalName = firstLocalName,
    annotationName = annotationName,
    isFieldTarget = isFieldTarget,
    environmentName = environmentName,
    environmentRoot = environmentRoot,
    collect = collect,
}
