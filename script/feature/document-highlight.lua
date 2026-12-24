local guide = require 'parser.guide'
local navigation = require 'feature.navigation'
local writeTargets = require 'feature.write-targets'
local highlightKeywords = require 'feature.highlight-keywords'

---@alias Feature.DocumentHighlight { range: Range, write?: boolean }

---@param ast LuaParser.Ast
---@param node integer
---@return integer? key
---@return string? name
---@return boolean? field
local function symbol(ast, node)
    local kind = ast.kind[node]
    if kind == 'vararg-param' or kind == 'varargs' then
        return node, '...', false
    end
    if kind == 'read' or navigation.declarationKinds[kind] or kind == 'table-name' then
        return node, ast.data[node], kind == 'table-name'
    end
    local key
    if kind == 'table-index' then
        key = ast.first[node]
    elseif navigation.fieldKinds[kind] or kind == 'index' then
        key = ast.next[ast.first[node]]
    end
    if key and (ast.kind[key] == 'field-name' or ast.kind[key] == 'string') then
        return key, ast.data[key], true
    end
end

---@param ast LuaParser.Ast
---@param key integer
---@return integer
---@return integer
local function keyRange(ast, key)
    local start, finish = guide.getRange(ast, key)
    if ast.kind[key] == 'vararg-param' then
        finish = start + 3
    elseif ast.kind[key] == 'table-name' then
        finish = start + #ast.data[key]
    end
    return start, finish
end

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param name string
---@return table<integer, integer>
local function tableOwners(ast, graph, name)
    local owners = {}
    for binding, initializer in pairs(graph.declaredInitializers) do
        if ast.kind[initializer] == 'table' then
            local field = ast.first[initializer]
            while field do
                local key = symbol(ast, field)
                if key and ast.data[key] == name then
                    owners[field] = graph.definitions[binding] or binding
                end
                field = ast.next[field]
            end
        end
    end
    return owners
end

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param owners table<integer, integer>
---@param node integer
---@return integer?
---@return VM.FlowKey[]?
local function fieldReceiver(ast, graph, owners, node)
    if ast.kind[node] == 'table-name' or ast.kind[node] == 'table-index' then
        return owners[node], {}
    end
    local receiver = ast.first[node]
    if not receiver then return nil end
    local root, path = ls.vm.fieldPathRoot(ast, receiver)
    if not root or not path then
        return nil
    end
    local binding = graph.definitions[root]
    while binding and not graph.reassignedLocals[binding] and not graph.capturedWrites[binding] do
        local initializer = graph.declaredInitializers[binding]
        if not initializer then
            break
        end
        local source, prefix = ls.vm.fieldPathRoot(ast, initializer)
        local origin = source and graph.definitions[source]
        if not source or not prefix or not origin or origin == binding
        or graph.reassignedLocals[origin] or graph.capturedWrites[origin] then
            break
        end
        for i = #prefix, 1, -1 do
            table.insert(path, 1, prefix[i])
        end
        binding = origin
    end
    return binding or root, path
end

---@param graph VM.Graph
---@param ast LuaParser.Ast
---@param left integer
---@param right integer
---@return boolean
local function sameBinding(graph, ast, left, right)
    if left == right then
        return true
    end
    local variadic = graph.varargParameters[left] or graph.varargs[left]
    if variadic then
        return variadic == (graph.varargParameters[right] or graph.varargs[right])
    end
    local global = ls.vm.sharedGlobalName(graph, ast, left)
    if global then
        return global == ls.vm.sharedGlobalName(graph, ast, right)
    end
    if graph.definitions[left] or graph.definitions[right]
    or navigation.declarationKinds[ast.kind[left]] or navigation.declarationKinds[ast.kind[right]] then
        return (graph.definitions[left] or left) == (graph.definitions[right] or right)
    end
    return ast.data[left] == ast.data[right]
       and graph.environmentBindings[left] == graph.environmentBindings[right]
       and graph.environments[left] == graph.environments[right]
end

--- 在当前快照内按词法绑定和静态字段路径查找读写位置。
---@async
---@param uri Uri
---@param offset integer
---@return Feature.DocumentHighlight[]
function ls.feature.documentHighlight(uri, offset)
    local document, scope = ls.scope.findDocument(uri)
    if not document or not scope then
        return {}
    end
    local version = document.version
    local ast = scope:awaitSyntaxSnapshot(uri)
    if not ast or document.version ~= version then
        return {}
    end
    local selected, name, isField
    local sources = ls.feature.helper.collectSources(ast, offset)
    for _, node in ipairs(sources) do
        if ast.kind[node] == 'label-name' then
            selected = node
            break
        end
        local key, text, field = symbol(ast, node)
        if key and text then
            local start, finish = keyRange(ast, key)
            if start <= offset and offset <= finish then
                selected, name, isField = node, text, field
                break
            end
        end
    end
    if not selected then
        return highlightKeywords(ast, document.text, offset, sources)
    end
    local graph = scope.vm:getSyntaxBindings(uri, ast)
    if not graph then
        return {}
    end
    if ast.kind[selected] == 'label-name' then
        graph:collectBindingDiagnostics(ast)
        local labels = assert(graph.labelTargets)
        local target = labels[selected]
        local hits = {}
        for node, label in pairs(labels) do
            if label == target then
                hits[#hits+1] = { range = { guide.getRange(ast, node) }, write = node == target }
            end
        end
        table.sort(hits, function (a, b) return a.range[1] < b.range[1] end)
        return hits
    end
    if not name then
        return {}
    end
    local targets = writeTargets.get(ast)
    local owners = isField and tableOwners(ast, graph, name) or {}
    local root, path
    if isField then
        root, path = fieldReceiver(ast, graph, owners, selected)
    end
    local results = {}
    for node, kind in ipairs(ast.kind) do
        local key, text, field = symbol(ast, node)
        if key and text == name and field == isField then
            local matches
            if isField then
                local other, suffix = fieldReceiver(ast, graph, owners, node)
                matches = selected == node or root and other and path and suffix
                      and sameBinding(graph, ast, root, other) and ls.vm.fieldPathsEqual(path, suffix)
            else
                matches = sameBinding(graph, ast, selected, node)
            end
            if matches then
                local write = navigation.declarationKinds[kind] or kind == 'table-name' or kind == 'table-index'
                           or targets.assignments[node] or targets.functions[node] or targets.localFunctions[node]
                results[#results+1] = { range = { keyRange(ast, key) }, write = write == true }
            end
        end
    end
    table.sort(results, function (a, b) return a.range[1] < b.range[1] end)
    return results
end
