local guide = require 'parser.guide'
local flow  = require 'vm.snapshot.flow'

---@alias VM.Snapshot.Value number|boolean|string|table
---@alias VM.Snapshot.ValuePack { n: integer, [integer]: VM.Snapshot.Value? }
---@alias VM.Snapshot.TypeDeclaration { uri: Uri, node: integer, filename: string }
---@alias VM.Snapshot.SignatureEntry { name?: string, type: string, value?: VM.Snapshot.Value, variadic?: boolean, spread?: boolean }

---@class VM.Snapshot.Signature
---@field [table] boolean?
---@field parameters VM.Snapshot.SignatureEntry[]
---@field returns VM.Snapshot.SignatureEntry[]
---@field generics table<string, true>
---@field variadic? boolean

---@class VM.Snapshot
---@field values table<Uri, table<integer, VM.Snapshot.Value?>?>
local M = Class 'VM.Snapshot'

local evaluateNode
local abstractType = {}
local typeValue
local argumentType
local evaluateType
local signatureKind = {}
local applySignature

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

---@param context VM.Snapshot.Evaluation
---@param uri Uri
---@param ast LuaParser.AstSnapshot
---@param nodeId integer
---@param kind string
---@return VM.Snapshot.Value? value
---@return boolean complete
local function evaluateOperation(context, uri, ast, nodeId, kind)
    local operator = ast.data[nodeId]
    local child = ast.first[nodeId]
    local left, complete = evaluateNode(context, uri, child)
    if not complete then
        return nil, false
    end
    if kind == 'paren' then
        return left, true
    end
    local leftType = argumentType(left)
    if kind == 'unary' then
        if operator == 'not' then
            return typeValue('boolean'), true
        end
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
    if operator == 'and' or operator == 'or' then
        return typeValue('any'), true
    end
    local rightNode = ast.next[child]
    local right, rightComplete = evaluateNode(context, uri, rightNode)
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
---@return VM.Snapshot.Value? value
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

---@param context VM.Snapshot.Evaluation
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
                local results, complete = evaluateNode(context, uri, child, 0)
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
            key, complete = evaluateNode(context, uri, child)
            if not complete or key == nil or key ~= key then
                return nil, false
            end
            child = ast.next[child]
        end
        local value, complete = evaluateNode(context, uri, child)
        if not complete then
            return nil, false
        end
        result[key] = value
        field = ast.next[field]
    end
    return result, true
end

---@param context VM.Snapshot.Evaluation
---@param uri Uri
---@param nodeId integer
---@param name string
---@return VM.Snapshot.Value? value
---@return boolean complete
local function evaluateEnvironmentField(context, uri, nodeId, name)
    local vm = context.vm
    local writes = vm:getSharedEnvironmentWrites(uri, nodeId, name)
    if not writes or next(writes) == nil then
        return nil, true
    end
    local targetUri, target = uri, writes[uri]
    if not target then
        targetUri, target = next(writes)
        if next(writes, targetUri) then
            return nil, false
        end
    end
    local graph = vm:getGraph(targetUri)
    local write = graph?.globalWrites?[target]
    if not write or write.initializer == false then
        return nil, false
    end
    if write.initializer == true then
        return nil, true
    end
    return evaluateNode(context, targetUri, write.initializer)
end

---@param context VM.Snapshot.Evaluation
---@param uri Uri
---@param ast LuaParser.AstSnapshot
---@param receiver? integer
---@return VM.Snapshot.Value? key
---@return boolean complete
local function evaluateFieldKey(context, uri, ast, receiver)
    local keyNode = ast.next[receiver]
    if ast.kind[keyNode] == 'field-name' then
        return ast.data[keyNode], true
    end
    return evaluateNode(context, uri, keyNode)
end

---@param context VM.Snapshot.Evaluation
---@param uri Uri
---@param ast LuaParser.AstSnapshot
---@param nodeId integer
---@param base table
---@param key? VM.Snapshot.Value
---@return VM.Snapshot.Value? value
---@return boolean complete
local function evaluateRawField(context, uri, ast, nodeId, base, key)
    local graph = context.vm:getGraph(uri)
    local writes = graph?.fieldWrites
    if writes then
        local offset = guide.getRange(ast, nodeId)
        for index = #writes, 1, -1 do
            local write = writes[index]
            if write.finish <= offset then
                local receiver = ast.first[write.target]
                local writtenKey, keyComplete = evaluateFieldKey(context, uri, ast, receiver)
                if not keyComplete or rawequal(writtenKey, key) then
                    local writtenBase, baseComplete = evaluateNode(context, uri, receiver)
                    if baseComplete and rawequal(writtenBase, base) then
                        if not keyComplete or write.initializer == false then
                            return nil, false
                        end
                        if write.initializer == true then
                            return nil, true
                        end
                        return evaluateNode(context, uri, write.initializer, write.returnIndex)
                    end
                end
            end
        end
    end
    return rawget(base, key), true
end

---@param ast LuaParser.AstSnapshot
---@param node integer
---@return integer?
local function declarationBody(ast, node)
    local child = ast.first[node]
    if ast.kind[child] == 'cat-attributes' then
        return ast.next[child]
    end
    return child
end

---@param ast LuaParser.AstSnapshot
---@param classNode integer
---@param key string
---@return integer|false|nil
local function declaredField(ast, classNode, key)
    local group = ast.annotationGroups[classNode]
    local annotation = ast.next[classNode]
    while group and annotation and ast.annotationGroups[annotation] == group and ast.kind[annotation] ~= 'class' do
        if ast.kind[annotation] == 'cat-field' then
            local entry = ast.first[annotation]
            if ast.kind[entry] == 'cat-visibility' then
                entry = ast.next[entry]
            end
            local name = ast.first[entry]
            if ast.kind[name] == 'cat-entry-name' and ast.data[name] == key then
                return ast.next[name] or false
            end
        end
        annotation = ast.next[annotation]
    end
end

---@param vm VM.Snapshot
---@param classes VM.Snapshot.TypeDeclaration[]
---@param key? VM.Snapshot.Value
---@return VM.Snapshot.Value? value
---@return boolean complete
local function evaluateClassField(vm, classes, key)
    if type(key) ~= 'string' then
        return nil, false
    end
    local queue = {}
    local visited = {}
    ---@param declarations VM.Snapshot.TypeDeclaration[]
    local function enqueue(declarations)
        for _, declaration in ipairs(declarations) do
            local nodes = visited[declaration.uri] or {}
            visited[declaration.uri] = nodes
            if not nodes[declaration.node] then
                nodes[declaration.node] = true
                queue[#queue+1] = declaration
            end
        end
    end
    enqueue(classes)
    for _, declaration in ipairs(queue) do
        if not declaration then
            return nil, false
        end
        local source = declaration.uri
        local ast = vm.files[source]
        local field = declaredField(ast, declaration.node, key)
        if field ~= nil then
            return evaluateType(vm, source, field)
        end
        local base = declarationBody(ast, declaration.node)
        while base do
            if ast.kind[base] == 'cat-name' then
                local value, complete = evaluateType(vm, source, base)
                if not complete then
                    queue[#queue+1] = false
                elseif value?.classes then
                    enqueue(value.classes)
                end
            end
            base = ast.next[base]
        end
    end
    return nil, false
end

---@param context VM.Snapshot.Evaluation
---@param uri Uri
---@param ast LuaParser.AstSnapshot
---@param nodeId integer
---@return VM.Snapshot.Value? value
---@return boolean complete
local function evaluateField(context, uri, ast, nodeId)
    local receiver = ast.first[nodeId]
    local base, complete = evaluateNode(context, uri, receiver)
    if not complete or type(base) ~= 'table' then
        return nil, false
    end
    local key, keyComplete = evaluateFieldKey(context, uri, ast, receiver)
    if not keyComplete then
        return nil, false
    end
    if getmetatable(base) == abstractType then
        if base.classes then
            return evaluateClassField(context.vm, base.classes, key)
        end
        return nil, false
    end
    if base == context.vm.environment and type(key) == 'string' then
        return evaluateEnvironmentField(context, uri, nodeId, key)
    end
    return evaluateRawField(context, uri, ast, nodeId, base, key)
end

local anyValue = setmetatable({ type = 'any' }, abstractType)

---@param ast LuaParser.AstSnapshot
---@param entry integer
---@return VM.Snapshot.SignatureEntry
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
---@return VM.Snapshot.Signature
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
---@param entry integer
---@param typeNode? integer
---@return integer?
local function fixedSignatureNode(ast, entry, typeNode)
    if not ast.data[entry] and ast.kind[typeNode] == 'cat-name' then
        return typeNode
    end
end

---@param vm VM.Snapshot
---@param uri Uri
---@param typeNode integer|false|nil
---@return string name
---@return VM.Snapshot.Value? value
---@return boolean complete
local function fixedSignatureType(vm, uri, typeNode)
    if not typeNode then
        return 'any', nil, true
    end
    local name = vm.files[uri].data[typeNode]
    if basicTypes[name] then
        return name, nil, true
    end
    local value, complete = evaluateType(vm, uri, typeNode)
    return value?.type or 'nil', value, complete
end

---@param vm VM.Snapshot
---@param uri Uri
---@param ast LuaParser.AstSnapshot
---@param nodeId integer
---@param annotation? integer
---@return VM.Snapshot.Signature? signature
---@return boolean complete
local function declaredSignature(vm, uri, ast, nodeId, annotation)
    local parameterTypes = annotation and {} or nil
    local returns = {}
    local group = ast.annotationGroups[annotation]
    while annotation and ast.annotationGroups[annotation] == group do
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

---@param value? VM.Snapshot.Value
---@return string
function argumentType(value)
    local kind = type(value)
    if kind == 'table' then
        if value[signatureKind] then
            return 'function'
        end
        return getmetatable(value) == abstractType and value.type or 'table'
    end
    return kind == 'number' and math.type(value) or kind
end

---@param vm VM.Snapshot
---@param uri Uri
---@param name string
---@return VM.Snapshot.TypeDeclaration[] declarations
---@return boolean isClass
local function typeDeclarations(vm, uri, name)
    local classes, aliases = {}, {}
    ---@param source Uri
    ---@param nodes integer[]
    local function collect(source, nodes)
        local ast = vm.files[source]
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
    ---@param left VM.Snapshot.TypeDeclaration
    ---@param right VM.Snapshot.TypeDeclaration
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

---@param left? VM.Snapshot.Value
---@param right? VM.Snapshot.Value
---@return boolean
local function sameType(left, right)
    if left == right then
        return true
    end
    if type(left) ~= 'table' or type(right) ~= 'table' or left.type ~= right.type then
        return false
    end
    local leftClasses, rightClasses = left.classes, right.classes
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

---@param members VM.Snapshot.ValuePack
---@param value? VM.Snapshot.Value
local function addUnionMember(members, value)
    local nested = type(value) == 'table' and value.members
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

---@param members VM.Snapshot.ValuePack
---@return VM.Snapshot.Value?
local function unionValue(members)
    if members.n == 1 then
        return members[1]
    end
    local names = {}
    for index = 1, members.n do
        local member = members[index]
        names[index] = type(member) == 'table' and member.type or tostring(member)
    end
    return setmetatable({ type = table.concat(names, ' | '), members = members }, abstractType)
end

---@param name string
---@return VM.Snapshot.Value?
function typeValue(name)
    if name == 'any' then
        return anyValue
    end
    if name == 'falsy' then
        return unionValue { false, n = 2 }
    end
    if name ~= 'nil' then
        return setmetatable({ type = name }, abstractType)
    end
end

---@param vm VM.Snapshot
---@param uri Uri
---@param nodeId integer|false|nil
---@param seen? table<Uri, table<integer, true?>>
---@return VM.Snapshot.Value? value
---@return boolean complete
function evaluateType(vm, uri, nodeId, seen)
    local ast = vm.files[uri]
    if ast.kind[nodeId] ~= 'cat-name' then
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
            local targetAst = vm.files[declaration.uri]
            if targetAst.kind[declarationBody(targetAst, declaration.node)] == 'cat-generics' then
                return nil, false
            end
        end
        return setmetatable({ type = name, classes = declarations }, abstractType), true
    end
    seen = seen or {}
    local members = { n = 0 }
    for _, declaration in ipairs(declarations) do
        local targetUri, target = declaration.uri, declaration.node
        local targetAst = vm.files[targetUri]
        local child = declarationBody(targetAst, target)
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
        local value, complete = evaluateType(vm, targetUri, aliasedType, seen)
        visited[target] = nil
        if not complete then
            return nil, false
        end
        addUnionMember(members, value)
    end
    return unionValue(members), true
end

---@param context VM.Snapshot.Evaluation
---@param uri Uri
---@param ast LuaParser.AstSnapshot
---@param callee integer
---@param signature VM.Snapshot.Signature
---@return VM.Snapshot.ValuePack? results
---@return boolean complete
local function evaluateSignature(context, uri, ast, callee, signature)
    local arguments = { n = 0 }
    if next(signature.generics) then
        if ast.kind[callee] == 'method' then
            local receiver, complete = evaluateNode(context, uri, ast.first[callee])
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
            local value, complete = evaluateNode(context, uri, argument, expand and 0 or nil)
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

---@param signature VM.Snapshot.Signature
---@param arguments { n: integer, [integer]: string? }
---@return VM.Snapshot.ValuePack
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
            results[results.n] = result.value or typeValue(bindings[name] or (signature.generics[name] and 'any') or name)
        end
    end
    return results
end

---@param context VM.Snapshot.Evaluation
---@param uri Uri
---@param nodeId integer
---@return VM.Snapshot.Value? value
---@return boolean complete
local function evaluateInitializer(context, uri, nodeId)
    local vm = context.vm
    local ast = vm.files[uri]
    local kind = ast.kind[nodeId]
    if kind == 'table' then
        return evaluateTable(context, uri, ast, nodeId)
    end
    local graph = vm:getGraph(uri)
    local declaration = graph.definitions[nodeId]
    local annotation = declaration and graph.declaredTypes[declaration]
    if annotation then
        return evaluateType(vm, uri, annotation)
    end
    if kind == 'function' then
        local annotation = graph.signatures[nodeId]
        if ast.kind[annotation] == 'cat-function' then
            return annotatedSignature(ast, annotation), true
        end
        return declaredSignature(vm, uri, ast, nodeId, annotation)
    end
    if kind == 'call' then
        local callee = ast.first[nodeId]
        local signature, complete = evaluateNode(context, uri, callee)
        if complete and type(signature) == 'table' and signature[signatureKind] then
            return evaluateSignature(context, uri, ast, callee, signature)
        end
        return nil, false
    end
    local slot = graph.returnSlots[nodeId]
    if slot then
        return evaluateNode(context, uri, slot.call, slot.index)
    end
    local initializer = graph.initializers[nodeId]
    local environment = graph.environments[nodeId]
    if environment == true then
        local name = ast.data[nodeId]
        if name == '_ENV' then
            return vm.environment, true
        end
        return evaluateEnvironmentField(context, uri, nodeId, name)
    end
    if environment == false then
        return nil, false
    end
    if environment then
        local base, complete = evaluateNode(context, uri, environment)
        local name = ast.data[nodeId]
        if name == '_ENV' then
            return base, complete
        end
        if not complete or type(base) ~= 'table' then
            return nil, false
        end
        if base == vm.environment then
            return evaluateEnvironmentField(context, uri, nodeId, name)
        end
        return base[name], true
    end
    if initializer == false then
        return nil, false
    end
    if not initializer then
        return nil, true
    end
    local value, complete = evaluateNode(context, uri, initializer)
    if complete and value ~= nil and type(value) ~= 'table' then
        return typeValue(argumentType(value)), true
    end
    return value, complete
end

---@param context VM.Snapshot.Evaluation
---@param uri Uri
---@param nodeId? integer
---@param returnIndex? integer
---@return VM.Snapshot.Value? value
---@return boolean complete
function evaluateNode(context, uri, nodeId, returnIndex)
    local self = context.vm
    local ast = self.files[uri]
    if not ast then
        return nil, false
    end
    local kind = ast.kind[nodeId]
    if kind == 'call' and returnIndex ~= 0 then
        local results, complete = evaluateNode(context, uri, nodeId, 0)
        if not complete or type(results) ~= 'table' then
            return nil, false
        end
        return results[returnIndex or 1], true
    end
    if kind == 'paren' or kind == 'unary' or kind == 'binary' then
        return evaluateOperation(context, uri, ast, nodeId, kind)
    end
    if kind == 'field' or kind == 'method' then
        return evaluateField(context, uri, ast, nodeId)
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
        value = flow.narrowRead(self.graphs[uri], nodeId, value, abstractType, unionValue)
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
---@return VM.Snapshot.Value? value
---@return boolean complete
function M:evaluate(uri, nodeId)
    return self:withEvaluation(evaluateNode, uri, nodeId)
end
