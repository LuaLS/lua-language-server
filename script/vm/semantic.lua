local guide = require 'parser.guide'

---@alias VM.Value number|boolean|string|table
---@alias VM.ValuePack { n: integer, [integer]: VM.Value? }
---@alias VM.SignatureEntry { name?: string, type: string, value?: VM.Value, variadic?: boolean, spread?: boolean }

---@class VM.Signature
---@field [table] boolean?
---@field parameters VM.SignatureEntry[]
---@field returns VM.SignatureEntry[]
---@field generics table<string, true>
---@field variadic? boolean
---@field noReturn? true
---@field narrowArguments? table<integer, VM.NarrowArgument>

---@class VM
---@field values table<Uri, table<integer, VM.Value?>?>
local M = Class 'VM'

local typeValue
local argumentType
local signatureKind = {}
local applySignature
local evaluateLogical

local unaryOperators = {
    ['~'] = function (value) return ~value end,
    ['-'] = function (value) return -value end,
}

local binaryOperators = {
    ['+'] = function (left, right) return left + right end,
    ['-'] = function (left, right) return left - right end,
    ['*'] = function (left, right) return left * right end,
    ['/'] = function (left, right) return left / right end,
    ['//'] = function (left, right) return left // right end,
    ['%'] = function (left, right) return left % right end,
    ['^'] = function (left, right) return left ^ right end,
    ['&'] = function (left, right) return left & right end,
    ['|'] = function (left, right) return left | right end,
    ['~'] = function (left, right) return left ~ right end,
    ['<<'] = function (left, right) return left << right end,
    ['>>'] = function (left, right) return left >> right end,
}

---@param ast LuaParser.AstSnapshot
---@param nodeId? integer
---@return boolean
local function numericExpression(ast, nodeId)
    local kind = ast.kind[nodeId]
    while kind == 'paren' do
        nodeId = ast.first[nodeId]
        kind = ast.kind[nodeId]
    end
    return kind == 'integer' or kind == 'float' or kind == 'unary' or kind == 'binary'
end

---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.AstSnapshot
---@param nodeId integer
---@param kind string
---@return VM.Value? value
---@return boolean complete
local function evaluateOperation(context, uri, ast, nodeId, kind)
    local operator = ast.data[nodeId]
    local child = ast.first[nodeId]
    local left, complete = ls.vm.evaluateNode(context, uri, child)
    if not complete then
        return nil, false
    end
    if kind == 'paren' then
        return left, true
    end
    if operator == 'and' or operator == 'or' or operator == 'not' then
        return evaluateLogical(context, uri, ast.next[child], operator, left)
    end
    local leftType = argumentType(left)
    if kind == 'unary' then
        if operator == '#' then
            return typeValue('integer'), true
        end
        if leftType ~= 'integer' and leftType ~= 'float' then
            return nil, false
        end
        local resultType = operator == '~' and 'integer' or leftType
        if type(left) == 'number' and numericExpression(ast, child) then
            local ok, value = pcall(unaryOperators[operator], left)
            if not ok then
                return nil, false
            end
            if resultType == 'integer' or value == value and value ~= 0 then
                return value, true
            end
        end
        return typeValue(resultType), true
    end
    local rightNode = ast.next[child]
    local right, rightComplete = ls.vm.evaluateNode(context, uri, rightNode)
    if not rightComplete then
        return nil, false
    end
    if  operator == '=='
    or  operator == '~='
    or  operator == '<'
    or  operator == '<='
    or  operator == '>'
    or  operator == '>=' then
        return typeValue('boolean'), true
    end
    if operator == '..' then
        return typeValue('string'), true
    end
    local rightType = argumentType(right)
    if (leftType ~= 'integer' and leftType ~= 'float') or (rightType ~= 'integer' and rightType ~= 'float') then
        return nil, false
    end
    local bitwise = operator == '&' or operator == '|' or operator == '~' or operator == '<<' or operator == '>>'
    local resultType = (operator == '/' or operator == '^' or not bitwise and (leftType == 'float' or rightType == 'float')) and 'float' or 'integer'
    if  type(left) == 'number'
    and type(right) == 'number'
    and numericExpression(ast, child)
    and numericExpression(ast, rightNode) then
        if right == 0 and (operator == '/' or operator == '//' or operator == '%') then
            return nil, false
        end
        local ok, value = pcall(binaryOperators[operator], left, right)
        if not ok then
            return nil, false
        end
        if resultType == 'integer' or value == value and value ~= 0 then
            return value, true
        end
    end
    return typeValue(resultType), true
end

---@param ast LuaParser.AstSnapshot
---@param parent integer
---@return integer?
local function firstReturn(ast, parent)
    local statement = ast.first[parent]
    while statement do
        if ast.kind[statement] == 'return' then
            return statement
        end
        if ast.kind[statement] == 'do' then
            local nested = firstReturn(ast, statement)
            if nested then
                return nested
            end
        end
        statement = ast.next[statement]
    end
end

--- 求取文件主块的第一个返回值。
---@param uri Uri
---@return VM.Value? value
---@return boolean complete
function M:getMainReturn(uri)
    local ast = self.files[uri]
    if not ast then
        return nil, false
    end
    local statement = firstReturn(ast, ast.root)
    local result = statement and ast.first[statement]
    if not result then
        return nil, false
    end
    return self:evaluate(uri, result)
end

---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.AstSnapshot
---@param nodeId integer
---@return table? value
---@return boolean complete
local function evaluateTable(context, uri, ast, nodeId)
    local result = {}
    local index = 0
    local field = ast.first[nodeId]
    while field do
        local kind = ast.kind[field]
        local child = ast.first[field]
        local key
        if kind == 'table-item' then
            index = index + 1
            key = index
            if not ast.next[field] and ast.kind[child] == 'call' then
                local results, complete = ls.vm.evaluateNode(context, uri, child, 0)
                if not complete or type(results) ~= 'table' then
                    return nil, false
                end
                for position = 1, results.n do
                    result[index + position - 1] = results[position]
                end
                return result, true
            end
        elseif kind == 'table-name' then
            key = ast.data[field]
        else
            local complete
            key, complete = ls.vm.evaluateNode(context, uri, child)
            if not complete or key == nil or key ~= key then
                return nil, false
            end
            child = ast.next[child]
        end
        local value, complete = ls.vm.evaluateNode(context, uri, child)
        if not complete then
            return nil, false
        end
        result[key] = value
        field = ast.next[field]
    end
    return result, true
end

--- 取得跳过属性后的类型声明内容。
---@param ast LuaParser.AstSnapshot
---@param node integer
---@return integer?
function ls.vm.declarationBody(ast, node)
    local child = ast.first[node]
    if ast.kind[child] == 'cat-attributes' then
        return ast.next[child]
    end
    return child
end

local anyValue = ls.vm.createType('any')

---@param ast LuaParser.AstSnapshot
---@param entry integer
---@return VM.SignatureEntry
local function signatureEntry(ast, entry)
    local nodeId = ast.first[entry]
    local name
    if ast.kind[nodeId] == 'cat-entry-name' then
        name = ast.data[nodeId]
        nodeId = ast.next[nodeId]
    end
    local mode = ast.data[entry]
    return {
        name = name,
        type = ast.kind[nodeId] == 'cat-name' and ast.data[nodeId] or 'any',
        variadic = mode == 'variadic' or mode == 'variadic-optional',
        spread = mode == 'spread' or mode == 'spread-optional',
    }
end

---@param ast LuaParser.AstSnapshot
---@param nodeId integer
---@return VM.Signature
local function annotatedSignature(ast, nodeId)
    local signature = { [signatureKind] = true, parameters = {}, returns = {}, generics = {} }
    local group = ast.first[nodeId]
    while group do
        local kind = ast.kind[group]
        local entry = ast.first[group]
        while entry do
            if kind == 'cat-generics' then
                local name = ast.data[ast.first[entry]]
                signature.generics[name] = true
            elseif kind == 'cat-params' then
                signature.parameters[#signature.parameters+1] = signatureEntry(ast, entry)
            elseif kind == 'cat-returns' then
                signature.returns[#signature.returns+1] = signatureEntry(ast, entry)
            end
            entry = ast.next[entry]
        end
        group = ast.next[group]
    end
    return signature
end

local basicTypes = {
    ['any'] = true, ['unknown'] = true, ['truly'] = true, ['falsy'] = true, ['never'] = true,
    ['nil'] = true, ['boolean'] = true, ['string'] = true,
    ['integer'] = true, ['float'] = true, ['number'] = true, ['table'] = true,
    ['function'] = true, ['thread'] = true, ['userdata'] = true,
}

---@param ast LuaParser.AstSnapshot
---@param entry? integer
---@param typeNode? integer
---@return integer?
local function fixedSignatureNode(ast, entry, typeNode)
    if not ast.data[entry] and ast.kind[typeNode] == 'cat-name' then
        return typeNode
    end
end

---@param vm VM
---@param uri Uri
---@param typeNode integer|false|nil
---@return string name
---@return VM.Value? value
---@return boolean complete
local function fixedSignatureType(vm, uri, typeNode)
    if not typeNode then
        return 'any', nil, true
    end
    local ast = assert(vm.files[uri])
    local name = ast.data[typeNode]
    if basicTypes[name] then
        return name, nil, true
    end
    local value, complete = ls.vm.evaluateType(vm, uri, typeNode)
    return argumentType(value), value, complete
end

---@param vm VM
---@param uri Uri
---@param ast LuaParser.AstSnapshot
---@param nodeId integer
---@param annotation? integer
---@return VM.Signature? signature
---@return boolean complete
local function declaredSignature(vm, uri, ast, nodeId, annotation)
    local parameterTypes = annotation and {} or nil
    local returns = {}
    local group = ast.annotationGroups[annotation]
    while parameterTypes and annotation and ast.annotationGroups[annotation] == group do
        local kind = ast.kind[annotation]
        if ast.trailingAnnotations[annotation] then
            annotation = ast.next[annotation]
            goto continue
        end
        if kind == 'cat-param' then
            local entry = ast.first[annotation]
            local nameNode = ast.first[entry]
            if ast.kind[nameNode] == 'cat-entry-name' then
                local name = ast.data[nameNode]
                local typeNode = fixedSignatureNode(ast, entry, ast.next[nameNode])
                if typeNode then
                    if parameterTypes[name] == nil then
                        parameterTypes[name] = typeNode
                    else
                        parameterTypes[name] = false
                    end
                end
            end
        elseif kind == 'cat-return' then
            local entry = ast.first[annotation]
            while ast.kind[entry] == 'cat-return-entry' do
                if not ast.data[entry] then
                    local typeNode = ast.first[entry]
                    if ast.kind[typeNode] == 'cat-entry-name' then
                        typeNode = ast.next[typeNode]
                    end
                    local name, value, complete = fixedSignatureType(vm, uri, fixedSignatureNode(ast, entry, typeNode))
                    if not complete then
                        return nil, false
                    end
                    returns[#returns+1] = { type = name, value = value }
                end
                entry = ast.next[entry]
            end
        end
        annotation = ast.next[annotation]
        ::continue::
    end
    local parameters = {}
    local parameter = ast.first[ast.first[nodeId]]
    local variadic = false
    while parameter do
        if ast.kind[parameter] == 'param' then
            local name = ast.data[parameter]
            local typeName, value, complete = fixedSignatureType(vm, uri, parameterTypes?[name])
            if not complete then
                return nil, false
            end
            parameters[#parameters+1] = { name = name, type = typeName, value = value }
        else
            variadic = true
        end
        parameter = ast.next[parameter]
    end
    if #returns == 0 then
        returns[1] = { type = 'any' }
    end
    return { [signatureKind] = true, parameters = parameters, variadic = variadic, returns = returns, generics = {} }, true
end

---@param value? VM.Value
---@return string
function argumentType(value)
    local kind = type(value)
    if kind == 'table' then
        if value[signatureKind] then
            return 'function'
        end
        return ls.vm.asType(value)?.type or 'table'
    end
    return kind == 'number' and math.type(value) or kind
end

---@param vm VM
---@param uri Uri
---@param name string
---@return VM.TypeDeclaration[] declarations
---@return boolean isClass
local function typeDeclarations(vm, uri, name)
    local classes, aliases = {}, {}
    ---@param source Uri
    ---@param nodes integer[]
    local function collect(source, nodes)
        local ast = assert(vm.files[source])
        local filename = source:match('[^/\\]+$') or source
        for _, node in ipairs(nodes) do
            local declarations = ast.kind[node] == 'class' and classes or aliases
            declarations[#declarations+1] = { uri = source, node = node, filename = filename }
        end
    end
    collect(uri, vm:getGraph(uri)?.localTypes?[name] or {})
    for source, nodes in pairs(vm:getClassDeclarations(name) or {}) do
        collect(source, nodes)
    end
    if #classes == 0 then
        for source, nodes in pairs(vm:getAliasDeclarations(name) or {}) do
            collect(source, nodes)
        end
    end
    local declarations = #classes > 0 and classes or aliases
    ---@param left VM.TypeDeclaration
    ---@param right VM.TypeDeclaration
    ---@return boolean
    local function comesBefore(left, right)
        if left.filename ~= right.filename then
            return left.filename < right.filename
        end
        if left.uri ~= right.uri then
            return left.uri < right.uri
        end
        return left.node < right.node
    end
    table.sort(declarations, comesBefore)
    return declarations, #classes > 0
end

---@param left? VM.Value
---@param right? VM.Value
---@return boolean
local function sameType(left, right)
    if left == right then
        return true
    end
    local leftType, rightType = ls.vm.asType(left), ls.vm.asType(right)
    if not leftType or not rightType or leftType.type ~= rightType.type then
        return false
    end
    local leftClasses, rightClasses = leftType.classes, rightType.classes
    if not leftClasses or not rightClasses then
        return leftClasses == rightClasses
    end
    if #leftClasses ~= #rightClasses then
        return false
    end
    for index, declaration in ipairs(leftClasses) do
        local other = rightClasses[index]
        if declaration.uri ~= other.uri or declaration.node ~= other.node then
            return false
        end
    end
    return true
end

---@param members VM.ValuePack
---@param value? VM.Value
local function addUnionMember(members, value)
    local nested = ls.vm.asType(value)?.members
    if nested then
        for index = 1, nested.n do
            addUnionMember(members, nested[index])
        end
        return
    end
    for index = 1, members.n do
        if sameType(members[index], value) then
            return
        end
    end
    members.n = members.n + 1
    members[members.n] = value
end

---@param members VM.ValuePack
---@return VM.Value?
local function unionValue(members)
    if members.n == 1 then
        return members[1]
    end
    local names = {}
    for index = 1, members.n do
        local member = members[index]
        names[index] = type(member) == 'table' and argumentType(member) or tostring(member)
    end
    return ls.vm.createType(table.concat(names, ' | '), members)
end

---@param name string
---@return VM.Value?
function typeValue(name)
    if name == 'any' then
        return anyValue
    end
    if name == 'falsy' then
        return unionValue { false, n = 2 }
    end
    if name ~= 'nil' then
        return ls.vm.createType(name)
    end
end

---@param left? VM.Value
---@param right? VM.Value
---@param never VM.Type
---@return VM.Value? value
---@return boolean complete
local function intersectTypeMember(left, right, never)
    if ls.vm.asType(left)?.classes or ls.vm.asType(right)?.classes then
        return nil, false
    end
    local leftKind, rightKind = argumentType(left), argumentType(right)
    if leftKind == 'never' or rightKind == 'never' then
        return never, true
    end
    if leftKind == 'any' or sameType(left, right) then
        return right, true
    end
    if rightKind == 'any' then
        return left, true
    end
    if leftKind == 'unknown' or rightKind == 'unknown' then
        if leftKind == 'nil' or rightKind == 'nil' then
            return never, true
        end
        if leftKind == 'unknown' then
            return right, true
        end
        return left, true
    end
    local forward = ls.vm.canCast(left, right)
    local backward = ls.vm.canCast(right, left)
    if forward then
        return left, true
    end
    if backward then
        return right, true
    end
    if forward == nil or backward == nil then
        return nil, false
    end
    return never, true
end

---@param left? VM.Value
---@param right? VM.Value
---@return VM.Value? value
---@return boolean complete
local function intersectTypes(left, right)
    local leftMembers = ls.vm.asType(left)?.members or { left, n = 1 }
    local rightMembers = ls.vm.asType(right)?.members or { right, n = 1 }
    local never = ls.vm.createType('never')
    local members = { n = 0 }
    for i = 1, leftMembers.n do
        for j = 1, rightMembers.n do
            local member, complete = intersectTypeMember(leftMembers[i], rightMembers[j], never)
            if not complete then
                return nil, false
            end
            if member ~= never then
                addUnionMember(members, member)
            end
        end
    end
    if members.n == 0 then
        return never, true
    end
    return unionValue(members), true
end

---@param context VM.Evaluation
---@param uri Uri
---@param rightNode? integer
---@param operator string
---@param left? VM.Value
---@return VM.Value? value
---@return boolean complete
function evaluateLogical(context, uri, rightNode, operator, left)
    local wantTruthy = operator == 'or'
    local kept, maySkip = ls.vm.filterTruth(left, wantTruthy, unionValue, addUnionMember)
    local _, mayContinue = ls.vm.filterTruth(left, not wantTruthy, unionValue, addUnionMember)
    if not maySkip and not mayContinue then
        return typeValue('never'), true
    end
    if operator == 'not' then
        if maySkip and mayContinue then
            return typeValue('boolean'), true
        end
        return maySkip, true
    end
    if not mayContinue then
        return kept, true
    end
    local right, complete = ls.vm.evaluateNode(context, uri, rightNode)
    if not complete or not maySkip then
        return right, complete
    end
    if argumentType(right) == 'never' then
        return kept, true
    end
    local members = { n = 0 }
    addUnionMember(members, kept)
    addUnionMember(members, right)
    return unionValue(members), true
end

--- 在声明文件中解析注解引用的类型。
---@param vm VM
---@param uri Uri
---@param nodeId integer|false|nil
---@param seen? table<Uri, table<integer, true?>>
---@return VM.Value? value
---@return boolean complete
function ls.vm.evaluateType(vm, uri, nodeId, seen)
    local ast = assert(vm.files[uri])
    local kind = ast.kind[nodeId]
    if kind == 'cat-integer' or kind == 'cat-string' or kind == 'cat-boolean' then
        local value = ast.data[nodeId]
        return value, value ~= nil
    end
    if kind == 'cat-paren' or kind == 'cat-described' then
        return ls.vm.evaluateType(vm, uri, ast.first[nodeId], seen)
    end
    if kind == 'cat-union' or kind == 'cat-optional' or kind == 'cat-intersection' then
        local child = ast.first[nodeId]
        local left, leftComplete = ls.vm.evaluateType(vm, uri, child, seen)
        if not leftComplete then
            return nil, false
        end
        local right
        if kind ~= 'cat-optional' then
            local rightComplete
            right, rightComplete = ls.vm.evaluateType(vm, uri, ast.next[child], seen)
            if not rightComplete then
                return nil, false
            end
        end
        if kind == 'cat-intersection' then
            return intersectTypes(left, right)
        end
        local members = { n = 0 }
        addUnionMember(members, left)
        addUnionMember(members, right)
        return unionValue(members), true
    end
    if kind ~= 'cat-name' then
        return nil, false
    end
    local name = ast.data[nodeId]
    if basicTypes[name] then
        return typeValue(name), true
    end
    local declarations, isClass = typeDeclarations(vm, uri, name)
    if #declarations == 0 then
        return nil, false
    end
    if isClass then
        for _, declaration in ipairs(declarations) do
            local targetAst = assert(vm.files[declaration.uri])
            if targetAst.kind[ls.vm.declarationBody(targetAst, declaration.node)] == 'cat-generics' then
                return nil, false
            end
        end
        return ls.vm.createType(name, nil, declarations), true
    end
    seen = seen or {}
    local members = { n = 0 }
    for _, declaration in ipairs(declarations) do
        local targetUri, target = declaration.uri, declaration.node
        local targetAst = assert(vm.files[targetUri])
        local child = ls.vm.declarationBody(targetAst, target)
        local aliasedType = targetAst.next[child]
        local following = targetAst.next[aliasedType]
        if targetAst.kind[child] == 'cat-generics' or (following and targetAst.kind[following] ~= 'cat-tail') then
            return nil, false
        end
        local visited = seen[targetUri] or {}
        if visited[target] then
            return nil, false
        end
        seen[targetUri] = visited
        visited[target] = true
        local value, complete = ls.vm.evaluateType(vm, targetUri, aliasedType, seen)
        visited[target] = nil
        if not complete then
            return nil, false
        end
        addUnionMember(members, value)
    end
    return unionValue(members), true
end

---@param value? VM.Value
---@param constraint? VM.Value
---@return VM.Value? member
---@return boolean matches
local function intersectAssertionMember(value, constraint)
    local left, right = argumentType(value), argumentType(constraint)
    if left == 'never' or right == 'never' then
        return nil, false
    end
    if left == 'any' or left == 'unknown' then
        return constraint, true
    end
    if right == 'any' or right == 'unknown' then
        return value, true
    end
    if right == 'truly' then
        if value == nil or value == false then
            return nil, false
        end
        if left == 'boolean' and ls.vm.asType(value) then
            return true, true
        end
        return value, true
    end
    if left == 'truly' then
        return intersectAssertionMember(constraint, value)
    end
    if left == right then
        if right == 'boolean' and type(constraint) == 'boolean' then
            if type(value) == 'boolean' then
                return value, value == constraint
            end
            return constraint, true
        end
        return value, true
    end
    if value == nil or constraint == nil then
        return nil, false
    end
    if right == 'number' and (left == 'integer' or left == 'float') then
        return value, true
    end
    if left == 'number' and (right == 'integer' or right == 'float') then
        return constraint, true
    end
    if not basicTypes[left] or not basicTypes[right] then
        return value, true
    end
    return nil, false
end

---@param value? VM.Value
---@param constraint? VM.Value
---@return VM.ValuePack
local function intersectAssertion(value, constraint)
    local left = ls.vm.asType(value)?.members or { value, n = 1 }
    local right = ls.vm.asType(constraint)?.members or { constraint, n = 1 }
    local members = { n = 0 }
    for i = 1, left.n do
        for j = 1, right.n do
            local member, matches = intersectAssertionMember(left[i], right[j])
            if matches then
                addUnionMember(members, member)
            end
        end
    end
    return members
end

---@param vm VM
---@param uri Uri
---@param graph VM.Graph
---@param nodeId integer
---@param value? VM.Value
---@return VM.Value?
local function narrowRead(vm, uri, graph, nodeId, value)
    local types = graph.typeReads[nodeId]
    local narrowed = value
    if types and not graph.capturedWrites[graph.definitions[nodeId]] then
        for _, typeNode in ipairs(types) do
            local constraint, complete = ls.vm.evaluateType(vm, uri, typeNode)
            if complete then
                local members = intersectAssertion(narrowed, constraint)
                if members.n == 0 then
                    narrowed = value
                    break
                end
                narrowed = unionValue(members)
            end
        end
    end
    local result, matches = ls.vm.narrowRead(graph, nodeId, narrowed, unionValue, addUnionMember)
    if matches or narrowed == value then
        return result
    end
    return (ls.vm.narrowRead(graph, nodeId, value, unionValue, addUnionMember))
end

---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.AstSnapshot
---@param callee? integer
---@param signature VM.Signature
---@return VM.ValuePack? results
---@return boolean complete
local function evaluateSignature(context, uri, ast, callee, signature)
    local arguments = { n = 0 }
    if next(signature.generics) then
        if ast.kind[callee] == 'method' then
            local receiver, complete = ls.vm.evaluateNode(context, uri, ast.first[callee])
            if not complete then
                return nil, false
            end
            arguments.n = 1
            arguments[1] = argumentType(receiver)
        end
        local argument = ast.next[callee]
        while argument do
            local following = ast.next[argument]
            local expand = not following and ast.kind[argument] == 'call'
            local value, complete = ls.vm.evaluateNode(context, uri, argument, expand and 0 or nil)
            if not complete then
                return nil, false
            end
            if expand then
                if type(value) ~= 'table' then
                    return nil, false
                end
                for index = 1, value.n do
                    arguments.n = arguments.n + 1
                    arguments[arguments.n] = argumentType(value[index])
                end
            else
                arguments.n = arguments.n + 1
                arguments[arguments.n] = argumentType(value)
            end
            argument = following
        end
    end
    return applySignature(signature, arguments), true
end

---@param signature VM.Signature
---@param arguments { n: integer, [integer]: string? }
---@return VM.ValuePack
function applySignature(signature, arguments)
    local bindings = {}
    local packs = {}
    for index, parameter in ipairs(signature.parameters) do
        local name = parameter.type
        if signature.generics[name] then
            if parameter.variadic then
                local pack = {}
                for position = index, arguments.n do
                    pack[#pack+1] = arguments[position]
                end
                packs[name] = pack
            else
                local actual = arguments[index] or 'nil'
                local previous = bindings[name]
                bindings[name] = previous and previous ~= actual and 'any' or actual
            end
        end
    end
    local results = { n = 0 }
    for _, result in ipairs(signature.returns) do
        local name = result.type
        if result.spread and packs[name] then
            for _, item in ipairs(packs[name]) do
                results.n = results.n + 1
                results[results.n] = typeValue(item)
            end
        else
            results.n = results.n + 1
            local value = result.value
            if value == nil then
                value = typeValue(bindings[name] or (signature.generics[name] and 'any') or name)
            end
            results[results.n] = value
        end
    end
    return results
end

---@param context VM.Evaluation
---@param uri Uri
---@param nodeId integer
---@return VM.Value? value
---@return boolean complete
local function evaluateInitializer(context, uri, nodeId)
    local vm = context.vm
    local ast = assert(vm.files[uri])
    local kind = ast.kind[nodeId]
    if kind == 'table' then
        return evaluateTable(context, uri, ast, nodeId)
    end
    local graph = assert(vm:getGraph(uri))
    local declaration = graph.definitions[nodeId]
    local annotation = declaration and graph.declaredTypes[declaration]
    if annotation then
        return ls.vm.evaluateType(vm, uri, annotation)
    end
    if kind == 'function' then
        local annotation = graph.signatures[nodeId]
        local signature, complete
        if ast.kind[annotation] == 'cat-function' then
            signature, complete = annotatedSignature(ast, annotation), true
        else
            signature, complete = declaredSignature(vm, uri, ast, nodeId, annotation)
        end
        if signature then
            signature.noReturn = graph.noReturnSignatures[nodeId]
            signature.narrowArguments = graph.narrowSignatures[nodeId]
        end
        return signature, complete
    end
    if kind == 'call' then
        local callee = ast.first[nodeId]
        local signature, complete = ls.vm.evaluateNode(context, uri, callee)
        if complete and type(signature) == 'table' and signature[signatureKind] then
            return evaluateSignature(context, uri, ast, callee, signature)
        end
        return nil, false
    end
    local slot = graph.returnSlots[nodeId]
    if slot then
        return ls.vm.evaluateNode(context, uri, slot.call, slot.index)
    end
    local initializer = graph.initializers[nodeId]
    local environment = graph.environments[nodeId]
    if environment == true then
        local name = ast.data[nodeId]
        if name == '_ENV' then
            return vm.environment, true
        end
        return ls.vm.evaluateEnvironmentField(context, uri, nodeId, name)
    end
    if environment == false then
        return nil, false
    end
    if type(environment) == 'number' then
        local base, complete = ls.vm.evaluateNode(context, uri, environment)
        local name = ast.data[nodeId]
        if name == '_ENV' then
            return base, complete
        end
        if not complete or type(base) ~= 'table' then
            return nil, false
        end
        if base == vm.environment then
            return ls.vm.evaluateEnvironmentField(context, uri, nodeId, name)
        end
        return base[name], true
    end
    if initializer == false then
        return nil, false
    end
    if not initializer then
        return nil, true
    end
    local value, complete = ls.vm.evaluateNode(context, uri, initializer)
    if complete and value ~= nil and type(value) ~= 'table' then
        return typeValue(argumentType(value)), true
    end
    return value, complete
end

--- 在当前上下文中求指定节点的值，可选取指定返回槽位。
---@param context VM.Evaluation
---@param uri Uri
---@param nodeId? integer
---@param returnIndex? integer
---@return VM.Value? value
---@return boolean complete
function ls.vm.evaluateNode(context, uri, nodeId, returnIndex)
    local self = context.vm
    local ast = self.files[uri]
    if not ast or not nodeId then
        return nil, false
    end
    local kind = ast.kind[nodeId]
    if kind == 'call' and returnIndex ~= 0 then
        local results, complete = ls.vm.evaluateNode(context, uri, nodeId, 0)
        if not complete or type(results) ~= 'table' then
            return nil, false
        end
        return results[returnIndex or 1], true
    end
    if kind == 'paren' or kind == 'unary' or kind == 'binary' then
        return evaluateOperation(context, uri, ast, nodeId, kind)
    end
    if kind == 'field' or kind == 'method' then
        local value, complete = ls.vm.evaluateField(context, uri, ast, nodeId)
        local graph = self.graphs[uri]
        if complete and graph then
            value = narrowRead(self, uri, graph, nodeId, value)
        end
        return value, complete
    end
    if kind == 'integer' or kind == 'float' or kind == 'boolean' or kind == 'nil' or kind == 'string' then
        return ast.data[nodeId], true
    end
    if kind ~= 'read' and kind ~= 'call' and kind ~= 'table' and kind ~= 'function' then
        return nil, false
    end
    local values = self.values[uri]
    local cached = values?[nodeId]
    if cached ~= nil then
        return cached, true
    end
    local active = context.active[uri] or {}
    if active[nodeId] then
        return nil, false
    end
    context.active[uri] = active
    active[nodeId] = true
    local ok, value, complete = pcall(evaluateInitializer, context, uri, nodeId)
    active[nodeId] = nil
    if not ok then
        error(value, 0)
    end
    if complete and kind == 'read' then
        local graph = assert(self.graphs[uri])
        value = narrowRead(self, uri, graph, nodeId, value)
    end
    if complete and value ~= nil then
        values = self.values[uri] or {}
        values[nodeId] = value
        self.values[uri] = values
    end
    return value, complete
end

--- 对快照节点求值，并区分结果为 nil 与未能完成求值。
---@param uri Uri
---@param nodeId integer
---@return VM.Value? value
---@return boolean complete
function M:evaluate(uri, nodeId)
    return self:withEvaluation(ls.vm.evaluateNode, uri, nodeId)
end
