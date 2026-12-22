local M = {}

---@class VM.FieldMismatch
---@field node integer
---@field key string|number|boolean
---@field actual? VM.Value
---@field expected? VM.Value
---@field cause? VM.FieldMismatch
---@field forbiddenKey? true

---@param target? VM.Value
---@return boolean
local function integerClass(target)
    local abstract = ls.vm.asType(target)
    return abstract?.classes ~= nil and not abstract?.prototype and ls.vm.primitiveBase(target) == 'integer'
end

--- 识别整数字面量和由它直接初始化的显式局部常量。
---@param ast LuaParser.Ast
---@param node integer
---@param value? VM.Value
---@param graph? VM.Graph
---@return boolean
function M.isInteger(ast, node, value, graph)
    while ast.kind[node] == 'paren' do node = ast.first[node] end
    if ast.kind[node] == 'read' then
        local declaration = graph?.definitions[node]
        if not declaration or not graph.constantLocals[declaration] or graph.reassignedLocals[declaration] then
            return false
        end
        if math.type(value) ~= 'integer' then
            local abstract = ls.vm.asType(value)
            if abstract?.type ~= 'integer' or abstract.classes or abstract.aliases then return false end
        end
        local initializer = graph.declaredInitializers[declaration]
        if not initializer then return false end
        node = initializer
        while ast.kind[node] == 'paren' do node = ast.first[node] end
    elseif math.type(value) ~= 'integer' then
        return false
    end
    if ast.kind[node] == 'unary' and ast.data[node] == '-' then
        node = ast.first[node]
        while ast.kind[node] == 'paren' do node = ast.first[node] end
    end
    return ast.kind[node] == 'integer' and not ast.numberSuffixes[node]
end

--- 判断整数派生类或其联合是否接受直接写出的整数。
---@param target? VM.Value
---@return boolean
function M.acceptsInteger(target)
    local expanded, complete = ls.vm.expandAliases(target)
    if not complete then return false end
    local union = ls.vm.asUnion(expanded)
    if not union then return integerClass(expanded) end
    for index = 1, union.n do
        if integerClass(union[index]) then return true end
    end
    return false
end

---@param target? VM.Value
---@return boolean
local function tableClass(target)
    local class = ls.vm.asType(target)
    return class?.classes ~= nil and not ls.vm.classAttribute(class, 'shape')
       and ls.vm.primitiveBase(class) == 'table'
end

---@param target? VM.Value
---@return boolean
local function acceptsTable(target)
    local expanded, complete = ls.vm.expandAliases(target)
    if not complete then return false end
    local union = ls.vm.asUnion(expanded)
    if not union then return tableClass(expanded) end
    for _, member in union:each() do
        if tableClass(member) then return true end
    end
    return false
end

--- 识别本函数新建局部表第一次赋给具体类的读点。
---@param vm VM
---@param uri Uri
---@param node integer
---@param value table
---@param target? VM.Value
---@param assigned table<integer, true>
---@return table?
---@return table<any, integer>?
function M.localTable(vm, uri, node, value, target, assigned)
    local graph = vm.graphs[uri]
    local declaration = graph?.definitions[node]
    if not graph or not declaration or assigned[declaration]
    or graph.localOwners[declaration] ~= graph.readOwners[node]
    or graph.reassignedLocals[declaration] or graph.capturedWrites[declaration]
    or graph.classTypes[declaration] then
        return nil
    end
    local ast = assert(vm.files[uri])
    local init = graph.declaredInitializers[declaration]
    if type(init) ~= 'number' then return nil end
    while ast.kind[init] == 'paren' do init = ast.first[init] end
    if ast.kind[init] ~= 'table' or not acceptsTable(target) then return nil end
    if graph.declaredTypes[declaration] then
        local declared = ls.vm.asType(ls.vm.expandAliases(value))
        if not declared or declared.prototype then return nil end
        if declared.classes then
            if not ls.vm.classAttribute(declared, 'shape') or ls.vm.primitiveBase(declared) ~= 'table' then return nil end
        elseif not declared.fields then
            return nil
        end
        assigned[declaration] = true
        return declared
    end
    local origin = vm.tableSources[value]
    if not origin or origin.node ~= init or origin.uri ~= uri or getmetatable(value) then return nil end
    assigned[declaration] = true
    return vm:withEvaluation(ls.vm.constructionAtRead, uri, node, value)
end

---@param seen table
---@param source? VM.Value
---@param key any
---@return integer?
local function fieldValue(seen, source, key)
    if type(source) ~= 'table' or not seen.constructing?[source] then return nil end
    if source == seen.localTable then
        if seen.written[key] then return seen.written[key] end
        source = seen.initialTable
    end
    local field = seen.sources[source]?.fields[key]
    if not field then return nil end
    local ast = seen.ast
    local kind = ast.kind[field]
    if kind == 'table-name' or kind == 'table-item' then
        return ast.first[field]
    end
    return ast.next[field]
end

--- 按构造式中字段值的实际位置检查类型，只为失败的字段记录路径。
---@param compare function
---@param source? VM.Value
---@param key any
---@param value? VM.Value
---@param expected? VM.Value
---@param strict boolean
---@param seen table
---@param depth integer
---@return boolean?
---@return VM.FieldMismatch?
function M.field(compare, source, key, value, expected, strict, seen, depth)
    local node = not strict and seen.constructing and fieldValue(seen, source, key)
    if not node then
        return compare(value, expected, strict, seen, depth)
    end
    local ast = seen.ast
    if M.isInteger(ast, node, value, seen.graph) and M.acceptsInteger(expected) then return true end
    local child = node
    while ast.kind[child] == 'paren' do child = ast.first[child] end
    if ast.kind[child] == 'table' and type(value) == 'table' and seen.sources[value]?.node == child then
        seen.constructing[value] = true
    end
    local result, cause = compare(value, expected, strict, seen, depth)
    if result == false and (type(key) == 'string' or type(key) == 'number' or type(key) == 'boolean') then
        return false, { node = node, key = key, actual = value, expected = expected, cause = cause }
    end
    return result
end

--- 检查构造表的数组元素或索引字段，按源码顺序选择失败位置。
---@param compare function
---@param source table
---@param target VM.Type
---@param strict boolean
---@param seen table
---@param depth integer
---@return boolean?
---@return VM.FieldMismatch?
function M.entries(compare, source, target, strict, seen, depth)
    local complete = true
    local firstMismatch
    for key, value in pairs(source) do
        local expected
        if target.indexer or target.indexers then
            local resolved, found
            expected, resolved, found = ls.vm.findIndexField(target, key)
            if not resolved then complete = false end
            if not resolved or not found then goto continue end
        elseif type(key) == 'number' and key >= 1 and math.tointeger(key) and target.array then
            expected = target.array[1]
        else
            goto continue
        end
        local compatible, mismatch = M.field(compare, source, key, value, expected, strict, seen, depth)
        if compatible == false then
            if not mismatch then return false end
            if not firstMismatch or mismatch.node < firstMismatch.node then
                firstMismatch = mismatch
            end
        elseif compatible ~= true then
            complete = false
        end
        ::continue::
    end
    if firstMismatch then return false, firstMismatch end
    if complete then return true end
    return nil
end

return M
