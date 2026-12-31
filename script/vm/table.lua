local capturedList = require 'vm.captured-list'
local defaultHint = require 'vm.speculative-default'
local globalAlias = require 'vm.global-alias'

--- 取得表构造式中单个字段的显式类型和初始化表达式。
---@param ast LuaParser.Ast
---@param field integer
---@return integer? declared
---@return integer? value
function ls.vm.tableFieldDeclaration(ast, field)
    local child = ast.first[field]
    if ast.kind[field] == 'table-index' then
        child = ast.next[child]
    end
    for _, annotation in ipairs(ast.tableFieldAnnotations[field] or {}) do
        if ast.kind[annotation] == 'cat-type' and ast.first[annotation] then
            return ast.first[annotation], child
        end
    end
    return nil, child
end

--- 求值表构造式。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param nodeId integer
---@param fieldKey? string 只求该名称对应的成员
---@param mode? 'preview'|'fields'
---@return table? value
---@return boolean complete
local function evaluateTable(context, uri, ast, nodeId, fieldKey, mode)
    local preview = mode == 'preview'
    local result = {}
    local fields = {}
    local recursion = context.recursionCount
    ---@type VM.TableSource
    local source = { uri = uri, node = nodeId, fields = fields }
    context.vm.tableSources[result] = source
    local index = 0
    local field = ast.first[nodeId]
    while field do
        local kind = ast.kind[field]
        local child = ast.first[field]
        local declared = ast.tableFieldAnnotations[field] and ls.vm.tableFieldDeclaration(ast, field)
        local key
        if kind == 'table-item' then
            if fieldKey then
                goto continue
            end
            index = index + 1
            key = index
            if not ast.next[field] and ast.kind[child] == 'varargs' then
                if preview then return result, false end
                if mode == 'fields' then return nil, false end
                local element, complete
                if declared then
                    element, complete = ls.vm.evaluateType(context.vm, uri, declared)
                else
                    element, complete = ls.vm.evaluateVarargs(context, uri, ast, assert(child))
                end
                if not complete or element == nil then
                    return nil, false
                end
                return ls.vm.createArray(element), true
            end
            if not ast.next[field] and ls.vm.isCall(ast.kind[child]) then
                local results, complete = ls.vm.evaluateNode(context, uri, child, 0)
                if not complete or type(results) ~= 'table' then
                    if preview then return result, false end
                    return nil, false
                end
                for position = declared and 2 or 1, results.n do
                    local key = index + position - 1
                    result[key] = results[position]
                    fields[key] = field
                    if source.fieldTypes then source.fieldTypes[key] = nil end
                end
                if not declared then break end
            end
        elseif kind == 'table-name' then
            key = ast.data[field]
        else
            local complete
            key, complete = ls.vm.evaluateNode(context, uri, child)
            if complete then
                key, complete = ls.vm.expandAliases(key)
            end
            if not complete or key == nil or key ~= key then
                if preview then goto continue end
                return nil, false
            end
            if mode == 'fields' and type(key) == 'table' then return nil, false end
            child = ast.next[child]
        end
        if not fieldKey or key == fieldKey then
            local value, complete
            if declared then
                source.fieldTypes = source.fieldTypes or {}
                source.fieldTypes[key] = declared
                value, complete = ls.vm.evaluateDeclaredFieldType(context.vm, uri, declared, child)
            else
                if source.fieldTypes then source.fieldTypes[key] = nil end
                value, complete = ls.vm.evaluateNode(context, uri, child)
            end
            if not complete then
                if mode == 'fields' and (type(key) == 'string' or type(key) == 'number' or type(key) == 'boolean') then
                    source.partialFields = true
                    value = ls.vm.typeValue('any')
                elseif not preview then
                    return nil, false
                elseif ast.kind[child] == 'table' then
                    local nested = evaluateTable(context, uri, ast, child, nil, 'preview')
                    value = nested and next(nested) ~= nil and nested or ls.vm.typeValue('table')
                else
                    value = ls.vm.typeValue('any')
                end
            end
            if mode == 'fields' and type(value) == 'table' and context.vm.tableSources[value]?.partialFields then
                source.partialFields = true
            end
            result[key] = value
            fields[key] = kind == 'table-index' and ast.first[field] or field
        elseif type(key) == 'table' then
            return nil, false
        end
        ::continue::
        field = ast.next[field]
    end
    if mode == 'fields' then
        if recursion ~= context.recursionCount then return nil, false end
        local query = assert(context.fieldQuery)
        source.fieldLiterals = query.literals
        query.literals[nodeId] = result
    end
    return result, true
end

--- 求值表构造式。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param nodeId integer
---@param fieldKey? string
---@return table? value
---@return boolean complete
function ls.vm.evaluateTable(context, uri, ast, nodeId, fieldKey)
    local mode = context.fieldQuery?.uri == uri and not fieldKey and 'fields' or nil
    return evaluateTable(context, uri, ast, nodeId, fieldKey, mode)
end

--- 只在查询字段或模块导出时保留稳定表中可确定的固定键成员。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param node integer
---@param exporting? boolean
---@return table?
---@return boolean
function ls.vm.partialTable(context, uri, ast, node, exporting)
    if context.fieldQuery then return nil, false end
    while ast.kind[node] == 'paren' do node = ast.first[node] end
    local globalRoot = exporting and globalAlias.exportRoot(context.vm, uri, ast, node) or nil
    if not globalRoot and ast.kind[node] ~= 'table'
    and (ast.kind[node] ~= 'read' or not context.vm:getBindings(uri)?.definitions[node]) then
        return nil, false
    end
    local vm = context.vm
    local generation = vm.generation
    local store = context.cache
    local query = store.partialQuery
    if not globalRoot and query and query.uri == uri then
        store.partialQuery = nil
    else
        query = { uri = uri, globalRoot = globalRoot, values = {}, literals = {} }
    end
    local recursion = context.recursionCount
    local fields = setmetatable({ fieldQuery = query }, { __index = context })
    local value, complete = ls.vm.evaluateNode(fields, uri, node)
    if not globalRoot and fields.recursionCount == recursion and vm.generation == generation then
        store.partialQuery = query
    end
    if not complete or type(value) ~= 'table' then return nil, false end
    if globalRoot then
        if fields.recursionCount ~= recursion then return nil, false end
        local record = ls.vm.asType(value)
        if record?.fields or record?.indexers or record?.exportRecord then return value, true end
    end
    if context.vm.tableSources[value]?.partialFields then return value, true end
    local union = ls.vm.asUnion(value)
    if union then
        for _, member in union:each() do
            if context.vm.tableSources[member]?.partialFields then return value, true end
        end
    end
    return nil, false
end

--- 求取字段接收者，完整求值失败时仅保留可独立确定的表成员。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param receiver? integer
---@param fieldKey? string
---@return VM.Value?
---@return boolean
function ls.vm.evaluateFieldReceiver(context, uri, receiver, fieldKey)
    local value, complete = ls.vm.evaluateNode(context, uri, receiver, nil, fieldKey)
    if complete or not receiver or fieldKey then return value, complete end
    return ls.vm.partialTable(context, uri, assert(context.vm.files[uri]), receiver)
end

--- 保留追加的表构造式中已知的字段，未知字段值按 any 处理。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param node integer
---@return table?
function ls.vm.appendedTable(context, uri, ast, node)
    return (evaluateTable(context, uri, ast, node, nil, 'preview'))
end

--- 仅为悬浮还原未完成求值的局部表构造式。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param node integer
---@return table?
function ls.vm.previewTableInitializer(context, uri, node)
    local ast = assert(context.vm.files[uri])
    local graph = assert(context.vm:getNodeGraph(uri, node))
    local declaration = ast.kind[node] == 'name' and node or graph.definitions[node]
    if not declaration or graph.declaredTypes[declaration] or graph.castTargets[declaration]
    or node ~= declaration and graph.reassignedLocals[declaration] then return nil end
    local initializer = graph.declaredInitializers[declaration]
    if type(initializer) ~= 'number' or ast.kind[initializer] ~= 'table' then return nil end
    return (evaluateTable(context, uri, ast, initializer, nil, 'preview'))
end

---@param types table<string, true>
---@param names? string[]
---@param typed? VM.Value
---@return VM.Value?
local function iterationUnion(types, names, typed)
    if types.any then return ls.vm.typeValue('any') end
    local members = ls.vm.createUnion()
    if names and not types.string then
        table.sort(names, ls.util.stringLess)
        for _, name in ipairs(names) do members:add(name) end
    end
    if types.number then
        types.integer = nil
        types.float = nil
    end
    for name in ls.util.sortPairs(types, ls.util.stringLess) do
        members:add(ls.vm.typeValue(name))
    end
    if typed then members:add(typed) end
    if members.n > 0 then return members:result() end
end

---@param ast LuaParser.Ast
---@param node integer
---@param base table
---@return VM.Value?
local function literalListElements(ast, node, base)
    local field = ast.first[node]
    local index = 0
    local members
    while field do
        if ast.kind[field] ~= 'table-item' then return nil end
        local child = ast.first[field]
        while ast.kind[child] == 'paren' do child = ast.first[child] end
        local kind = ast.kind[child]
        if kind == 'unary' and ast.data[child] == '-' then
            kind = ast.kind[ast.first[child]]
            if kind ~= 'integer' and kind ~= 'float' then return nil end
        elseif kind ~= 'string' and kind ~= 'integer' and kind ~= 'float' and kind ~= 'boolean' then
            return nil
        end
        index = index + 1
        local value = base[index]
        if value == nil or type(value) == 'table' then return nil end
        members = members or ls.vm.createUnion()
        members:add(value)
        if members.n > 32 then return nil end
        field = ast.next[field]
    end
    return members?:result()
end

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param node integer
---@param initializer integer
---@return integer?
local function listRead(context, uri, ast, graph, node, initializer)
    local call = ls.vm.isCall(ast.kind[node])
    local arg = node
    if call then arg = ast.next[ast.first[node]] end
    while arg do
        local read = arg
        while ast.kind[read] == 'paren' do read = ast.first[read] end
        if read == initializer then return read end
        local binding = ast.kind[read] == 'read' and graph.definitions[read]
        if binding and graph.declaredInitializers[binding] == initializer
        and not graph.reassignedLocals[binding] and not graph.capturedWrites[binding]
        and (graph.localOwners[binding] == graph.readOwners[read]
            or ast.first[initializer] and capturedList(context, uri, ast, graph, binding)) then
            return read
        end
        if not call then break end
        arg = ast.next[arg]
    end
end

--- 按迭代器的状态形参汇总普通表的键和元素类型。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param node? integer
---@param base? VM.Value
---@param iterator VM.Signature|VM.OverloadSet
---@return VM.Type?
function ls.vm.iterationTable(context, uri, ast, node, base, iterator)
    if not node or type(base) ~= 'table' or not ls.vm.isSignature(iterator) then return nil end
    if not next(iterator.generics) then return nil end
    local source = context.vm.tableSources[base]
    local union = not source and ls.vm.asUnion(base)
    if not source and not union then return nil end
    local signatureAst = context.vm.files[iterator.uri]
    local parameter = iterator.parameters?[1]?.expression
    if not parameter or not signatureAst then return nil end
    local array = signatureAst.kind[parameter] == 'cat-array'
    if not array and not ls.vm.indexTableNodes(signatureAst, parameter, context.vm, iterator.uri) then return nil end
    if not source then
        local hint = defaultHint.container(context, uri, node, assert(union), true)
        if hint and (not array or hint.array) then return hint end
        return nil
    end
    local list = source.uri == uri and ast.kind[ast.first[source.node]] == 'table-item'
    local read
    if list then
        read = listRead(context, uri, ast, assert(context.vm:getNodeGraph(uri, node)), node, source.node)
    end
    if source.uri == uri and not next(base) and context.vm.graphs[uri]?.arrayPlans then
        local cursor = listRead(context, uri, ast, assert(context.vm:getNodeGraph(uri, node)), node, source.node)
        local projected = cursor and ls.vm.loopArray(context, uri, cursor, base)
        if projected then return projected end
    end
    local changes, complete = ls.vm.iterationWrites(context, uri, ast, read or node, base)
    if not complete and not read then return nil end
    if not changes and not next(base) then
        local index = ls.vm.instanceIndex(context, uri, node, base, 'iteration')
        if index and (not array or index.array) then return index end
    end
    local cache = array and 'iterationArray' or 'iterationIndex'
    local stable = complete and not changes and source.uri == uri
               and (not list or read and not ls.vm.mayChangeList(context, uri, ast, read))
    if stable and source[cache] then return source[cache] end
    if stable and read then
        local elements = literalListElements(ast, source.node, base)
        if elements ~= nil then
            local state = array and ls.vm.createArray(elements)
                       or ls.vm.createIndexTable(ls.vm.typeValue('integer'), elements)
            source[cache] = state
            return state
        end
    end
    ---@type table<string, true>, table<string, true>, string[]
    local keys, values, names = {}, {}, {}
    local typed
    local function collect(key, value)
        if array then
            if math.type(key) ~= 'integer' or key < 1 then return end
        elseif type(key) == 'string' then
            if #names < 32 then
                names[#names+1] = key
            else
                keys.string = true
            end
        elseif type(key) == 'number' then
            keys[math.type(key)] = true
        elseif type(key) == 'boolean' then
            keys.boolean = true
        else
            keys.any = true
        end
        local kind = type(value)
        if kind ~= 'table' then
            values[kind == 'number' and math.type(value) or kind] = true
            return
        end
        if values.any then return end
        local union = ls.vm.asUnion(value)
        if not union and not ls.vm.asType(value) then
            values[ls.vm.valueType(value)] = true
        elseif union and union.n > 32 or typed and not ls.vm.sameTypeMember(typed, value) then
            values.any = true
        else
            typed = value
        end
    end
    for key, value in pairs(base) do
        if not changes?[key] then collect(key, value) end
    end
    if changes then
        for key, change in pairs(changes) do
            if change[1] ~= nil then collect(key, change[1]) end
        end
    end
    local value = iterationUnion(values, nil, typed)
    if not value then return nil end
    local state = array and ls.vm.createArray(value) or ls.vm.createIndexTable(iterationUnion(keys, names), value)
    if stable then source[cache] = state end
    return state
end

--- 将已知表构造的键或值收集为普通字面量联合。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param nodeId integer
---@param useKeys boolean
---@param aliases? table<Uri, table<integer, true?>>
---@return VM.Value? value
---@return boolean complete
function ls.vm.evaluateEnumUnion(context, uri, nodeId, useKeys, aliases)
    local value, complete = ls.vm.evaluateNode(context, uri, nodeId)
    if not complete or type(value) ~= 'table' or getmetatable(value) ~= nil then
        return nil, false
    end
    local source = context.vm.tableSources[value]
    if not source then
        return nil, false
    end
    local keys = {}
    for key in pairs(value) do
        local kind = type(key)
        if kind ~= 'string' and kind ~= 'number' and kind ~= 'boolean' then
            return nil, false
        end
        keys[#keys+1] = key
    end
    table.sort(keys, function (left, right)
        local leftField, rightField = source.fields[left], source.fields[right]
        if leftField ~= rightField then
            return leftField < rightField
        end
        return left < right
    end)
    local members = ls.vm.createUnion()
    local seen = {}
    for _, key in ipairs(keys) do
        local member = key
        if not useKeys then
            member = value[key]
        end
        local kind = type(member)
        if kind == 'table' then
            local expanded, complete = ls.vm.expandAliases(member, aliases)
            if not complete then return nil, false end
            kind = ls.vm.asType(expanded)?.type
            if kind ~= 'number' and kind ~= 'integer' and kind ~= 'float'
            and kind ~= 'string' and kind ~= 'boolean' then
                return nil, false
            end
            members:add(expanded)
        elseif kind ~= 'string' and kind ~= 'number' and kind ~= 'boolean' then
            return nil, false
        elseif not seen[member] then
            if member == member then seen[member] = true end
            members.n = members.n + 1
            members[members.n] = member
        end
    end
    return members:result(), true
end

--- 从已声明的数组、整数索引或元组实参提取泛型元素候选。
---@async
---@param abstract VM.Type
---@return VM.Value? element
---@return boolean complete
---@return boolean found
function ls.vm.arrayArgumentElement(abstract)
    if abstract.array then return abstract.array[1], true, true end
    if abstract.classes then
        local item, found = ls.vm.classArrayElement(abstract)
        if found then return item, true, true end
    end
    local indexer = abstract.indexer
    if indexer then
        local key, complete = ls.vm.expandAliases(indexer[1])
        if not complete then return nil, false, false end
        local keyType = ls.vm.asType(key)?.type
        if keyType == 'integer' or keyType == 'number' then
            return indexer[2], true, true
        end
    end
    local tuple = abstract.tuple
    if tuple and tuple.n > 0 then
        local elements = ls.vm.createUnion()
        for index = 1, tuple.n do
            elements:add(tuple[index])
        end
        return elements:result(), true, true
    end
    return nil, true, false
end

---@param vm VM
---@param parent table
---@param key number
---@param row table
---@return boolean
local function directArrayRow(vm, parent, key, row)
    local source = vm.tableSources[parent]
    local nested = vm.tableSources[row]
    if not source or not nested or nested.uri ~= source.uri then return false end
    local ast = vm.files[source.uri]
    if not ast then return false end
    local field = source.fields[key]
    if not field then return false end
    local child = ast.kind[field] == 'table-item' and ast.first[field] or ast.next[field]
    while ast.kind[child] == 'paren' do
        child = ast.first[child]
    end
    return child == nested.node
end

---@async
---@param value table
---@param elements VM.Union
---@param vm? VM
---@param depth integer
---@param fieldsAtRead? async fun(row: table): table?
---@return boolean
local function collectArrayElements(value, elements, vm, depth, fieldsAtRead)
    local fields = value
    if fieldsAtRead then
        fields = fieldsAtRead(value)
        if not fields then return false end
    end
    local keys = {}
    for key in pairs(fields) do
        if type(key) == 'number' and key >= 1 and math.tointeger(key) then
            keys[#keys+1] = key
        end
    end
    table.sort(keys)

    for _, key in ipairs(keys) do
        local item = rawget(fields, key)
        if depth == 1 then
            elements:add(item)
        elseif vm and type(item) == 'table' and directArrayRow(vm, value, key, item) then
            if not collectArrayElements(item, elements, vm, depth - 1, fieldsAtRead) then return false end
        else
            for _ = 2, depth do
                local expanded, complete = ls.vm.expandAliases(item)
                local abstract = complete and ls.vm.asType(expanded)
                if not abstract then return false end
                local element, ready, found = ls.vm.arrayArgumentElement(abstract)
                if not ready or not found then return false end
                item = element
            end
            elements:add(item)
        end
    end
    if depth == 1 and #keys > 0 and keys[#keys] > #keys then
        elements:add(nil)
    end
    return true
end

--- 按数组层数从表构造式或局部表读点提取元素候选。
---@async
---@param value table
---@param vm? VM
---@param depth? integer
---@param fieldsAtRead? async fun(row: table): table?
---@return VM.Union elements
function ls.vm.getTableArrayElements(value, vm, depth, fieldsAtRead)
    local elements = ls.vm.createUnion()
    if not collectArrayElements(value, elements, vm, depth or 1, fieldsAtRead) then
        return ls.vm.createUnion()
    end
    return elements
end

--- 按字段注解或初始化表达式求单个表成员，不依赖同表其他成员。
---@async
---@param vm VM
---@param uri Uri
---@param field integer
---@param bindings? table<string, VM.ValuePack?>
---@return VM.Value?
---@return boolean
function ls.vm.evaluateTableField(vm, uri, field, bindings)
    local ast = assert(vm.files[uri])
    local declared, child = ls.vm.tableFieldDeclaration(ast, field)
    if declared then
        return ls.vm.evaluateType(vm, uri, declared, nil, bindings)
    end
    if not child then return nil, false end
    return vm:evaluate(uri, child)
end

--- 判断展开别名后的表类型是否未指定字段和容器约束。
---@param value? VM.Type
---@return boolean
function ls.vm.isBroadTable(value)
    return value ~= nil and value.type == 'table' and not value.fields and not value.classes
       and not value.array and not value.tuple and not value.indexer and not value.indexers
       and not value.fallback
end

--- 为直接以构造式初始化的宽泛表字段保留来源。
---@async
---@param vm VM
---@param uri Uri
---@param declared integer
---@param initializer? integer|boolean
---@return VM.Value?
---@return boolean
function ls.vm.evaluateDeclaredFieldType(vm, uri, declared, initializer)
    local value, complete = ls.vm.evaluateType(vm, uri, declared)
    if not complete or type(initializer) ~= 'number' then return value, complete end
    local ast = assert(vm.files[uri])
    if ast.kind[initializer] ~= 'table' or ast.kind[declared] ~= 'cat-name' then return value, true end
    local expanded, known = ls.vm.expandAliases(value)
    local abstract = known and ls.vm.asType(expanded)
    if not abstract or not ls.vm.isBroadTable(abstract) or abstract.exportRecord then return value, true end
    local bound = ls.util.tableMerge(ls.vm.createType('table'), abstract)
    bound.fieldInitializer = { uri = uri, node = initializer }
    return bound, true
end

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param initializer integer
---@param candidate? table
---@return table?
local function initializedTable(context, uri, ast, initializer, candidate)
    if candidate then
        local source = context.vm.tableSources[candidate]
        if source?.uri == uri and source?.node == initializer and not source?.instance then return candidate end
        return nil
    end
    local raw, complete = ls.vm.evaluateNode(context, uri, initializer)
    if complete and type(raw) == 'table' and not getmetatable(raw) then return raw end
    if not complete then return (ls.vm.partialTable(context, uri, ast, initializer)) end
    return nil
end

--- 追溯宽泛表声明所指的稳定局部表、字段及其直接别名。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param node? integer
---@param value? VM.Value
---@param candidate? table
---@return table?
function ls.vm.declaredTableLiteral(context, uri, ast, node, value, candidate)
    local declared = ls.vm.asType(value)
    if not declared or declared.type ~= 'table' and not declared.aliases then return nil end
    local origin = declared.fieldInitializer
    if origin then
        if not ls.vm.isBroadTable(declared) then return nil end
        if origin.literal then
            if candidate and not rawequal(candidate, origin.literal) then return nil end
            return origin.literal
        end
        if origin.uri ~= uri or declared.exportRecord then return nil end
        return initializedTable(context, uri, ast, origin.node, candidate)
    end
    if not node or ast.kind[node] ~= 'read' and ast.kind[node] ~= 'paren' then return nil end
    local graph = assert(context.vm:getBindings(uri))
    while node do
        while ast.kind[node] == 'paren' do node = ast.first[node] end
        if ast.kind[node] ~= 'read' then return nil end
        local binding = graph.definitions[node]
        if not binding or graph.reassignedLocals[binding] or graph.capturedWrites[binding]
        or graph.castTargets[binding] or graph.classTypes[binding] then return nil end
        local initializer = graph.declaredInitializers[binding]
        if type(initializer) ~= 'number' then return nil end
        local annotation = graph.declaredTypes[binding]
        if annotation then
            if ast.kind[annotation] ~= 'cat-name' or ast.kind[initializer] ~= 'table' then return nil end
            if declared.aliases then declared = ls.vm.asType(ls.vm.expandAliases(declared)) end
            if not ls.vm.isBroadTable(declared) or declared?.exportRecord then return nil end
            return initializedTable(context, uri, ast, initializer, candidate)
        end
        node = initializer
    end
end
