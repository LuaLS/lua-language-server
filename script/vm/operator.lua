local generic = require 'vm.generic'
local metamethod = require 'vm.metamethod'
local classCall = require 'vm.generic-class-call'

local unary = { ['-'] = 'unm', ['~'] = 'bnot', ['#'] = 'len' }
local binary = {
    ['+'] = 'add', ['-'] = 'sub', ['*'] = 'mul', ['/'] = 'div', ['//'] = 'idiv',
    ['%'] = 'mod', ['^'] = 'pow', ['&'] = 'band', ['|'] = 'bor', ['~'] = 'bxor',
    ['<<'] = 'shl', ['>>'] = 'shr', ['~>>'] = 'sar', ['..'] = 'concat',
    ['<'] = 'lt', ['>'] = 'lt', ['<='] = 'le', ['>='] = 'le',
}
local arity = { call = 0, eq = 2 }
for _, name in pairs(unary) do
    arity[name] = 1
end
for _, name in pairs(binary) do
    arity[name] = 2
end

---@alias VM.Operator { name: string, signature: integer, owner?: integer, missing: integer, result?: integer, invalid?: string, sameClassOperand?: true }
---@type table<LuaParser.Ast, table<integer, VM.Operator>>
local cache = setmetatable({}, { __mode = 'k' })

--- 确定操作数数量、类内简写的所属类和首个返回类型。
---@param ast LuaParser.Ast
---@param node integer
---@return VM.Operator
function ls.vm.operatorInfo(ast, node)
    local entries = cache[ast]
    if not entries then
        entries = {}
        cache[ast] = entries
    elseif entries[node] then
        return entries[node]
    end
    local name = ast.data[node]
    local signature = ast.next[ast.first[node]]
    local group = ast.first[signature]
    local count = 0
    local operand
    if ast.kind[group] == 'cat-generics' then
        group = ast.next[group]
    end
    if ast.kind[group] == 'cat-params' then
        local param = ast.first[group]
        operand = ast.first[param]
        if ast.kind[operand] == 'cat-entry-name' then
            operand = ast.next[operand]
        end
        while param do
            count = count + 1
            param = ast.next[param]
        end
        group = ast.next[group]
    end
    local missing = name == 'call' and 0 or (arity[name] or 0) - count
    local owner
    if missing > 0 or name == 'call' then
        local first = ast.annotationGroups[node]
        for index = node - 1, first or node, -1 do
            if ast.kind[index] == 'class' and ast.annotationGroups[index] == first then
                owner = index
                break
            end
        end
    end
    local invalid
    if not arity[name] then
        invalid = 'unknown-operator'
    elseif missing < 0 or (missing > 0 or name == 'call') and not owner then
        invalid = 'invalid-operator'
    end
    local entry = group and ast.first[group]
    local result = entry and ast.first[entry]
    local info = {
        name = name, signature = signature, owner = owner, missing = missing,
        result = result, invalid = invalid,
    }
    if  owner and missing == 1 and count == 1
    and ast.kind[operand] == 'cat-name' and ast.data[operand] == ast.data[owner] then
        local parameters = generic.declarationBody(ast, owner)
        local first = ast.first[parameters]
        if ast.kind[parameters] == 'cat-generics' and first then
            local _, _, default = ls.vm.genericParameter(ast, first)
            if not default then info.sameClassOperand = true end
        end
    end
    entries[node] = info
    return info
end

---@async
---@param vm VM
---@param source Uri
---@param info VM.Operator
---@param left? VM.Value
---@return VM.Signature?
local function bind(vm, source, info, left)
    if info.invalid then
        return nil
    end
    local owner = info.owner
    if not owner then
        return (ls.vm.evaluateFunctionType(vm, source, info.signature))
    end
    local ast = assert(vm.files[source])
    local name = ast.data[owner]
    local expected, bindings
    if ls.vm.isBasicType(name) then
        expected = ls.vm.typeValue(name)
    else
        local actual = ls.vm.asType(left)
        if not actual?.classes then
            return nil
        end
        for _, declaration in ipairs(vm:getBoundClasses(source, source, owner)) do
            if declaration.uri == source and declaration.node == owner then
                expected = vm:findAncestor(actual, declaration)
                bindings = generic.classBindings(vm, declaration, expected?.arguments)
                break
            end
        end
    end
    if not expected then
        return nil
    end
    if info.sameClassOperand and bindings and not bindings[name] then
        bindings = ls.util.tableMerge({ [name] = { expected, n = 1 } }, bindings)
    end
    local signature = ls.vm.evaluateFunctionType(vm, source, info.signature, nil, bindings)
    if signature then
        table.insert(signature.parameters, 1, { type = name, value = expected })
        if info.missing == 2 then
            signature.parameters[2] = { type = 'any' }
        end
    end
    return signature
end

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param declarations VM.Declarations
---@param arguments VM.ValuePack
---@return VM.Signature[]?
---@return VM.CallArguments?
local function selectOperators(context, uri, declarations, arguments)
    local vm = context.vm
    local candidates = {}
    for source, nodes in pairs(declarations) do
        local ast = assert(vm.files[source])
        for _, node in ipairs(nodes) do
            local signature = bind(vm, source, ls.vm.operatorInfo(ast, node), arguments[1])
            if signature then
                candidates[#candidates+1] = signature
            end
        end
    end
    if #candidates == 0 then
        return nil
    end
    ---@type VM.CallArguments
    local call = { arguments = arguments, tableLiterals = {}, tableValueNodes = {} }
    local ast = assert(vm.files[uri])
    local selected = ls.vm.selectCallOverloadSignatures(context, uri, ast, nil, candidates, call, true)
    if not selected or #selected == 0 then return nil end
    return selected, call
end

---@async
---@param context VM.Evaluation
---@param uri Uri
---@param declarations VM.Declarations
---@param arguments VM.ValuePack
---@return VM.Value?
---@return boolean
local function match(context, uri, declarations, arguments)
    local selected, call = selectOperators(context, uri, declarations, arguments)
    if not selected or not call then return nil, false end
    local ast = assert(context.vm.files[uri])
    local results = ls.vm.createUnion()
    for _, signature in ipairs(selected) do
        local pack, complete = ls.vm.evaluateSignatureCall(context, uri, ast, nil, signature, call)
        if not complete or not pack then
            return nil, false
        end
        results:add(pack[1])
    end
    return results:result(), true
end

--- 运算时从类表初始化值恢复其声明类型，不改变普通读取的表身份。
---@async
---@param vm VM
---@param operand? VM.Value
---@return VM.Value?
function ls.vm.operatorOperand(vm, operand)
    local uri, owner = classCall.owner(vm, operand)
    if uri and owner then
        local name = assert(vm.files[uri]).data[owner]
        return ls.vm.evaluateNamedType(vm, uri, name) or operand
    end
    return operand
end

---@async
---@param vm VM
---@param operand? VM.Value
---@return VM.Value?
local function declaredOperand(vm, operand)
    local mt = ls.vm.asType(ls.vm.asType(operand)?.metatable)
    if mt then
        if mt.classOrigin then return mt.classOrigin end
        if mt.classes then return mt end
    end
    return ls.vm.operatorOperand(vm, operand)
end

--- 按原顺序解析自定义运算符，仅在没有适用签名时反向匹配。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param symbol string
---@param operands VM.ValuePack
---@return VM.Value?
---@return boolean
function ls.vm.evaluateOperator(context, uri, symbol, operands)
    local name = (operands.n == 1 and unary or binary)[symbol]
    local declarations = name and context.vm.declarations['operator:' .. name]
    if declarations then
        local left = declaredOperand(context.vm, operands[1])
        local right = declaredOperand(context.vm, operands[2])
        local args = operands
        if left ~= operands[1] or right ~= operands[2] then
            args = { left, right, n = operands.n }
        end
        local result, matched = match(context, uri, declarations, args)
        if not matched and operands.n == 2 then
            result, matched = match(context, uri, declarations, { right, left, n = 2 })
        end
        if matched then return result, true end
    end
    if not name then return nil, false end
    return metamethod.evaluate(context, uri, name, operands)
end

--- 判断显式运算符签名是否允许这组操作数，没有匹配声明时返回空值。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param name string
---@param left? VM.Value
---@param right? VM.Value
---@return boolean?
local function declaredSupport(context, uri, name, left, right)
    local declarations = context.vm.declarations['operator:' .. name]
    if not declarations then return nil end
    local n = arity[name]
    left = declaredOperand(context.vm, left)
    if n == 2 then right = declaredOperand(context.vm, right) end
    local selected = selectOperators(context, uri, declarations, { left, right, n = n })
    if not selected and n == 2 then
        selected = selectOperators(context, uri, declarations, { right, left, n = 2 })
    end
    if not selected then return nil end
    for _, signature in ipairs(selected) do
        if not signature.noReturn then return true end
    end
    return false
end

return { unary = unary, binary = binary, declaredSupport = declaredSupport }
