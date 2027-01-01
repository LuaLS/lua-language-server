---@class VM.SignatureInferenceScope
---@field uri Uri
---@field generics table<string, true|integer>
---@field bindings? table<string, VM.ValuePack?>
---@field parent? VM.SignatureInferenceScope
---@field forwardings? table<string, { scope: VM.SignatureInferenceScope, node: integer }>

---@class VM.SignatureInference
---@field vm VM
---@field signature VM.Signature
---@field scope VM.SignatureInferenceScope
---@field bindings table<string, VM.ValuePack?>
---@field receiverBindings? table<string, VM.ValuePack?>
---@field packs table<string, VM.ValuePack?>
---@field dependentInputs? table<string, { expression: integer, check: integer, index: integer }[]>
---@field inputChecks? table<integer, integer|false>
---@field callbackInputs table<string, VM.ValuePack?>
---@field checkingExpression? integer
---@field callbackChecks? table<integer, table<string, VM.ValuePack?>>
---@field callbackOutputs table<string, VM.Union>
---@field constraints table<string, VM.ValuePack?>
---@field openGenerics? table<string, true|integer>
---@field aliasPath table<string, true>
---@field callUri? Uri
---@field ambiguousCallbacks? table<integer, true>
---@field tableValueNodes? table<table, integer>
local Inference = Class 'VM.SignatureInference'
local classCall = require 'vm.generic-class-call'

---@param vm VM
---@param signature VM.Signature
---@param callUri? Uri
---@param tableValueNodes? table<table, integer>
function Inference:__init(vm, signature, callUri, tableValueNodes)
    self.callUri = callUri
    self.tableValueNodes = tableValueNodes
    self.vm = vm
    self.signature = signature
    self.scope = {
        uri = assert(signature.uri),
        generics = signature.generics,
        bindings = signature.outerBindings,
    }
    self.bindings = {}
    self.packs = {}
    self.callbackInputs = {}
    self.callbackOutputs = {}
    self.constraints = {}
    self.aliasPath = {}
end

---@async
---@param vm VM
---@param declaration VM.TypeDeclaration
---@param value? VM.Value
---@return VM.ValuePack?
local function instanceArguments(vm, declaration, value)
    local class = classCall.argumentClass(vm, value)
    if not class then return nil end
    return vm:findAncestor(class, declaration)?.arguments
end

--- 按形参所指的类声明读取实例或类表的类型实参，联合值的每个成员都须匹配该声明。
---@async
---@param vm VM
---@param declaration VM.TypeDeclaration
---@param value? VM.Value
---@return VM.ValuePack?
function ls.vm.classArgumentTypes(vm, declaration, value)
    local union = ls.vm.asUnion(value)
    if not union then return instanceArguments(vm, declaration, value) end
    ---@type VM.Union[]
    local slots = {}
    for _, member in union:each() do
        local arguments = instanceArguments(vm, declaration, member)
        if not arguments or #slots > 0 and arguments.n ~= #slots then return nil end
        for index = 1, arguments.n do
            local slot = slots[index] or ls.vm.createUnion()
            slot:add(arguments[index])
            slots[index] = slot
        end
    end
    local result = { n = #slots }
    for index, slot in ipairs(slots) do
        result[index] = slot:result()
    end
    return result
end

--- 提取形参中唯一带类型实参的类分支，保留其他分支供赋值检查。
---@async
---@param value? VM.Value
---@return VM.Type?
function ls.vm.genericParameterClass(value)
    local expanded, complete = ls.vm.expandAliases(value)
    if not complete then return nil end
    local union = ls.vm.asUnion(expanded)
    local result = ls.vm.asType(expanded)
    if union then
        for _, member in union:each() do
            local class = ls.vm.asType(member)
            if class?.arguments and class?.classes then
                if result then return nil end
                result = class
            end
        end
    end
    if result?.arguments and result?.classes and #result.classes == 1 then return result end
    return nil
end

---@async
---@param value? VM.Value
---@return boolean
local function knownArgument(value)
    local expanded, complete = ls.vm.expandAliases(value)
    if not complete then return false end
    local members = ls.vm.asUnion(expanded) or { expanded, n = 1 }
    for i = 1, members.n do
        local member = members[i]
        local kind = ls.vm.asType(member)?.type
        if kind == 'any' or kind == 'unknown' or kind == 'never' or ls.vm.isSpeculative(member) then
            return false
        end
    end
    return true
end

--- 独立输入绑定后，才用交集的裸泛型接收实参，并保留依赖侧供本次调用检查。
---@async
---@param arguments VM.ValuePack
---@return boolean
function Inference:bindDependentInputs(arguments)
    local checks = {}
    self.inputChecks = checks
    for name, inputs in pairs(assert(self.dependentInputs)) do
        if self.bindings[name] or self.receiverBindings?[name]
        or self.callbackInputs[name] or self.callbackOutputs[name] then goto continue end
        for _, input in ipairs(inputs) do
            local index = input.index
            local actual = arguments[index]
            if index > arguments.n or arguments.variadic and index == arguments.n
            or not knownArgument(actual) or ls.vm.pendingCallback(actual) then
                checks[input.expression] = false
            elseif not self:addCandidate(self.scope, name, actual) then
                return false
            end
        end
        local binding = self.bindings[name]
        if not self.constraints[name] then
            local known = binding and knownArgument(binding[1])
            for _, input in ipairs(inputs) do
                if checks[input.expression] == nil then
                    checks[input.expression] = known and input.check or false
                end
            end
        end
        ::continue::
    end
    return true
end

--- 检查其他输入确定的类型实参与实例上对应位置的类型是否没有交集。
---@async
---@param vm VM
---@param actual? VM.Value
---@param original VM.Type
---@param expected? VM.Value
---@return boolean
function ls.vm.classArgumentConflict(vm, actual, original, expected)
    local class = ls.vm.genericParameterClass(expected)
    local declaration = original.classes?[1]
    local target = class?.classes?[1]
    if not declaration or not target or declaration.uri ~= target.uri or declaration.node ~= target.node then
        return false
    end
    local before, after = original.arguments, class?.arguments
    if not before or not after or before.n ~= after.n then return false end
    local expanded, complete = ls.vm.expandAliases(actual)
    if not complete then return false end
    local members = ls.vm.asUnion(expanded) or { expanded, n = 1 }
    for index = 1, members.n do
        local member = members[index]
        if ls.vm.isSpeculative(member) then return false end
        local arguments = instanceArguments(vm, declaration, member)
        if not arguments or arguments.n ~= after.n then return false end
        local conflict = false
        for i = 1, after.n do
            if not ls.vm.sameTypeMember(before[i], after[i])
            and knownArgument(after[i]) and knownArgument(arguments[i]) then
                local common, ready = ls.vm.intersectTypes(arguments[i], after[i])
                if ready and ls.vm.asType(common)?.type == 'never' then
                    conflict = true
                    break
                end
            end
        end
        if not conflict then return false end
    end
    return members.n > 0
end

--- 仅为泛型类实参检查，从实际提供的普通变参收集独立输入。
---@async
---@param call VM.CallArguments
---@param offset integer
---@param classes table<integer, VM.Type>
---@param expanded? boolean
---@return boolean
function Inference:collectVariadicInputs(call, offset, classes, expanded)
    local signature = self.signature
    if signature.forwardedParameters then return true end
    local slot = #signature.parameters
    local entry = signature.parameters[slot]
    local expression = signature.variadicExpression
    local name
    if expression then
        slot = slot + 1
    elseif entry?.variadic and not entry.genericPack then
        expression = entry.expression
        if entry.generic then name = entry.type end
    end
    if classes[slot] or not expression and not name then return true end
    local arguments = call.arguments
    local last = arguments.n - (arguments.variadic and 1 or 0)
    for index = slot + offset, last do
        if name then
            if not self:addCandidate(self.scope, name, arguments[index]) then return false end
        elseif expression then
            local actual = arguments[index]
            local literal = call.tableLiterals?[index]
            if expanded then
                actual = ls.vm.createArray(actual)
                literal = nil
            end
            if not self:inferCompoundArgument(self.scope, expression, actual, literal) then return false end
        end
    end
    return true
end

--- 从实例对应的泛型父类取实参，后续方法参数只能检查这些绑定。
---@async
---@param expression integer
---@param actual? VM.Value
---@return boolean complete
function Inference:inferClassReceiver(expression, actual)
    local vm, scope = self.vm, self.scope
    local ast = assert(vm.files[scope.uri])
    local head = ast.first[expression]
    if ast.kind[expression] ~= 'cat-generic' or ast.kind[head] ~= 'cat-name' then return true end
    local expanded, complete = ls.vm.expandAliases(actual)
    if not complete then return false end
    local class = ls.vm.asType(expanded)
    if not class or not class.classes then return true end
    local declarations, isClass = vm:getTypeDeclarations(scope.uri, ast.data[head], true)
    if not isClass or #declarations ~= 1 then return true end
    local arguments = vm:findAncestor(class, declarations[1])?.arguments
    if not arguments then return true end
    local node = ast.next[head]
    for index = 1, arguments.n do
        if not node then break end
        if not self:inferCompoundArgument(scope, node, arguments[index]) then return false end
        node = ast.next[node]
    end
    self.receiverBindings = ls.util.tableMerge({}, self.bindings)
    return true
end

local tableType = ls.vm.createType('table')

---@async
---@param left? VM.Value
---@param right? VM.Value
---@return boolean?
local function moreSpecific(left, right)
    while true do
        local a, b = ls.vm.asType(left), ls.vm.asType(right)
        if a?.type == 'table' and b?.type == 'table' then
            local plainA = ls.vm.sameTypeMember(a, tableType)
            local plainB = ls.vm.sameTypeMember(b, tableType)
            if plainA ~= plainB then return plainB end
        end
        if not a?.array or not b?.array then return ls.vm.isMoreSpecific(left, right) end
        left, right = a.array[1], b.array[1]
    end
end

---@async
---@param vm VM
---@param signature VM.Signature
---@return VM.Signature
local function callbackInstance(vm, signature)
    if signature.passthrough and signature.inferredParams then
        return ls.vm.contextSignature(vm, signature)
    end
    return signature
end

---@alias VM.InferenceBranch { node: integer, value?: VM.Value, generic: boolean }

---@async
---@param inference VM.SignatureInference
---@param scope VM.SignatureInferenceScope
---@param ast LuaParser.Ast
---@param node? integer
---@param bindings table<string, VM.ValuePack?>
---@param branches VM.InferenceBranch[]
---@return boolean
local function collectBranches(inference, scope, ast, node, bindings, branches)
    while ast.kind[node] == 'cat-paren' or ast.kind[node] == 'cat-described' do
        node = ast.first[node]
    end
    if not node then return false end
    if ast.kind[node] == 'cat-union' then
        local left = ast.first[node]
        return collectBranches(inference, scope, ast, left, bindings, branches)
           and collectBranches(inference, scope, ast, ast.next[left], bindings, branches)
    end
    if ast.kind[node] == 'cat-optional' then
        local empty = ast.data[node] == '~' and ls.vm.speculate(nil) or nil
        branches[#branches+1] = { node = node, value = empty, generic = false }
        return collectBranches(inference, scope, ast, ast.first[node], bindings, branches)
    end
    local value, complete = ls.vm.evaluateType(inference.vm, scope.uri, node, nil, bindings)
    if not complete then return false end
    branches[#branches+1] = { node = node, value = value, generic = inference:usesGeneric(scope, node) }
    return true
end

---@async
---@param self VM.SignatureInference
---@param scope VM.SignatureInferenceScope
---@param bindings table<string, VM.ValuePack?>
---@param branch VM.InferenceBranch
---@param member? VM.Value
---@param tableLiteral? true
---@return boolean?
local function matchesCallbackClass(self, scope, bindings, branch, member, tableLiteral)
    if not next(self.constraints) or type(member) ~= 'table' then return false end
    local shape = ls.vm.expandAliases(branch.value)
    if not ls.vm.isSignature(shape) and not ls.vm.asType(shape)?.fields then return false end
    local candidate = New 'VM.SignatureInference' (self.vm, self.signature, self.callUri, self.tableValueNodes)
    candidate.constraints = self.constraints
    candidate.receiverBindings = self.receiverBindings
    candidate.aliasPath = self.aliasPath
    candidate.recordRead = self.recordRead
    candidate.callbackChecks = {}
    candidate.checkingExpression = branch.node
    if not candidate:inferCompoundArgument(scope, branch.node, member, tableLiteral) then return nil end
    local checks = candidate:checkedCallbackClasses()[branch.node]
    if not checks then return false end
    local types = ls.util.tableMerge(ls.util.tableMerge({}, bindings), checks)
    local target, ready = ls.vm.evaluateType(self.vm, scope.uri, branch.node, nil, types)
    if not ready then return nil end
    return ls.vm.canCast(self:branchInput(member, target, tableLiteral), target, { matchGeneric = true })
end

---@async
---@param self VM.SignatureInference
---@param scope VM.SignatureInferenceScope
---@param bindings table<string, VM.ValuePack?>
---@param branches VM.InferenceBranch[]
---@param member? VM.Value
---@param tableLiteral? true
---@return integer?
local function preferredBranch(self, scope, bindings, branches, member, tableLiteral)
    local matches = {}
    local best
    local cache = type(member) == 'table' and self.vm.tableSources[member] and {} or nil
    for _, branch in ipairs(branches) do
        local actual = self:branchInput(member, branch.value, tableLiteral, cache)
        local compatible
        if branch.generic then
            compatible = ls.vm.canCast(actual, branch.value, { matchGeneric = true })
            if compatible == false then
                compatible = matchesCallbackClass(self, scope, bindings, branch, member, tableLiteral)
            end
        else
            compatible = ls.vm.isSubtype(actual, branch.value)
            if compatible and ls.vm.valueType(branch.value) == 'any' then return nil end
        end
        if compatible == nil then return nil end
        if compatible then
            if branch.generic and (not best or moreSpecific(branch.value, best.value)) then best = branch end
            matches[#matches+1] = branch
        end
    end
    if not best then return nil end
    for _, branch in ipairs(matches) do
        if branch ~= best and not moreSpecific(best.value, branch.value) then return nil end
    end
    return best.node
end

--- 从实参唯一匹配或约束更具体的联合分支提取泛型候选。
---@async
---@param scope VM.SignatureInferenceScope
---@param node integer
---@param actual? VM.Value
---@param tableLiteral? true
---@param side? VM.CallbackSlot
---@param typeName? boolean
---@return boolean complete
function Inference:inferUnionBranches(scope, node, actual, tableLiteral, side, typeName)
    local bindings = ls.util.tableMerge({}, scope.bindings or {})
    for name in pairs(scope.generics) do
        bindings[name] = self.constraints[name] or { ls.vm.typeValue('any'), n = 1 }
    end
    local branches = {}
    if not collectBranches(self, scope, assert(self.vm.files[scope.uri]), node, bindings, branches) then return true end
    local expanded, complete = ls.vm.expandAliases(actual)
    if not complete then return false end
    local members = ls.vm.asUnion(expanded) or { expanded, n = 1 }
    for i = 1, members.n do
        local member = members[i]
        if ls.vm.isSignature(member) then member = callbackInstance(self.vm, member) end
        local branch = preferredBranch(self, scope, bindings, branches, member, tableLiteral)
        if branch and not self:inferCompoundArgument(scope, branch, member, tableLiteral, side, typeName) then
            return false
        end
    end
    return true
end

---@param left? VM.Value
---@param right? VM.Value
---@return boolean
function Inference:sameArgumentType(left, right)
    if ls.vm.sameTypeMember(left, right) then
        return true
    end
    local leftUnion, rightUnion = ls.vm.asUnion(left), ls.vm.asUnion(right)
    if not leftUnion or not rightUnion or leftUnion.n ~= rightUnion.n then
        return false
    end
    for _, member in leftUnion:each() do
        local found = false
        for _, candidate in rightUnion:each() do
            if ls.vm.sameTypeMember(member, candidate) then
                found = true
                break
            end
        end
        if not found then
            return false
        end
    end
    return true
end

---@param value? VM.Value
---@return string?
function Inference:literalFamily(value)
    local union = ls.vm.asUnion(value)
    if union then
        local family = self:literalFamily(union[1])
        if not family then
            return nil
        end
        for index = 2, union.n do
            if self:literalFamily(union[index]) ~= family then
                return nil
            end
        end
        return family
    end
    local kind = type(value)
    if kind == 'number' then
        return math.type(value)
    end
    if kind == 'string' or kind == 'boolean' then
        return kind
    end
end

---@param value? VM.Value
---@return boolean
local function scalarCandidate(value)
    local union = ls.vm.asUnion(value)
    if union then
        for _, member in union:each() do
            if not scalarCandidate(member) then return false end
        end
        return true
    end
    local kind = ls.vm.valueType(value)
    return kind == 'string' or kind == 'boolean' or kind == 'number' or kind == 'integer' or kind == 'float'
end

--- 合并同类字面量，已有基础类型覆盖另一个候选时保留基础类型。
---@async
---@param left? VM.Value
---@param right? VM.Value
---@return VM.Value?
function Inference:mergeScalars(left, right)
    local a, b = self:literalFamily(left), self:literalFamily(right)
    if a and b then
        if a ~= b then return nil end
        local members = ls.vm.createUnion()
        members:add(left)
        members:add(right)
        return members:result()
    end
    if not scalarCandidate(left) or not scalarCandidate(right) then return nil end
    if not a and ls.vm.isSubtype(right, left) then return left end
    if not b and ls.vm.isSubtype(left, right) then return right end
end

---@param ast LuaParser.Ast
---@param entry integer
---@param name string
---@return boolean
local function genericSlot(ast, entry, name)
    local node = ast.first[entry]
    if ast.kind[node] == 'cat-entry-name' then node = ast.next[node] end
    return ast.kind[node] == 'cat-name' and ast.data[node] == name
end

---@param ast LuaParser.Ast
---@param expression? integer
---@param name string
---@param callback? VM.Signature
---@return integer?
local function updatedSlot(ast, expression, name, callback)
    if ast.kind[expression] ~= 'cat-function' then return nil end
    local parameters = ast.first[expression]
    local returns = ast.next[parameters]
    if ast.kind[parameters] ~= 'cat-params' or ast.kind[returns] ~= 'cat-returns' then return nil end
    local first = ast.first[parameters]
    if not ast.next[first] then return nil end
    local result, slot = ast.first[returns], 1
    while result do
        if genericSlot(ast, result, name) then
            local origin = callback?.passthrough?[slot]
            local input, index = first, 1
            local found = false
            while input do
                if genericSlot(ast, input, name) then
                    if origin == index then
                        found = false
                        break
                    end
                    found = true
                end
                input, index = ast.next[input], index + 1
            end
            if found then return slot end
        end
        result, slot = ast.next[result], slot + 1
    end
end

--- 多参回调把返回值用作下一次输入时，允许初值在约束内变化。
---@async
---@param expression? integer
---@param name string
---@param callback? VM.Signature
function Inference:widenCallbackInput(expression, name, callback)
    local binding = self.bindings[name]
    if not binding or self.receiverBindings?[name] or binding.genericPack then return end
    local family = self:literalFamily(binding[1])
    if not family then return end
    local slot = updatedSlot(assert(self.vm.files[self.scope.uri]), expression, name, callback)
    if not slot then return end
    local base = ls.vm.typeValue(family)
    if callback then
        if callback.passthrough?[slot] then callback = ls.vm.contextSignature(self.vm, callback) end
        local entry = callback.returns[slot]
        if not entry or entry.generic then return end
        local output = entry.value
        if output == nil then output = ls.vm.typeValue(entry.type) end
        if ls.vm.isSubtype(output, binding[1]) ~= false then return end
        if not ls.vm.isSubtype(output, base) then
            if family ~= 'integer' and family ~= 'float' then return end
            base = ls.vm.typeValue('number')
            if not ls.vm.isSubtype(output, base) then return end
        end
    end
    local constraint = self.constraints[name]
    if constraint and not ls.vm.isSubtype(base, constraint[1]) then return end
    self.bindings[name] = { base, n = 1 }
end

---@async
---@param self VM.SignatureInference
---@param scope VM.SignatureInferenceScope
---@param ast LuaParser.Ast
---@param group integer
---@param callback VM.Signature
---@param side? VM.CallbackSlot
---@param union? boolean
---@return boolean complete
local function inferCallbackSlots(self, scope, ast, group, callback, side, union)
    local generics = scope.generics
    while group do
        local isParameter = ast.kind[group] == 'cat-params'
        local slots = isParameter and callback.parameters or callback.returns
        local slotSide = side or 'returns'
        if isParameter then
            slotSide = side == 'parameters' and 'returns' or 'parameters'
        end
        local entry, index = ast.first[group], 1
        while entry do
            local slot = slots[index]
            local mode = ast.data[entry]
            local child = ast.first[entry]
            if ast.kind[child] == 'cat-entry-name' then
                child = ast.next[child]
            end
            if isParameter and ast.kind[child] == 'cat-param-pack' and generics[ast.data[child]] then
                local pack = ls.vm.signatureParameterPack(self.vm, callback, index)
                if not self:bindPack(ast.data[child], pack) then return false end
                break
            end
            if not isParameter and mode == 'spread'
            and ast.kind[child] == 'cat-name' and generics[ast.data[child]] then
                local pack = ls.vm.unresolvedCallbackReturns(callback)
                if pack then
                    return self:bindPack(ast.data[child], pack)
                end
                pack = { n = 0 }
                for position = index, #slots do
                    local item = slots[position]
                    if item.pack then
                        pack = ls.vm.appendCallTail(pack, item.pack)
                    else
                        pack.n = pack.n + 1
                        local value = item.value
                        if value == nil then
                            value = ls.vm.typeValue(item.type)
                        end
                        pack[pack.n] = value
                        if item.spread or item.variadic then
                            pack.variadic = true
                        end
                    end
                end
                if callback.variadicReturns and not pack.variadic then
                    return false
                end
                return self:bindPack(ast.data[child], pack)
            end
            if slot?.variadic or slot?.spread or (mode and mode ~= 'optional') then break end
            local value
            if slot then
                value = slot.value
                if value == nil then value = ls.vm.typeValue(slot.type) end
            elseif isParameter or not union then
                break
            end
            if child and not self:inferCompoundArgument(scope, child, value, nil, slotSide) then
                return false
            end
            entry, index = ast.next[entry], index + 1
        end
        group = ast.next[group]
    end
    return true
end

--- 从回调的形参和返回槽收集候选，联合实参须能确定每个成员的签名。
---@async
---@param scope VM.SignatureInferenceScope
---@param group integer
---@param actual? VM.Value
---@param side? VM.CallbackSlot
---@return boolean complete
function Inference:inferCallbackArgument(scope, group, actual, side)
    local ast = assert(self.vm.files[scope.uri])
    if ast.kind[group] == 'cat-generics' then return true end
    local expanded, complete = ls.vm.expandAliases(actual)
    if not complete then return false end
    local union = ls.vm.asUnion(expanded)
    if not union then
        if not ls.vm.isSignature(expanded) then return true end
        local callback = callbackInstance(self.vm, expanded)
        if next(callback.generics) then return true end
        return inferCallbackSlots(self, scope, ast, group, callback, side)
    end
    for _, member in union:each() do
        if not ls.vm.isSignature(member) or next(member.generics)
        or member.variadicReturns or member.canInferReturns and not member.returnsInferred then
            return true
        end
    end
    for _, member in union:each() do
        ---@cast member VM.Signature
        if not inferCallbackSlots(self, scope, ast, group, member, side, true) then return false end
    end
    return true
end

--- 收集一个复合形参的候选，检查调用时保留回调输入所属的外层表达式。
---@async
---@param node integer
---@param actual? VM.Value
---@param tableLiteral? true
---@return boolean complete
function Inference:inferParameterExpression(node, actual, tableLiteral)
    if self.callbackChecks then self.checkingExpression = node end
    local complete = self:inferCompoundArgument(self.scope, node, actual, tableLiteral)
    if self.callbackChecks then self.checkingExpression = nil end
    return complete
end

---@async
---@param value? VM.Value
---@return VM.Type?
local function singleClass(value)
    local expanded, complete = ls.vm.expandAliases(value)
    if not complete then return nil end
    local class = ls.vm.asType(expanded)
    if class?.classes and not class.classIntersection then return class end
    return nil
end

---@async
---@param self VM.SignatureInference
---@param name string
---@param constraint VM.ValuePack
---@return VM.ValuePack?
local function callbackClassBinding(self, name, constraint)
    local base = singleClass(constraint[1])
    if not base then return nil end
    local binding = self.bindings[name]
    local fallback
    if binding then
        local kind = ls.vm.valueType(ls.vm.expandAliases(binding[1]))
        if kind ~= 'any' and kind ~= 'unknown' then
            return ls.vm.isSubtype(binding[1], base) and binding or nil
        end
        fallback = constraint
    end
    local input, output = self.callbackInputs[name], self.callbackOutputs[name]
    if not input then return fallback end
    if output then
        if not ls.vm.isSubtype(output:result(), input[1]) then return fallback end
        input = { output:result(), n = 1 }
    end
    local class = singleClass(input[1])
    if class and ls.vm.classBase(class, base) and ls.vm.isSubtype(class, base) then return input end
    return fallback
end

--- 按形参表达式保留回调输入能够确定的类绑定，独立输入和接收者优先。
---@async
---@return table<integer, table<string, VM.ValuePack?>>
function Inference:checkedCallbackClasses()
    local checks = assert(self.callbackChecks)
    for expression, names in pairs(checks) do
        for name, constraint in pairs(names) do
            names[name] = callbackClassBinding(self, name, constraint)
        end
        if not next(names) then checks[expression] = nil end
    end
    return checks
end
