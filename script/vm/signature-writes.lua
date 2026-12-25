local guide = require 'parser.guide'

---@alias VM.WriteEffect { uri: Uri, node: integer, name?: string, receiver: integer, key?: integer, fixed?: string, element?: true, value?: integer, expression: integer }
---@class VM.Signature
---@field effects? VM.WriteEffect[]
---@class VM.Graph
---@field arrayCalls? table<integer, table<integer, integer>>
---@field callWrites? table<integer, VM.FieldWrite[]>
---@field callMemberWrites? table<integer, true>
---@field definiteCalls? table<VM.FieldWrite, boolean>
---@field confirmedGlobals? table<integer, VM.FieldWrite>
---@class VM
---@field writeShapes? VM.WriteEffect[]
---@field checkingWrites? table<string, boolean>

--- 提取签名中的表、键和值参数，未绑定形参的名称表示固定字段或声明类型。
---@param uri Uri
---@param ast LuaParser.Ast
---@param group? integer[]
---@param params VM.SignatureEntry[]
---@return VM.WriteEffect[]?
function ls.vm.signatureWrites(uri, ast, group, params)
    local effects
    for _, node in ipairs(group or {}) do
        if ast.kind[node] == 'cat-writes' then
            local receiver = ast.first[node]
            local key = ast.next[receiver]
            local value = ast.next[key]
            local positions = {}
            for i, param in ipairs(params) do
                if param.name then positions[param.name] = i end
            end
            local target = positions[ast.data[receiver]]
            if target and value and ast.data[key] then
                effects = effects or {}
                local slot = positions[ast.data[key]]
                local element = ast.kind[key] == 'cat-write-element'
                effects[#effects+1] = {
                    uri = uri, node = node, receiver = target,
                    key = slot, fixed = not element and not slot and ast.data[key] or nil,
                    element = element or nil,
                    value = ast.kind[value] == 'cat-name' and positions[ast.data[value]] or nil,
                    expression = value,
                }
            end
        end
    end
    return effects
end

local function collectShapes(list, uri, ast, graph, fn, annotation, nodes)
    local receivers = {}
    local function collect(param, overload)
        local params = {}
        while param do
            local key = overload and ast.first[param] or param
            local name
            if not overload or ast.kind[key] == 'cat-entry-name' then name = ast.data[key] end
            params[#params+1] = { name = name, type = 'any' }
            param = ast.next[param]
        end
        for _, effect in ipairs(ls.vm.signatureWrites(uri, ast, nodes, params) or {}) do
            if effect.element then
                if not effect.value or receivers[effect.receiver] then goto continue end
                receivers[effect.receiver] = true
            elseif overload then
                goto continue
            end
            effect.name = graph.functionNames[fn]
            list[#list+1] = effect
            ::continue::
        end
    end
    collect(ast.first[ast.first[fn]], false)
    local current = annotation
    while current and ast.annotationGroups[current] == ast.annotationGroups[annotation] do
        if ast.kind[current] == 'cat-overload' then
            local signature = ast.first[current]
            local group = ast.first[signature]
            while group and ast.kind[group] ~= 'cat-params' do group = ast.next[group] end
            if group then collect(ast.first[group], true) end
        end
        current = ast.next[current]
    end
end

local function shapes(vm)
    if vm.writeShapes then return vm.writeShapes end
    local list = {}
    for uri, declarations in pairs(vm:getDeclarations('writes:declaration') or {}) do
        local ast = assert(vm.files[uri])
        local graph = assert(vm:getBindings(uri))
        local groups = {}
        for _, node in ipairs(declarations) do
            local group = ast.annotationGroups[node]
            if group then
                groups[group] = groups[group] or {}
                table.insert(groups[group], node)
            end
        end
        for fn, annotation in pairs(graph.signatures) do
            local nodes = groups[ast.annotationGroups[annotation]]
            if nodes and ast.kind[fn] == 'function' then
                collectShapes(list, uri, ast, graph, fn, annotation, nodes)
            end
        end
    end
    vm.writeShapes = list
    return list
end

--- 提取文件内建图需要的写入候选和别名，不传递语义值。
---@param vm VM
---@return VM.WriteEffect[]
---@return table<string, VM.Declarations>
function ls.vm.graphWriteInputs(vm)
    local candidates = shapes(vm)
    local aliases = {}
    if #candidates > 0 then
        for key in pairs(vm.declarations) do
            if key:sub(1, 12) == 'write-alias:' then
                aliases[key] = {}
            end
        end
    end
    return candidates, aliases
end

local function argument(ast, call, index)
    local node = ast.first[call]
    for _ = 1, index do
        node = ast.next[node]
        if not node then break end
    end
    return node
end

local function candidateName(ast, graph, callee)
    for _ = 1, 12 do
        if ast.kind[callee] ~= 'read' then return nil end
        local binding = graph.definitions[callee]
        if not binding then return ast.data[callee] end
        if graph.reassignedLocals[binding] or graph.capturedWrites[binding] then return nil end
        local init = graph.declaredInitializers[binding]
        if ast.kind[init] == 'function' then
            return graph.functionNames[init]
        end
        callee = init
    end
    return nil
end

---@param vm VM
---@param name? string
---@param effect VM.WriteEffect
---@return boolean
local function matchesName(vm, name, effect)
    return not name or not effect.name or effect.name == name
        or vm:getDeclarations('write-alias:' .. name) ~= nil
end

---@param ast LuaParser.Ast
---@param call integer
---@param effect VM.WriteEffect
---@return integer? receiver
---@return integer? key
---@return integer? value
local function writeArguments(ast, call, effect)
    local receiver = argument(ast, call, effect.receiver)
    if ast.kind[receiver] ~= 'read' and ast.kind[receiver] ~= 'field' then return nil end
    local key = effect.key and argument(ast, call, effect.key)
    if effect.key and not key then return nil end
    local value = effect.value and argument(ast, call, effect.value)
    if effect.value and not value then return nil end
    return receiver, key, value
end

--- 为可能发生的签名写入建立流事件，候选在读点按实际绑定验证。
---@param vm VM
---@param ast LuaParser.Ast
---@param graph VM.Graph
function ls.vm.prepareSignatureWrites(vm, ast, graph)
    local candidates = shapes(vm)
    if #candidates == 0 then return end
    local calls = {}
    for call in guide.eachKind(ast, 'call', 'safe-call') do
        local name = candidateName(ast, graph, ast.first[call])
        for _, effect in ipairs(candidates) do
            if not matchesName(vm, name, effect) then goto continue end
            if effect.element then
                if not argument(ast, call, 2) then goto continue end
                local receiver = argument(ast, call, effect.receiver)
                local binding = ast.kind[receiver] == 'read' and graph.definitions[receiver]
                local init = binding and graph.declaredInitializers[binding]
                if ast.kind[init] == 'table' and not ast.first[init] then
                    local arrays = graph.arrayCalls or {}
                    local slots = arrays[call] or {}
                    slots[effect.receiver] = binding
                    arrays[call] = slots
                    graph.arrayCalls = arrays
                end
                goto continue
            end
            local receiver, key, value = writeArguments(ast, call, effect)
            if receiver then
                local _, finish = guide.getRange(ast, call)
                local list = calls[call] or {}
                calls[call] = list
                list[#list+1] = {
                    target = call, receiver = receiver, keyNode = key, effect = effect,
                    initializer = value or true, finish = finish,
                    scope = graph.fieldReadScopes[receiver] or ast.root,
                }
            end
            ::continue::
        end
    end
    graph.callWrites = next(calls) and calls or nil
end

--- 仅接受调用处实际函数签名声明的写入。
---@async
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param write VM.FieldWrite
---@return boolean
function ls.vm.confirmSignatureWrite(vm, uri, ast, write)
    local effect = write.effect
    if not effect then return false end
    if write.confirmedAt == vm.generation then return true end
    local callee, complete = vm:evaluate(uri, ast.first[write.target])
    if not complete or not callee or not ls.vm.isSignature(callee) then return false end
    for _, item in ipairs(callee.effects or {}) do
        if item.uri == effect.uri and item.node == effect.node then
            write.confirmedAt = vm.generation
            return true
        end
    end
    return false
end

--- 在有签名写入的函数里，为后续调用的局部表实参登记字段读点。
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param point VM.FlowPoint
---@param reads table<integer, true>
function ls.vm.recordTableArguments(ast, graph, point, reads)
    local events = point.events
    if not events or not point.firstCall then return end
    for index = point.firstCall, #events do
        local event = events[index]
        if event.kind == 'call' and event.node then
            local arg = ast.next[ast.first[event.node]]
            while arg do
                local read = arg
                while ast.kind[read] == 'paren' do read = ast.first[read] end
                local binding = ast.kind[read] == 'read' and graph.definitions[read]
                if binding and (graph.declaredInitializers[binding] or graph.reassignedLocals[binding]) then
                    reads[read] = true
                end
                arg = ast.next[arg]
            end
        end
    end
end

--- 沿唯一的局部赋值查找产生表的调用结果，区分同一工厂的不同调用。
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param read? integer
---@return integer?
function ls.vm.callResultOrigin(ast, graph, read)
    for _ = 1, 12 do
        if not read or ast.kind[read] ~= 'read' then return nil end
        local binding = graph.definitions[read]
        if not binding or graph.capturedWrites[binding] or graph.castReads[read]
        or graph.declaredTypes[binding] then return nil end
        local sources = graph.valueReads[read]
        if sources == false or sources and sources[2] then return nil end
        local source = sources?[1] or binding
        local init = graph.declaredInitializers[source]
        if not init then return nil end
        while ast.kind[init] == 'paren' do init = ast.first[init] end
        if ast.kind[init] == 'call' then return source end
        read = init
    end
    return nil
end

---@param vm VM
---@param uri Uri
---@param value VM.Type
---@return boolean
local function hasTableArgument(vm, uri, value)
    local args = value.aliases and value.arguments
    if not args then return false end
    for i = 1, args.n do
        if vm.tableSources[args[i]]?.uri == uri then return true end
    end
    return false
end

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param origin integer
---@return boolean
local function hasMemberWrite(ast, graph, origin)
    local origins = graph.callMemberWrites
    if not origins then
        origins = {}
        for _, write in ipairs(graph.fieldWrites) do
            local receiver = ast.first[write.target]
            local key = ls.vm.getFixedFieldKey(ast, receiver)
            if ast.kind[receiver] == 'read' and type(key) == 'string' then
                local source = ls.vm.callResultOrigin(ast, graph, receiver)
                if source then origins[source] = true end
            end
        end
        graph.callMemberWrites = origins
    end
    return origins[origin] == true
end

--- 在调用结果的局部读点，用原表的可达写入重新构造匿名记录。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param node integer
---@param value VM.Type
---@return VM.Value?
---@return boolean complete
function ls.vm.recordAfterCallWrites(context, uri, ast, graph, node, value)
    local direct = graph.fieldWrites[1] and hasTableArgument(context.vm, uri, value)
    local effects = graph.callWrites and graph.fieldReadWrites[node]
    if not direct and not effects then return value, true end
    local origin = ls.vm.callResultOrigin(ast, graph, node)
    if not origin then return value, true end
    local written = direct and hasMemberWrite(ast, graph, origin)
    if not written and effects then
        for _, candidate in ipairs(effects) do
            local write = candidate.write
            if write.effect and origin == ls.vm.callResultOrigin(ast, graph, write.receiver)
            and ls.vm.confirmSignatureWrite(context.vm, uri, ast, write) then
                written = true
                break
            end
        end
    end
    if not written then return value, true end
    local record = ls.vm.asType(ls.vm.expandAliases(value))
    if not record or record.classes then return value, true end
    local vm = context.vm
    local source = vm.tableSources[record.original or record]
    if not source or source.uri ~= uri then return value, true end
    local original, ready = ls.vm.evaluateNode(context, uri, source.node)
    if not ready or not original or vm.tableSources[original] ~= source then return value, true end
    local current, complete = ls.vm.evaluateTableValue(context, uri, ast, original, nil, nil, node, nil, origin)
    if not complete or not current then return nil, false end
    if record.fallback then
        local result = ls.vm.createFallback(vm, uri, current, record.fallback)
        return result, result ~= nil
    end
    return current, true
end

---@param vm VM
---@param source Uri
---@param ast LuaParser.Ast
---@param calls integer[]
---@param name string
---@return VM.Graph?
local function globalWriteGraph(vm, source, ast, calls, name)
    local graph = vm.graphs[source]
    if graph?.flowReady then return graph end
    local effects = shapes(vm)
    for _, call in ipairs(calls) do
        for _, effect in ipairs(effects) do
            if effect.key then
                local receiver, key = writeArguments(ast, call, effect)
                if key and ast.kind[key] == 'string' and ast.data[key] == name then
                    graph = graph or assert(vm:getBindings(source))
                    if (graph.fieldReadScopes[receiver] or ast.root) == ast.root
                    and matchesName(vm, candidateName(ast, graph, ast.first[call]), effect) then
                        return vm:getGraph(source)
                    end
                end
            end
        end
    end
    return nil
end

--- 从静态字符串参数中按需核对当前共享环境的真实写入。
---@async
---@param vm VM
---@param name string
---@param uri Uri
---@param offset? integer
---@return VM.Declarations?
function ls.vm.signatureGlobals(vm, name, uri, offset)
    local candidates = vm:getDeclarations('write-key:' .. name)
    if not candidates or not vm:getDeclarations('writes:declaration') then return nil end
    local checking = vm.checkingWrites or {}
    if checking[name] then return nil end
    vm.checkingWrites = checking
    checking[name] = true
    local results
    for source, calls in pairs(candidates) do
        local ast = assert(vm.files[source])
        local graph = globalWriteGraph(vm, source, ast, calls, name)
        if not graph then goto continue end
        for _, call in ipairs(calls) do
            for _, write in ipairs(graph.callWrites?[call] or {}) do
                local node = write.keyNode
                if node and ast.data[node] == name and ast.kind[node] == 'string'
                and write.scope == ast.root and graph.definiteCalls?[write]
                and (source ~= uri or not offset or write.finish <= offset)
                and ls.vm.confirmSignatureWrite(vm, source, ast, write) then
                    local base, complete = vm:evaluate(source, write.receiver)
                    if complete and base == vm.environment then
                        graph.confirmedGlobals = graph.confirmedGlobals or {}
                        graph.confirmedGlobals[node] = write
                        results = results or {}
                        results[source] = results[source] or {}
                        table.insert(results[source], node)
                    end
                end
            end
        end
        ::continue::
    end
    checking[name] = nil
    return results
end
