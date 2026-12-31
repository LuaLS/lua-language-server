local callArguments = require 'vm.call-arguments'
local signatureInfo = require 'vm.signature'
local guide = require 'parser.guide'

---@class VM.Graph
---@field lookupCallbacks? table<integer, VM.LookupCallback>

---@alias VM.LookupCallback { callee: integer, position: integer, name: string, key: integer }

local literalKeys = {
    string = true, integer = true, float = true, boolean = true, ['field-name'] = true,
}

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param key integer
---@return boolean
local function independentKey(ast, graph, key)
    if literalKeys[ast.kind[key]] then return true end
    if ast.kind[key] ~= 'read' then return false end
    local binding = graph.definitions[key]
    if not binding or graph.reassignedLocals[binding] or graph.capturedWrites[binding]
    or graph.castTargets[binding] then return false end
    return graph.parameters[binding]?.typeNode ~= nil or graph.declaredTypes[binding] ~= nil
        or literalKeys[ast.kind[graph.declaredInitializers[binding]]] == true
end

---@param ast LuaParser.Ast
---@param arg integer
---@return table<string, integer|false>?
local function namedCallbacks(ast, arg)
    local fields = {}
    local field = ast.first[arg]
    while field do
        local kind = ast.kind[field]
        if kind == 'table-index' then return nil end
        if kind == 'table-name' then
            local name, fn = ast.data[field], ast.first[field]
            if fields[name] == nil and ast.kind[fn] == 'function' and ast.first[ast.first[fn]] then
                fields[name] = fn
                for _, annotation in ipairs(ast.tableFieldAnnotations[field] or {}) do
                    if ast.kind[annotation] == 'cat-type' then fields[name] = false end
                end
            else
                fields[name] = false
            end
        end
        field = ast.next[field]
    end
    return fields
end

--- 登记未重绑局部结果的唯一索引读取及构造参数中的内联函数。
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param access integer
---@param binding integer
---@param initializer integer
function ls.vm.indexLookupCallbacks(ast, graph, access, binding, initializer)
    if ast.data[binding] == '_ENV' or graph.reassignedLocals[binding] or graph.capturedWrites[binding]
    or graph.declaredTypes[binding] or graph.classTypes[binding] or graph.castTargets[binding]
    or graph.fieldWritesByNode[access] then return end
    local callee = ast.first[initializer]
    if not callee or ast.kind[callee] == 'method' then return end
    local receiver = ast.first[access]
    local key = ast.next[receiver]
    if not key or not independentKey(ast, graph, key) then return end
    local arg, position = ast.next[callee], 1
    while arg do
        if ast.kind[arg] == 'table' then
            for name, fn in pairs(namedCallbacks(ast, arg) or {}) do
                if fn and graph.readOwners[receiver] ~= fn then
                    graph.lookupCallbacks = graph.lookupCallbacks or {}
                    graph.lookupCallbacks[fn] = {
                        callee = callee, position = position, name = name, key = key,
                    }
                end
            end
        end
        arg, position = ast.next[arg], position + 1
    end
end

---@async
---@param vm VM
---@param signature VM.Signature
---@param site VM.LookupCallback
---@param index integer
---@return string?
local function callbackGeneric(vm, signature, site, index)
    local uri = signature.uri
    local ast = uri and vm.files[uri]
    local entry = signature.parameters[site.position]
    if not uri or not ast or not entry?.expression then return nil end
    local expression = entry.expression
    if ast.kind[expression] == 'cat-intersection' then
        local _, record = signatureInfo.genericRecord(ast, expression, signature.generics)
        if not record then return nil end
        expression = record
    end
    local fields = ls.vm.recordFieldNodes(ast, expression)
    if not fields or ls.vm.indexTableFieldNodes(ast, expression) then return nil end
    local target
    for _, field in ipairs(fields) do
        if field.name == site.name then
            if target then return nil end
            target = field.type
        end
    end
    if not target or ast.kind[target] ~= 'cat-function' or ast.kind[ast.first[target]] == 'cat-generics' then
        return nil
    end
    local callback, ready = ls.vm.evaluateFunctionType(vm, uri, target, nil, nil, signature.generics)
    local param = callback?.parameters[index]
    if not ready or not param?.generic or param.optional or param.variadic or param.spread
    or signature.generics[param.type] ~= true then return nil end
    for _, field in ipairs(fields) do
        if field.type ~= target and ls.vm.signatureUsesGeneric(ast, field.type, param.type) then return nil end
    end
    return param.type
end

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param site VM.LookupCallback
---@param signature VM.Signature
---@param call VM.CallArguments
---@param generic string
---@return boolean
local function returnsIndex(context, uri, ast, site, signature, call, generic)
    local result = signature.returns[1]
    local expression = result?.expression
    if not expression or result.spread or result.variadic then return false end
    local value, complete = ls.vm.inferExpectedParameter(context, uri, ast, signature, result, call, site.position)
    if not complete then return false end
    local map = ls.vm.asType(ls.vm.expandAliases(value))
    if not map or map.fields?[1] then return false end
    if map.fallback then
        local raw = map.original
        if not raw or raw.type ~= 'table' or raw.classes or raw.indexer or raw.indexers
        or raw.array or raw.tuple or raw.fallback then return false end
        map = map.fallback
    end
    if ls.vm.valueType(map.indexer?[1]) ~= 'any' then return false end
    local origin = assert(signature.uri)
    local source = assert(context.vm.files[origin])
    local key = ls.vm.indexTableNodes(source, expression, context.vm, origin)
    if not key then
        local sources = map.indexerSources?[origin]
        if not sources or #sources ~= 1 then return false end
        key = sources[1]
    end
    if source.kind[key] ~= 'cat-name' or source.data[key] ~= generic then return false end
    local first, last = guide.getRange(source, expression)
    local start, finish = guide.getRange(source, key)
    return first <= start and finish <= last
end

--- 用返回字典的唯一键读取反推与索引共用泛型的回调参数。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param site VM.LookupCallback
---@param index integer
---@return VM.Value?
function ls.vm.lookupCallbackInput(context, uri, ast, site, index)
    local vm = context.vm
    local callee, ready = vm:evaluate(uri, site.callee)
    local callable = ready and ls.vm.resolveCallSite(vm, uri, site.callee, callee)
    if not callable then return nil end
    local call, complete = ls.vm.evaluateCallArguments(context, uri, ast, site.callee, site.position)
    if not complete or not call or call.arguments.alternatives then return nil end
    local candidates = callable.signatures
    if candidates then
        local input = callArguments.forContext(call, site.position)
        candidates = ls.vm.selectCallOverloadSignatures(context, uri, ast, site.callee, candidates, input)
        if not candidates then return nil end
    else
        candidates = { callable }
    end
    local found
    for _, signature in ipairs(candidates) do
        local generic = callbackGeneric(vm, signature, site, index)
        if generic then
            if found or not returnsIndex(context, uri, ast, site, signature, call, generic) then return nil end
            found = true
        elseif not signature.parameters[site.position]?.generic then
            return nil
        end
    end
    if not found then return nil end
    if ast.kind[site.key] == 'field-name' then return ast.data[site.key] end
    local value, known = vm:evaluate(uri, site.key)
    if known then return value end
end
