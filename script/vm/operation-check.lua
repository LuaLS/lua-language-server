local operators = require 'vm.operator'
local metamethod = require 'vm.metamethod'
local classCall = require 'vm.generic-class-call'
local classField = require 'vm.class-field'

local maxCombinations = 256
local numeric = { number = true, integer = true, float = true }
local bitwise = { band = true, bor = true, bxor = true, shl = true, shr = true, sar = true, bnot = true }
local uncertain = { any = true, unknown = true, never = true, truly = true, falsy = true, userdata = true, lightuserdata = true, cdata = true }

---@async
---@param value? VM.Value
---@return string?
local function base(value)
    if ls.vm.isSpeculative(value) then return nil end
    local name = ls.vm.primitiveBase(value) or ls.vm.valueType(value)
    if uncertain[name] or not ls.vm.isBasicType(name) then return nil end
    return name
end

---@async
---@param vm VM
---@param uri Uri
---@param value? VM.Value
---@param name string
---@param callee integer
---@return boolean?
local function callable(vm, uri, value, name, callee)
    if name == 'function' then return true end
    if value == nil then return nil end
    if ls.vm.asType(value)?.metatable or vm.graphs[uri]?.recordWrites then
        local resolved, complete = ls.vm.resolveTableCall(vm, value, uri, callee)
        if resolved then return true end
        if not complete then return nil end
    end
    local source, owner = classCall.owner(vm, value)
    if name == 'table' and not getmetatable(value) then
        local origin = vm.tableSources[value]
        if not origin then return nil end
        local ast = assert(vm.files[uri])
        while ast.kind[callee] == 'paren' do callee = ast.first[callee] end
        local expression = callee
        if ast.kind[callee] == 'read' then
            local graph = vm:getBindings(uri)
            expression = graph?.declaredInitializers[graph.definitions[callee]]
        end
        if not owner and (origin.uri ~= uri or origin.node ~= expression) then return nil end
        local kind = ast.kind[expression]
        if (kind == 'field' or kind == 'safe-field')
        and ls.vm.getFixedFieldKey(ast, ast.first[expression]) == nil then return nil end
    end
    if source and owner then
        value = classCall.tableType(vm, source, owner) or value
    end
    if not ls.vm.asType(value)?.classes then
        local classes = classField.basicTypeClasses(vm, uri, value)
        if not classes and (name == 'integer' or name == 'float') then
            classes = classField.basicTypeClasses(vm, uri, ls.vm.typeValue('number'))
        end
        if classes then
            value = ls.vm.createType(name, classes)
        elseif name == 'table' and ls.vm.asType(value)?.type == 'table' then
            return nil
        else
            return false
        end
    end
    local signatures, complete = ls.vm.classCallOverloads(vm, value)
    if complete then return signatures ~= nil end
end

---@param name string
---@param value? VM.Value
---@param bits boolean?
---@param version string
---@return boolean
local function convertible(name, value, bits, version)
    if numeric[name] then
        return not bits or type(value) ~= 'number' or math.tointeger(value) ~= nil
    end
    if name ~= 'string' then return false end
    if bits and version ~= 'Lua 5.3' and version ~= 'LuaJIT' then return false end
    if type(value) ~= 'string' then return true end
    local number = tonumber(value)
    return number ~= nil and (not bits or math.tointeger(number) ~= nil)
end

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param name string
---@param left? VM.Value
---@param right? VM.Value
---@param callee? integer
---@return boolean?
local function supports(context, uri, name, left, right, callee)
    local a = base(left)
    if not a then return nil end
    if callee then return callable(context.vm, uri, left, a, callee) end
    local unary = name == 'unm' or name == 'bnot' or name == 'len'
    local b = unary and a or base(right)
    if not b then return nil end
    local comparison = name == 'lt' or name == 'le'
    local bits = bitwise[name]
    if name == 'len' then
        if a == 'string' then return true end
    elseif name == 'concat' then
        if (a == 'string' or numeric[a]) and (b == 'string' or numeric[b]) then return true end
    elseif comparison and a == 'string' and b == 'string' then
        return true
    elseif numeric[a] and numeric[b] and (not bits
    or (type(left) ~= 'number' or math.tointeger(left)) and (type(right) ~= 'number' or math.tointeger(right))) then
        return true
    elseif name == 'unm' and a == 'imaginary' then
        return true
    end
    local declared = operators.declaredSupport(context, uri, name, left, right)
    if declared ~= nil then return declared end
    local _, supported = metamethod.resolve(context.vm, uri, name, left, right)
    if supported ~= nil then return supported end
    local version = assert(context.vm.files[uri]).version
    if name == 'len' then return a == 'table' end
    if comparison or name == 'concat' then
        if name == 'le' and (version == 'LuaJIT' or version <= 'Lua 5.3') then
            local lt = operators.declaredSupport(context, uri, 'lt', right, left)
            if lt ~= nil then return lt end
            local _, allowed = metamethod.resolve(context.vm, uri, 'lt', right, left)
            return allowed == true
        end
        return false
    end
    return convertible(a, left, bits, version) and (unary or convertible(b, right, bits, version))
end

--- 返回不支持该操作的一组操作数，宽松模式要求排除所有组合。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param name string
---@param left? VM.Value
---@param right? VM.Value
---@param options? table
---@param callee? integer
---@param paired? VM.ValuePack[]
---@return boolean
---@return VM.Value?
---@return VM.Value?
local function invalid(context, uri, name, left, right, options, callee, paired)
    local aUnion, bUnion = ls.vm.asUnion(left), ls.vm.asUnion(right)
    local choices = aUnion or bUnion
    if not choices then
        return supports(context, uri, name, left, right, callee) == false, left, right
    end
    if aUnion and bUnion and aUnion.n * bUnion.n > maxCombinations then return false end
    local weak = options?.weakUnion
    local failed, first, second
    for i = 1, paired and #paired or choices.n do
        local a, b = left, right
        if paired then
            local complete
            a, complete = ls.vm.expandAliases(paired[i][1])
            if not complete then return false end
            b, complete = ls.vm.expandAliases(paired[i][2])
            if not complete then return false end
            if ls.vm.isSpeculative(a) or ls.vm.isSpeculative(b)
            or options?.weakNil and (a == nil or b == nil) then goto continue end
        else
            local member = choices[i]
            if ls.vm.isSpeculative(member)
            or member == nil and (name == 'call' or options?.weakNil) then goto continue end
            if aUnion then a = member else b = member end
        end
        local bad, x, y = invalid(context, uri, name, a, b, options, callee)
        if not bad then
            if weak then return false end
        elseif not weak then
            return true, x, y
        elseif not failed then
            failed, first, second = true, x, y
        end
        ::continue::
    end
    return failed == true, first, second
end

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param node integer
---@param value VM.Value
---@param options? table
---@return boolean
---@return VM.Value?
local function invalidCall(context, uri, ast, node, value, options)
    local callee = ast.first[node]
    local complete
    if ls.vm.hasSafeChain(ast, node) then
        local present, skipped
        value, present, skipped, complete = ls.vm.splitChain(context.vm, uri, callee, value, ast.kind[node] == 'safe-call')
        if not complete or not present then return false end
    else
        value, complete = ls.vm.expandAliases(value)
        if not complete then return false end
    end
    return invalid(context, uri, 'call', value, nil, options, callee)
end

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param node integer
---@param options? table
---@return boolean
---@return VM.Value?
---@return VM.Value?
local function invalidOperator(context, uri, ast, node, options)
    local symbol = ast.data[node]
    local kind = ast.kind[node]
    local first = ast.first[node]
    if kind == 'assignment-operator' then
        symbol = symbol:sub(1, -2)
        first = ast.next[node]
    end
    local unary = kind == 'unary'
    local name = (unary and operators.unary or operators.binary)[symbol]
    if not name or not first or ast.incompleteOperations?[node] then return false end
    local a, complete = ls.vm.evaluateNode(context, uri, first)
    if not complete then return false end
    a, complete = ls.vm.expandAliases(a)
    if not complete then return false end
    if unary then return invalid(context, uri, name, a, nil, options) end
    local second = ast.next[first]
    if not second then return false end
    local b
    b, complete = ls.vm.evaluateNode(context, uri, second)
    if not complete then return false end
    b, complete = ls.vm.expandAliases(b)
    if not complete then return false end
    local reverse = symbol == '>' or symbol == '>='
    if reverse then
        a, b = b, a
        first, second = second, first
    end
    local paired
    if kind == 'binary' then
        local left, right = ls.vm.asUnion(a), ls.vm.asUnion(b)
        if left and right and left.n * right.n <= maxCombinations then
            paired = ls.vm.projectOperandPairs(context.vm, uri, ast, first, second, left)
        end
    end
    local bad, x, y = invalid(context, uri, name, a, b, options, nil, paired)
    if reverse then return bad, y, x end
    return bad, x, y
end

--- 排除无需进行运算检查的逻辑运算和相等比较。
---@param kind string
---@param symbol string
---@return boolean
local function isOperator(kind, symbol)
    return kind == 'assignment-operator' or (kind == 'unary' and operators.unary or operators.binary)[symbol] ~= nil
end

return { invalidCall = invalidCall, invalidOperator = invalidOperator, isOperator = isOperator }
