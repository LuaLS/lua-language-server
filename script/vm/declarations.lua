---@alias VM.StoredNodes integer[]|string
---@alias VM.SnapshotDeclarations { lists: table<string, VM.StoredNodes>, permissions?: VM.MemberPermissions, patterns?: string }

local basicTypes = require 'vm.basic-types'
local memberNames = require 'vm.member-names'
local fieldKeys = require 'vm.field-key'
local mergeVisibility = require 'parser.visibility'

---@param ast LuaParser.Ast
---@param node? integer
---@return boolean
local function objectType(ast, node)
    while ast.kind[node] == 'cat-paren' or ast.kind[node] == 'cat-optional' or ast.kind[node] == 'cat-described' do
        node = ast.first[node]
    end
    local kind = ast.kind[node]
    if kind == 'cat-name' then return not basicTypes[ast.data[node]] end
    return kind ~= nil and kind ~= 'cat-array' and kind ~= 'cat-function' and kind ~= 'cat-table'
       and kind ~= 'cat-integer' and kind ~= 'cat-float' and kind ~= 'cat-boolean' and kind ~= 'cat-string'
end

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
        if kind == 'field-name' then
            key = ast.data[keyNode]
        else
            key = fieldKeys.literalOf(ast, keyNode)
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
    ---@type table<string, integer[]>
    local declarations = {}
    local permissions, explicitMembers, fieldOwner
    ---@param name string
    ---@param nodeId integer
    local function add(name, nodeId)
        local nodes = declarations[name] or {}
        nodes[#nodes+1] = nodeId
        declarations[name] = nodes
    end
    ---@param target integer
    ---@param name string
    local function indexVisibility(target, name)
        if not matchName or explicitMembers?[target] then return end
        local visibility = matchName(name)
        if visibility then
            permissions = permissions or {}
            permissions[target] = visibility
            add('restricted:' .. name, target)
        end
    end
    local function indexNestedWrite(receiver, target)
        if not isFieldTarget(ast.kind[receiver]) then return end
        local parent = ast.first[receiver]
        local key = ast.next[parent]
        local fixed = ast.kind[key] == 'field-name' and ast.data[key] or fieldKeys.literalOf(ast, key)
        if type(fixed) ~= 'string' then return end
        local name = 'nested-write:' .. fixed
        if not declarations[name] then add(name, target) end
    end
    ---@param call integer
    ---@param candidate integer
    local function indexFactory(call, candidate)
        local argument = ast.next[ast.first[call]]
        while argument do
            if ast.kind[argument] == 'string' and type(ast.data[argument]) == 'string' then
                local key = 'factory-call:' .. ast.data[argument]
                local nodes = declarations[key]
                if not nodes or nodes[#nodes] ~= candidate then
                    add(key, candidate)
                end
            end
            argument = ast.next[argument]
        end
    end
    for nodeId, kind in ipairs(ast.kind) do
        if kind == 'class' then
            local name, fileLocal = annotationName(ast, nodeId, nodeId)
            fieldOwner = name and nodeId
            if name then
                add((fileLocal and 'local-type:' or 'class:') .. name, nodeId)
            end
        elseif kind == 'cat-import' then
            add('type-import', nodeId)
        elseif kind == 'cat-name' or kind == 'cat-see-name' then
            local name = ast.data[nodeId]
            if type(name) == 'string' then add('type-use:' .. name, nodeId) end
        elseif kind == 'cat-field' then
            local entry, visibility = memberNames.field(ast, nodeId)
            local key = ast.first[entry]
            if key and type(ast.data[key]) == 'string' then
                local name = ast.data[key]
                if not visibility and matchName
                and (ast.kind[key] == 'cat-entry-name' or ast.kind[key] == 'cat-string') then
                    visibility = matchName(name)
                    if visibility then
                        permissions = permissions or {}
                        permissions[entry] = visibility
                    end
                end
                if visibility and visibility ~= 'public' then
                    add('restricted:' .. name, nodeId)
                elseif fieldOwner and ast.annotationGroups[fieldOwner] == ast.annotationGroups[nodeId]
                and (ast.kind[key] == 'cat-entry-name' or ast.kind[key] == 'cat-string') then
                    add('property-keys', fieldOwner)
                    add('property-keys', key)
                    if objectType(ast, ast.next[key]) then add('field-owner:' .. name, fieldOwner) end
                end
            end
        elseif kind == 'cat-private' or kind == 'cat-protected' or kind == 'cat-package'
        or matchName and kind == 'cat-public' then
            local statement = ast.next[nodeId]
            while statement and ast.annotationGroups[statement] do
                statement = ast.next[statement]
            end
            local member = ast.first[statement]
            local assigned = ast.kind[statement] == 'assign' and ast.data[statement] == 1 and isFieldTarget(ast.kind[member])
            if assigned or ast.kind[statement] == 'function-declaration' or ast.kind[statement] == 'global-function' then
                local key = ast.next[ast.first[member]]
                local name = ast.kind[key] == 'field-name' and ast.data[key] or fieldKeys.literalOf(ast, key)
                if assigned and type(name) == 'string' then
                    permissions = permissions or {}
                    permissions[member] = mergeVisibility(permissions[member], kind:sub(5))
                end
                if matchName and member then
                    explicitMembers = explicitMembers or {}
                    explicitMembers[member] = true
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
        elseif kind == 'table-name' or kind == 'table-index' then
            local key = fieldKeys.functionKey(ast, nodeId)
            if key then add('method-initializer:' .. key, nodeId) end
        elseif kind == 'cat-declareclass' then
            add('factory:declaration', nodeId)
        elseif kind == 'block' or nodeId == ast.root then
            local statement = ast.first[nodeId]
            while statement do
                if ast.kind[statement] == 'call' then
                    indexFactory(statement, statement)
                end
                statement = ast.next[statement]
            end
        elseif kind == 'local' then
            local binding = firstLocalName(ast, nodeId)
            local value = binding
            while ast.kind[value] == 'name' do
                value = ast.next[value]
            end
            while value and ast.kind[binding] == 'name' do
                if ast.kind[value] == 'call' then
                    indexFactory(value, binding)
                end
                binding = ast.next[binding]
                value = ast.next[value]
            end
        elseif kind == 'cat-deprecated' then
            add('deprecated', nodeId)
        elseif kind == 'cat-alias' then
            local name, fileLocal = annotationName(ast, nodeId)
            if name then
                add((fileLocal and 'local-type:' or 'alias:') .. name, nodeId)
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
                elseif isFieldTarget(ast.kind[target]) then
                    local root = environmentRoot(ast, ast.first[target])
                    local key = root and ast.data[root] and 'dynamic-member:' .. ast.data[root]
                    if key and not declarations[key] then add(key, target) end
                end
                local receiver = ast.first[target]
                local key = receiver and ast.next[receiver]
                if isFieldTarget(ast.kind[target]) then
                    indexNestedWrite(receiver, target)
                    local fixed = ast.kind[key] == 'field-name' and ast.data[key] or fieldKeys.literalOf(ast, key)
                    if fixed ~= nil then add(fieldKeys.writeIndex(fixed), target) end
                    if matchName and kind == 'assign' and type(fixed) == 'string' then
                        indexVisibility(target, fixed)
                    end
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
                local name = ast.data[key]
                if (ast.kind[target] == 'field' or ast.kind[target] == 'method')
                and type(name) == 'string' then
                    indexNestedWrite(receiver, target)
                    add('field-write:' .. name, target)
                    if matchName then indexVisibility(target, name) end
                end
            end
        end
    end
    local aliases, classes
    local statement = ast.first[ast.root]
    while statement do
        local kind = ast.kind[statement]
        if kind == 'class' then
            classes = classes or {}
            classes[#classes+1] = statement
        elseif kind == 'return' then
            local result = ast.first[statement]
            local resultKind = ast.kind[result]
            if resultKind == 'read' or resultKind == 'table' or resultKind == 'function' or resultKind == 'call' then
                add('module-exports', result)
                if classes and resultKind == 'read' and not ast.next[result] then
                    for _, class in ipairs(classes) do add('module-exports', class) end
                end
            end
        elseif kind == 'cat-meta' then
            add('meta:file', statement)
            if ast.first[statement] then
                add('meta:module', ast.first[statement])
            end
        elseif kind == 'local' then
            local name = firstLocalName(ast, statement)
            local value = name and ast.next[name]
            if ast.kind[value] == 'read' then
                aliases = aliases or {}
                aliases[ast.data[name]] = ast.data[value]
            end
            while name and ast.kind[name] == 'name' do
                add(ast.data[name], name)
                name = ast.next[name]
            end
        elseif aliases and kind == 'assign' and ast.data[statement] == 1 then
            local target = ast.first[statement]
            if isFieldTarget(ast.kind[target]) and isFieldTarget(ast.kind[ast.first[target]]) then
                local root = environmentRoot(ast, target)
                local name = root and aliases[ast.data[root]]
                if name then add('alias-member:' .. name, target) end
            end
        end
        statement = ast.next[statement]
    end
    return declarations, permissions
end

--- 大批量解析时压缩长读点列表。短列表、超长列表和大文件沿用普通数组。
---@param lists table<string, integer[]>
---@param count integer
---@return table<string, VM.StoredNodes>
local function packReads(lists, count)
    if count > 65535 then return lists end
    ---@type table<string, VM.StoredNodes>
    local stored = lists
    for name, nodes in pairs(lists) do
        local n = #nodes
        if n >= 12 and n <= 2048 then
            local kind = name:sub(1, 9)
            if kind == 'name-use:' or kind == 'type-use:' or name == 'property-keys' then
                stored[name] = string.pack('<' .. ('I2'):rep(n), table.unpack(nodes))
            end
        end
    end
    return stored
end

---@param list table
---@return integer[]
local function expand(list)
    local bytes = list.bytes
    list.bytes = nil
    setmetatable(list, nil)
    for i = 1, #bytes, 2 do
        list[(i + 1) // 2] = string.unpack('<I2', bytes, i)
    end
    return list
end

local deferredReads = {
    __index = function (list, i) return expand(list)[i] end,
    __len = function (list) return #list.bytes // 2 end,
    __pairs = function (list) return pairs(expand(list)) end,
}

--- 直接发送未展开的字节。序列化库会调用表的遍历方法。
---@param lists table<string, integer[]>
---@return table<string, VM.StoredNodes>
local function transferLists(lists)
    local result = {}
    for name, nodes in pairs(lists) do
        result[name] = rawget(nodes, 'bytes') or nodes
    end
    return result
end

--- 索引或遍历时才原地展开单个文件的一组节点。
---@generic K
---@param lists table<K, VM.StoredNodes>
---@return table<K, integer[]>
local function openLists(lists)
    for key, nodes in pairs(lists) do
        if type(nodes) == 'string' then
            lists[key] = setmetatable({ bytes = nodes }, deferredReads)
        end
    end
    ---@cast lists table<K, integer[]>
    return lists
end

---@param left integer[]
---@param right integer[]
---@return boolean
local function sameNodes(left, right)
    if #left ~= #right then return false end
    local a, b = rawget(left, 'bytes'), rawget(right, 'bytes')
    if a or b then return a == b end
    for i = 1, #left do
        if left[i] ~= right[i] then return false end
    end
    return true
end

--- 只复用内容完全相同的只读节点列表。首项用于选择候选槽位。
---@param lists table<integer, integer[]>
---@param nodes integer[]
---@return integer[]
local function share(lists, nodes)
    local bytes = rawget(nodes, 'bytes')
    local first = bytes and string.unpack('<I2', bytes) or nodes[1]
    if not first then return nodes end
    local slot = first % 4096
    local previous = lists[slot]
    if previous and sameNodes(previous, nodes) then return previous end
    lists[slot] = nodes
    return nodes
end

return {
    packReads = packReads,
    openLists = openLists,
    transferLists = transferLists,
    share = share,
    firstLocalName = firstLocalName,
    annotationName = annotationName,
    isFieldTarget = isFieldTarget,
    environmentName = environmentName,
    environmentRoot = environmentRoot,
    collect = collect,
}
