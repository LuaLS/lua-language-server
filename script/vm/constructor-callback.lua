local selectBranch = require 'vm.constructor-branch'
local guide = require 'parser.guide'
---@type VM.SignatureOverloadAPI
local signatureOverload = require 'vm.signature-overload'

---@alias VM.CallbackSource 'type'|'field'|'argument'|'return'
---@alias VM.CallbackContext { source: VM.CallbackSource, node: integer, position?: integer, path?: (string|number|boolean)[], tables?: integer[] }

--- 取得表构造字段的静态键和初值，数组位置按顺序项计数。
---@param ast LuaParser.Ast
---@param field integer
---@param sequence integer
---@return string|number|boolean|nil key
---@return integer? value
function ls.vm.constructorField(ast, field, sequence)
    local kind = ast.kind[field]
    local child = ast.first[field]
    if kind == 'table-name' then return ast.data[field], child end
    if kind == 'table-item' then return sequence, child end
    if kind == 'table-index' then
        local value = ast.next[child]
        while ast.kind[child] == 'paren' do child = ast.first[child] end
        local key = ast.kind[child]
        if key == 'string' or key == 'integer' or key == 'float' or key == 'boolean' then
            return ast.data[child], value
        end
    end
    return nil, nil
end

---@param ast LuaParser.Ast
---@param node integer
---@return boolean
local function staticField(ast, node)
    while node do
        local kind = ast.kind[node]
        if kind == 'paren' then
            node = ast.first[node]
        elseif kind == 'field' or kind == 'index' or kind == 'safe-field' or kind == 'method' then
            node = ast.first[node]
            if ls.vm.getFixedFieldKey(ast, node) == nil then return false end
        else
            break
        end
    end
    return true
end

--- 记录明确赋值、实参和返回槽中通向回调的静态字段路径。
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param uses table<integer, integer>
function ls.vm.indexCallbackContexts(ast, graph, uses)
    local contexts = graph.callbackContexts
    local path, owners = {}, {}
    local pendingReturns = graph.pendingFlow and {} or nil
    ---@param node? integer
    ---@param source VM.CallbackSource
    ---@param target integer
    ---@param position? integer
    local function visit(node, source, target, position)
        while ast.kind[node] == 'paren' do node = ast.first[node] end
        local kind = ast.kind[node]
        if kind == 'table' then
            if pendingReturns and source == 'return' and #path == 0 then
                local scope = graph.fieldReadScopes[node]
                if scope then pendingReturns[scope] = true end
            end
            local sequence = 0
            local field = ast.first[node]
            while field do
                if ast.kind[field] == 'table-item' then sequence = sequence + 1 end
                local key, value = ls.vm.constructorField(ast, field, sequence)
                if key ~= nil and value
                and (not ast.tableFieldAnnotations[field] or not ls.vm.tableFieldDeclaration(ast, field)) then
                    path[#path+1] = key
                    visit(value, source, target, position)
                    path[#path] = nil
                end
                field = ast.next[field]
            end
            return
        end
        local fn, owner
        if kind == 'function' then
            fn = node
            owner = graph.functionParents[fn]
        elseif kind == 'read' and #path > 0 then
            fn = graph.declaredInitializers[graph.definitions[node]]
            if not fn or uses[fn] ~= 1 or graph.readOwners[node] == fn then return end
            owner = graph.readOwners[node]
        end
        if not fn then return end
        if source == 'return' then
            if not owner or owner == ast.root then return end
            target = owner
            owners[owner] = true
        end
        if contexts[fn] and (#path > 0 or source ~= 'type') then return end
        contexts[fn] = {
            source = source,
            node = target,
            position = position,
            path = #path > 0 and table.move(path, 1, #path, 1, {}) or nil,
        }
    end
    for field in pairs(ast.tableFieldAnnotations) do
        local annotation, value = ls.vm.tableFieldDeclaration(ast, field)
        if annotation and value then visit(value, 'type', annotation) end
    end
    for target, value in pairs(graph.declaredInitializers) do
        local annotation = graph.declaredTypes[target] or graph.declaredTypes[graph.definitions[target]]
        if value and (annotation or graph.classTypes[target]) then
            visit(value, 'type', annotation or graph.classTypes[target])
        end
    end
    for node in guide.eachKind(ast, 'return') do
        local value = ast.first[node]
        local position = 1
        while value do
            visit(value, 'return', node, position)
            position = position + 1
            value = ast.next[value]
        end
    end
    ---@param fn integer
    ---@return boolean
    local function factory(fn)
        if owners[fn] then return true end
        if pendingReturns?[fn] then graph:resolvePendingFlow(ast, fn) end
        local returns = graph.returnFlows[fn]?.returns
        if not returns then return false end
        for _, statement in ipairs(returns) do
            local value = ast.first[statement]
            while value do
                local item = value
                while ast.kind[item] == 'paren' do item = ast.first[item] end
                if ast.kind[item] == 'table' then return true end
                value = ast.next[value]
            end
        end
        return false
    end
    for _, write in ipairs(graph.fieldWrites or {}) do
        local value = write.initializer
        if type(value) == 'number' then
            local target = write.target
            local annotation = write.declaredType or graph.declaredTypes[target]
            if annotation then
                visit(value, 'type', annotation)
            elseif ast.kind[target] == 'field' or ast.kind[target] == 'index' or ast.kind[target] == 'method' then
                while ast.kind[value] == 'paren' do value = ast.first[value] end
                if (ast.kind[value] == 'table' or factory(value)) and staticField(ast, target) then
                    visit(value, 'field', target)
                end
            end
        end
    end
    for node in guide.eachKind(ast, 'call', 'safe-call') do
        local callee = ast.first[node]
        if not callee then goto CONTINUE end
        local method = ast.kind[callee] == 'method' or ast.kind[callee] == 'safe-method'
        local position = method and 2 or 1
        local argument = ast.next[callee]
        while argument do
            local value = argument
            while ast.kind[value] == 'paren' do value = ast.first[value] end
            if ast.kind[value] == 'table' then
                visit(value, 'argument', node, position)
            else
                local fn = value
                if ast.kind[value] == 'read' then
                    fn = graph.declaredInitializers[graph.definitions[value]]
                    if uses[fn] ~= 1 then fn = nil end
                end
                if fn and ast.kind[fn] == 'function' and not contexts[fn] and factory(fn) then
                    contexts[fn] = { source = 'argument', node = node, position = position }
                end
            end
            argument = ast.next[argument]
            position = position + 1
        end
        ::CONTINUE::
    end
end

---@param previous? VM.Signature
---@param current? VM.Value
---@return VM.Signature?
local function agree(previous, current)
    if not ls.vm.isSignature(current) or ls.vm.isSpeculative(current) then return nil end
    if not previous or previous == current then return current end
    if ls.vm.sameTypeMember(previous, current, { fieldCallbacks = {} }) then return previous end
    return nil
end

---@async
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param value? VM.Value
---@param site VM.CallbackContext
---@param hints? { selected?: true }
---@return VM.Value?
local function resolvePath(vm, uri, ast, value, site, hints)
    local current, present, _, complete = ls.vm.splitNil(value)
    if not complete or not present then return nil end
    local tables = site.tables
    if tables then current = selectBranch(vm, ast, tables[1], current) end
    if site.path then
        for step, key in ipairs(site.path) do
            local union = ls.vm.asUnion(current)
            local fields = union and ls.vm.createUnion()
            for i = 1, union?.n or 1 do
                local parent = current
                if union then parent = union[i] end
                if ls.vm.isSpeculative(parent) then return nil end
                if hints and union and ls.vm.valueType(parent) == 'function' then
                    hints.selected = true
                    goto nextParent
                end
                local member, ready, status = ls.vm.evaluateTypeField(vm, parent, key, uri)
                if not ready or status ~= 'found' then return nil end
                local nextValue, hasValue, _, known = ls.vm.splitNil(member)
                if not known or not hasValue then return nil end
                if fields then
                    fields:add(nextValue)
                else
                    current = nextValue
                end
                ::nextParent::
            end
            if fields and fields.n == 0 then return nil end
            if fields then current = fields:result() end
            if tables then current = selectBranch(vm, ast, tables[step+1], current) end
        end
    end
    return current
end

---@param previous? VM.Signature
---@param value? VM.Value
---@return VM.Signature?
---@async
local function agreeCallback(previous, value)
    local union = ls.vm.asUnion(value)
    if not union then return agree(previous, value) end
    if union.n == 0 then return nil end
    local callback = ls.vm.callbackBranch(value)
    if callback then return agree(previous, callback) end
    for _, member in union:each() do
        previous = agree(previous, member)
        if not previous then return nil end
    end
    return previous
end

---@param previous? VM.Type
---@param value? VM.Value
---@return VM.Type?
local function agreeRecord(previous, value)
    local current = ls.vm.asType(value)
    if not current or ls.vm.isSpeculative(current) then return nil end
    if not previous or previous == current then return current end
    if ls.vm.sameTypeMember(previous, current) then
        return ls.vm.asType(ls.vm.mergeEqualFieldSources(previous, current))
    end
    return nil
end

---@async
---@generic T
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param site VM.CallbackContext
---@param merge async fun(previous: T?, value: VM.Value?): T?
---@param hints? { selected?: true }
---@return T?
---@return boolean? undeclared
local function resolve(context, uri, ast, graph, site, merge, hints)
    local vm = context.vm
    local node = site.node
    if site.source == 'type' then
        local value, ready = ls.vm.evaluateType(vm, uri, node)
        if ready then return merge(nil, resolvePath(vm, uri, ast, value, site, hints)) end
    elseif site.source == 'field' then
        local value, ready, direction = ls.vm.callbackFieldDeclaration(vm, uri, node)
        if ready and not direction then return nil, true end
        if ready then return merge(nil, resolvePath(vm, uri, ast, value, site, hints)) end
    elseif site.source == 'argument' then
        local index = assert(site.position)
        local values, ready = signatureOverload.evaluateCallParameterValues(context, uri, ast, node, index, index)
        if not ready or not values then return nil end
        local shared
        for i = 1, values.n do
            shared = merge(shared, resolvePath(vm, uri, ast, values[i], site, hints))
            if not shared then return nil end
        end
        return shared
    elseif site.source == 'return' then
        local signature
        if graph.signatures[node] then
            signature = ls.vm.evaluateFunction(vm, uri, ast, graph, node)
        end
        if not signature or signature.canInferReturns then
            local owner = ls.vm.functionExpectedContext(ast, graph, node)
            if owner then
                signature = ls.vm.expectedCallback(context, uri, ast, graph, owner)
            elseif not graph.signatures[node] or signature?.canInferReturns then
                return nil, true
            end
        end
        if not signature then return nil end
        if ls.vm.isSpeculative(signature) then
            if not hints then return nil end
            hints.selected = true
        end
        local index = assert(site.position)
        local shared
        for _, candidate in ipairs(signature.signatures or { signature }) do
            local value = ls.vm.declaredReturnAt(vm, candidate, index)
            shared = merge(shared, resolvePath(vm, uri, ast, value, site, hints))
            if not shared then return nil end
        end
        return shared
    end
    return nil
end

--- 在本次求值中查询回调唯一的声明签名，避免嵌套上下文相互依赖。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param site VM.CallbackContext
---@return VM.Signature?
---@return boolean? undeclared
function ls.vm.expectedCallback(context, uri, ast, graph, site)
    local outer = context.callbacks
    local cached = outer?[site]
    if cached ~= nil then return cached or nil end
    local callbacks = outer or {}
    context.callbacks = callbacks
    callbacks[site] = false
    ---@type { selected?: true }?
    local hints = site.path and not context.diagnostic and {} or nil
    local result, undeclared = resolve(context, uri, ast, graph, site, agreeCallback, hints)
    if result and hints?.selected then
        local hint = ls.vm.speculate(result)
        if ls.vm.isSignature(hint) then result = hint end
    end
    callbacks[site] = result
    context.callbacks = outer
    return result, undeclared
end

--- 取得表构造式沿静态字段路径能确定的唯一声明类型。
---@async
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param site VM.CallbackContext
---@return VM.Type?
function ls.vm.expectedConstructorType(vm, uri, ast, site)
    if site.source == 'field' and not staticField(ast, site.node) then return nil end
    local graph = vm:getGraph(uri)
    if not graph then return nil end
    return (vm:withEvaluation(resolve, uri, ast, graph, site, agreeRecord))
end
