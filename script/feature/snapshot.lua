local guide = require 'parser.guide'

---@class Feature.Hover.Item
---@field label string
---@field description? string

---@async
local function getSnapshot(uri)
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
---@param ast LuaParser.AstSnapshot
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
---@param ast LuaParser.AstSnapshot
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
    return ls.vm.viewValue(value)
end

--- 追加函数签名的展示行。
---@param items Feature.Hover.Item[]
---@param value? VM.Value
---@param name string
local function pushSignatures(items, value, name)
    if ls.vm.isSignature(value) then
        ---@cast value VM.Signature
        items[#items+1] = { label = ls.vm.viewSignature(value, name) }
    elseif ls.vm.isOverloadSet(value) then
        ---@cast value VM.OverloadSet
        for _, signature in ipairs(value.signatures) do
            items[#items+1] = { label = ls.vm.viewSignature(signature, name) }
        end
    end
end

--- 取得字段接收者的前缀；接收者来自共享环境时记为全局。
---@param graph VM.Graph
---@param ast LuaParser.AstSnapshot
---@param fieldNode integer
---@return string
local function fieldPrefix(graph, ast, fieldNode)
    local fieldKind = ast.kind[fieldNode]
    local method = fieldKind == 'method' or fieldKind == 'safe-method'
    local receiver = ast.first[fieldNode]
    local globalBase = ast.kind[receiver] == 'read' and not graph.definitions[receiver]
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
---@param ast LuaParser.AstSnapshot
---@param document Document
---@param nodeId integer
---@param fieldNode integer
---@param colon? boolean 方法签名使用 `:`，变量名使用 `.`
---@return string
local function fieldName(ast, document, nodeId, fieldNode, colon)
    local receiver = assert(ast.first[fieldNode])
    local start, finish = guide.getRange(ast, receiver)
    local kind = ast.kind[fieldNode]
    local separator = colon and (kind == 'method' or kind == 'safe-method') and ':' or '.'
    return document.text:sub(start + 1, finish) .. separator .. tostring(ast.data[nodeId])
end

--- 取得函数声明目标的展示名称。
---@param ast LuaParser.AstSnapshot
---@param document Document
---@param target integer
---@return string
local function targetName(ast, document, target)
    local kind = ast.kind[target]
    if kind == 'read' or kind == 'name' then
        return tostring(ast.data[target])
    end
    if fieldKinds[kind] then
        local nameNode = assert(ast.next[ast.first[target]])
        return fieldName(ast, document, nameNode, target, true)
    end
    return ''
end

--- 构造指定节点的悬浮条目。
---@param scope Scope
---@param uri Uri
---@param ast LuaParser.AstSnapshot
---@param document Document
---@param nodeId integer
---@return Feature.Hover.Item[]
local function hoverItems(scope, uri, ast, document, nodeId)
    local vm = scope.vm
    local graph = assert(vm:getGraph(uri))
    local kind = ast.kind[nodeId]
    local items = {}
    if kind == 'function' then
        local value, complete = vm:evaluate(uri, nodeId)
        if not complete then
            return items
        end
        local statement = findEnclosing(ast, nodeId, declarationKinds)
        local target = statement and ast.first[statement]
        local name = ''
        if target and ast.kind[target] ~= 'function' then
            name = targetName(ast, document, target)
        end
        pushSignatures(items, value, name)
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
        local name = fieldName(ast, document, nodeId, fieldNode, false)
        items[1] = {
            label = '{} {}: {}' % { fieldPrefix(graph, ast, fieldNode), name, viewType(value, complete) },
        }
        if complete then
            pushSignatures(items, value, fieldName(ast, document, nodeId, fieldNode, true))
        end
        return items
    end
    local value, complete, name
    if kind == 'read' then
        if graph.globalWrites?[nodeId] then
            value, complete = vm:evaluateDeclaration(uri, nodeId)
        else
            value, complete = vm:evaluate(uri, nodeId)
        end
        name = tostring(ast.data[nodeId])
    elseif kind == 'vararg-param' then
        value, complete = vm:evaluateDeclaration(uri, nodeId)
        name = '...'
    elseif kind == 'varargs' then
        value, complete = vm:evaluate(uri, nodeId)
        name = '...'
    elseif kind == 'name' or kind == 'param' then
        value, complete = vm:evaluateDeclaration(uri, nodeId)
        name = tostring(ast.data[nodeId])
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
    local label
    if prefix == '' then
        label = '{}: {}' % { name, viewType(value, complete) }
    else
        label = '{} {}: {}' % { prefix, name, viewType(value, complete) }
    end
    items[1] = { label = label }
    if complete then
        pushSignatures(items, value, name)
    end
    return items
end

---查询悬浮内容。
---@async
---@param uri Uri
---@param offset integer # 从零开始的字节偏移
---@return { items: Feature.Hover.Item[], value: string, start: integer, finish: integer }?
function ls.feature.hover(uri, offset)
    local snapshot, document, scope = getSnapshot(uri)
    if not snapshot or not document or not scope then
        return nil
    end
    local nodeId, start, finish = findHoverNode(snapshot, offset)
    if not nodeId or not start or not finish then
        return nil
    end
    local items = hoverItems(scope, uri, snapshot, document, nodeId)
    if #items == 0 then
        return nil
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

---查询补全候选。
---@async
---@param uri Uri
---@param offset integer # 从零开始的字节偏移
---@return CompletionItem[]
function ls.feature.completion(uri, offset)
    local snapshot, document, scope = getSnapshot(uri)
    if not snapshot or not document or not scope then
        return {}
    end
    local nodeId = document:findSnapshotNode(offset, 'read')
    local start, finish = offset, offset
    if nodeId then
        start, finish = guide.getRange(snapshot, nodeId)
    end
    local prefix = document.text:sub(start + 1, offset)
    local items = {}
    for name in pairs(scope.vm:getVisibleLocals(uri, offset)) do
        if name:sub(1, #prefix) == prefix then
            items[#items+1] = { label = name, kind = 6, textEdit = { start = start, finish = finish, newText = name } }
        end
    end
    table.sort(items, function (left, right)
        return left.label < right.label
    end)
    return items
end

---查询定义位置。
---@async
---@param uri Uri
---@param offset integer # 从零开始的字节偏移
---@return Location[]
function ls.feature.definition(uri, offset)
    local snapshot, document, scope = getSnapshot(uri)
    if not snapshot or not document or not scope then
        return {}
    end
    local nodeId = document:findSnapshotNode(offset, 'read')
    local target = nodeId and scope.vm:getGraph(uri).definitions[nodeId]
    if not target then
        return {}
    end
    ---@cast nodeId integer
    return { {
        uri = uri,
        range = { guide.getRange(snapshot, target) },
        originRange = { guide.getRange(snapshot, nodeId) },
    } }
end
