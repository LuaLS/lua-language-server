local callArguments = require 'vm.call-arguments'
local guide = require 'parser.guide'
local valueCache = require 'vm.value-cache'

---@alias VM.WriteEffect { uri: Uri, node: integer, name?: string, global?: true, receiver: integer, key?: integer, fixed?: string, keyExpression?: integer, record?: true, optional?: true, element?: true, value?: integer, expression: integer }
---@class VM.Signature
---@field effects? VM.WriteEffect[]
---@field metatableWrites? VM.WriteEffect[]
---@class VM.Graph
---@field arrayCalls? table<integer, table<integer, integer>>
---@field instanceArrayCalls? table<integer, table<integer, integer>>
---@field callWrites? table<integer, VM.FieldWrite[]>
---@field recordWrites? true
---@field callMemberWrites? table<integer, integer>
---@field definiteCalls? table<VM.FieldWrite, boolean>
---@field confirmedGlobals? table<integer, VM.FieldWrite>
---@class VM
---@field writeShapes? VM.WriteEffect[]
---@field checkingWrites? table<string, boolean>

local function writeSlots(params)
    local positions, slots = {}, {}
    for i, param in ipairs(params) do
        if param.name then positions[param.name] = i end
        if param.generic then
            if slots[param.type] == nil then
                slots[param.type] = i
            else
                slots[param.type] = false
            end
        end
    end
    return { positions = positions, slots = slots }
end

--- 从写入注解提取目标与字段，直接绑定的泛型保留调用处的键和值节点。
---@param uri Uri
---@param ast LuaParser.Ast
---@param group? integer[]
---@param params VM.SignatureEntry[]
---@return VM.WriteEffect[]?
function ls.vm.signatureWrites(uri, ast, group, params)
    local effects
    local indexes
    for _, node in ipairs(group or {}) do
        if ast.kind[node] ~= 'cat-writes' then goto continue end
        local receiver = ast.first[node]
        local expression = ast.next[receiver]
        indexes = indexes or writeSlots(params)
        local slots = indexes.slots
        local target = indexes.positions[ast.data[receiver]]
        if not target or not expression then goto continue end
        local function slot(id)
            if ast.kind[id] == 'cat-name' then return slots[ast.data[id]] or nil end
        end
        local function addEffect(value, mode, key)
            if not value then return end
            local keyed = mode == 'index' or mode == 'index-optional'
            effects = effects or {}
            effects[#effects+1] = {
                uri = uri, node = node, receiver = target, expression = value,
                fixed = key and not keyed and ast.data[key] or nil,
                key = keyed and slot(key) or nil,
                keyExpression = keyed and key or nil,
                value = mode ~= 'record' and slot(value) or nil,
                optional = mode == 'optional' or mode == 'index-optional' or nil,
                element = mode == 'element' or nil,
                record = mode == 'record' or nil,
            }
        end
        if ast.kind[expression] == 'cat-write-element' then
            addEffect(ast.next[expression], 'element')
        elseif ast.kind[expression] == 'cat-table' then
            local field = ast.first[expression]
            while field do
                local key = ast.first[field]
                addEffect(ast.next[key], ast.data[field], key)
                field = ast.next[field]
            end
        else
            addEffect(expression, 'record')
        end
        ::continue::
    end
    return effects
end

local function collectShapes(list, uri, ast, graph, fn, annotation, nodes)
    local receivers = {}
    local generics = ls.vm.collectSignatureGenerics(ast, annotation)
    local parameterTypes = {}
    local cursor = annotation
    while cursor and ast.annotationGroups[cursor] == ast.annotationGroups[annotation] do
        if ast.kind[cursor] == 'cat-param' then
            local name = ast.first[ast.first[cursor]]
            if name then parameterTypes[ast.data[name]] = ast.next[name] end
        end
        cursor = ast.next[cursor]
    end
    local function collect(param, overload)
        local params = {}
        while param do
            local key = overload and ast.first[param] or param
            local name
            if not overload or ast.kind[key] == 'cat-entry-name' then name = ast.data[key] end
            local node = overload and ast.next[key] or parameterTypes[name]
            local generic = ast.kind[node] == 'cat-name' and generics[ast.data[node]]
            params[#params+1] = { name = name, type = generic and ast.data[node] or 'any', generic = generic and true or nil }
            param = ast.next[param]
        end
        for _, effect in ipairs(ls.vm.signatureWrites(uri, ast, nodes, params) or {}) do
            if effect.element then
                if receivers[effect.receiver] then goto continue end
                receivers[effect.receiver] = true
            elseif overload then
                goto continue
            end
            effect.name = graph.functionNames[fn]
            if effect.record and effect.name and not graph.methodOwners[fn] then
                for _, write in pairs(graph.globalWrites or {}) do
                    if write.initializer == fn then
                        effect.global = true
                        break
                    end
                end
            end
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

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param callee? integer
---@return string|false|nil # false 表示确定没有写入签名，nil 表示名称不确定。
local function candidateName(ast, graph, callee)
    local plain = true
    for _ = 1, 12 do
        if ast.kind[callee] ~= 'read' then return nil end
        local binding = graph.definitions[callee]
        if not binding then return ast.data[callee] end
        if graph.reassignedLocals[binding] or graph.capturedWrites[binding] then return nil end
        if graph.declaredTypes[binding] or graph.classTypes[binding] or graph.castTargets[binding] then
            plain = false
        end
        local init = graph.declaredInitializers[binding]
        if ast.kind[init] == 'function' then
            if plain and not graph.signatures[init] and not graph.metaOverloads?[init] then return false end
            return graph.functionNames[init]
        end
        callee = init
    end
    return nil
end

---@param vm VM
---@param name string|false|nil
---@param effect VM.WriteEffect
---@return boolean
local function matchesName(vm, name, effect)
    if name == false then return false end
    return not name or not effect.name or effect.name == name
        or vm:getDeclarations('write-alias:' .. name) ~= nil
end

---@param calls? table<integer, table<integer, integer>>
---@param call integer
---@param position integer
---@param receiver integer
---@return table<integer, table<integer, integer>>
local function addArrayCall(calls, call, position, receiver)
    calls = calls or {}
    local slots = calls[call] or {}
    slots[position] = receiver
    calls[call] = slots
    return calls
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
        if name == false then goto nextCall end
        for _, effect in ipairs(candidates) do
            if effect.global and not name then
                local callee = ast.first[call]
                if ast.kind[callee] ~= 'field' or ls.vm.getFixedFieldKey(ast, ast.first[callee]) ~= effect.name then
                    goto continue
                end
            end
            if not matchesName(vm, name, effect) then goto continue end
            if effect.element then
                if effect.value and effect.value ~= effect.receiver and not argument(ast, call, 2) then goto continue end
                local receiver = argument(ast, call, effect.receiver)
                local binding = ast.kind[receiver] == 'read' and graph.definitions[receiver]
                local init = binding and graph.declaredInitializers[binding]
                if ast.kind[init] == 'table' then
                    graph.arrayCalls = addArrayCall(graph.arrayCalls, call, effect.receiver, binding)
                elseif ast.kind[receiver] == 'field' or ast.kind[init] == 'field' then
                    local field = binding and init or receiver
                    if graph.implicitMethodReads[ast.first[field]] then
                        graph.instanceArrayCalls = addArrayCall(graph.instanceArrayCalls, call, effect.receiver, receiver)
                    end
                end
                goto continue
            end
            local receiver, key, value = writeArguments(ast, call, effect)
            if receiver then
                if effect.record then graph.recordWrites = true end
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
        ::nextCall::
    end
    graph.callWrites = next(calls) and calls or nil
end

---@param signature VM.Signature
---@param effect VM.WriteEffect
---@return boolean
local function hasWrite(signature, effect)
    for _, item in ipairs(signature.effects or {}) do
        if item.uri == effect.uri and item.node == effect.node then return true end
    end
    return false
end

---@param vm VM
---@param write VM.FieldWrite
---@param diagnostic? VM.DiagnosticCache
---@return boolean
local function confirmed(vm, write, diagnostic)
    if diagnostic then return diagnostic.confirmedWrites[write] == true end
    return write.confirmedAt == vm.generation
end

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param callee integer
---@param signature VM.Signature
---@param effect VM.WriteEffect
---@return VM.Type?
local function writtenRecord(context, uri, ast, callee, signature, effect)
    local value, ready = ls.vm.evaluateWriteType(context, uri, ast, callee, signature, effect, effect.expression)
    if not ready then return nil end
    return ls.vm.asType(ls.vm.expandAliases(value))
end

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param callee integer
---@param selected VM.Signature[]
---@param effect VM.WriteEffect
---@return VM.Type?
local function commonMetatable(context, uri, ast, callee, selected, effect)
    local result
    for _, signature in ipairs(selected) do
        local record
        for _, entry in ipairs(signature.metatableWrites or signature.effects or {}) do
            if entry.uri == effect.uri and entry.node == effect.node and entry.receiver == effect.receiver then
                record = writtenRecord(context, uri, ast, callee, signature, entry)
                break
            end
        end
        if not record or record.metatable == nil then return nil end
        if result and result.metatable ~= record.metatable then
            local source = context.vm.tableSources[result.metatable]
            if not source or source ~= context.vm.tableSources[record.metatable] then return nil end
        end
        result = record
    end
    return result
end

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param write VM.FieldWrite
---@param metatableOnly? boolean
---@return VM.Signature?
---@return VM.Type?
local function writeSignature(context, uri, ast, write, metatableOnly)
    local effect = write.effect
    if not effect then return nil end
    local callee = ast.first[write.target]
    if not callee then return nil end
    local fn, ready = ls.vm.evaluateNode(context, uri, callee)
    if not ready then return nil end
    if ls.vm.isSignature(fn) then
        local diagnostic = context.diagnostic
        if not confirmed(context.vm, write, diagnostic) then
            if not hasWrite(fn, effect) then return nil end
            if diagnostic then
                diagnostic.confirmedWrites[write] = true
            else
                write.confirmedAt = context.vm.generation
            end
        end
        return fn
    end
    if not ls.vm.isOverloadSet(fn) then return nil end
    local candidate
    for _, signature in ipairs(fn.signatures) do
        if hasWrite(signature, effect) then
            candidate = signature
            break
        end
    end
    if not candidate then return nil end
    local call, complete = ls.vm.evaluateCallArguments(context, uri, ast, callee)
    if not complete or not call then return nil end
    if call.arguments.alternatives and not call.arguments.alternatives[1] then return nil end
    for _, arguments in ipairs(call.arguments.alternatives or { call.arguments }) do
        local input = callArguments.branch(call, arguments)
        input.requireMatch = true
        local selected = ls.vm.selectCallOverloadSignatures(context, uri, ast, callee, fn.signatures, input)
        if not selected or not selected[1] then return nil end
        if #selected ~= 1 or selected[1] ~= candidate then
            if not metatableOnly or call.arguments.alternatives then return nil end
            return nil, commonMetatable(context, uri, ast, callee, selected, effect)
        end
    end
    return candidate
end

--- 仅接受调用处实际函数签名声明的写入。
---@async
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param write VM.FieldWrite
---@return boolean
function ls.vm.confirmSignatureWrite(vm, uri, ast, write)
    if confirmed(vm, write, valueCache.diagnostic(vm)) then return true end
    return vm:withEvaluation(writeSignature, uri, ast, write) ~= nil
end

---@async
local function expandWriteKey(key, value, conditional, emit)
    local expanded, ready = ls.vm.expandAliases(key)
    if not ready then return false end
    local keys = ls.vm.asUnion(expanded)
    if keys then
        for _, member in keys:each() do
            if member ~= nil then emit(member, value, true) end
        end
    elseif expanded ~= nil and ls.vm.valueType(expanded) ~= 'never' then
        emit(expanded, value, conditional)
    end
    return true
end

---@async
local function expandWriteRecord(value, emit)
    local expanded, ready = ls.vm.expandAliases(value)
    if not ready then return false end
    local record = ls.vm.asType(expanded)
    if not record then return true end
    if record.metatable ~= nil then record = record.original or record end
    for _, field in ipairs(record.fields or {}) do
        emit(field.name, field.value, field.optional)
    end
    if record.indexer then
        local index = record.indexer
        if not expandWriteKey(index[1], index[2], record.indexerOptional, emit) then return false end
    end
    for _, field in ipairs(record.indexers or {}) do
        if not expandWriteKey(field.key, field.value, field.optional, emit) then return false end
    end
    return true
end

--- 核实调用并展开当前读点能观察到的具名字段和索引写入。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param write VM.FieldWrite
---@param emit fun(key: VM.Value, value?: VM.Value, conditional?: boolean)
---@return boolean
function ls.vm.expandSignatureWrite(context, uri, ast, write, emit)
    local effect = write.effect
    local signature = writeSignature(context, uri, ast, write)
    if not effect or not signature then return true end
    local callee = assert(ast.first[write.target])
    ---@async
    local function resolve(expression)
        return ls.vm.evaluateWriteType(context, uri, ast, callee, signature, effect, expression)
    end
    local value, complete
    if write.initializer == true then
        value, complete = resolve(effect.expression)
        if not complete then return false end
    end
    if effect.record then return expandWriteRecord(value, emit) end
    if effect.fixed then
        emit(effect.fixed, value, effect.optional)
        return true
    end
    local key
    if write.keyNode then
        key, complete = ls.vm.evaluateNode(context, uri, write.keyNode)
    elseif effect.keyExpression then
        key, complete = resolve(effect.keyExpression)
    end
    if not complete then return false end
    return expandWriteKey(key, value, effect.optional, emit)
end

--- 在有签名写入的函数里，为后续调用的局部表和实参登记字段读点。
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
            local arg = graph.recordWrites and ast.first[event.node] or ast.next[ast.first[event.node]]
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
---@param literal? boolean
---@return integer?
local function tableOrigin(ast, graph, read, literal)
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
        if ast.kind[init] == 'call' or literal and ast.kind[init] == 'table' then return source end
        read = init
    end
    return nil
end

--- 查找局部表的调用来源。
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param read? integer
---@return integer?
function ls.vm.callResultOrigin(ast, graph, read)
    return tableOrigin(ast, graph, read)
end

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@return table<integer, integer>
local function memberWrites(ast, graph)
    local origins = graph.callMemberWrites
    if not origins then
        origins = {}
        for _, write in ipairs(graph.fieldWrites) do
            local receiver = ast.first[write.target]
            local key = ls.vm.getFixedFieldKey(ast, receiver)
            if ast.kind[receiver] == 'read' and type(key) == 'string' then
                local source = ls.vm.callResultOrigin(ast, graph, receiver)
                if not source then
                    source = graph.declaredInitializers[graph.definitions[receiver]]
                    if source and ast.kind[source] ~= 'table' then source = nil end
                end
                if source then origins[source] = math.max(origins[source] or 0, write.finish) end
            end
        end
        graph.callMemberWrites = origins
    end
    return origins
end

---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param origin integer
---@param value VM.Type
---@return boolean written
---@return integer? changedAfter
local function argumentWrites(vm, uri, ast, graph, origin, value)
    local args = value.aliases and value.arguments
    if not args or not graph.fieldWrites[1] then return false end
    local writes, start
    for i = 1, args.n do
        local source = vm.tableSources[args[i]]
        if source and source.uri == uri then
            writes = writes or memberWrites(ast, graph)
            if writes[source.node] then
                start = start or guide.getRange(ast, origin)
                if writes[source.node] > start then return writes[origin] ~= nil, start end
            end
        end
    end
    return writes ~= nil and writes[origin] ~= nil
end

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param node integer
---@param source VM.TableSource
---@param origin? integer
---@return VM.Value?
---@return boolean
local function refreshTable(context, uri, ast, node, source, origin)
    local original, ready = ls.vm.evaluateNode(context, uri, source.node)
    if not ready or not original or context.vm.tableSources[original] ~= source then return nil, false end
    return ls.vm.evaluateTableValue(context, uri, ast, original, nil, nil, node, nil, origin)
end

--- 只在读点能确认同一局部表的写入签名时，取最后一次设置的元表。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param node integer
---@return VM.Type?
---@return boolean
function ls.vm.metatableWriteAt(context, uri, ast, graph, node)
    local origin = tableOrigin(ast, graph, node, true)
    if not origin then return nil, true end
    local result, finish, uncertain
    for _, candidate in ipairs(graph.fieldReadWrites[node]) do
        local write = candidate.write
        local effect = write.effect
        if not effect?.record or tableOrigin(ast, graph, write.receiver, true) ~= origin then goto continue end
        local signature, record = writeSignature(context, uri, ast, write, true)
        if signature then
            record = writtenRecord(context, uri, ast, assert(ast.first[write.target]), signature, effect)
        end
        if record and record.metatable ~= nil then
            result, finish, uncertain = record, write.finish, candidate.conditional
        end
        ::continue::
    end
    if uncertain then return nil, false end
    local mt = result?.metatable
    local source = mt and context.vm.tableSources[mt]
    if source and source.uri == uri and finish and (memberWrites(ast, graph)[source.node] or 0) > finish then
        local updated, ready = refreshTable(context, uri, ast, node, source)
        if not ready then return nil, false end
        local current = ls.vm.createType('table')
        current.metatable = ls.vm.asType(updated)
        return current, true
    end
    return result, true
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
    local origin = ls.vm.callResultOrigin(ast, graph, node)
    if not origin then return value, true end
    local vm = context.vm
    local written, changedAfter = argumentWrites(vm, uri, ast, graph, origin, value)
    if not written and value.original and value.fallback and not value.classes then
        written = memberWrites(ast, graph)[origin] ~= nil
    end
    local effects = graph.callWrites and graph.fieldReadWrites[node]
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
    if not written and not changedAfter then return value, true end
    local record = ls.vm.asType(ls.vm.expandAliases(value))
    if not record then return value, true end
    local current = record.original or record
    local mt, base = record.metatable, record.fallback
    if changedAfter and mt then
        local source = vm.tableSources[mt]
        if source and source.uri == uri and (graph.callMemberWrites?[source.node] or 0) > changedAfter then
            local updated, complete = refreshTable(context, uri, ast, node, source)
            mt = ls.vm.asType(updated)
            if not complete or not mt then return nil, false end
            base = ls.vm.evaluateTypeField(vm, mt, '__index', uri)
        end
    end
    if written and not record.classes then
        local source = vm.tableSources[current]
        if not source or source.uri ~= uri then return value, true end
        local updated, complete = refreshTable(context, uri, ast, node, source, origin)
        if not complete or not updated then return nil, false end
        current = updated
    elseif mt == record.metatable then
        return value, true
    end
    if base or mt ~= nil then
        local result = ls.vm.createFallback(vm, uri, current, base, mt)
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
                        return vm:getNodeGraph(source, ast.root)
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
