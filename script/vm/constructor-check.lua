local classCall = require 'vm.generic-class-call'
local M = {}

---@class VM.FieldMismatch
---@field node integer
---@field key string|number|boolean
---@field actual? VM.Value
---@field expected? VM.Value
---@field cause? VM.FieldMismatch
---@field forbiddenKey? true
---@field undeclaredKey? true
---@field tupleAppend? true

---@alias VM.LiteralBase 'integer' | 'string'

---@async
---@param target? VM.Value
---@param base VM.LiteralBase
---@return boolean
local function derivedClass(target, base)
    local abstract = ls.vm.asType(target)
    return abstract?.classes ~= nil and not abstract?.prototype and ls.vm.primitiveBase(target) == base
end

---@param ast LuaParser.Ast
---@param node integer
---@return VM.LiteralBase?
local function literalBase(ast, node)
    if ast.kind[node] == 'string' then return 'string' end
    if ast.kind[node] == 'unary' and ast.data[node] == '-' then
        node = ast.first[node]
        while ast.kind[node] == 'paren' do node = ast.first[node] end
    end
    if ast.kind[node] == 'integer' and not ast.numberSuffixes[node] then return 'integer' end
    return nil
end

---@param ast LuaParser.Ast
---@param node integer
---@param value? VM.Value
---@param graph? VM.Graph
---@return VM.LiteralBase?
local function directLiteral(ast, node, value, graph)
    local constant = ast.kind[node] == 'read'
    if constant then
        local declaration = graph?.definitions[node]
        if not declaration or not graph.constantLocals[declaration] or graph.reassignedLocals[declaration] then
            return nil
        end
        local initializer = graph.declaredInitializers[declaration]
        if not initializer then return nil end
        node = initializer
        while ast.kind[node] == 'paren' do node = ast.first[node] end
    end
    local base = literalBase(ast, node)
    if not base then return nil end
    if base == 'integer' and math.type(value) == 'integer' or base == 'string' and type(value) == 'string' then
        return base
    end
    if constant then
        local abstract = ls.vm.asType(value)
        if abstract and abstract.type == base and not abstract.classes and not abstract.aliases then return base end
    end
    return nil
end

--- 识别构造派生类的字面量来源，保留短路表达式中仍须检查的左侧真值。
---@async
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param node integer
---@param value? VM.Value
---@return VM.LiteralBase? base
---@return VM.Value? remaining
function M.literalSource(vm, uri, ast, node, value)
    while ast.kind[node] == 'paren' do node = ast.first[node] end
    local graph = vm.graphs[uri]
    if ast.kind[node] ~= 'binary' or ast.data[node] ~= 'or' and ast.data[node] ~= '||' then
        return directLiteral(ast, node, value, graph)
    end
    local left = ast.first[node]
    local right = ast.next[left]
    while ast.kind[right] == 'paren' do right = ast.first[right] end
    local base = literalBase(ast, right)
    if not base and (ast.kind[right] ~= 'read' or not graph?.constantLocals[graph.definitions[right]]) then
        return nil
    end
    local input, complete = vm:evaluate(uri, left)
    if not complete then return nil end
    local _, fallsBack = ls.vm.filterTruth(input, false)
    if not fallsBack then return nil end
    if not base then
        local fallback, known = vm:evaluate(uri, right)
        if not known then return nil end
        base = directLiteral(ast, right, fallback, graph)
        if not base then return nil end
    end
    local kept, present = ls.vm.filterTruth(input, true)
    if present then return base, kept end
    if present == false then return base end
    return nil
end

--- 找到短路结果里直接由右侧构造的表，其他分支仍按已有值检查。
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param node integer
---@param value table
---@return table?
function M.fallbackTable(vm, uri, ast, node, value)
    local operator = ast.data[node]
    if operator ~= 'or' and operator ~= '||' and operator ~= '??' then return nil end
    local right = ast.next[ast.first[node]]
    while ast.kind[right] == 'paren' do right = ast.first[right] end
    if ast.kind[right] ~= 'table' then return nil end
    local members = ls.vm.asUnion(value)
    if not members then
        local origin = vm.tableSources[value]
        if origin and origin.uri == uri and origin.node == right then return value end
        return nil
    end
    for _, member in members:each() do
        if type(member) == 'table' then
            local origin = vm.tableSources[member]
            if origin and origin.uri == uri and origin.node == right then return member end
        end
    end
    return nil
end

--- 仅当左侧真值唯一确定派生类时，用它构造右侧的字面量兜底。
---@async
---@param ast LuaParser.Ast
---@param node integer
---@param value? VM.Value
---@param target? VM.Value
---@param graph? VM.Graph
---@return boolean
function M.acceptsFallback(ast, node, value, target, graph)
    local class = ls.vm.asType(target)
    if not class?.classes and not class?.aliases then return false end
    while ast.kind[node] == 'paren' do node = ast.first[node] end
    local base = directLiteral(ast, node, value, graph)
    if not base then return false end
    local expanded, complete = ls.vm.expandAliases(target)
    return complete and derivedClass(expanded, base)
end

--- 还原已有表在声明处绑定的类，构造式自身仍按原始字段检查。
---@async
---@param vm VM
---@param uri Uri
---@param node integer
---@param value? VM.Value
---@return VM.Value?
---@return VM.TableSource?
function M.assignmentClass(vm, uri, node, value)
    local origin = type(value) == 'table' and vm.tableSources[value]
    if not origin or origin.uri == uri and origin.node == node then return nil end
    local source, class = classCall.owner(vm, value)
    if not source or not class then return nil end
    return classCall.tableType(vm, source, class), origin
end

--- 判断目标是否明确允许无字段约束的表。
---@async
---@param target? VM.Value
---@return boolean
function M.acceptsPlainTable(target)
    local expanded, complete = ls.vm.expandAliases(target)
    if not complete then return false end
    local plain = ls.vm.typeValue('table')
    local union = ls.vm.asUnion(expanded)
    if not union then return ls.vm.sameTypeMember(expanded, plain) end
    for _, member in union:each() do
        if ls.vm.sameTypeMember(member, plain) then return true end
    end
    return false
end

--- 判断目标类型中是否有继承对应基础类型的类。
---@async
---@param target? VM.Value
---@param base VM.LiteralBase
---@return boolean
function M.acceptsLiteral(target, base)
    local expanded, complete = ls.vm.expandAliases(target)
    if not complete then return false end
    local union = ls.vm.asUnion(expanded)
    if not union then return derivedClass(expanded, base) end
    for index = 1, union.n do
        if derivedClass(union[index], base) then return true end
    end
    return false
end

---@async
---@param target? VM.Value
---@return 'class'|'shape'|nil
local function tableClass(target)
    local class = ls.vm.asType(target)
    if not class?.classes or ls.vm.primitiveBase(class) ~= 'table' then return nil end
    return ls.vm.classAttribute(class, 'shape') and 'shape' or 'class'
end

---@async
---@param target? VM.Value
---@return 'class'|'shape'|nil
local function tableTarget(target)
    local expanded, complete = ls.vm.expandAliases(target)
    if not complete then return nil end
    local union = ls.vm.asUnion(expanded)
    if not union then return tableClass(expanded) end
    local shape
    for _, member in union:each() do
        local kind = tableClass(member)
        if kind == 'class' then return kind end
        if kind == 'shape' then shape = kind end
    end
    return shape
end

--- 读取局部表在当前位置的字段，只有首次登记到具体类时允许分步构造。
---@async
---@param vm VM
---@param uri Uri
---@param node integer
---@param value table
---@param target? VM.Value
---@param comparisons table
---@return table?
---@return table<any, integer>?
---@return boolean? constructing
function M.localTable(vm, uri, node, value, target, comparisons)
    local assigned = comparisons.classAssignments
    local origin = vm.tableSources[value]
    if not assigned and not origin then return nil end
    if origin then
        local record = ls.vm.recordInputAtRead(vm, uri, node, value, target)
        if record then return record end
    end
    local graph = vm.graphs[uri]
    local declaration = graph?.definitions[node]
    if not graph or not declaration
    or graph.localOwners[declaration] ~= graph.readOwners[node]
    or graph.reassignedLocals[declaration] or graph.capturedWrites[declaration]
    or graph.classTypes[declaration] then
        return nil
    end
    local ast = assert(vm.files[uri])
    local init = graph.declaredInitializers[declaration]
    if type(init) ~= 'number' then return nil end
    while ast.kind[init] == 'paren' do init = ast.first[init] end
    if ast.kind[init] ~= 'table' then return nil end
    local kind = tableTarget(target)
    if not kind then return nil end
    local constructing = kind == 'class' and assigned and not assigned[declaration]
    if not constructing and kind == 'class' and not comparisons.structuralClasses and not comparisons.returnSlot then
        return nil
    end
    if graph.declaredTypes[declaration] then
        if not constructing then return nil end
        local declared = ls.vm.asType(ls.vm.expandAliases(value))
        if not declared or declared.prototype then return nil end
        if declared.classes then
            if not ls.vm.classAttribute(declared, 'shape') or ls.vm.primitiveBase(declared) ~= 'table' then return nil end
        elseif not declared.fields then
            return nil
        end
        assigned[declaration] = true
        return declared, nil, true
    end
    if not origin or origin.node ~= init or origin.uri ~= uri or getmetatable(value) then return nil end
    if constructing then assigned[declaration] = true end
    local fields, written = vm:withEvaluation(ls.vm.constructionAtRead, uri, node, value)
    return fields, written, constructing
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
---@async
---@param compare async fun(source: VM.Value?, target: VM.Value?, strict: boolean, seen?: table, depth?: integer): boolean?, VM.FieldMismatch?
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
    local base, kept = M.literalSource(seen.vm, seen.uri, ast, node, value)
    if base and M.acceptsLiteral(expected, base) then
        if kept == nil then return true end
        value = kept
    end
    local child = node
    while ast.kind[child] == 'paren' do child = ast.first[child] end
    if ast.kind[child] == 'table' and type(value) == 'table' and seen.sources[value]?.node == child then
        seen.constructing[value] = true
    elseif type(value) == 'table' then
        if ast.kind[child] == 'read' or ast.kind[child] == 'field' or ls.vm.isCall(ast.kind[child]) then
            value = ls.vm.recordInputAtRead(seen.vm, seen.uri, child, value, expected) or value
        end
        value = M.assignmentClass(seen.vm, seen.uri, child, value) or value
    end
    local result, cause = compare(value, expected, strict, seen, depth)
    if result == false and (type(key) == 'string' or type(key) == 'number' or type(key) == 'boolean') then
        return false, { node = node, key = key, actual = value, expected = expected, cause = cause }
    end
    return result
end

--- 检查精确类构造式的未声明键和索引值，类表自身交由字段注入检查。
---@async
---@param compare async fun(source: VM.Value?, target: VM.Value?, strict: boolean, seen?: table, depth?: integer): boolean?, VM.FieldMismatch?
---@param source table
---@param target VM.Type
---@param seen table
---@param depth integer
---@return VM.FieldMismatch?
function M.classEntries(compare, source, target, seen, depth)
    if not seen.constructing?[source] or not ls.vm.classAttribute(target, 'exact') then return nil end
    local literal = seen.sources[source]
    if not literal or literal.uri ~= seen.uri or seen.vm:getBindings(seen.uri)?.tableClassBindings[literal.node] then
        return nil
    end
    local first
    for key, node in pairs(literal.fields) do
        if type(key) ~= 'string' and type(key) ~= 'number' and type(key) ~= 'boolean' then goto continue end
        if first and node >= first.node then goto continue end
        local expected, status = ls.vm.constructorClassIndex(seen.vm, target, key)
        if status == 'missing' then
            first = { node = node, key = key, undeclaredKey = true }
        elseif expected ~= nil then
            local actual = rawget(source, key)
            if actual ~= nil then
                local fits, mismatch = M.field(compare, source, key, actual, expected, false, seen, depth)
                if fits == false and mismatch then first = mismatch end
            end
        end
        ::continue::
    end
    return first
end

---@param fields VM.RecordField[]
---@param key any
---@return boolean
local function hasNamedField(fields, key)
    for _, field in ipairs(fields) do
        if field.name == key then return true end
    end
    return false
end

--- 检查固定元组的额外键，交集中的具名字段按声明保留。
---@param source? VM.Value
---@param abstract? VM.Type
---@param target VM.Type
---@param seen table
---@return boolean
---@return VM.FieldMismatch?
function M.tupleKeys(source, abstract, target, seen)
    local size = assert(target.tuple).n
    local function allowed(key)
        if type(key) == 'number' then return key >= 1 and key <= size and math.tointeger(key) ~= nil end
        if type(key) == 'string' then return target.fields and hasNamedField(target.fields, key) end
        return type(key) ~= 'boolean'
    end
    if abstract then
        if abstract.tuple and not abstract.tuple.variadic and abstract.tuple.n > size then return false end
        for _, field in ipairs(abstract.fields or {}) do
            if not allowed(field.name) then return false end
        end
        if abstract.indexer and not allowed(abstract.indexer[1]) then return false end
        for _, field in ipairs(abstract.indexers or {}) do
            if not allowed(field.key) then return false end
        end
        return true
    end
    if type(source) ~= 'table' then return false end
    local first
    for key in pairs(source) do
        if not allowed(key) then
            local node = seen.constructing?[source] and seen.sources[source]?.fields[key]
            if not node then return false end
            if not first or node < first.node then
                first = { node = node, key = key, undeclaredKey = true }
            end
        end
    end
    return not first, first
end

--- 检查带 never 兜底的表中非具名键的限制和具体索引值。
---@async
---@param compare async fun(source: VM.Value?, target: VM.Value?, strict: boolean, seen?: table, depth?: integer): boolean?, VM.FieldMismatch?
---@param source? VM.Value
---@param sourceFields? VM.RecordField[]
---@param target VM.Type
---@param strict boolean
---@param seen table
---@param depth integer
---@return boolean
---@return VM.FieldMismatch?
function M.closedEntries(compare, source, sourceFields, target, strict, seen, depth)
    ---@async
    ---@param key any
    ---@param value? VM.Value
    ---@return boolean?
    ---@return VM.FieldMismatch?
    local function check(key, value)
        if value == nil or ls.vm.asType(value)?.type == 'nil' then return true end
        if target.fields and hasNamedField(target.fields, key) then return true end
        local expected, known, found = ls.vm.findIndexField(target, key)
        if not known or not found then return true end
        if ls.vm.asType(ls.vm.expandAliases(expected))?.type == 'never' then
            local node = seen.constructing?[source] and seen.sources[source]?.fields[key]
            if not node then return false end
            return false, { node = node, key = key, forbiddenKey = true }
        end
        return M.field(compare, source, key, value, expected, strict, seen, depth)
    end
    if type(source) == 'table' and getmetatable(source) == nil then
        local first
        for key, value in pairs(source) do
            if type(key) ~= 'string' and type(key) ~= 'number' and type(key) ~= 'boolean' then goto continue end
            local fits, mismatch = check(key, value)
            if fits == false then
                if not mismatch then return false end
                if not first or mismatch.node < first.node then first = mismatch end
            end
            ::continue::
        end
        if first then return false, first end
    elseif sourceFields then
        for _, field in ipairs(sourceFields) do
            if not field.optional and check(field.name, field.value) == false then return false end
        end
    end
    return true
end

--- 检查构造表的数组元素或索引字段，按源码顺序选择失败位置。
---@async
---@param compare async fun(source: VM.Value?, target: VM.Value?, strict: boolean, seen?: table, depth?: integer): boolean?, VM.FieldMismatch?
---@param source table
---@param target VM.Type
---@param strict boolean
---@param seen table
---@param depth integer
---@return boolean?
---@return VM.FieldMismatch?
function M.entries(compare, source, target, strict, seen, depth)
    local complete = true
    local hasElement = false
    local firstMismatch
    for key, value in pairs(source) do
        local expected
        if target.indexer or target.indexers then
            if target.fields and hasNamedField(target.fields, key) then goto continue end
            local resolved, found
            expected, resolved, found = ls.vm.findIndexField(target, key)
            if not resolved then complete = false end
            if not resolved or not found then goto continue end
        elseif type(key) == 'number' and key >= 1 and math.tointeger(key) and target.array then
            hasElement = true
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
    if target.array and not hasElement and next(source) ~= nil then return false end
    if complete then return true end
    return nil
end

return M
