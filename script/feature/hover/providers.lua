local callArguments = require 'vm.call-arguments'
local guide = require 'parser.guide'
local docs = require 'feature.documentation'
local choices = require 'feature.hover.choices'
local navigation = require 'feature.navigation'
local generic = require 'vm.generic'
local classCall = require 'vm.generic-class-call'
local linkedDescription = require 'feature.hover.linked'
local related = require 'feature.related-slots'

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
                if not foundFinish or nodeFinish < foundFinish then
                    found, foundFinish = id, nodeFinish
                end
            end
        end
    end
    return found
end

---@async
---@param param Feature.Hover.Context
---@param signature VM.Signature
---@param showLiteral boolean
---@return string
local function viewHoverSignature(param, signature, showLiteral)
    signature = ls.vm.signatureForDisplay(param.vm, signature)
    local preview = param.preview
    ---@async
    local function viewUnion(value, render)
        if showLiteral and type(value) ~= 'table' then return docs.overloadLiteral(value) end
        local union = ls.vm.asUnion(value)
        if not union or preview.types < 0 or union.n <= preview.types then return end
        if render then return preview:union(union, render) end
        return preview:compact(union, true)
    end
    local attributes = signature.variadicReadonly or signature.variadicMutable or signature.variadicDeferred
    for _, entry in ipairs(signature.parameters) do
        attributes = attributes or entry.readonly or entry.mutable or entry.deferred
    end
    if attributes then preview.maxLevel = math.max(preview.maxLevel, 2) end
    local viewType = docs.signatureTypeView(param.scope, signature)
    return ls.vm.viewSignature(signature, true, true, viewType, viewUnion, preview.level >= 2)
end

--- 调用处只展示匹配的重载。无法确定实参时保留声明签名。
---@async
---@param param Feature.Hover.Param
---@param callee integer
---@param signatures VM.Signature[]
---@param overload boolean
---@return VM.Signature[]?
local function callSignatures(param, callee, signatures, overload)
    local ast = param.snapshot
    return param.vm:withEvaluation(function (context) ---@async
        local allowUnknown = #signatures == 1 and (next(signatures[1].generics) ~= nil or signatures[1].reader?.infer)
        local call, complete = ls.vm.evaluateCallArguments(context, param.uri, ast, callee, nil, allowUnknown)
        if not complete or not call then
            return nil
        end
        local matches = {}
        if overload then
            for _, arguments in ipairs(call.arguments.alternatives or { call.arguments }) do
                local input = callArguments.branch(call, arguments)
                local candidates = ls.vm.selectCallOverloadSignatures(context, param.uri, ast, callee, signatures, input)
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
                if next(signature.generics) or signature.reader?.infer then
                    local pack, ok = ls.vm.evaluateSignatureCall(context, param.uri, ast, callee, signature, call)
                    if ok then
                        instance = ls.feature.helper.callInstance(pack)
                    end
                end
                result[#result+1] = instance or signature
            end
        end
        return result
    end)
end

---@param param Feature.Hover.Param
---@param target integer
---@return integer?
local function hoveredCallee(param, target)
    local ast = param.snapshot
    for _, source in ipairs(param.sources) do
        if ls.vm.isCall(ast.kind[source]) then
            local callee = ast.first[source]
            local unwrapped = callee
            while ast.kind[unwrapped] == 'paren' do
                unwrapped = ast.first[unwrapped]
            end
            if unwrapped == target then return callee end
        end
    end
end

--- 追加函数签名的展示行。
---@async
---@param items Feature.Hover.Item[]
---@param value? VM.Value
---@param param Feature.Hover.Context
---@param target? integer
---@param candidate? boolean
local function pushSignatures(items, value, param, target, candidate)
    local receiver = ls.vm.asType(value)
    if receiver?.aliases then receiver = ls.vm.asType(ls.vm.expandAliases(value)) end
    local callee
    if target then
        ---@cast param Feature.Hover.Param
        callee = hoveredCallee(param, target)
    end
    if callee then
        ---@cast param Feature.Hover.Param
        value = ls.vm.resolveCallSite(param.vm, param.uri, callee, value)
    else
        value = ls.vm.resolveCallable(param.vm, value)
    end
    local signatures
    local overload = false
    if ls.vm.isOverloadSet(value) then
        overload = true
        signatures = value.signatures
    elseif ls.vm.isSignature(value) then
        signatures = { value }
    else
        return
    end
    local showLiteral = false
    if callee and (overload or next(signatures[1].generics) or signatures[1].reader?.infer) then
        ---@cast param Feature.Hover.Param
        local matched = callSignatures(param, callee, signatures, overload)
        if matched then
            signatures = matched
            showLiteral = overload and #matched == 1
        end
    end
    local seen = {}
    local labels = #signatures > 1 and {} or nil
    local runs = labels and {} or nil
    for _, signature in ipairs(signatures) do
        if signature.constructorView and receiver?.classes and not receiver.prototype
        and not receiver.callSignatures then
            goto continue
        end
        local label = viewHoverSignature(param, signature, showLiteral)
        local description, parameters = docs.signature(param.scope, signature, target ~= nil, runs)
        if labels then
            if labels[label] and (not description or seen[description]) then
                goto continue
            end
            labels[label] = true
        end
        items[#items+1] = {
            label = candidate and ls.feature.helper.unresolvedSignature(label) or label,
            description = not seen[description] and description or nil,
        }
        if description then seen[description] = true end
        if target then choices.signature(items[#items], param, signature, seen, parameters) end
        ::continue::
    end
end

--- 取得字段接收者的前缀；接收者来自共享环境时记为全局。
---@async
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
        return value.name
    end
    if ls.vm.isOverloadSet(value) then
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
    if ast.kind[nodeId] ~= 'field-name' then
        local start, finish = guide.getRange(ast, fieldNode)
        return document.text:sub(start + 1, finish)
    end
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

---@async
---@param vm VM
---@param uri Uri
---@param root integer
---@param name string
---@param path (string|number|boolean)[]
---@param offset integer
---@return VM.Value? value
---@return boolean complete
local function evaluateGlobalFieldPath(vm, uri, root, name, path, offset)
    return vm:withEvaluation(function (context) ---@async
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

--- 追加注解在局部声明上的类结构，合并初始化表的字面量字段。
---@async
---@param items Feature.Hover.Item[]
---@param param Feature.Hover.Context
---@param uri Uri
---@param source Uri
---@param classNode integer
---@param value? VM.Value
---@param includeGlobalWrites? boolean
---@param classBinding? 'local'|'global'
local function pushDeclaredClassView(items, param, uri, source, classNode, value, includeGlobalWrites, classBinding)
    local vm = param.vm
    items[1].description = items[1].description or docs.typeDescription(param.scope, source, classNode)
    if param.preview.fields == 0 then return end
    local className = vm.files[source]?.data[classNode]
    if not className then
        return
    end
    local declarations = vm:getBoundClasses(uri, source, classNode)
    local writes = includeGlobalWrites and 'global-and-methods' or 'methods'
    local views, existing = vm:getHoverClassFields(param.uri, declarations, nil, writes, classBinding)
    if type(value) == 'table' and getmetatable(value) == nil then
        for _, field in ipairs(views) do
            existing[field.name] = true
        end
        for key, member in pairs(value) do
            if type(key) == 'string' and not existing[key] then
                views[#views+1] = { name = key, value = member, singleQuoted = true }
            end
        end
    end
    param.preview:appendClass(items, className, views)
end

---@async
---@param items Feature.Hover.Item[]
---@param param Feature.Hover.Context
---@param uri Uri
---@param source Uri
---@param classNode integer
---@param binding? integer
local function pushGlobalClass(items, param, uri, source, classNode, binding)
    local value = binding and param.vm:getGlobalClassInitializer(source, binding)
    local raw = docs.raw(param.scope, source, classNode)
    if raw then
        items[1].description = docs.description(param.scope, source, classNode, raw)
    end
    pushDeclaredClassView(items, param, uri, source, classNode, value, true)
end

--- 追加别名的展开展示行。
---@async
---@param items Feature.Hover.Item[]
---@param value? VM.Value
---@param preview Feature.Hover.Preview
---@param direct? boolean
---@param title? string
local function pushAliasView(items, value, preview, direct, title)
    local abstract = ls.vm.asType(value)
    local aliases = abstract?.aliases
    if not aliases then
        return
    end
    local expanded, complete = ls.vm.expandAliases(value)
    if not complete or rawequal(expanded, value) then return end
    if not direct then
        preview.maxLevel = math.max(preview.maxLevel, 2)
        if preview.level < 2 then return end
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
        label = (direct and '(alias) {} 展开为 {}' or '(alias) {} = {}') % {
            title or abstract?.type or '?',
            preview:compact(expanded, true, direct and 0 or 1),
        },
    }
end

--- 为选中的语义候选生成与悬浮相同的类型行、签名和类预览。
---@async
---@param scope Scope
---@param uri Uri
---@param info Feature.Completion.Metadata
---@param description? string
---@return string
function ls.feature.helper.completionHover(scope, uri, info, description)
    local value = info.preview
    local preview = require 'feature.hover.preview'.create(scope, uri)
    ---@type Feature.Hover.Context
    local param = { scope = scope, vm = scope.vm, preview = preview, uri = uri }
    ---@type Feature.Hover.Item[]
    local items = { { label = assert(info.symbol) .. ': ' .. preview:view(value, true) } }
    local declaration = info.classDeclaration
    if declaration and declaration.global then
        pushGlobalClass(items, param, uri, declaration.uri, declaration.node, declaration.binding)
    elseif declaration then
        local initial = scope.vm:evaluateDeclaration(uri, assert(declaration.binding))
        pushDeclaredClassView(items, param, uri, uri, declaration.node, initial)
    else
        pushSignatures(items, value, param)
        param.preview:pushClassView(items, param.vm, param.uri, value, true)
    end
    if description then
        for _, item in ipairs(items) do
            if item.description == description then
                description = nil
                break
            end
        end
        items[1].description = items[1].description or description
    end
    return ls.feature.helper.hoverMarkdown(items)
end

---@param param Feature.Hover.Param
---@param node integer
---@param value string
---@param item Feature.Hover.Item
local function previewString(param, node, value, item)
    local config = param.scope.config
    if not config:get(param.configUri, 'Lua.hover.viewString') then return end
    local start, finish = guide.getRange(param.snapshot, node)
    local quote = param.document.text:sub(start + 1, start + 1)
    if quote ~= '"' and quote ~= "'" or finish - start <= #value + 2 then return end
    local limit = config:get(param.configUri, 'Lua.hover.viewStringMax')
    if limit <= 0 then return end
    local text = ls.util.escapeInvalidUtf8(value)
    if #text > limit then
        local boundary = utf8.offset(text, 0, limit + 1)
        text = text:sub(1, boundary - 1) .. '...'
    end
    local markdown = ls.tools.markdown.create()
    markdown:append('text', text)
    item.description = markdown:string()
    item.plaintext = text
end

---@async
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
            local item = items[1]
            previewString(param, nodeId, value, item)
            local note = choices.argument(param, nodeId, value)
            for _, field in ipairs(param.sources) do
                if fieldKinds[ast.kind[field]]
                and ast.next[ast.first[field]] == nodeId then
                    note = related.fieldNote(param, field, value) or note
                    break
                end
            end
            if note then
                item.description = item.description and item.description .. '\n\n' .. note or note
                if item.plaintext then item.plaintext = item.plaintext .. '\n\n' .. note end
            end
        end
        return items
    end
    if kind == 'integer' or kind == 'float' then
        if not param.scope.config:get(param.configUri, 'Lua.hover.viewNumber') then return items end
        local start, finish = guide.getRange(ast, nodeId)
        local raw = param.document.text:sub(start + 1, finish)
        local number = ast.data[nodeId]
        if type(number) == 'number' and raw:find('[^%d%.%-]') then
            items[1] = { label = tostring(math.tointeger(number) or number) }
        end
        return items
    end
    return items
end

---@async
---@param param Feature.Hover.Param
---@param nodeId integer
---@return Feature.Hover.Item[]?
local function globalReceiverItems(param, nodeId)
    local uri, ast, vm = param.uri, param.snapshot, param.vm
    local graph = assert(vm:getNodeGraph(uri, nodeId))
    if graph.definitions[nodeId] or not ls.vm.sharedGlobalName(graph, ast, nodeId) then
        return nil
    end
    local source, classNode, binding = vm:getClassTypeDeclaration(uri, nodeId)
    if source and classNode and (not graph.globalWrites?[nodeId] or binding ~= nodeId) then
        local classAst = assert(vm.files[source])
        ---@type Feature.Hover.Item[]
        local items = {
            { label = 'global {}: {}' % { ast.data[nodeId], classAst.data[classNode] } },
        }
        pushGlobalClass(items, param, uri, source, classNode, binding)
        return items
    end
    -- 隐式创建的全局表在赋值左侧也能看到本次写入。
    local fieldNode = findEnclosing(ast, nodeId, fieldKinds)
    local write = fieldNode and graph.globalFieldWritesByNode?[fieldNode]
    if write and not findEnclosing(ast, nodeId, declarationKinds) then
        local value, complete = vm:withEvaluation(function (context) ---@async
            return ls.vm.evaluateEnvironmentField(context, uri, nodeId, ast.data[nodeId], write.finish)
        end)
        return { { label = 'global {}: {}' % { ast.data[nodeId], param.preview:view(value, complete) } } }
    end
    return nil
end

---@async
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
    if kind == 'cat-see-name' then
        local name = ast.data[nodeId]
        if type(name) == 'string' then
            local declarations, isClass = vm:getTypeDeclarations(uri, name)
            if isClass then
                param.preview:pushClassView(items, param.vm, param.uri, ls.vm.createType(name, declarations))
            else
                local typeName, member = name:match('^(.+)%.([^%.]+)$')
                if typeName and member then
                    local base, complete = ls.vm.evaluateNamedType(vm, uri, typeName)
                    if complete then
                        local value, fieldComplete, status = ls.vm.evaluateTypeField(vm, base, member, uri)
                        if fieldComplete and status == 'found' then
                            items[1] = {
                                label = '(field) {}: {}' % { name, param.preview:view(value, true) },
                            }
                        end
                    end
                end
            end
        end
        return items
    end
    local nameNode = kind == 'cat-alias' and generic.declarationBody(ast, nodeId) or nodeId
    local name = ast.data[nameNode]
    local expression = ls.feature.helper.typeExpression(ast, param.sources, nameNode)
    local declarations, isClass
    local imported = kind == 'cat-import-name' or kind == 'cat-import-as'
    if imported then
        local origin, item = vm:findTypeImportNode(uri, nodeId)
        if not origin or not item then return items end
        declarations, isClass = vm:getImportedDeclarations(uri, origin, ast.data[item], true)
    else
        declarations, isClass = vm:getTypeDeclarations(uri, name, kind == 'cat-alias' or expression ~= nameNode)
    end
    local source, declaration
    if kind == 'cat-name' or imported then
        source, declaration = declarations[1]?.uri, declarations[1]?.node
    else
        source, declaration = uri, nodeId
    end
    if not source or not declaration then return items end
    local target = assert(vm.files[source])
    local document = param.scope.documents[source]
    local text = document?.ast == target and document?.text or nil
    local group, body
    if isClass then
        group = generic.declarationBody(target, declaration)
    else
        group, body = generic.genericAliasBody(target, declaration)
    end
    if kind == 'cat-alias' and (target.kind[body] == 'cat-enum-values' or target.kind[body] == 'cat-enum-keys') then
        items[1] = { label = '(enum) ' .. name }
    else
        if expression ~= nameNode then
            local start, finish = guide.getRange(ast, expression)
            local title = param.document.text:sub(start + 1, finish)
            local value, complete = ls.vm.evaluateType(vm, uri, expression)
            if complete then
                if isClass then
                    param.preview:pushClassView(items, param.vm, param.uri, value, nil, title)
                else
                    pushAliasView(items, value, param.preview, true, title)
                end
            end
        elseif not isClass and not group and not imported then
            local value, complete = ls.vm.evaluateNamedType(vm, uri, name)
            if complete then pushAliasView(items, value, param.preview, true) end
        end
        if not items[1] then
            local title = name
            if text and group and target.kind[group] == 'cat-generics' then
                local start, finish = guide.getRange(target, group)
                title = title .. text:sub(start + 1, finish)
            end
            if isClass then
                param.preview:pushClassView(items, param.vm, param.uri, ls.vm.createType(name, declarations), nil, title)
            else
                if text and body and target.kind[body] ~= 'cat-tail' then
                    local start, finish = guide.getRange(target, body)
                    title = title .. ' = ' .. text:sub(start + 1, finish)
                end
                items[1] = { label = '(alias) ' .. title }
            end
        end
    end
    items[1].description = docs.typeDescription(param.scope, source, declaration)
    if not isClass then choices.value(items[1], param, name, source, declaration) end
    return items
end

---@async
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

---@async
---@param param Feature.Hover.Param
---@param field integer
---@param numeric boolean
---@return string?
local function fieldDescription(param, field, numeric)
    local definitions = param.vm:getFieldDefinitions(param.uri, field, true)
    if not definitions then return nil end
    local source, nodes = next(definitions)
    if not source or #nodes ~= 1 or next(definitions, source) then return nil end
    local ast = param.vm.files[source]
    local key = nodes[1]
    if not ast then return nil end
    if ast.kind[key] == 'cat-entry-name' then
        return docs.fieldDescription(param.scope, source, key)
    end
    if not numeric or not ast.next[key] then return nil end
    return docs.markdown(param.scope, source, key)
end

---@async
---@param param Feature.Hover.Param
---@param nodeId integer
---@return Feature.Hover.Item[]
local function fieldItems(param, nodeId)
    local uri = param.uri
    local ast = param.snapshot
    local document = param.document
    local vm = param.vm
    ---@type Feature.Hover.Item[]
    local items = {}
    local fieldNode
    if ast.kind[nodeId] == 'field-name' then
        fieldNode = findEnclosing(ast, nodeId, fieldKinds)
    else
        for _, node in ipairs(param.sources) do
            if fieldKinds[ast.kind[node]] then
                local key = navigation.numericKey(ast, node)
                if key then
                    local start, finish = guide.getRange(ast, key)
                    if start <= param.offset and param.offset <= finish then fieldNode = node end
                end
                break
            end
        end
    end
    if not fieldNode then
        return items
    end
    local graph = assert(vm:getNodeGraph(uri, fieldNode))
    do
        local source, classNode, binding = vm:getClassTypeDeclaration(uri, fieldNode)
        if source and classNode then
            local classAst = assert(vm.files[source])
            local name = fieldName(ast, document, nodeId, fieldNode)
            local prefix = fieldPrefix(graph, ast, vm, uri, fieldNode)
            items[1] = { label = '{} {}: {}' % { prefix, name, classAst.data[classNode] } }
            local value = binding and vm:getGlobalClassInitializer(source, binding)
            pushDeclaredClassView(items, param, uri, source, classNode, value, true)
            return items
        end
        local root, path = ls.vm.fieldPathRoot(ast, fieldNode)
        local write = root and path and findNestedGlobalWrite(ast, graph, nodeId, root, path)
        if root and path and write and fieldPrefix(graph, ast, vm, uri, fieldNode) == 'global' then
            local value, complete = evaluateGlobalFieldPath(vm, uri, root, ast.data[root], path, write.finish)
            value = ls.vm.displayValue(value)
            local name = fieldName(ast, document, nodeId, fieldNode, value)
            items[1] = {
                label = 'global {}: {}' % { name, param.preview:view(value, complete) },
            }
            if complete then
                pushSignatures(items, value, param, fieldNode)
                choices.value(items[1], param, name, uri, nil, value)
            end
            param.preview:pushClassView(items, param.vm, param.uri, value, true)
            if complete then pushAliasView(items, value, param.preview) end
            return items
        end
        local value, complete = vm:evaluateFieldWrite(uri, fieldNode)
        local candidate
        if not complete then
            value, complete, candidate = vm:evaluateForNavigation(uri, fieldNode, true)
        end
        if not complete and ast.kind[nodeId] ~= 'field-name' then return items end
        value = ls.vm.displayValue(value)
        local name = fieldName(ast, document, nodeId, fieldNode, value)
        local typeText = param.preview:viewRead(vm, uri, fieldNode, value, complete)
        items[1] = {
            label = '{} {}: {}' % { fieldPrefix(graph, ast, vm, uri, fieldNode), name, typeText },
        }
        items[1].description = fieldDescription(param, fieldNode, ast.kind[nodeId] ~= 'field-name')
        if complete and ls.vm.asUnion(value) and ast.kind[nodeId] == 'field-name' then
            local note = related.fieldNote(param, fieldNode, ast.data[nodeId])
            local old = items[1].description
            if note then items[1].description = old and note .. '\n\n' .. old or note end
        end
        if complete then
            pushSignatures(items, value, param, fieldNode, candidate)
            choices.value(items[1], param, name, uri, nil, value)
        end
        param.preview:pushClassView(items, param.vm, param.uri, value, true)
        if complete then pushAliasView(items, value, param.preview) end
        return items
    end
end

---@async
---@param param Feature.Hover.Param
---@param nodeId integer
---@return Feature.Hover.Item[]
local function nameItems(param, nodeId)
    local uri = param.uri
    local ast = param.snapshot
    local document = param.document
    local vm = param.vm
    local graph = assert(vm:getNodeGraph(uri, nodeId))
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
    local declaration, description
    local localWrite = graph.localWriteTargets[nodeId]
    if kind == 'read' then
        if graph.globalWrites?[nodeId] or localWrite then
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
        local member = ls.feature.helper.constructorMember(param, nodeId)
        if member then
            description = docs.fieldDescription(param.scope, member.uri, member.node)
            if ast.kind[ast.first[nodeId]] == 'table' then
                local nonNil, present, _, ready = ls.vm.splitNil(member.value)
                local declared = ready and present and ls.vm.asType(nonNil)
                if declared and (declared.classes or declared.array) then value, complete = declared, true end
            end
        end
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
        prefix = graph.environments[nodeId] ~= nil and 'global' or 'local'
    elseif kind == 'table-name' then
        prefix = '(field)'
    elseif ast.environment and graph.environmentBindings[nodeId] == ast.environment then
        prefix = '(field)'
        name = '_ENV.' .. name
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
    if not complete and declaration and not localWrite then
        local preview = vm:getIndexReadPreview(uri, declaration)
        if preview ~= nil then value, complete = preview, true end
    end
    local classSource = uri
    local classNode = not localWrite and graph.classTypes?[declaration or nodeId]
    if not classNode and complete and not localWrite and (kind == 'name' or kind == 'read') then
        local source, owner = classCall.owner(vm, value)
        if source and owner then classSource, classNode = source, owner end
    end
    if kind == 'name' and graph.arrayPlans?[nodeId] then
        value = vm:withEvaluation(ls.vm.arrayAtRead, uri, graph, nodeId) or value
    elseif kind == 'name' and complete and not classNode
    and type(value) == 'table' and vm.tableSources[value] and not next(value) then
        value = vm:withEvaluation(ls.vm.instanceIndex, uri, nodeId, value) or value
    end
    value = ls.vm.displayValue(value)
    local className = classNode and vm.files[classSource]?.data[classNode]
    if className and complete and graph.implicitMethodReads[nodeId] then
        local instance = ls.vm.asType(value)
        if instance?.classes and instance.type ~= className then
            classNode, className = nil, nil
        end
    end
    local typeText
    if className then
        typeText = className
    elseif kind == 'read' and not graph.globalWrites?[nodeId] and not localWrite
        or kind == 'name' and (not complete or type(value) == 'table' and vm.tableSources[value]?.returns) then
        typeText = param.preview:viewRead(vm, uri, nodeId, value, complete)
    else
        typeText = param.preview:view(value, complete)
    end
    local declaredType = graph.declaredTypes[declaration or nodeId]
    if complete and not localWrite and not classNode and declaredType
    and ast.kind[declaredType] == 'cat-generic' then
        local key, mappedValue = ls.vm.indexTableNodes(ast, declaredType, vm, uri)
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
    local binding = declaration or nodeId
    local rest = graph.varargParameters[binding] or graph.namedVarargParameters[binding] or graph.varargs[nodeId]
    local annotation = graph.signatures[graph.parameters[binding]?.functionNode or rest]
    if annotation then
        description = docs.parameterHover(param.scope, uri, annotation, rest and '...' or name)
    end
    items[1] = { label = label, description = description }
    local read = graph.flowReads[nodeId]
    if read and (read.implies or read.impliedBy or read.tagTest or read.callComparisons) then
        local reason = linkedDescription(param, read, name)
        if reason then
            items[1].description = description and description .. '\n\n' .. reason or reason
        end
    end
    if complete then
        pushSignatures(items, value, param, nodeId)
        local source = declaredType or graph.parameters[binding]?.typeNode or graph.varargTypeSources[rest]
        local generics = annotation and ls.vm.collectSignatureGenerics(ast, annotation)
        choices.value(items[1], param, name, uri, source, value, generics)
        if not localWrite and ls.vm.asUnion(value) then
            local relation = related.describe(vm, uri, nodeId)
            local old = items[1].description
            if relation then items[1].description = old and old .. '\n\n' .. relation or relation end
        end
    end
    if classNode then
        local binding = prefix == 'local' and 'local'
                     or prefix == 'global' and (kind == 'name' or graph.globalWrites?[nodeId]) and 'global'
                     or nil
        pushDeclaredClassView(items, param, uri, classSource, classNode, value, binding == 'global', binding)
    else
        param.preview:pushClassView(items, param.vm, param.uri, value, true)
        if complete then pushAliasView(items, value, param.preview) end
    end
    return items
end

---@param kinds table<string, true>
---@param collect async fun(param: Feature.Hover.Param, nodeId: integer): Feature.Hover.Item[]
local function registerHover(kinds, collect)
    ls.feature.provider.hover(function (param, action) ---@async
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
registerHover({ class = true, ['cat-name'] = true, ['cat-alias'] = true, ['cat-see-name'] = true, ['cat-import-name'] = true, ['cat-import-as'] = true }, annotationItems)
registerHover({ ['function'] = true }, functionItems)
registerHover({ ['field-name'] = true, integer = true, float = true }, fieldItems)
registerHover({
    read = true,
    name = true,
    param = true,
    ['table-name'] = true,
    ['vararg-param'] = true,
    varargs = true,
}, nameItems)

--- 追加自定义实参或局部初值悬浮。
ls.feature.provider.hover(function (param, action) ---@async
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
    ---@type string|Feature.Hover.Item?
    local item = callback(ls.feature.helper.customArgumentContext(param.scope, param.uri, text, nil, source))
    if type(item) == 'string' then
        action.push({ label = '模块', description = item })
    elseif item then
        action.push(item)
    end
end)
