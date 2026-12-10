local guide = require 'parser.guide'

---@class Feature.Hover.Item
---@field label string
---@field description? string

---@class Feature.Hover.Param
---@field uri Uri
---@field offset integer
---@field scope Scope
---@field vm VM
---@field snapshot LuaParser.Ast
---@field document Document
---@field sources integer[] # 覆盖位置的快照节点，内层在前
---@field source? integer

---@type Feature.Provider<Feature.Hover.Param>
local providers = ls.feature.helper.providers()

---@type table<string, true>
local hoverKinds = {
    ['read']         = true,
    ['name']         = true,
    ['field-name']   = true,
    ['table-name']   = true,
    ['param']        = true,
    ['vararg-param'] = true,
    ['varargs']      = true,
    ['function']     = true,
    ['cat-name']     = true,
    ['cat-see-name'] = true,
}

---@type table<string, true>
local fieldKinds = {
    ['field']       = true,
    ['method']      = true,
    ['safe-field']  = true,
    ['safe-method'] = true,
}

---@type table<string, true>
local declarationKinds = {
    ['local-function']       = true,
    ['function-declaration'] = true,
    ['global-function']      = true,
}

--- 查找覆盖指定位置的最内层可悬浮节点。
---@param ast LuaParser.Ast
---@param offset integer
---@return integer? nodeId
---@return integer? start
---@return integer? finish
local function findHoverNode(ast, offset)
    local found, foundStart, foundFinish
    for nodeId, kind in ipairs(ast.kind) do
        if hoverKinds[kind] then
            local start, finish = guide.getRange(ast, nodeId)
            if start <= offset and offset <= finish then
                if  not found
                or  finish - start < foundFinish - foundStart
                or  finish - start == foundFinish - foundStart and start > foundStart
                then
                    found, foundStart, foundFinish = nodeId, start, finish
                end
            end
        end
    end
    if found then
        return found, foundStart, foundFinish
    end
    for nodeId, kind in ipairs(ast.kind) do
        if declarationKinds[kind] then
            local start, finish = guide.getRange(ast, nodeId)
            if start <= offset and offset <= finish then
                local target = ast.first[nodeId]
                if target and ast.kind[target] ~= 'function' then
                    local value = ast.next[target]
                    local targetStart = guide.getRange(ast, target)
                    if ast.kind[value] == 'function' and offset < targetStart then
                        return value, start, targetStart - 1
                    end
                end
            end
        end
    end
end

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
        local leftKind, rightKind = type(left), type(right)
        if leftKind ~= rightKind then
            return leftKind == 'number'
        end
        if leftKind == 'number' or leftKind == 'string' then
            return left < right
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
    if abstract and abstract.type == 'table'
    and not abstract.arguments and not abstract.array and not abstract.tuple then
        local entries = {}
        if abstract.indexer then
            entries[#entries+1] = '[{}]: {}' % {
                ls.vm.viewValue(abstract.indexer[1], true),
                ls.vm.viewValue(abstract.indexer[2], true),
            }
        end
        for _, field in ipairs(abstract.indexers or {}) do
            entries[#entries+1] = '[{}]: {}' % {
                ls.vm.viewValue(field.key, true),
                ls.vm.viewValue(field.value, true),
            }
        end
        for _, field in ipairs(abstract.fields or {}) do
            entries[#entries+1] = '{}{}: {}' % {
                field.name,
                field.optional and '?' or '',
                ls.vm.viewValue(field.value, true),
            }
        end
        if #entries >= 2 then
            return '{\n    ' .. table.concat(entries, ',\n    ') .. ',\n}'
        end
    end
    return ls.vm.viewValue(value, true)
end

--- 追加函数签名的展示行。
---@param items Feature.Hover.Item[]
---@param value? VM.Value
---@param param Feature.Hover.Param
---@param target integer
local function pushSignatures(items, value, param, target)
    if ls.vm.isSignature(value) then
        ---@cast value VM.Signature
        items[#items+1] = { label = ls.vm.viewSignature(value, true) }
    elseif ls.vm.isOverloadSet(value) then
        ---@cast value VM.OverloadSet
        local signatures = value.signatures
        local ast = param.snapshot
        for _, source in ipairs(param.sources) do
            if ls.vm.isCall(ast.kind[source]) then
                local callee = ast.first[source]
                local unwrapped = callee
                while ast.kind[unwrapped] == 'paren' do
                    unwrapped = ast.first[unwrapped]
                end
                if unwrapped == target then
                    local selected = param.vm:withEvaluation(function (context)
                        local call, complete = ls.vm.evaluateCallArguments(context, param.uri, ast, callee)
                        if not complete or not call then
                            return nil
                        end
                        local matches = {}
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
                        local result = {}
                        for _, signature in ipairs(signatures) do
                            if matches[signature] then
                                result[#result+1] = signature
                            end
                        end
                        return result
                    end)
                    signatures = selected or signatures
                    break
                end
            end
        end
        for _, signature in ipairs(signatures) do
            items[#items+1] = { label = ls.vm.viewSignature(signature, true) }
        end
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
            for source, declarations in pairs(vm:getClassDeclarations(rootName) or {}) do
                local sourceAst = vm.files[source]
                if sourceAst then
                    for _, declaration in ipairs(declarations) do
                        local group = sourceAst.annotationGroups[declaration]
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

--- 渲染类结构展示行。
---@param name string
---@param views? { name: string, view: string }[]
---@return string
local function formatClassView(name, views)
    if not views or #views == 0 then
        return '(class) ' .. name
    end
    local lines = { '(class) ' .. name .. ' {' }
    for _, field in ipairs(views) do
        lines[#lines+1] = '    {}: {},' % { field.name, field.view }
    end
    lines[#lines+1] = '}'
    return table.concat(lines, '\n')
end

--- 追加类或别名的结构展示行。
---@param items Feature.Hover.Item[]
---@param vm VM
---@param value? VM.Value
local function pushClassView(items, vm, value)
    local abstract = ls.vm.asType(value)
    local classes = abstract?.classes
    if not classes then
        return
    end
    local name = abstract?.type or '?'
    items[#items+1] = { label = formatClassView(name, vm:getClassFieldViews(classes, abstract?.arguments)) }
end

--- 追加注解在局部声明上的类结构，合并初始化表的字面量字段。
---@param items Feature.Hover.Item[]
---@param vm VM
---@param ast LuaParser.Ast
---@param classNode integer
---@param value? VM.Value
---@param includeWrites? boolean
---@param localClassBinding? boolean
local function pushDeclaredClassView(items, vm, ast, classNode, value, includeWrites, localClassBinding)
    local className = ast.data[classNode]
    if not className then
        return
    end
    local declarations = {}
    for source, nodes in pairs(vm:getClassDeclarations(className) or {}) do
        for _, node in ipairs(nodes) do
            declarations[#declarations+1] = { uri = source, node = node, filename = '' }
        end
    end
    if #declarations == 0 then
        return
    end
    local views = vm:getClassFieldViews(declarations, nil, includeWrites, localClassBinding) or {}
    if type(value) == 'table' and getmetatable(value) == nil then
        local existing = {}
        for _, field in ipairs(views) do
            existing[field.name] = true
        end
        local keys = {}
        for key in pairs(value) do
            if type(key) == 'string' and not existing[key] then
                keys[#keys+1] = key
            end
        end
        table.sort(keys)
        for _, key in ipairs(keys) do
            views[#views+1] = { name = key, view = ls.vm.viewValue(value[key], true) }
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

--- 构造指定节点的悬浮条目。
---@param param Feature.Hover.Param
---@param nodeId integer
---@return Feature.Hover.Item[]
local function hoverItems(param, nodeId)
    local uri = param.uri
    local ast = param.snapshot
    local document = param.document
    local vm = param.vm
    local graph = assert(vm:getGraph(uri))
    local kind = ast.kind[nodeId]
    local items = {}
    if kind == 'read' then
        local fieldNode = findEnclosing(ast, nodeId, fieldKinds)
        if fieldNode then
            local receiver = ast.first[fieldNode]
            local nameNode = receiver and ast.next[receiver]
            if receiver and nameNode then
                local globalBase = ast.kind[receiver] == 'read'
                    and not graph.definitions[receiver]
                    and ls.vm.sharedGlobalName(graph, ast, receiver) ~= nil
                if not globalBase then
                    goto CONTINUE_HOVER_ITEMS
                end
                local declaration = findEnclosing(ast, nodeId, declarationKinds)
                if declaration
                and ast.kind[declaration] == 'function-declaration'
                and ast.first[declaration] == fieldNode then
                    local classUri, classNode = vm:getClassTypeDeclaration(uri, receiver)
                    if classUri and classNode then
                        local classAst = assert(vm.files[classUri])
                        items[1] = {
                            label = 'global {}: {}' % { ast.data[receiver], classAst.data[classNode] },
                        }
                        pushDeclaredClassView(items, vm, classAst, classNode, nil, true)
                        return items
                    end
                end
                local value, complete = vm:evaluateFieldWrite(uri, fieldNode)
                if not value and not complete then
                    value, complete = vm:evaluate(uri, fieldNode)
                end
                local receiverStart, receiverFinish = guide.getRange(ast, receiver)
                local receiverName = ast.kind[receiver] == 'read'
                    and ast.data[receiver]
                    or document.text:sub(receiverStart + 1, receiverFinish)
                local name = '{}.{}' % { receiverName, ast.data[nameNode] }
                items[1] = {
                    label = '{} {}: {}' % {
                        fieldPrefix(graph, ast, vm, uri, fieldNode),
                        name,
                        viewType(value, complete),
                    },
                }
                if complete then
                    pushSignatures(items, value, param, fieldNode)
                end
                pushClassView(items, vm, value)
                return items
            end
        end
    end
    ::CONTINUE_HOVER_ITEMS::
    if kind == 'cat-see-name' then
        local name = ast.data[nodeId]
        if type(name) == 'string' then
            local declarations = {}
            for source, nodes in pairs(vm:getClassDeclarations(name) or {}) do
                for _, node in ipairs(nodes) do
                    declarations[#declarations+1] = {
                        uri = source,
                        node = node,
                        filename = source:match('[^/\\]+$') or '',
                    }
                end
            end
            if #declarations > 0 then
                pushClassView(items, vm, ls.vm.createType(name, declarations))
            end
        end
        return items
    end
    if kind == 'cat-name' or kind == 'cat-see-name' then
        local value, complete = ls.vm.evaluateType(vm, uri, nodeId)
        if not complete then
            return items
        end
        pushClassView(items, vm, value)
        pushAliasView(items, value)
        return items
    end
    if kind == 'function' then
        local value, complete = vm:evaluate(uri, nodeId)
        if not complete then
            return items
        end
        pushSignatures(items, value, param, nodeId)
        return items
    end
    if kind == 'field-name' then
        local fieldNode = findEnclosing(ast, nodeId, fieldKinds)
        if not fieldNode then
            return items
        end
        local value, complete = vm:evaluateFieldWrite(uri, fieldNode)
        if not value and not complete then
            value, complete = vm:evaluate(uri, fieldNode)
        end
        local name = fieldName(ast, document, nodeId, fieldNode, value)
        items[1] = {
            label = '{} {}: {}' % { fieldPrefix(graph, ast, vm, uri, fieldNode), name, viewType(value, complete) },
        }
        if complete then
            pushSignatures(items, value, param, fieldNode)
        end
        pushClassView(items, vm, value)
        return items
    end
    local value, complete, name
    local declaration
    if kind == 'read' then
        if graph.globalWrites?[nodeId] then
            value, complete = vm:evaluateDeclaration(uri, nodeId)
        else
            value, complete = vm:evaluate(uri, nodeId)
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
        value, complete = vm:evaluate(uri, ast.first[nodeId])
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
    local classNode = graph.classTypes?[declaration or nodeId]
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
        pushDeclaredClassView(items, vm, ast, classNode, value, nil, kind == 'name')
    else
        pushClassView(items, vm, value)
    end
    return items
end

---查询悬浮内容。
---@async
---@param uri Uri
---@param offset integer # 从零开始的字节偏移
---@return { items: Feature.Hover.Item[], value: string, start: integer, finish: integer }?
function ls.feature.hover(uri, offset)
    local snapshot, document, scope = ls.feature.helper.awaitSnapshot(uri)
    if not snapshot or not document or not scope then
        return nil
    end
    local sources = ls.feature.helper.collectSources(snapshot, offset)
    local node, callback = ls.feature.helper.customArgument(scope, uri, snapshot, sources, offset, 'hover')
    if node and callback then
        local item = callback(ls.feature.helper.customArgumentContext(scope, uri, snapshot.data[node]))
        if item then
            if type(item) == 'string' then
                item = { label = '模块', description = item }
            end
            local start, finish = guide.getRange(snapshot, node)
            return {
                items = { item },
                value = item.description,
                start = start,
                finish = finish,
            }
        end
    end
    ---@type Feature.Hover.Param
    local param = {
        uri = uri,
        offset = offset,
        scope = scope,
        vm = scope.vm,
        snapshot = snapshot,
        document = document,
        sources = sources,
        source = sources[1],
    }
    local items = providers.runner(param)
    if #items == 0 then
        return nil
    end
    local _, start, finish = findHoverNode(snapshot, offset)
    if not start or not finish then
        start, finish = offset, offset
    end
    local markdown = ls.tools.markdown.create()
    for index, item in ipairs(items) do
        if index > 1 then
            markdown:appendText('---')
        end
        markdown:append('lua', item.label)
    end
    return { items = items, value = markdown:string(), start = start, finish = finish }
end

---@param callback fun(param: Feature.Hover.Param, action: Feature.ProviderActions<Feature.Hover.Item>)
---@param priority integer?
---@return fun() disposable
function ls.feature.provider.hover(callback, priority)
    providers.queue:insert(callback, priority)
    return function ()
        providers.queue:remove(callback)
    end
end

--- 内置 VM 值悬浮。
ls.feature.provider.hover(function (param, action)
    local nodeId = findHoverNode(param.snapshot, param.offset)
    if not nodeId then
        return
    end
    local items = hoverItems(param, nodeId)
    for _, item in ipairs(items) do
        action.push(item)
    end
end)
