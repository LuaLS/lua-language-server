local guide = require 'parser.guide'
local docs = require 'feature.documentation'

---@type table<string, true>
local fieldKinds = {
    ['field']       = true,
    ['method']      = true,
    ['safe-field']  = true,
    ['safe-method'] = true,
}

---@type table<string, true>
local assignmentKinds = {
    assign = true,
}

---@type table<string, true>
local declarationKinds = {
    ['local-function']       = true,
    ['function-declaration'] = true,
    ['global-function']      = true,
}

local tableKeyOrder = {
    number   = 1,
    string   = 2,
    boolean  = 3,
    ['function'] = 4,
    table    = 5,
}

--- 查找包住指定节点的最内层指定类别节点。
---@param ast LuaParser.Ast
---@param nodeId integer
---@param kinds table<string, true>
---@return integer?
local function findEnclosing(ast, nodeId, kinds)
    local start, finish = guide.getRange(ast, nodeId)
    local found, foundFinish
    for id, kind in ipairs(ast.kind) do
        if kinds[kind] then
            local nodeStart, nodeFinish = guide.getRange(ast, id)
            if nodeStart <= start and finish <= nodeFinish then
                if not found or nodeFinish < foundFinish then
                    found, foundFinish = id, nodeFinish
                end
            end
        end
    end
    return found
end

--- 按字段结构展示普通表值；非普通表返回 nil。
---@param value? VM.Value
---@param indent string
---@return string?
local function viewTableStructure(value, indent)
    if type(value) ~= 'table' or getmetatable(value) ~= nil then
        return nil
    end
    local keys = {}
    for key in pairs(value) do
        keys[#keys+1] = key
    end
    table.sort(keys, function (left, right)
        local leftKind = ls.vm.isFunctionSignature(left) and 'function' or type(left)
        local rightKind = ls.vm.isFunctionSignature(right) and 'function' or type(right)
        local leftRank, rightRank = tableKeyOrder[leftKind] or 6, tableKeyOrder[rightKind] or 6
        if leftRank ~= rightRank then
            return leftRank < rightRank
        end
        if type(left) == 'number' and type(right) == 'number'
        or type(left) == 'string' and type(right) == 'string' then
            return left < right
        end
        if type(left) == 'boolean' and type(right) == 'boolean' then
            return not left and right
        end
        return false
    end)
    local labels = {}
    for index, key in ipairs(keys) do
        if type(key) == 'string' and key:match('^[%a_][%w_]*$') then
            labels[index] = key
        else
            labels[index] = '[' .. ls.vm.viewValue(key, true) .. ']'
        end
    end
    local entries = {}
    for index, key in ipairs(keys) do
        local member = value[key]
        local memberView
        if type(member) == 'table' and getmetatable(member) == nil and next(member) == nil then
            memberView = '{}'
        else
            memberView = ls.vm.viewValue(member, true)
        end
        entries[index] = '{}: {}' % { labels[index], memberView }
    end
    if #entries == 0 then
        return '{}'
    end
    if #entries == 1 then
        return '{ {} }' % { entries[1] }
    end
    local lines = { '{' }
    for _, entry in ipairs(entries) do
        lines[#lines+1] = indent .. '    ' .. entry .. ','
    end
    lines[#lines+1] = indent .. '}'
    return table.concat(lines, '\n')
end

---@param left { name: string }
---@param right { name: string }
---@return boolean
local function fieldLess(left, right)
    return ls.util.stringLess(left.name, right.name)
end

---@generic T
---@param fields T[]
---@return T[]
local function orderedFields(fields)
    for i = 2, #fields do
        if fieldLess(fields[i], fields[i-1]) then
            local sorted = table.move(fields, 1, #fields, 1, {})
            table.sort(sorted, fieldLess)
            return sorted
        end
    end
    return fields
end

---@param abstract VM.Type
---@param seen table<VM.Type|VM.RecordField, true>
---@param multiline boolean
---@return string
local function viewRecord(abstract, seen, multiline)
    if seen[abstract] then
        return '{ ... }'
    end
    local fields = abstract.fields or {}
    local covered = #fields > 0 and not abstract.indexer and not abstract.indexers
    for _, field in ipairs(fields) do
        if not seen[field] then
            covered = false
        end
    end
    if covered then
        return '{ ... }'
    end
    seen[abstract] = true
    for _, field in ipairs(fields) do
        seen[field] = true
    end

    local function viewMember(member)
        local record = ls.vm.asType(member)
        if record and record.type == 'table' and record.fields
        and not record.arguments and not record.array and not record.tuple then
            return viewRecord(record, seen, false)
        end
        return ls.vm.viewValue(member, true)
    end

    local entries = {}
    local indexer = abstract.indexer
    if indexer then
        entries[#entries+1] = '[{}]: {}' % { viewMember(indexer[1]), viewMember(indexer[2]) }
    end
    for _, field in ipairs(abstract.indexers or {}) do
        entries[#entries+1] = '[{}]: {}' % { viewMember(field.key), viewMember(field.value) }
    end
    for _, field in ipairs(orderedFields(fields)) do
        entries[#entries+1] = '{}{}: {}' % {
            ls.vm.viewFieldName(field.name, true),
            field.optional and '?' or '',
            viewMember(field.value),
        }
    end
    if #entries == 0 then
        return ls.vm.viewValue(abstract, true)
    end
    if multiline and #entries >= 2 then
        return '{\n    ' .. table.concat(entries, ',\n    ') .. ',\n}'
    end
    return '{ ' .. table.concat(entries, ', ') .. ' }'
end

--- 展示值；函数签名显示为 function，未能求值显示为 any。
---@param value? VM.Value
---@param complete boolean
---@return string
local function viewType(value, complete)
    if not complete then
        return 'any'
    end
    if ls.vm.isFunctionSignature(value) then
        return 'function'
    end
    local union = ls.vm.asUnion(value)
    if union then
        local members = {}
        for index, member in union:each() do
            members[index] = viewType(member, true)
        end
        return table.concat(members, ' | ')
    end
    local structured = viewTableStructure(value, '')
    if structured then
        return structured
    end
    local abstract = ls.vm.asType(value)
    if abstract and abstract.tuple and abstract.fields and not abstract.indexer and not abstract.indexers then
        return ls.vm.viewValue(value, true, true)
    end
    if abstract and abstract.type == 'table'
    and not abstract.arguments and not abstract.array and not abstract.tuple then
        return viewRecord(abstract, {}, true)
    end
    return ls.vm.viewValue(value, true)
end

---@param param Feature.Hover.Param
---@param signature VM.Signature
---@return string
local function viewHoverSignature(param, signature)
    signature = ls.vm.signatureForDisplay(param.vm, signature)
    local uri = signature.uri
    local document = uri and param.scope:getDocument(uri)
    local ast = document?.ast
    if not document or not ast then
        return ls.vm.viewSignature(signature, true, true)
    end
    local genericPacks = {}
    for _, entry in ipairs(signature.parameters) do
        if entry.genericPack then
            genericPacks[entry.type] = true
        end
    end
    return ls.vm.viewSignature(signature, true, true, function (node)
        if not ast.kind[node] then
            return nil
        end
        if ast.kind[node] == 'cat-intersection' then
            local regular, packs = {}, {}
            local member = ast.first[node]
            while member do
                local start, finish = guide.getRange(ast, member)
                local text = document.text:sub(start + 1, finish)
                if ast.kind[member] == 'cat-name' and genericPacks[ast.data[member]] then
                    packs[#packs+1] = text
                else
                    regular[#regular+1] = text
                end
                member = ast.next[member]
            end
            if #regular > 0 and #packs > 0 then
                for _, pack in ipairs(packs) do
                    regular[#regular+1] = pack
                end
                return table.concat(regular, ' & ')
            end
        end
        local start, finish = guide.getRange(ast, node)
        return document.text:sub(start + 1, finish)
    end)
end
--- 调用处只展示匹配的重载。无法确定实参时保留声明签名。
---@param param Feature.Hover.Param
---@param callee integer
---@param signatures VM.Signature[]
---@param overload boolean
---@return VM.Signature[]?
local function callSignatures(param, callee, signatures, overload)
    local ast = param.snapshot
    return param.vm:withEvaluation(function (context)
        local call, complete = ls.vm.evaluateCallArguments(context, param.uri, ast, callee)
        if not complete or not call then
            return nil
        end
        local matches = {}
        if overload then
            for _, arguments in ipairs(call.arguments.alternatives or { call.arguments }) do
                local candidates = ls.vm.selectCallOverloadSignatures(context, param.uri, ast, callee, signatures, {
                    arguments = arguments,
                    tableLiterals = call.tableLiterals,
                    tableValueNodes = call.tableValueNodes,
                })
                if not candidates then
                    return nil
                end
                for _, candidate in ipairs(candidates) do
                    matches[candidate] = true
                end
            end
        end
        local result = {}
        for _, signature in ipairs(signatures) do
            if not overload or matches[signature] then
                local instance
                if next(signature.generics) then
                    local pack, ok = ls.vm.evaluateSignatureCall(context, param.uri, ast, callee, signature, call)
                    if ok then
                        instance = pack?.signature
                    end
                end
                result[#result+1] = instance or signature
            end
        end
        return result
    end)
end

--- 追加函数签名的展示行。
---@param items Feature.Hover.Item[]
---@param value? VM.Value
---@param param Feature.Hover.Param
---@param target integer
---@param candidate? boolean
local function pushSignatures(items, value, param, target, candidate)
    value = ls.vm.resolveCallable(param.vm, value)
    local signatures
    local overload = ls.vm.isOverloadSet(value)
    if overload then
        ---@cast value VM.OverloadSet
        signatures = value.signatures
    elseif ls.vm.isSignature(value) then
        ---@cast value VM.Signature
        signatures = { value }
    else
        return
    end
    if overload or next(signatures[1].generics) then
        local ast = param.snapshot
        for _, source in ipairs(param.sources) do
            if ls.vm.isCall(ast.kind[source]) then
                local callee = assert(ast.first[source])
                local unwrapped = callee
                while ast.kind[unwrapped] == 'paren' do
                    unwrapped = ast.first[unwrapped]
                end
                if unwrapped == target then
                    signatures = callSignatures(param, callee, signatures, overload) or signatures
                    break
                end
            end
        end
    end
    local seen = {}
    for _, signature in ipairs(signatures) do
        local label = viewHoverSignature(param, signature)
        local description = docs.signature(param.scope, signature)
        items[#items+1] = {
            label = candidate and ls.feature.helper.unresolvedSignature(label) or label,
            description = not seen[description] and description or nil,
        }
        if description then seen[description] = true end
    end
end

--- 取得字段接收者的前缀；接收者来自共享环境时记为全局。
---@param graph VM.Graph
---@param ast LuaParser.Ast
---@param vm VM
---@param uri Uri
---@param fieldNode integer
---@return string
local function fieldPrefix(graph, ast, vm, uri, fieldNode)
    local fieldKind = ast.kind[fieldNode]
    local method = fieldKind == 'method' or fieldKind == 'safe-method'
    local receiver = ast.first[fieldNode]
    local globalBase = ast.kind[receiver] == 'read' and not graph.definitions[receiver]
    local classBound = false
    if globalBase and ast.kind[receiver] == 'read' then
        local rootName = ast.data[receiver]
        local nameNode = ast.next[receiver]
        local fieldName = nameNode and ast.data[nameNode]
        if type(rootName) == 'string' and type(fieldName) == 'string' then
            local declarations, isClass = vm:getTypeDeclarations(uri, rootName)
            for _, declaration in ipairs(isClass and declarations or {}) do
                local sourceAst = assert(vm.files[declaration.uri])
                local group = sourceAst.annotationGroups[declaration.node]
                for node, kind in ipairs(sourceAst.kind) do
                    if kind == 'cat-field' and sourceAst.annotationGroups[node] == group then
                        local entry = sourceAst.first[node]
                        local name = entry and sourceAst.first[entry]
                        if name and sourceAst.data[name] == fieldName then
                            globalBase = false
                            classBound = true
                            break
                        end
                    end
                end
                if not globalBase then
                    break
                end
            end
        end
    end
    if not globalBase then
        local root
        if type(receiver) == 'number' then
            root = ls.vm.fieldPathRoot(ast, receiver)
        end
        if not classBound and type(root) == 'number' then
            globalBase = ast.kind[root] == 'read' and not graph.definitions[root]
        end
    end
    local isWrite = graph.fieldWritesByNode?[fieldNode] ~= nil
        or graph.globalWrites?[fieldNode] ~= nil
    if globalBase and (not method or isWrite) then
        return 'global'
    end
    if method then
        return '(method)'
    end
    return '(field)'
end

--- 取得字段节点的展示名称，含接收者路径。
---@param value? VM.Value
---@return string?
local function methodSignatureName(value)
    if ls.vm.isSignature(value) then
        ---@cast value VM.Signature
        return value.name
    end
    if ls.vm.isOverloadSet(value) then
        ---@cast value VM.OverloadSet
        for _, signature in ipairs(value.signatures) do
            if signature.name then
                return signature.name
            end
        end
    end
end

---@param ast LuaParser.Ast
---@param document Document
---@param nodeId integer
---@param fieldNode integer
---@param value? VM.Value
---@return string
local function fieldName(ast, document, nodeId, fieldNode, value)
    local kind = ast.kind[fieldNode]
    if kind == 'method' or kind == 'safe-method' then
        local receiver = assert(ast.first[fieldNode])
        if ast.kind[receiver] == 'read' and ast.data[receiver] == 'self' then
            local name = methodSignatureName(value)
            if name then
                local path = name:gsub(':', '.')
                return path
            end
        end
    end
    local receiver = assert(ast.first[fieldNode])
    local start, finish = guide.getRange(ast, receiver)
    return document.text:sub(start + 1, finish) .. '.' .. tostring(ast.data[nodeId])
end

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param nodeId integer
---@param root integer
---@param path (string|number|boolean)[]
---@return VM.GlobalFieldWrite?
local function findNestedGlobalWrite(ast, graph, nodeId, root, path)
    local assignment = findEnclosing(ast, nodeId, assignmentKinds)
    if not assignment then
        return nil
    end
    local target = ast.first[assignment]
    for _ = 1, ast.data[assignment] do
        local write = graph.globalFieldWritesByNode?[target]
        if write and write.name == ast.data[root] and #write.path > #path then
            local matches = true
            for index, key in ipairs(path) do
                if write.path[index] ~= key then
                    matches = false
                    break
                end
            end
            if matches then
                return write
            end
        end
        target = ast.next[target]
    end
end

---@param vm VM
---@param uri Uri
---@param root integer
---@param name string
---@param path (string|number|boolean)[]
---@param offset integer
---@return VM.Value? value
---@return boolean complete
local function evaluateGlobalFieldPath(vm, uri, root, name, path, offset)
    return vm:withEvaluation(function (context)
        local value, complete = ls.vm.evaluateEnvironmentField(context, uri, root, name, offset)
        for _, key in ipairs(path) do
            if not complete then
                return nil, false
            end
            local status
            value, complete, status = ls.vm.evaluateTypeField(vm, value, key, uri)
            if not complete or status ~= 'found' then
                return nil, false
            end
        end
        return value, complete
    end)
end

--- 渲染类结构展示行。
---@param name string
---@param views? { name: string, view: string }[]
---@return string
local function formatClassView(name, views)
    if not views or #views == 0 then
        return '(class) ' .. name
    end
    local lines = { '(class) ' .. name .. ' {' }
    for _, field in ipairs(orderedFields(views)) do
        lines[#lines+1] = '    {}: {},' % { ls.vm.viewFieldName(field.name, true), field.view }
    end
    lines[#lines+1] = '}'
    return table.concat(lines, '\n')
end

--- 追加类或别名的结构展示行。
---@param items Feature.Hover.Item[]
---@param vm VM
---@param value? VM.Value
---@param instance? boolean
local function pushClassView(items, vm, value, instance)
    local abstract = ls.vm.asType(value)
    local classes = abstract?.classes
    if not classes then
        return
    end
    local name = abstract?.type or '?'
    local fields = vm:getClassFieldViews(classes, abstract?.arguments, instance and 'all' or nil, nil, instance)
    items[#items+1] = { label = formatClassView(name, fields) }
end

--- 追加注解在局部声明上的类结构，合并初始化表的字面量字段。
---@param items Feature.Hover.Item[]
---@param vm VM
---@param uri Uri
---@param source Uri
---@param classNode integer
---@param value? VM.Value
---@param includeGlobalWrites? boolean
---@param classBinding? 'local'|'global'
local function pushDeclaredClassView(items, vm, uri, source, classNode, value, includeGlobalWrites, classBinding)
    local className = vm.files[source]?.data[classNode]
    if not className then
        return
    end
    local declarations = vm:getBoundClasses(uri, source, classNode)
    local writes = includeGlobalWrites and 'global-and-methods' or 'methods'
    local views = vm:getClassFieldViews(declarations, nil, writes, classBinding) or {}
    if type(value) == 'table' and getmetatable(value) == nil then
        local existing = {}
        for _, field in ipairs(views) do
            existing[field.name] = true
        end
        for key, member in pairs(value) do
            if type(key) == 'string' and not existing[key] then
                views[#views+1] = { name = key, view = ls.vm.viewValue(member, true) }
            end
        end
    end
    items[#items+1] = { label = formatClassView(className, views) }
end

--- 追加别名的展开展示行。
---@param items Feature.Hover.Item[]
---@param value? VM.Value
local function pushAliasView(items, value)
    local abstract = ls.vm.asType(value)
    local aliases = abstract?.aliases
    if not aliases then
        return
    end
    local expanded, complete = ls.vm.expandAliases(value)
    if not complete then
        return
    end
    local union = ls.vm.asUnion(expanded)
    if union then
        local ordered = ls.vm.createUnion()
        for _, member in union:each() do
            if type(member) ~= 'table' then
                ordered:add(member)
            end
        end
        for _, member in union:each() do
            if type(member) == 'table' then
                ordered:add(member)
            end
        end
        expanded = ordered:result()
    end
    items[#items+1] = {
        label = '(alias) {} 展开为 {}' % { abstract?.type or '?', ls.vm.viewValue(expanded, true) },
    }
end

---@param param Feature.Hover.Param
---@param nodeId integer
---@return Feature.Hover.Item[]
local function literalItems(param, nodeId)
    local ast = param.snapshot
    local kind = ast.kind[nodeId]
    ---@type Feature.Hover.Item[]
    local items = {}
    if kind == 'string' then
        local value = ast.data[nodeId]
        if type(value) == 'string' then
            local bytes = #value
            local characters = ls.util.utf8Len(value, 1, -1)
            items[1] = {
                label = bytes == characters and '{} 个字节' % { bytes }
                    or '{} 个字节，{} 个字符' % { bytes, characters },
            }
        end
        return items
    end
    if kind == 'integer' or kind == 'float' then
        local start, finish = guide.getRange(ast, nodeId)
        if param.document.text:sub(start + 1, finish):match('^0[xXbB]') then
            items[1] = { label = tostring(ast.data[nodeId]) }
        end
        return items
    end
    return items
end

---@param param Feature.Hover.Param
---@param nodeId integer
---@return Feature.Hover.Item[]?
local function globalReceiverItems(param, nodeId)
    local uri, ast, vm = param.uri, param.snapshot, param.vm
    local graph = assert(vm:getGraph(uri))
    if graph.definitions[nodeId] or not ls.vm.sharedGlobalName(graph, ast, nodeId) then
        return nil
    end
    local source, classNode, binding = vm:getClassTypeDeclaration(uri, nodeId)
    if source and classNode and not graph.globalWrites?[nodeId] then
        local classAst = assert(vm.files[source])
        ---@type Feature.Hover.Item[]
        local items = {
            { label = 'global {}: {}' % { ast.data[nodeId], classAst.data[classNode] } },
        }
        pushDeclaredClassView(items, vm, uri, source, classNode, binding and vm:getGlobalClassInitializer(source, binding), true)
        return items
    end
    -- 隐式创建的全局表在赋值左侧也能看到本次写入。
    local fieldNode = findEnclosing(ast, nodeId, fieldKinds)
    local write = fieldNode and graph.globalFieldWritesByNode?[fieldNode]
    if write and not findEnclosing(ast, nodeId, declarationKinds) then
        local value, complete = vm:withEvaluation(function (context)
            return ls.vm.evaluateEnvironmentField(context, uri, nodeId, ast.data[nodeId], write.finish)
        end)
        return { { label = 'global {}: {}' % { ast.data[nodeId], viewType(value, complete) } } }
    end
    return nil
end

---@param param Feature.Hover.Param
---@param nodeId integer
---@return Feature.Hover.Item[]
local function annotationItems(param, nodeId)
    local uri = param.uri
    local ast = param.snapshot
    local vm = param.vm
    local kind = ast.kind[nodeId]
    ---@type Feature.Hover.Item[]
    local items = {}
    if kind == 'cat-entry-name' then
        items[1] = { label = '(enum) ' .. ast.data[nodeId] }
        return items
    end
    if kind == 'cat-see-name' then
        local name = ast.data[nodeId]
        if type(name) == 'string' then
            local declarations, isClass = vm:getTypeDeclarations(uri, name)
            if isClass then
                pushClassView(items, vm, ls.vm.createType(name, declarations))
            else
                local typeName, member = name:match('^(.+)%.([^%.]+)$')
                if typeName and member then
                    local base, complete = ls.vm.evaluateNamedType(vm, uri, typeName)
                    if complete then
                        local value, fieldComplete, status = ls.vm.evaluateTypeField(vm, base, member, uri)
                        if fieldComplete and status == 'found' then
                            items[1] = {
                                label = '(field) {}: {}' % { name, viewType(value, true) },
                            }
                        end
                    end
                end
            end
        end
        return items
    end
    if kind == 'cat-name' then
        local value, complete = ls.vm.evaluateType(vm, uri, nodeId)
        if not complete then
            return items
        end
        pushClassView(items, vm, value)
        pushAliasView(items, value)
        return items
    end
    return items
end

---@param param Feature.Hover.Param
---@param nodeId integer
---@return Feature.Hover.Item[]
local function functionItems(param, nodeId)
    ---@type Feature.Hover.Item[]
    local items = {}
    local value, complete = param.vm:evaluate(param.uri, nodeId)
    if complete then
        pushSignatures(items, value, param, nodeId)
    end
    return items
end

---@param param Feature.Hover.Param
---@param nodeId integer
---@return Feature.Hover.Item[]
local function fieldItems(param, nodeId)
    local uri = param.uri
    local ast = param.snapshot
    local document = param.document
    local vm = param.vm
    local graph = assert(vm:getGraph(uri))
    ---@type Feature.Hover.Item[]
    local items = {}
    local fieldNode = findEnclosing(ast, nodeId, fieldKinds)
    if not fieldNode then
        return items
    end
    do
        local source, classNode, binding = vm:getClassTypeDeclaration(uri, fieldNode)
        if source and classNode then
            local classAst = assert(vm.files[source])
            local name = fieldName(ast, document, nodeId, fieldNode)
            local prefix = fieldPrefix(graph, ast, vm, uri, fieldNode)
            items[1] = { label = '{} {}: {}' % { prefix, name, classAst.data[classNode] } }
            local value = binding and vm:getGlobalClassInitializer(source, binding)
            pushDeclaredClassView(items, vm, uri, source, classNode, value, true)
            return items
        end
        local root, path = ls.vm.fieldPathRoot(ast, fieldNode)
        local write = root and path and findNestedGlobalWrite(ast, graph, nodeId, root, path)
        if root and path and write and fieldPrefix(graph, ast, vm, uri, fieldNode) == 'global' then
            local value, complete = evaluateGlobalFieldPath(vm, uri, root, ast.data[root], path, write.finish)
            value = ls.vm.displayValue(value)
            local name = fieldName(ast, document, nodeId, fieldNode, value)
            items[1] = {
                label = 'global {}: {}' % { name, viewType(value, complete) },
            }
            if complete then
                pushSignatures(items, value, param, fieldNode)
            end
            pushClassView(items, vm, value, true)
            return items
        end
        local value, complete = vm:evaluateFieldWrite(uri, fieldNode)
        local candidate
        if not complete then
            value, complete, candidate = vm:evaluateForNavigation(uri, fieldNode, true)
        end
        value = ls.vm.displayValue(value)
        local name = fieldName(ast, document, nodeId, fieldNode, value)
        items[1] = {
            label = '{} {}: {}' % { fieldPrefix(graph, ast, vm, uri, fieldNode), name, viewType(value, complete) },
        }
        if complete then
            pushSignatures(items, value, param, fieldNode, candidate)
        end
        pushClassView(items, vm, value, true)
        return items
    end
end

---@param param Feature.Hover.Param
---@param nodeId integer
---@return Feature.Hover.Item[]
local function nameItems(param, nodeId)
    local uri = param.uri
    local ast = param.snapshot
    local document = param.document
    local vm = param.vm
    local graph = assert(vm:getGraph(uri))
    local kind = ast.kind[nodeId]
    if kind == 'read' then
        local receiver = globalReceiverItems(param, nodeId)
        if receiver then
            return receiver
        end
    end
    ---@type Feature.Hover.Item[]
    local items = {}
    local value, complete, name
    local declaration
    if kind == 'read' then
        if graph.globalWrites?[nodeId] then
            value, complete = vm:evaluateDeclaration(uri, nodeId)
        else
            value, complete = vm:evaluateForNavigation(uri, nodeId)
        end
        name = tostring(ast.data[nodeId])
        declaration = graph.definitions[nodeId]
    elseif kind == 'vararg-param' then
        value, complete = vm:evaluateDeclaration(uri, nodeId)
        name = '...'
    elseif kind == 'varargs' then
        value, complete = vm:evaluate(uri, nodeId)
        name = '...'
    elseif kind == 'name' or kind == 'param' then
        value, complete = vm:evaluateDeclaration(uri, nodeId)
        name = tostring(ast.data[nodeId])
        if kind == 'name' then
            declaration = nodeId
        end
    elseif kind == 'table-name' then
        value, complete = vm:evaluateTableFieldForNavigation(uri, nodeId)
        name = tostring(ast.data[nodeId])
    else
        return items
    end
    local prefix
    if kind == 'param' or kind == 'vararg-param' then
        prefix = '(parameter)'
    elseif kind == 'varargs' then
        prefix = ''
    elseif kind == 'name' then
        prefix = 'local'
    elseif kind == 'table-name' then
        prefix = '(field)'
    else
        local declaration = graph.definitions[nodeId]
        if not declaration then
            prefix = 'global'
        elseif graph.parameters[declaration] then
            prefix = '(parameter)'
        else
            prefix = 'local'
        end
    end
    if not complete and declaration then
        local preview = vm:getIndexReadPreview(uri, declaration)
        if preview ~= nil then value, complete = preview, true end
    end
    local classNode = graph.classTypes?[declaration or nodeId]
    value = ls.vm.displayValue(value)
    local typeText = viewType(value, complete)
    if kind == 'read' and not graph.globalWrites?[nodeId]
    and complete and type(value) == 'table' and getmetatable(value) == nil
    and not ls.vm.isFunctionSignature(value) then
        local view, viewComplete = vm:viewValue(uri, nodeId, true)
        typeText = viewComplete and view or 'any'
    end
    if classNode and ast.data[classNode] then
        typeText = ast.data[classNode]
    end
    local declaredType = graph.declaredTypes[declaration or nodeId]
    if complete and not classNode and declaredType
    and ast.kind[declaredType] == 'cat-generic' then
        local key, mappedValue = ls.vm.indexTableNodes(ast, declaredType)
        if key and mappedValue then
            local start, finish = guide.getRange(ast, declaredType)
            typeText = document.text:sub(start + 1, finish)
        end
    end
    local label
    if prefix == '' then
        label = '{}: {}' % { name, typeText }
    else
        label = '{} {}: {}' % { prefix, name, typeText }
    end
    items[1] = { label = label }
    if complete then
        pushSignatures(items, value, param, nodeId)
    end
    if classNode then
        local binding = kind == 'name' and 'local'
                     or prefix == 'global' and graph.globalWrites?[nodeId] and 'global'
                     or nil
        pushDeclaredClassView(items, vm, uri, uri, classNode, value, binding == 'global', binding)
    else
        pushClassView(items, vm, value, true)
    end
    return items
end

---@param kinds table<string, true>
---@param collect fun(param: Feature.Hover.Param, nodeId: integer): Feature.Hover.Item[]
local function registerHover(kinds, collect)
    ls.feature.provider.hover(function (param, action)
        local nodeId = param.hoverNode
        if not nodeId or not kinds[param.snapshot.kind[nodeId]] then
            return
        end
        for _, item in ipairs(collect(param, nodeId)) do
            action.push(item)
        end
    end)
end

registerHover({ string = true, integer = true, float = true }, literalItems)
registerHover({ ['cat-name'] = true, ['cat-entry-name'] = true, ['cat-see-name'] = true }, annotationItems)
registerHover({ ['function'] = true }, functionItems)
registerHover({ ['field-name'] = true }, fieldItems)
registerHover({
    read = true,
    name = true,
    param = true,
    ['table-name'] = true,
    ['vararg-param'] = true,
    varargs = true,
}, nameItems)

--- 追加自定义实参或局部初值悬浮。
ls.feature.provider.hover(function (param, action)
    local node, callback = ls.feature.helper.customArgument(
        param.scope, param.uri, param.snapshot, param.sources, param.offset, 'hover'
    )
    if not callback then
        node, callback = ls.feature.helper.customLocalHover(
            param.vm, param.uri, param.snapshot, param.sources, param.offset
        )
    end
    if not node or not callback then
        return
    end
    local text = param.snapshot.data[node]
    if type(text) == 'number' then
        text = tostring(text)
    end
    local source = ls.feature.sourceNode(param.snapshot, param.document.text, node)
    local item = callback(ls.feature.helper.customArgumentContext(param.scope, param.uri, text, nil, source))
    if type(item) == 'string' then
        item = { label = '模块', description = item }
    end
    if item then
        action.push(item)
    end
end)
