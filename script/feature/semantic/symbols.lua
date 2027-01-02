local meta = require 'feature.diagnostic.meta'
local mods = require 'feature.semantic.modifiers'.masks

local scalarLiterals = ls.util.arrayToHash { 'integer', 'float', 'boolean', 'nil', 'string' }

---@class Feature.Semantic.State
---@field scope Scope
---@field vm VM
---@field uri Uri
---@field ast LuaParser.Ast
---@field graph VM.Graph
---@field parents table<integer, integer>
---@field writes Feature.WriteTargets
---@field libraries table<string, boolean>
---@field aliasLocals? Meta.AliasLocals

---@param value? VM.Value
---@return boolean
local function isFunction(value)
    return ls.vm.isFunctionSignature(value) or ls.vm.asType(value)?.type == 'function'
end

---@async
---@param value? VM.Value
---@return boolean
local function hasFunction(value)
    if isFunction(value) then return true end
    if not ls.vm.asUnion(value) and not ls.vm.asType(value)?.aliases then return false end
    value = ls.vm.expandAliases(value)
    local union = ls.vm.asUnion(value)
    if not union then return isFunction(value) end
    for _, member in union:each() do
        if isFunction(member) then return true end
    end
    return false
end

---@async
---@param state Feature.Semantic.State
---@param node integer
---@return VM.Value?
local function valueAt(state, node)
    local graph, vm, uri = state.graph, state.vm, state.uri
    local kind = state.ast.kind[node]
    if kind == 'name' or kind == 'param' or graph.localWriteTargets[node] or graph.globalWrites?[node] then
        if graph.reassignedLocals[node] and not graph.declaredTypes[node] and not graph.declaredReturnSlots[node] then
            local initial = graph.declaredInitializers[node]
            if not initial then return nil end
            return (vm:evaluate(uri, initial))
        end
        return (vm:evaluateDeclaration(uri, node))
    end
    if state.writes.assignments[node] then
        return (vm:evaluateFieldWrite(uri, node))
    end
    return (vm:evaluate(uri, node))
end

---@async
---@param state Feature.Semantic.State
---@param name string
---@return integer
local function globalModifier(state, name)
    local library = state.libraries[name]
    if library == nil then
        library = state.vm == state.scope.vm and meta.declaresGlobal(state.scope, name)
        state.libraries[name] = library
    end
    return library and mods.defaultLibrary or mods.global
end

--- 按读点、写入值或声明的推断结果分类一个标识符。
---@async
---@param state Feature.Semantic.State
---@param node integer
---@return string
---@return integer
return function (state, node)
    local ast, graph, writes = state.ast, state.graph, state.writes
    local kind = ast.kind[node]
    if kind == 'table-name' then
        local value = ast.first[node]
        if value and not scalarLiterals[ast.kind[value]]
        and (ast.kind[value] == 'function' or hasFunction(valueAt(state, value))) then
            return 'method', mods.declaration
        end
        return 'property', mods.declaration
    end
    local target = kind == 'field-name' and state.parents[node] or node
    local parent = state.parents[target]
    local declaration = kind == 'name' or kind == 'param' or writes.functions[target]
    local flags = declaration and mods.declaration or writes.assignments[target] and mods.modification or 0
    local defined = writes.functions[target] or writes.localFunctions[target]
    local called = ls.vm.isCall(ast.kind[parent]) and ast.first[parent] == target
    if kind == 'field-name' then
        if defined or called or ast.kind[target] == 'method' or ast.kind[target] == 'safe-method'
        or hasFunction(valueAt(state, target)) then
            return 'method', flags
        end
        return 'property', flags
    end
    if state.aliasLocals and kind == 'read' and not graph.definitions[node] then
        local token = state.aliasLocals[ast.data[node]]
        if token then return token, flags end
    end
    local global = ls.vm.sharedGlobalName(graph, ast, node)
    if global then flags = flags | globalModifier(state, global) end
    local binding = graph.definitions[node] or node
    if defined or hasFunction(valueAt(state, node)) then return 'function', flags end
    local name = ast.data[node]
    if name == '_ENV' then return 'variable', flags | mods.readonly end
    if not global and name == 'self' then return 'variable', flags | mods.definition end
    if ast.kind[binding] == 'param' then return 'parameter', flags end
    if graph.classTypes[binding] then return 'class', flags end
    local attr = ast.first[binding]
    if graph.constantLocals[binding] then
        flags = flags | mods.readonly
    elseif attr and ast.kind[attr] == 'attribute' and ast.data[attr] == 'close' then
        flags = flags | mods.abstract
    end
    return 'variable', flags
end
