local guide = require 'parser.guide'
local lexer = require 'parser.lexer'.new()
local assignment = require 'feature.diagnostic.assignment'
local info = require 'feature.diagnostic.signature-info'
local canInitialize = require 'vm.member-access'
local classField = require 'vm.class-field'

---@class Feature.Helper
ls.feature.helper = {}

--- 从调用结果取得用于展示的实例，多组实参须来自同一声明且完整签名一致。
---@async
---@param pack? VM.ValuePack
---@return VM.Signature?
function ls.feature.helper.callInstance(pack)
    if not pack or pack.signature then return pack?.signature end
    local alternatives = pack.alternatives
    if not alternatives then return nil end
    local first = alternatives[1]?.signature
    if not first then return nil end
    local label
    for index = 2, #alternatives do
        local other = alternatives[index].signature
        if not other or first.uri ~= other.uri or first.node ~= other.node then return nil end
        if first ~= other then
            label = label or ls.vm.viewSignature(first, true, true, nil, nil, true)
            if ls.vm.viewSignature(other, true, true, nil, nil, true) ~= label then return nil end
        end
    end
    return first
end

--- 在签名首行末尾标明当前调用目标尚未解析。
---@param label string
---@return string
function ls.feature.helper.unresolvedSignature(label)
    local first = label:find('\n', 1, true)
    if not first then
        return label .. ' -- unresolved'
    end
    return label:sub(1, first - 1) .. ' -- unresolved' .. label:sub(first)
end

--- 读取功能设置及其配置位置，工作区之外的内置文档沿用所属工作区的设置。
---@param scope Scope
---@param uri Uri
---@param key string
---@return any value
---@return Uri configUri
function ls.feature.helper.setting(scope, uri, key)
    local value = scope.config:get(uri, key)
    if value == nil and scope:findRoot(uri)?.kind == 'builtin' then
        uri = scope.uri
        value = scope.config:get(uri, key)
    end
    return value, uri
end

--- 读取功能开关及其配置位置，工作区之外的内置文档沿用所属工作区的设置。
---@param scope Scope
---@param uri Uri
---@param key string
---@return boolean enabled
---@return Uri configUri
function ls.feature.helper.enabled(scope, uri, key)
    local value, configUri = ls.feature.helper.setting(scope, uri, key)
    return value == true, configUri
end

--- 取得文档当前版本的解析快照与作用域，版本不一致时返回 nil。
---@async
---@param uri Uri
---@return LuaParser.Ast? snapshot
---@return Document? document
---@return Scope? scope
function ls.feature.helper.awaitSnapshot(uri)
    local document, scope = ls.scope.findDocument(uri)
    if not document or not scope then
        return nil
    end
    local version = document.version
    local snapshot = scope:awaitSnapshot(uri)
    if not snapshot or snapshot ~= document.ast or version ~= document.version then
        return nil
    end
    return snapshot, document, scope
end

--- 取得类型名称所属的泛型应用，裸引用返回名称本身。
---@param ast LuaParser.Ast
---@param sources integer[]
---@param name integer
---@return integer
function ls.feature.helper.typeExpression(ast, sources, name)
    for _, node in ipairs(sources) do
        if ast.kind[node] == 'cat-generic' and ast.first[node] == name then
            return node
        end
    end
    return name
end

--- 收集覆盖指定位置的全部快照节点，内层在前。
---@param ast LuaParser.Ast
---@param offset integer
---@return integer[]
function ls.feature.helper.collectSources(ast, offset)
    local sources = {}
    for nodeId in ipairs(ast.kind) do
        local start, finish = guide.getRange(ast, nodeId)
        if start <= offset and offset <= finish then
            sources[#sources+1] = nodeId
        end
    end
    table.sort(sources, function (left, right)
        local leftStart, leftFinish = guide.getRange(ast, left)
        local rightStart, rightFinish = guide.getRange(ast, right)
        local leftSize = leftFinish - leftStart
        local rightSize = rightFinish - rightStart
        if leftSize == rightSize then
            return leftStart > rightStart
        end
        return leftSize < rightSize
    end)
    return sources
end

--- 按静态字段或顺序项位置查找子表在外层构造器中的键。
---@param ast LuaParser.Ast
---@param parent integer
---@param current integer
---@return string|number|boolean|nil
function ls.feature.helper.constructorKey(ast, parent, current)
    local sequence = 0
    local field = ast.first[parent]
    while field do
        if ast.kind[field] == 'table-item' then sequence = sequence + 1 end
        local key, value = ls.vm.constructorField(ast, field, sequence)
        if value == current then return key end
        field = ast.next[field]
    end
    return nil
end

---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param sources integer[]
---@param tableNode integer
---@param direct? boolean
---@return VM.CallbackContext?
local function constructorContext(vm, uri, ast, sources, tableNode, direct)
    local current = tableNode
    local path = {}
    local tables = { tableNode }
    for i, source in ipairs(sources) do
        local kind = ast.kind[source]
        if kind == 'paren' and ast.first[source] == current then
            current = source
        elseif ast.tableFieldAnnotations[source] then
            local annotation, value = ls.vm.tableFieldDeclaration(ast, source)
            if annotation and value == current then
                return { source = 'type', node = annotation, path = path, tables = tables }
            end
        elseif kind == 'table' and source ~= current then
            local key = ls.feature.helper.constructorKey(ast, source, current)
            if key == nil then return nil end
            table.insert(path, 1, key)
            table.insert(tables, 1, source)
            current = source
        elseif kind == 'local' or kind == 'assign' or kind == 'global' then
            local targets, values = assignment.split(ast, source)
            for index, value in ipairs(values) do
                if value ~= current then goto continue end
                local target = targets[index]
                if not target then return nil end
                local graph = vm:getBindings(uri)
                local annotation = graph?.declaredTypes[target]
                                or graph?.fieldWritesByNode[target]?.declaredType
                                or graph?.declaredTypes[graph?.definitions[target]]
                if annotation then
                    return { source = 'type', node = annotation, path = path, tables = tables }
                elseif ast.kind[target] == 'field' or ast.kind[target] == 'index' then
                    return { source = 'field', node = target, path = path, tables = tables }
                end
                ::continue::
            end
            return nil
        elseif ls.vm.isCall(kind) then
            if #path == 0 and not direct then return nil end
            local index = ls.vm.constructorArgumentIndex(ast, source, current)
            if index then return { source = 'argument', node = source, position = index, path = path, tables = tables } end
            return nil
        elseif kind == 'return' then
            local value, index = ast.first[source], 1
            while value and value ~= current do
                value, index = ast.next[value], index + 1
            end
            if not value then return nil end
            for j = i + 1, #sources do
                local owner = sources[j]
                if ast.kind[owner] == 'function' then
                    return { source = 'return', node = owner, position = index, path = path, tables = tables }
                end
            end
            return nil
        elseif kind == 'function' then
            return nil
        end
    end
    return nil
end

--- 沿静态字段和数组位置查询表构造式的赋值、实参或返回声明。
---@async
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param sources integer[]
---@param tableNode integer
---@return VM.Value? value
---@return boolean complete
function ls.feature.helper.getTableAssignmentType(vm, uri, ast, sources, tableNode)
    local site = constructorContext(vm, uri, ast, sources, tableNode)
    if not site then return nil, false end
    local expected = ls.vm.expectedConstructorType(vm, uri, ast, site)
    return expected, expected ~= nil
end

--- 查询表构造式中可见且有唯一声明的具名字段。
---@async
---@param param Feature.Hover.Param
---@param node integer
---@return { value: VM.Value?, uri: Uri, node: integer }?
function ls.feature.helper.constructorMember(param, node)
    local vm, ast, uri = param.vm, param.snapshot, param.uri
    if ast.tableFieldAnnotations[node] then return nil end
    for _, source in ipairs(param.sources) do
        if ast.kind[source] == 'table' then
            local site = constructorContext(vm, uri, ast, param.sources, source, true)
            if not site then return nil end
            local expected = ls.vm.expectedConstructorType(vm, uri, ast, site)
            local value, ready = ls.vm.expandAliases(expected)
            local owner = ready and ls.vm.asType(value)
            local name = ast.data[node]
            if not owner or not owner.classes then return nil end
            if not canInitialize(vm, uri, source, owner, name) then return nil end
            local field = classField.record(vm, owner.classes, name, owner.arguments, nil, 'declarations', true, owner.prototype)
            if not field or field.ambiguous or field.accessor or field.readonly then return nil end
            local definitions = ls.vm.fieldSources(field)
            if not definitions then return nil end
            local from, keys = next(definitions)
            if not from or not keys or #keys ~= 1 or next(definitions, from) then return nil end
            local key = keys[1]
            local declaration = vm.files[from]
            if declaration and declaration.kind[key] == 'cat-entry-name' and declaration.data[key] == name then
                return { value = field.value, uri = from, node = key }
            end
            return nil
        end
    end
end

---@alias Feature.CustomModule { uri: Uri, path: string, searcher: string, name?: string, documentation?: table }
---@class Feature.CustomContext
---@field uri? Uri
---@field node? Feature.SourceNode # 当前实参的源码节点
---@field text string
---@field prefix? string
---@field findModules fun(name: string): Feature.CustomModule[]
---@field completeModules fun(prefix: string): Feature.CustomModule[]
---@field findFiles fun(path: string): Feature.CustomModule[]
---@field completeFiles fun(prefix: string): Feature.CustomModule[]
---@alias Feature.CustomCallback async fun(context: Feature.CustomContext): any
---@class Feature.CustomAlias
---@field definition? Feature.CustomCallback
---@field hover? Feature.CustomCallback
---@field completion? Feature.CustomCallback
local CustomAlias = {}
CustomAlias.__index = CustomAlias

---@param callback Feature.CustomCallback
---@return Feature.CustomAlias
function CustomAlias:onDefinition(callback)
    self.definition = callback
    return self
end

---@param callback Feature.CustomCallback
---@return Feature.CustomAlias
function CustomAlias:onHover(callback)
    self.hover = callback
    return self
end

---@param callback Feature.CustomCallback
---@return Feature.CustomAlias
function CustomAlias:onCompletion(callback)
    self.completion = callback
    return self
end

---@type table<LuaParser.Ast, table<integer, Feature.CustomAlias>>
local customAliases = setmetatable({}, { __mode = 'k' })

--- 为指定快照中的别名声明注册可信宿主回调。
---@param ast LuaParser.Ast
---@param declaration integer
---@return Feature.CustomAlias
function ls.feature.helper.customAlias(ast, declaration)
    assert(ast.kind[declaration] == 'cat-alias')
    local entries = customAliases[ast] or {}
    customAliases[ast] = entries
    local entry = entries[declaration] or setmetatable({}, CustomAlias)
    entries[declaration] = entry
    return entry
end

---@param body string
---@param event 'hover'|'completion'
---@return Feature.CustomCallback?
---@param vm VM
---@param declaration VM.TypeDeclaration
local function customEditor(body, event, vm, declaration)
    ---@async
    ---@param context Feature.CustomContext
    ---@return table?
    local function provide(context)
        if event == 'hover' then
            local ok, result = require 'metaprogram.runtime'.alias(vm, declaration.uri, declaration.node, event, body, context.uri or declaration.uri, {
                node = context.node,
                text = context.text,
                findModules = context.findModules,
                findFiles = context.findFiles,
            })
            if ok and type(result) == 'table' and type(result.label) == 'string' then
                return require 'metaprogram.markup'.hover(result.label, result.description)
            end
            return nil
        end
        local kind = {}
        for name, id in pairs(ls.spec.CompletionItemKind) do
            kind[name] = id
        end
        local ok, result = require 'metaprogram.runtime'.alias(vm, declaration.uri, declaration.node, event, body, context.uri or declaration.uri, {
            node = context.node,
            text = context.text,
            prefix = context.prefix,
            completeModules = context.completeModules,
            completeFiles = context.completeFiles,
            kind = kind,
        })
        if not ok or type(result) ~= 'table' then
            return nil
        end
        local items = {}
        local count, length = 0, #result
        for index, item in pairs(result) do
            if  math.type(index) ~= 'integer' or index < 1 or index > length
            or  type(item) ~= 'table' or type(item.label) ~= 'string'
            or (item.kind ~= nil and math.type(item.kind) ~= 'integer')
            or (item.detail ~= nil and type(item.detail) ~= 'string') then
                return nil
            end
            local documentation = item.documentation
            if documentation ~= nil then
                if type(documentation) == 'table' and documentation.kind == 'markdown' then
                    documentation = documentation.value
                end
                local markup = require 'metaprogram.markup'
                local value = markup.render(documentation)
                if not value then return nil end
                documentation = { kind = 'markdown', value = value }
            end
            items[index] = { label = item.label, kind = item.kind, detail = item.detail, documentation = documentation }
            count = count + 1
        end
        if count == length and length > 0 then
            return items
        end
    end
    return provide
end

---@param body string
---@return Feature.CustomCallback?
---@param vm VM
---@param declaration VM.TypeDeclaration
local function customDefinition(body, vm, declaration)
    ---@async
    ---@param context Feature.CustomContext
    ---@return table?
    local function provide(context)
        local modules, locations = {}, {}
        local function handles(matches)
            local candidates = {}
            for i, match in ipairs(matches) do
                local candidate = {}
                modules[candidate] = match.uri
                candidates[i] = candidate
            end
            return {
                map = function (_, callback)
                    local mapped = {}
                    for i, candidate in ipairs(candidates) do
                        mapped[i] = assert(callback(candidate))
                    end
                    return mapped
                end,
            }
        end
        local ok, result = require 'metaprogram.runtime'.alias(vm, declaration.uri, declaration.node, 'definition', body, context.uri or declaration.uri, {
            node = context.node,
            text = context.text,
            findModules = function (name) return handles(context.findModules(name)) end,
            findFiles = function (name) return handles(context.findFiles(name)) end,
            definition = function (candidate)
                local location = {}
                locations[location] = { uri = assert(modules[candidate]), range = { 0, 0 } }
                return location
            end,
        })
        if not ok or type(result) ~= 'table' then
            return nil
        end
        local targets = {}
        local count, length = 0, #result
        for index, handle in pairs(result) do
            local target = locations[handle]
            if not target or math.type(index) ~= 'integer' or index < 1 or index > length then
                return nil
            end
            targets[index] = target
            count = count + 1
        end
        if count == length then
            return targets
        end
    end
    return provide
end

---@async
---@param vm VM
---@param value? VM.Value
---@param event 'definition'|'hover'|'completion'
---@return Feature.CustomCallback?
---@return Uri? aliasUri
---@return integer? aliasNode
---@param seen? table<string, boolean>
local function aliasCallback(vm, value, event, seen)
    local alias = ls.vm.asType(value)
    for _, declaration in ipairs(alias?.aliases or {}) do
        local ast = vm:getCurrentSnapshot(declaration.uri)
        if ast then
            local body = ast.customSections[declaration.node]?[event]
            if body then
                if vm.enableCustomAliases or vm.trustedCustomSnapshots[ast] then
                    if event == 'definition' then
                        return customDefinition(body, vm, declaration), declaration.uri, declaration.node
                    end
                    return customEditor(body, event == 'hover' and 'hover' or 'completion', vm, declaration),
                           declaration.uri, declaration.node
                end
                return nil
            end
            local callback = customAliases[ast]?[declaration.node]?[event]
            if callback then
                return callback, declaration.uri, declaration.node
            end
        end
    end
    if not alias?.aliases then return end
    seen = seen or {}
    for _, declaration in ipairs(alias.aliases) do
        local key = declaration.uri .. '#' .. declaration.node
        if not seen[key] then
            seen[key] = true
            local base = ls.vm.aliasBase(vm, declaration, alias)
            if base then
                local callback, uri, node = aliasCallback(vm, base, event, seen)
                if callback then return callback, uri, node end
            end
        end
    end
end

---@async
---@param vm VM
---@param signature VM.Signature
---@param index integer
---@param event 'definition'|'hover'|'completion'
---@return Feature.CustomCallback?
---@return Uri? aliasUri
---@return integer? aliasNode
local function argumentCallback(vm, signature, index, event)
    local value = ls.vm.argumentDeclarationType(vm, signature, index)
    return aliasCallback(vm, value, event)
end

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param callee integer
---@param index integer
---@return Feature.CustomCallback?
local function globalArgumentHover(context, uri, ast, callee, index)
    local vm = context.vm
    local graph = vm:getNodeGraph(uri, callee)
    local name = graph and ls.vm.sharedGlobalName(graph, ast, callee)
    if not name then
        return nil
    end
    local environment, complete = ls.vm.evaluateReadEnvironment(context, uri, callee)
    if not complete or environment ~= vm.environment then
        return nil
    end
    local offset = guide.getRange(ast, callee)
    local callback, aliasUri, aliasNode
    for _, signature in ipairs(vm:getGlobalCompletionSignatures(uri, offset, name)) do
        local candidate, source, node = argumentCallback(vm, signature, index, 'hover')
        if candidate then
            if callback and (aliasUri ~= source or aliasNode ~= node) then
                return nil
            end
            callback, aliasUri, aliasNode = candidate, source, node
        end
    end
    return callback
end

---@param ast LuaParser.Ast
---@param sources integer[]
---@param offset integer
---@param kinds table<string, true>
---@param includeStart? boolean
---@return integer?
local function sourceAt(ast, sources, offset, kinds, includeStart)
    for _, source in ipairs(sources) do
        if kinds[ast.kind[source]] then
            local start, finish = guide.getRange(ast, source)
            if (start < offset or includeStart and start == offset) and offset <= finish then
                return source
            end
        end
    end
end

---@param ast LuaParser.Ast
---@param sources integer[]
---@param offset integer
---@return integer?
local function stringSource(ast, sources, offset)
    return sourceAt(ast, sources, offset, { string = true })
end

---@param ast LuaParser.Ast
---@param node? integer
---@return integer?
local function unwrapParens(ast, node)
    while ast.kind[node] == 'paren' do
        node = ast.first[node]
    end
    return node
end

--- 获取光标处字符串实参对应的可信别名回调。
---@async
---@param scope Scope
---@param uri Uri
---@param ast LuaParser.Ast
---@param sources integer[]
---@param offset integer
---@param event 'definition'|'hover'|'completion'
---@return integer? node
---@return Feature.CustomCallback? callback
function ls.feature.helper.customArgument(scope, uri, ast, sources, offset, event)
    local node = stringSource(ast, sources, offset)
    if not node then
        return nil
    end
    for _, call in ipairs(sources) do
        if ls.vm.isCall(ast.kind[call]) then
            local callee = ast.first[call]
            if not callee then return nil end
            local kind = ast.kind[callee]
            local method = kind == 'method' or kind == 'safe-method'
            local index = 1
            local argument = ast.next[callee]
            while argument do
                if unwrapParens(ast, argument) == node then
                    return scope.vm:withEvaluation(function (context) ---@async
                        local value, complete = ls.vm.evaluateNode(context, uri, callee)
                        if not complete then
                            return nil
                        end

                        local callable = ls.vm.resolveCallSite(scope.vm, uri, callee, value)
                        value = ls.vm.callSiteParameters(scope.vm, uri, ast, callee, callable)
                        if ls.vm.isSignature(value) then
                            local position = index + info.parameterOffset(scope.vm, value, method)
                            local callback = argumentCallback(scope.vm, value, position, event)
                            if callback then
                                return node, callback
                            end
                        elseif ls.vm.isOverloadSet(value) then
                            local args = ls.vm.evaluateCallArguments(context, uri, ast, callee)
                            local signatures = args and ls.vm.selectCallOverloadSignatures(
                                context, uri, ast, callee, value.signatures, args
                            )
                                            or value.signatures
                            for _, signature in ipairs(signatures) do
                                local position = index + info.parameterOffset(scope.vm, signature, method)
                                local callback = argumentCallback(scope.vm, signature, position, event)
                                if callback then
                                    return node, callback
                                end
                            end
                        else
                            return nil
                        end
                        if event == 'hover' and callee then
                            local callback = globalArgumentHover(context, uri, ast, callee, index)
                            return callback and node or nil, callback
                        end
                        return nil
                    end)
                end
                index = index + 1
                argument = ast.next[argument]
            end
        end
    end
end

--- 获取局部变量名或字面量初值的显式类型注解所绑定的悬浮回调。
---@async
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param sources integer[]
---@param offset integer
---@return integer? node
---@return Feature.CustomCallback? callback
function ls.feature.helper.customLocalHover(vm, uri, ast, sources, offset)
    local node = sourceAt(ast, sources, offset, {
        string = true,
        integer = true,
        float = true,
        name = true,
    }, true)
    if not node then
        return nil
    end
    local graph = assert(vm:getBindings(uri))
    for _, source in ipairs(sources) do
        if ast.kind[source] == 'local' then
            local name = ast.first[source]
            while ast.kind[name] == 'name' do
                if name == node or unwrapParens(ast, graph.declaredInitializers[name]) == node then
                    local declared = graph.declaredTypes[name]
                    if not declared then
                        return nil
                    end
                    local value = ls.vm.evaluateType(vm, uri, declared)
                    return node, aliasCallback(vm, value, 'hover')
                end
                name = ast.next[name]
            end
        end
    end
    for _, source in ipairs(sources) do
        if ast.kind[source] == 'assign' then
            local value = ast.first[source]
            for _ = 1, ast.data[source] do
                value = ast.next[value]
            end
            local valueIndex = 0
            while value do
                valueIndex = valueIndex + 1
                if unwrapParens(ast, value) == node then
                    local target = ast.first[source]
                    for _ = 2, valueIndex do
                        target = ast.next[target]
                    end
                    if ast.kind[target] == 'read' then
                        local binding = graph.definitions[target]
                        local declared = binding and graph.declaredTypes[binding]
                        if declared then
                            local valueType = ls.vm.evaluateType(vm, uri, declared)
                            return node, aliasCallback(vm, valueType, 'hover')
                        end
                    end
                    return nil
                end
                value = ast.next[value]
            end
        end
    end
end

--- 获取局部变量读点的确定字符串值及其声明类型绑定的自定义定义回调。
---@async
---@param vm VM
---@param uri Uri
---@param node integer
---@return string? text
---@return Feature.CustomCallback? callback
---@return Uri? aliasUri
---@return integer? aliasNode
function ls.feature.helper.customLocalDefinition(vm, uri, node)
    local graph = vm:getNodeGraph(uri, node)
    local binding = graph?.definitions[node]
    local declared = binding and graph?.declaredTypes[binding]
    if not graph or not binding or not declared then
        return nil
    end
    local declaredType = ls.vm.evaluateType(vm, uri, declared)
    local callback, aliasUri, aliasNode = aliasCallback(vm, declaredType, 'definition')
    if not callback then
        return nil
    end
    local sources = graph.valueReads[node]
    if sources == nil and not graph.reassignedLocals[binding] and not graph.capturedWrites[binding] then
        ---@type integer[]
        local initialSources = { binding }
        sources = initialSources
    end
    if type(sources) ~= 'table' then
        return nil, callback, aliasUri, aliasNode
    end
    local readSources = sources
    local text = vm:withEvaluation(function (context) ---@async
        local known
        for _, source in ipairs(readSources) do
            local value, complete = ls.vm.evaluateLocalSource(context, uri, graph, source)
            if not complete or type(value) ~= 'string' or known ~= nil and known ~= value then
                return nil
            end
            known = value
        end
        return known
    end)
    return text, callback, aliasUri, aliasNode
end

--- 构造别名回调所需的文本和只读模块查询。
---@param scope Scope
---@param uri Uri
---@param text string
---@param prefix? string
---@param node? Feature.SourceNode
---@return Feature.CustomContext
function ls.feature.helper.customArgumentContext(scope, uri, text, prefix, node)
    local function describe(matches)
        for _, match in ipairs(matches) do
            match.documentation = require 'metaprogram.markup'.module(match)
        end
        return matches
    end
    return {
        uri = uri,
        node = node,
        text = text,
        prefix = prefix,
        findFiles = function (path) return describe(scope:findFilesByPath(path)) end,
        completeFiles = function (partial) return describe(scope:completeFilePath(partial)) end,
        findModules = function (name)
            local uris, searchers = scope:searchFiles(name, uri)
            local results = {}
            for i, target in ipairs(uris) do
                results[i] = { uri = target, path = scope:getRelativePath(target) or target, searcher = searchers[i] }
                results[i].documentation = require 'metaprogram.markup'.module(results[i])
            end
            return results
        end,
        completeModules = function (partial)
            local results = {}
            for i, match in ipairs(scope:searchFilesByPartial(partial, uri)) do
                results[i] = {
                    uri = match.uri, path = scope:getRelativePath(match.uri) or match.uri,
                    searcher = match.searcher, name = match.name,
                }
                results[i].documentation = require 'metaprogram.markup'.module(results[i])
            end
            return results
        end,
    }
end

--- 取得字符串内容边界及光标前解码后的模块名前缀。
---@param ast LuaParser.Ast
---@param node integer
---@param text string
---@param offset integer
---@return integer? start
---@return integer? finish
---@return string? prefix
---@return string? quote
function ls.feature.helper.moduleNamePrefix(ast, node, text, offset)
    local start, finish = guide.getRange(ast, node)
    local quote = text:sub(start + 1, start + 1)
    if quote == '"' or quote == "'" then
        local minor = math.tointeger(ast.version:match('^Lua 5%.(%d+)$')) or 4
        local closed = true
        lexer:scanShortString(text, start, quote, minor, function (code)
            if code == 'unfinished-string' then
                closed = false
            end
        end)
        finish = closed and finish - 1 or finish
        if offset < start + 1 or offset > finish then
            return nil
        end
        local prefix = lexer:scanShortString(text:sub(1, offset), start, quote, minor, function () end)
        return start + 1, finish, prefix, quote
    end
    local equals = text:sub(start + 1, finish):match('^%[(=*)%[')
    if equals then
        local closing = ']' .. equals .. ']'
        start = start + #closing
        if text:sub(finish - #closing + 1, finish) == closing and finish - #closing >= start then
            finish = finish - #closing
        end
        if offset >= start and offset <= finish then
            return start, finish, (text:sub(start + 1, offset):gsub('^\r?\n', ''))
        end
    end
end

--- 将 VM 源码位置转换为带光标来源范围的 feature 跳转目标。
---@param vm VM
---@param uri Uri
---@param node integer
---@param sources? VM.Declarations
---@param push fun(location: Location)
function ls.feature.helper.pushNavigationSources(vm, uri, node, sources, push)
    if not sources then
        return
    end
    local start, finish = guide.getRange(assert(vm.files[uri]), node)
    ---@type Range
    local originRange = { start, finish }
    for source, nodes in pairs(sources) do
        local ast = assert(vm.files[source])
        for _, target in ipairs(nodes) do
            local targetStart, targetFinish = guide.getRange(ast, target)
            if ast.kind[target] == 'table-name' then
                targetFinish = targetStart + #ast.data[target]
            end
            push {
                uri = source,
                range = { targetStart, targetFinish },
                originRange = originRange,
            }
        end
    end
end

---@param results Location[]
---@param first? table<Location, integer>
---@return Location[]
function ls.feature.helper.organizeResultsByRange(results, first)
    table.sort(results, function (a, b)
        return a.range[1] < b.range[1]
    end)
    local organizedResults = {}

    -- 不同文件的结果互不影响去重（如全局变量在多个文件都有定义）
    local lastByUri = {}
    for _, result in ipairs(results) do
        local uri = result.uri
        local lastIndex = lastByUri[uri]
        local last = lastIndex and organizedResults[lastIndex]
        local start = result.range[1]
        if not last or start >= last.range[2]
        and (start ~= last.range[1] or result.range[2] ~= last.range[2]) then
            organizedResults[#organizedResults+1] = result
            lastByUri[uri] = #organizedResults
        else
            -- 如果有重叠的范围，取最小的范围
            if result.range[2] < last.range[2]
            or first and result.range[2] == last.range[2] and start == last.range[1]
                and (first[result] or math.huge) < (first[last] or math.huge) then
                organizedResults[lastIndex] = result
            end
        end
    end
    if first and next(first) then
        local order = {}
        for index, result in ipairs(organizedResults) do
            order[result] = first[result] or #results + index
        end
        table.sort(organizedResults, function (a, b)
            return order[a] < order[b]
        end)
    end
    return organizedResults
end

---@class Feature.Provider<P>
---@field queue PriorityQueue
---@field runner async fun(param: P): any[]

---@class Feature.ProviderActions<R>
---@field push fun(item: R)
---@field skip fun(priority?: integer)
---@field has fun(predicate: fun(item: R): boolean): boolean
---@field hasLabel fun(label: string): boolean
---@field hasWord fun(word: string): boolean

---@return Feature.Provider<any>
function ls.feature.helper.providers()
    local queue = ls.tools.pqueue.create()

    ---@param item any
    ---@return table<string, true>
    local function extractWords(item)
        local words = {}
        if type(item) ~= 'table' then
            return words
        end

        local function addFromString(s)
            if type(s) ~= 'string' then
                return
            end
            local w = s:match('^([%a_][%w_]*)')
            if w then
                words[w] = true
            end
        end

        addFromString(item.label)
        addFromString(item.insertText)
        if type(item.textEdit) == 'table' then
            addFromString(item.textEdit.newText)
        end
        return words
    end

    return {
        queue = queue,
        runner = function (param) ---@async
            local results = {}
            local skipPriorty = -1
            for provider, priority in queue:pairs() do
                if priority <= skipPriorty then
                    break
                end
                provider(param, {
                    push = function (loc)
                        results[#results+1] = loc
                    end,
                    skip = function (p)
                        p = p or priority
                        if skipPriorty < p then
                            skipPriorty = p
                        end
                    end,
                    has = function (predicate)
                        for _, item in ipairs(results) do
                            if predicate(item) then
                                return true
                            end
                        end
                        return false
                    end,
                    hasLabel = function (label)
                        for _, item in ipairs(results) do
                            if item.label == label then
                                return true
                            end
                        end
                        return false
                    end,
                    hasWord = function (word)
                        for _, item in ipairs(results) do
                            if extractWords(item)[word] then
                                return true
                            end
                        end
                        return false
                    end
                })
            end
            return results
        end,
    }
end
