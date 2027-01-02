local classField = require 'vm.class-field'
local generic = require 'vm.generic'

---@alias VM.IndexedTableEntry { key: number|string|boolean, value: VM.Value }

local keyTypeOrder = { number = 1, string = 2, boolean = 3 }
---@class VM.SignatureInference
---@field recordRead? integer
local Inference = Class 'VM.SignatureInference'

---@class VM.Graph
---@field capturedIndexTables? table<integer, integer>
---@field capturedRecordFields? table<integer, table<string|true, true>>

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@return table<integer, integer>
local function capturedIndexTables(ast, graph)
    if graph.capturedIndexTables then return graph.capturedIndexTables end
    local captured = {}
    for _, write in ipairs(graph.fieldWrites) do
        local receiver = ast.first[write.target]
        local depth = 0
        local name, dynamic
        while receiver do
            local kind = ast.kind[receiver]
            if kind == 'read' then
                local binding = graph.definitions[receiver]
                receiver = graph.declaredInitializers[binding] or graph.declaredReturnSlots[binding]?.call
                if (ast.kind[receiver] == 'table' or ast.kind[receiver] == 'call')
                and graph.localOwners[binding] ~= write.scope then
                    local member = name
                    if not member and depth == 0 then
                        member = ls.vm.getFixedFieldKey(ast, ast.first[write.target])
                        dynamic = member == nil
                    end
                    if type(member) == 'string' or dynamic then
                        local records = graph.capturedRecordFields or {}
                        graph.capturedRecordFields = records
                        local fields = records[receiver] or {}
                        records[receiver] = fields
                        fields[type(member) == 'string' and member or true] = true
                    end
                    if not name then
                        captured[receiver] = math.min(captured[receiver] or depth, depth)
                    end
                end
            elseif kind == 'field' or kind == 'safe-field' then
                receiver = ast.first[receiver]
                local key = ls.vm.getFixedFieldKey(ast, receiver)
                name = type(key) == 'string' and key or nil
                dynamic = key == nil
                if not name then depth = depth + 1 end
            elseif kind == 'paren' then
                receiver = ast.first[receiver]
            else
                break
            end
        end
    end
    graph.capturedIndexTables = captured
    return captured
end

--- 判断局部表及其子表是否存在跨作用域写入。
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param source integer
---@return boolean
function ls.vm.hasCapturedTableWrites(ast, graph, source)
    return capturedIndexTables(ast, graph)[source] ~= nil or graph.capturedRecordFields?[source] ~= nil
end

---@param ast LuaParser.Ast
---@param uri Uri
---@param node integer
---@param source? VM.TableSource
---@return boolean
local function returnedHere(ast, uri, node, source)
    if source?.instance?.caller ~= uri or not ls.vm.isCall(ast.kind[node]) then return false end
    local callee = ast.first[node]
    while ast.kind[callee] == 'paren' do callee = ast.first[callee] end
    return callee == source?.instance?.site
end

---@param ast LuaParser.Ast
---@param node integer
---@return integer?
local function staticRoot(ast, node)
    while ast.kind[node] == 'field' or ast.kind[node] == 'paren' do
        local receiver = ast.first[node]
        if ast.kind[node] == 'field' and ls.vm.getFixedFieldKey(ast, receiver) == nil then return nil end
        node = receiver
    end
    return node
end

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param node integer
---@return boolean
local function capturedParent(ast, graph, node)
    local indexes = capturedIndexTables(ast, graph)
    local records = graph.capturedRecordFields
    if not records and not next(indexes) then return false end
    local key
    for _ = 1, 24 do
        local kind = ast.kind[node]
        if kind == 'field' then
            node = ast.first[node]
            key = ls.vm.getFixedFieldKey(ast, node)
        elseif kind == 'paren' then
            node = ast.first[node]
        elseif kind == 'read' then
            local binding = graph.definitions[node]
            local init = graph.declaredInitializers[binding] or graph.declaredReturnSlots[binding]?.call
            if type(init) ~= 'number' then return false end
            node = init
        else
            local fields = records?[node]
            if key == nil then return kind == 'call' and (fields ~= nil or indexes[node] == 0) end
            if fields?[true] then return true end
            if type(key) == 'string' then return fields?[key] == true end
            return indexes[node] ~= nil
        end
    end
    return true
end

---@async
---@param vm VM
---@param uri Uri
---@param node integer
---@param actual table
---@param array? table
---@param depth? integer
---@param requested? VM.RecordField[]|VM.RecordFieldNode[]
---@param elementsOnly? boolean
---@return table?
---@return boolean? localTable
---@return boolean? projected
local function fieldsAtRead(vm, uri, node, actual, array, depth, requested, elementsOnly)
    local source, ast = vm.tableSources[actual], vm.files[uri]
    if not source or not ast then return nil end
    local root = staticRoot(ast, node)
    if not root then return nil end
    local direct = returnedHere(ast, uri, root, source)
    if not direct and ast.kind[root] ~= 'read' then return nil end
    if source.uri ~= uri and source.instance?.caller ~= uri then return nil end
    local graph = vm:getBindings(uri)
    local origin = vm:getBindings(source.uri)
    if not graph or not origin or origin.tableClassBindings[source.node] then return nil end
    local binding = graph.definitions[root]
    if not direct and (not binding or graph.localOwners[binding] ~= graph.readOwners[root]) then return nil end
    local captured = capturedIndexTables(assert(vm.files[source.uri]), origin)[source.node]
    if captured and captured < (depth or 1) or capturedParent(ast, graph, node) then return nil, true end
    if depth and array == actual and vm:withEvaluation(ls.vm.mayInvalidateElements, uri, ast, node, depth) then
        return nil, true
    end
    local fields = vm:withEvaluation(ls.vm.indexedFieldsAtRead, uri, node, actual, elementsOnly)
    if fields or not requested then return fields, true end
    local keys = {}
    for _, field in ipairs(requested) do keys[field.name] = true end
    if not next(keys) then return nil, true end
    local record, complete = vm:withEvaluation(ls.vm.evaluateArgumentIndexes, uri, ast, actual, node, keys)
    local projected = complete and ls.vm.asType(record)?.fields
    if not projected then return nil, true end
    local subset = {}
    for _, field in ipairs(projected) do subset[field.name] = field.value end
    return subset, true, true
end

---@param vm VM
---@param uri Uri
---@param node integer
---@param actual table
---@param name number|string|boolean
---@param member table
---@return integer? read
---@return true? literal
---@return true? captured
local function memberSource(vm, uri, node, actual, name, member)
    local source = vm.tableSources[member]
    if not source or source.uri ~= uri and source.instance?.caller ~= uri then return nil end
    local ast = assert(vm.files[uri])
    local parent = vm.tableSources[actual]
    if ast.kind[node] == 'read' or ast.kind[node] == 'field' or returnedHere(ast, uri, node, parent) then
        local captured = parent and vm.graphs[parent.uri]?.capturedRecordFields?[parent.node]
        if captured and (captured[name] or captured[true]) then return nil, nil, true end
        return node
    end
    if parent?.uri ~= uri then return nil end
    local field = parent?.fields[name]
    if not field then return nil end
    local child = ast.first[field]
    if ast.kind[field] ~= 'table-item' and ast.kind[field] ~= 'table-name' then
        child = ast.next[field]
    end
    while ast.kind[child] == 'paren' do child = ast.first[child] end
    if source.uri == uri and child == source.node then return child, true end
    if ast.kind[child] == 'read' or ast.kind[child] == 'field' or returnedHere(ast, uri, child, source) then
        return child
    end
    return nil
end

---@async
---@param vm VM
---@param uri Uri
---@param node integer
---@param actual table
---@param target? VM.Value
---@param seen? table<table, table>
---@param cache? table<table, table>
---@return table?
local function projectRecord(vm, uri, node, actual, target, seen, cache)
    if seen?[actual] then return seen[actual] end
    local source = vm.tableSources[actual]
    if not source or getmetatable(actual) or ls.vm.asType(actual) then return nil end
    if source.uri ~= uri and source.instance?.caller ~= uri then return nil end
    local expanded, complete = ls.vm.expandAliases(target)
    if not complete then return nil end
    local union = ls.vm.asUnion(expanded)
    local elementsOnly = ls.vm.asType(union and ls.vm.splitNil(expanded) or expanded)?.array ~= nil
    if elementsOnly then cache = nil end
    local fields, copy
    for index = 1, union and union.n or 1 do
        local shape = ls.vm.asType(union and union[index] or expanded)
        if not shape or not shape.fields and not shape.array and not shape.tuple and not (seen and shape.indexer) then
            goto continue
        end
        if not fields then
            if source.uri == uri and node == source.node then
                fields = actual
            elseif cache and cache[actual] then
                fields = cache[actual]
            else
                local requested
                if  not union and not shape.classes and not shape.indexer
                and not shape.indexers and not shape.tuple and not shape.array then
                    requested = shape.fields
                end
                local eligible, projected
                fields, eligible, projected = fieldsAtRead(vm, uri, node, actual, nil, nil, requested, elementsOnly)
                if not eligible then return nil end
                if not fields then return ls.vm.createType('unknown') end
                if cache and not projected then cache[actual] = fields end
            end
        end
        for _, field in ipairs(shape.fields or {}) do
            local member = rawget(fields, field.name)
            if type(member) ~= 'table' or not vm.tableSources[member] then goto nextField end
            local child, _, captured = memberSource(vm, uri, node, actual, field.name, member)
            local value
            if captured then
                value = ls.vm.typeValue('unknown')
            elseif child then
                seen = seen or {}
                seen[actual] = copy or fields
                value = projectRecord(vm, uri, child, member, field.value, seen)
                seen[actual] = nil
            end
            if value and not rawequal(value, member) then
                copy = copy or ls.util.tableMerge({}, fields)
                copy[field.name] = value
            end
            ::nextField::
        end
        ::continue::
    end
    return copy or fields
end

--- 为记录、数组和元组的相容性检查取得局部实参在当前读点的字段。
---@async
---@param vm VM
---@param uri Uri
---@param node integer
---@param actual table
---@param target? VM.Value
---@param cache? table<table, table>
---@return table? fields
function ls.vm.recordInputAtRead(vm, uri, node, actual, target, cache)
    return projectRecord(vm, uri, node, actual, target, nil, cache)
end

--- 为分支匹配读取当前记录，保留原实参供选定分支继续推断。
---@async
---@param actual? VM.Value
---@param target? VM.Value
---@param tableLiteral? true
---@param cache? table<table, table>
---@return VM.Value?
function Inference:branchInput(actual, target, tableLiteral, cache)
    local uri = self.callUri
    if not uri or type(actual) ~= 'table' or type(target) ~= 'table' then return actual end
    local source = self.vm.tableSources[actual]
    if not source then return actual end
    local node = self.recordRead or self.tableValueNodes?[actual] or tableLiteral and source.node
    if not node then return actual end
    return projectRecord(self.vm, uri, node, actual, target, nil, cache) or actual
end

--- 在外表的读取位置反推嵌套字段，直接构造的子表沿用字面量规则。
---@async
---@param scope VM.SignatureInferenceScope
---@param field { name: string, type: integer }
---@param actual table
---@param member? VM.Value
---@param tableLiteral? true
---@param side? VM.CallbackSlot
---@return boolean
function Inference:inferRecordMember(scope, field, actual, member, tableLiteral, side)
    local uri = self.callUri
    if not uri or type(member) ~= 'table' or not self.vm.tableSources[member] then
        return self:inferCompoundArgument(scope, field.type, member, nil, side)
    end
    local previous = self.recordRead
    local node = previous or self.tableValueNodes?[actual]
              or tableLiteral and self.vm.tableSources[actual]?.node
    local literal
    if node then
        local child, direct, captured = memberSource(self.vm, uri, node, actual, field.name, member)
        if captured then return true end
        self.recordRead, literal = child, direct
    end
    local complete = self:inferCompoundArgument(scope, field.type, member, literal, side)
    self.recordRead = previous
    return complete
end

--- 取传参时可确定的字段，跳过捕获写入和未绑定到本次调用的外部构造式。
---@async
---@param actual? VM.Value
---@param array? table
---@param depth? integer
---@param requested? VM.RecordFieldNode[]
---@return table?
function Inference:localIndexFields(actual, array, depth, requested)
    if type(actual) ~= 'table' or getmetatable(actual) then return nil end
    local uri, node = self.callUri, self.recordRead or self.tableValueNodes?[array or actual]
    if not uri or not node then return nil end
    return (fieldsAtRead(self.vm, uri, node, actual, array, depth, requested))
end

---@async
---@param left? VM.Value
---@param right? VM.Value
---@return boolean?
local function matchesIndex(left, right)
    local forward = ls.vm.canCast(left, right)
    local backward = ls.vm.canCast(right, left)
    if forward or backward then
        return true
    end
    if forward == nil or backward == nil then
        return nil
    end
    return false
end

---@param expanded table
---@return VM.IndexedTableEntry[]?
local function sortedEntries(expanded)
    ---@type VM.IndexedTableEntry[]
    local entries = {}
    for key, value in pairs(expanded) do
        local keyType = type(key)
        if keyType ~= 'number' and keyType ~= 'string' and keyType ~= 'boolean' then
            return nil
        end
        entries[#entries+1] = { key = key, value = value }
    end
    ---@param left VM.IndexedTableEntry
    ---@param right VM.IndexedTableEntry
    ---@return boolean
    local function comesBefore(left, right)
        local a, b = left.key, right.key
        if type(a) ~= type(b) then
            return keyTypeOrder[type(a)] < keyTypeOrder[type(b)]
        end
        if type(a) == 'number' and type(b) == 'number' then return a < b end
        if type(a) == 'string' and type(b) == 'string' then return a < b end
        return a == false and b == true
    end
    table.sort(entries, comesBefore)
    return entries
end

---@async
---@param vm VM
---@param uri Uri
---@param point integer
---@param parent table
---@param entry VM.IndexedTableEntry
---@return table? fields
local function nestedFields(vm, uri, point, parent, entry)
    local row = entry.value
    if type(row) ~= 'table' then return nil end
    local child, direct = memberSource(vm, uri, point, parent, entry.key, row)
    if direct then return row end
    if child then return (fieldsAtRead(vm, uri, child, row)) end
end

--- 从字典数组或数组字典按读点合并内层候选，避免按行重复绑定泛型。
---@async
---@param scope VM.SignatureInferenceScope
---@param node integer
---@param actual table
---@param literal? boolean
---@param side? VM.CallbackSlot
---@return boolean? complete
function Inference:inferNestedIndex(scope, node, actual, literal, side)
    local vm, uri = self.vm, self.callUri
    if not uri then return nil end
    local ast = assert(vm.files[scope.uri])
    local rows = ast.kind[node] == 'cat-array'
    local dictionary = rows and ast.first[node] or node
    local key, value = ls.vm.indexTableNodes(ast, dictionary, vm, scope.uri)
    if not key or not value then return nil end
    if not rows and ast.kind[value] ~= 'cat-array' then return nil end
    if not self:usesGeneric(scope, value) then return nil end
    local fixedKey = not self:usesGeneric(scope, key)
    local keyType
    if fixedKey then
        local complete
        keyType, complete = ls.vm.evaluateType(vm, scope.uri, key, nil, scope.bindings)
        if not complete then return false end
    end
    local source = vm.tableSources[actual]
    if not source then return nil end
    local point = self.recordRead or self.tableValueNodes?[actual] or literal and source.node
    if not point then return nil end
    local outer = literal and actual or fieldsAtRead(vm, uri, point, actual, actual, 2)
    if not outer then return true end
    local entries = sortedEntries(outer)
    if not entries then return true end
    local keys, values = ls.vm.createUnion(), ls.vm.createUnion()
    local known = true
    for _, entry in ipairs(entries) do
        local index = entry.key
        if rows then
            if type(index) ~= 'number' or index < 1 or not math.tointeger(index) then goto continue end
        else
            if fixedKey and not matchesIndex(index, keyType) then goto continue end
            keys:add(index)
            if not known then goto continue end
        end
        local expanded, ready = ls.vm.expandAliases(entry.value)
        if not ready then return false end
        local abstract = ls.vm.asType(expanded)
        if abstract then
            if rows then
                local pair = abstract.indexer or abstract.classes and self:classArgumentIndex(abstract)
                if not pair then return true end
                if fixedKey and not matchesIndex(pair[1], keyType) then goto continue end
                keys:add(pair[1])
                values:add(pair[2])
            else
                local element, complete, found = ls.vm.arrayArgumentElement(abstract)
                if not complete then return false end
                if found then values:add(element) else known = false end
            end
        else
            local inner = nestedFields(vm, uri, point, actual, entry)
            if rows then
                local fields = inner and sortedEntries(inner)
                if not fields then return true end
                for _, item in ipairs(fields) do
                    if not fixedKey or matchesIndex(item.key, keyType) then
                        keys:add(item.key)
                        values:add(item.value)
                    end
                end
            elseif inner then
                local elements = ls.vm.getTableArrayElements(inner)
                if elements.n > 0 then values:add(elements:result()) end
            else
                known = false
            end
        end
        ::continue::
    end
    if keys.n > 0 and not self:inferCompoundArgument(scope, key, keys:result(), nil, side) then return false end
    if known and values.n > 0 then
        local element = rows and value or ast.first[value]
        if not element then return false end
        return self:inferCompoundArgument(scope, element, values:result(), nil, side)
    end
    return true
end

--- 从传入的表构造式或局部表按索引声明反推泛型。
---@async
---@param scope VM.SignatureInferenceScope
---@param indexFields VM.IndexFieldNode[]
---@param actual? VM.Value
---@param side? VM.CallbackSlot
---@return boolean complete
function Inference:inferIndexedTableLiteral(scope, indexFields, actual, side)
    local vm = self.vm
    local uri = scope.uri
    local ast = assert(vm.files[uri])
    local expanded, complete = ls.vm.expandAliases(actual)
    if not complete then
        return false
    end
    if type(expanded) ~= 'table'
    or ls.vm.asType(expanded)
    or ls.vm.asUnion(expanded) then
        return true
    end
    local entries = sortedEntries(expanded)
    if not entries then return false end

    local knownKeys, knownValues, genericFields = {}, {}, {}
    ---@async
    ---@param value? VM.Value
    ---@param candidates VM.Value[]
    ---@return boolean?
    local function matchesAny(value, candidates)
        local uncertain = false
        for _, candidate in ipairs(candidates) do
            local matched = matchesIndex(value, candidate)
            if matched == nil then
                uncertain = true
            elseif matched then
                return true
            end
        end
        if uncertain then
            return nil
        end
        return false
    end
    for _, field in ipairs(indexFields) do
        local keyGeneric = self:usesGeneric(scope, field.key)
        local valueGeneric = self:usesGeneric(scope, field.value)
        if keyGeneric and valueGeneric then
            genericFields[#genericFields+1] = field
        else
            local key, value
            if not keyGeneric then
                key, complete = ls.vm.evaluateType(vm, uri, field.key, nil, scope.bindings)
                if not complete then
                    return false
                end
                knownKeys[#knownKeys+1] = key
            end
            if not valueGeneric then
                value, complete = ls.vm.evaluateType(vm, uri, field.value, nil, scope.bindings)
                if not complete then
                    return false
                end
                knownValues[#knownValues+1] = value
            end
            for _, entry in ipairs(entries) do
                local matched
                if keyGeneric then
                    matched = matchesIndex(entry.value, value)
                elseif valueGeneric then
                    matched = matchesIndex(entry.key, key)
                else
                    matched = true
                end
                if matched == nil then
                    return false
                end
                if matched then
                    if keyGeneric then
                        if not self:inferCompoundArgument(scope, field.key, entry.key, nil, side) then
                            return false
                        end
                        knownKeys[#knownKeys+1] = entry.key
                    elseif valueGeneric then
                        if not self:inferCompoundArgument(scope, field.value, entry.value, nil, side) then
                            return false
                        end
                        knownValues[#knownValues+1] = entry.value
                    end
                end
            end
        end
    end
    if #genericFields > 0 then
        local keys, values = ls.vm.createUnion(), ls.vm.createUnion()
        for _, entry in ipairs(entries) do
            local known = matchesAny(entry.key, knownKeys)
            if known == nil then
                return false
            end
            if not known then
                keys:add(entry.key)
            end
            known = matchesAny(entry.value, knownValues)
            if known == nil then
                return false
            end
            if not known then
                values:add(entry.value)
            end
        end
        local keyCandidates = keys:result()
        local valueCandidates = values:result()
        for _, field in ipairs(genericFields) do
            if keys.n > 0 and not self:inferCompoundArgument(scope, field.key, keyCandidates, nil, side) then
                return false
            end
            if values.n > 0 and not self:inferCompoundArgument(scope, field.value, valueCandidates, nil, side) then
                return false
            end
        end
    end
    return true
end

--- 识别直接返回泛型实参首项的类型表达式。
---@param expression integer
---@return string?
function Inference:arrayHeadName(expression)
    local ast = self.vm.files[self.scope.uri]
    if not ast or ast.kind[expression] ~= 'cat-index' then return nil end
    local base = ast.first[expression]
    local key = ast.next[base]
    if ast.kind[base] ~= 'cat-name' or ast.kind[key] ~= 'cat-integer' or ast.data[key] ~= 1 then
        return nil
    end
    local name = ast.data[base]
    if self.signature.generics[name] then return name end
    return nil
end

---@async
---@param inference VM.SignatureInference
---@param uri Uri
---@param callee integer
---@param name string
---@return boolean? proven
---@return boolean? mutable
local function arrayArgument(inference, uri, callee, name)
    local vm, signature = inference.vm, inference.signature
    local reads = vm.graphs[uri]?.flowReads
    local sources = reads?[callee]?.nonEmptyArguments
    local offset = ls.vm.hasImplicitReceiver(vm, signature) and 1 or 0
    local proven, mutable
    for slot, parameter in ipairs(signature.parameters) do
        if parameter.generic and parameter.type == name and not parameter.variadic then
            local node = sources?[slot + offset]
            local changes = node and reads?[node]?.arrayMutations
            proven = proven ~= false and node ~= nil and not (changes and ls.vm.argumentMutated(vm, uri, changes))
            mutable = mutable or parameter.mutable
        end
    end
    return proven, mutable
end

---@param results VM.Union
---@param member? VM.Value
---@param mutable? boolean
---@return boolean
local function addHead(results, member, mutable)
    local shape = ls.vm.asType(member)
    if shape?.array then
        results:add(shape.array[1])
        return true
    end
    if mutable and shape?.tuple and shape.tuple.n > 0 then
        for index = 1, shape.tuple.n do
            results:add(shape.tuple[index])
        end
        return true
    end
    return false
end

--- 用调用前的长度事实求首项，保持泛型本身与其他返回槽不变。
---@async
---@param expression integer
---@param bindings table<string, VM.ValuePack?>
---@param uri Uri
---@param callee integer
---@return VM.Value?
---@return boolean handled
function Inference:arrayHeadReturn(expression, bindings, uri, callee)
    local name = self:arrayHeadName(expression)
    if not name then return nil, false end
    local proven, mutable = arrayArgument(self, uri, callee, name)
    if proven == nil then return nil, false end
    local value, complete = ls.vm.expandAliases(bindings[name]?[1])
    if not complete then return nil, false end
    local shape = ls.vm.asType(value)
    if shape?.fields and not next(shape.fields) and not shape.array and not shape.tuple and not shape.indexer then
        value = self.constraints[name]?[1]
    end
    local results = ls.vm.createUnion()
    local union = ls.vm.asUnion(value)
    if union then
        for _, member in union:each() do
            if not addHead(results, member, mutable) then return nil, false end
        end
    elseif not addHead(results, value, mutable) then
        return nil, false
    end
    if not proven then results:add(ls.vm.speculate(nil)) end
    return results:result(), true
end

--- 若复合类型仅按确定的键读取该泛型，收集所需字段。
---@param name string
---@param bindings table<string, VM.ValuePack?>
---@return table<VM.FlowKey, true>?
function Inference:argumentIndexKeys(name, bindings)
    local signature = self.signature
    local ast = self.vm.files[signature.uri]
    if not ast then return nil end
    local keys = {}
    local function collect(node)
        if not node then return true end
        local kind = ast.kind[node]
        if kind == 'cat-name' then return ast.data[node] ~= name end
        local child = ast.first[node]
        if kind == 'cat-index' and ast.kind[child] == 'cat-name' and ast.data[child] == name then
            local index = ast.next[child]
            local indexKind = ast.kind[index]
            local key
            if indexKind == 'cat-name' then
                key = bindings[ast.data[index]]?[1]
            elseif indexKind == 'cat-string' or indexKind == 'cat-integer' or indexKind == 'cat-float' or indexKind == 'cat-boolean' then
                key = ast.data[index]
            end
            if type(key) ~= 'string' and type(key) ~= 'boolean' and type(key) ~= 'number' or key ~= key then
                return false
            end
            keys[key] = true
            return true
        end
        while child do
            if not collect(child) then return false end
            child = ast.next[child]
        end
        return true
    end
    if not collect(signature.receiver?.expression) then return nil end
    for _, entry in ipairs(signature.parameters) do
        if not collect(entry.expression) then return nil end
    end
    for _, entry in ipairs(signature.returns) do
        if not collect(entry.expression) then return nil end
    end
    if next(keys) ~= nil then return keys end
end

---@async
---@param vm VM
---@param declaration VM.TypeDeclaration
---@param bindings? table<string, VM.ValuePack>
---@return VM.ValuePack? indexer
---@return boolean valid
local function fieldIndexer(vm, declaration, bindings)
    local uri = declaration.uri
    local ast = assert(vm.files[uri])
    local index = classField.fieldIndex(ast, declaration.node, nil, vm.memberPermissions[uri])
    if not index.hasIndex then return nil, true end
    local result
    for _, entry in ipairs(index.all) do
        local mode = ast.data[entry]
        if mode == 'index' or mode == 'index-optional' then
            if result or index.nonPublic[entry] or index.directions[entry] == 'set' then
                return nil, false
            end
            local keyNode = ast.first[entry]
            if not keyNode then return nil, false end
            local valueNode = ast.next[keyNode]
            if not valueNode then return nil, false end
            local key, ready = ls.vm.evaluateType(vm, uri, keyNode, nil, bindings)
            if not ready then return nil, false end
            local value, complete = ls.vm.evaluateType(vm, uri, valueNode, nil, bindings)
            if not complete then return nil, false end
            if mode == 'index-optional' then
                local values = ls.vm.createUnion()
                values:add(value)
                values:add(nil)
                value = values:result()
            end
            result = { key, value, n = 2 }
        end
    end
    return result, true
end

--- 只从实参类及其已解析父类中唯一的公开索引提取键值候选。
---@async
---@param class VM.Type
---@return VM.ValuePack?
function Inference:classArgumentIndex(class)
    local vm = self.vm
    ---@type table<Uri, table<integer, VM.Type|false>>
    local visited = {}
    ---@type VM.ValuePack?
    local result

    ---@async
    ---@param current VM.Type
    ---@return boolean
    local function visit(current)
        if current.array or current.tuple or current.indexers then return false end
        if current.indexer then
            if result then return false end
            result = current.indexer
        end
        if not current.classes then
            return current.indexer ~= nil or current.fields ~= nil
        end
        for _, declaration in ipairs(current.classes) do
            local nodes = visited[declaration.uri]
            local seen = nodes?[declaration.node]
            if seen ~= nil then
                if not seen or not ls.vm.sameTypeMember(seen, current) then return false end
                goto continue
            end
            if not nodes then
                nodes = {}
                visited[declaration.uri] = nodes
            end
            nodes[declaration.node] = false
            local ast, base, source = generic.classBody(vm, declaration)
            local bindings = generic.classBindings(vm, declaration, current.arguments)
            if ast.kind[base] == 'cat-generics' then
                if not bindings then return false end
                base = ast.next[base]
            end
            local indexer, valid = fieldIndexer(vm, declaration, bindings)
            if not valid or indexer and result then return false end
            result = result or indexer
            while base and ast.kind[base] ~= 'cat-tail' do
                local parent, ready = ls.vm.evaluateClassBase(vm, declaration, source, base, nil, bindings)
                if not ready then return false end
                local expanded, complete = ls.vm.expandAliases(parent)
                local abstract = ls.vm.asType(expanded)
                if not complete or not abstract or not visit(abstract) then return false end
                base = ast.next[base]
            end
            nodes[declaration.node] = current
            ::continue::
        end
        return true
    end

    if visit(class) then return result end
end
