--- 取得跳过属性后的类型声明内容。
---@param ast LuaParser.Ast
---@param node integer
---@return integer?
local function declarationBody(ast, node)
    if ast.kind[node] == 'cat-declareclass' then
        return nil
    end
    local child = ast.first[node]
    if ast.kind[child] == 'cat-attributes' then
        return ast.next[child]
    end
    return child
end

--- 默认父类的名字绑定在工厂声明文件，显式继承始终使用类自身的声明。
---@param vm VM
---@param declaration VM.TypeDeclaration
---@return LuaParser.Ast ast
---@return integer? body
---@return Uri source
local function classBody(vm, declaration)
    if declaration.defaultBase then
        local source = assert(declaration.factory).uri
        return assert(vm.files[source]), declaration.defaultBase, source
    end
    local ast = assert(vm.files[declaration.uri])
    return ast, declarationBody(ast, declaration.node), declaration.uri
end

--- 取得别名声明的形参组和定义体。
---@param ast LuaParser.Ast
---@param node integer
---@return integer? generics
---@return integer? body
local function genericAliasBody(ast, node)
    local name = ast.first[node]
    if ast.kind[name] == 'cat-attributes' then
        name = ast.next[name]
    end
    if ast.kind[name] ~= 'cat-entry-name' then
        return nil, nil
    end
    local generics = ast.next[name]
    if ast.kind[generics] == 'cat-generics' then
        return generics, ast.next[generics]
    end
    return nil, generics
end

---@param ast LuaParser.Ast
---@param entry integer
---@return string name
---@return integer? constraint
---@return integer? default
function ls.vm.genericParameter(ast, entry)
    local name = ast.first[entry]
    local constraint = ast.next[name]
    local default = constraint
    if ast.kind[constraint] == 'cat-default' then
        constraint = nil
    elseif constraint then
        default = ast.next[constraint]
    end
    return ast.data[name], constraint, default and ast.first[default]
end

---@param ast LuaParser.Ast
---@param group? integer
---@param mode? 'allow'|'collect'
---@return string[]? parameters
---@return table<integer, integer>? defaults
---@return table<integer, integer>? constraints
local function genericParameterNames(ast, group, mode)
    if ast.kind[group] ~= 'cat-generics' then
        return nil
    end
    local parameters = {}
    local defaults, constraints
    local entry = ast.first[group]
    while entry do
        local name, constraint, default = ls.vm.genericParameter(ast, entry)
        if ast.kind[ast.first[entry]] ~= 'cat-entry-name' or constraint and not mode then
            return nil
        end
        parameters[#parameters+1] = name
        if constraint and mode == 'collect' then
            constraints = constraints or {}
            constraints[#parameters] = constraint
        end
        if default then
            defaults = defaults or {}
            defaults[#parameters] = default
        end
        entry = ast.next[entry]
    end
    return parameters, defaults, constraints
end

local function acceptsArity(parameters, defaults, arity)
    if arity > #parameters then
        return false
    end
    for index = arity + 1, #parameters do
        if not defaults?[index] then
            return false
        end
    end
    return true
end

--- 在声明文件内依次补全尾部实参，调用方负责标记正在求值的声明。
---@async
---@param vm VM
---@param uri Uri
---@param names string[]
---@param defaults? table<integer, integer>
---@param arguments VM.ValuePack
---@param seen table<Uri, table<integer, true?>>
---@param callUri? Uri
---@return table<string, VM.ValuePack>?
---@return VM.ValuePack?
local function bindTypeArguments(vm, uri, names, defaults, arguments, seen, callUri)
    local bindings = {}
    local values = arguments
    if arguments.n < #names then
        values = { n = #names }
    end
    for index, name in ipairs(names) do
        local value = arguments[index]
        if index > arguments.n then
            local complete
            value, complete = ls.vm.evaluateType(vm, uri, defaults?[index], seen, bindings, callUri)
            if not complete then
                return nil
            end
        end
        if values ~= arguments then
            values[index] = value
        end
        bindings[name] = { value, n = 1 }
    end
    return bindings, values
end

---@param vm VM
---@param declaration VM.TypeDeclaration
---@return string[]? parameters
---@return table<integer, integer>? defaults
local function genericParameters(vm, declaration)
    local ast = assert(vm.files[declaration.uri])
    local group = declarationBody(ast, declaration.node)
    return genericParameterNames(ast, group, 'allow')
end

---@param vm VM
---@param declaration VM.TypeDeclaration
---@return string[]? parameters
---@return table<integer, integer>? defaults
local function genericAliasParameters(vm, declaration)
    local ast = assert(vm.files[declaration.uri])
    local group = genericAliasBody(ast, declaration.node)
    return genericParameterNames(ast, group, 'allow')
end

---@alias VM.TypeArgumentRange { min: integer, max: integer, constrained?: boolean }

--- 取得可见类型声明允许的实参数量，未定义时返回 nil，无法确定时返回空列表。
---@async
---@param vm VM
---@param uri Uri
---@param name string
---@return VM.TypeArgumentRange[]?
function ls.vm.typeArgumentRanges(vm, uri, name)
    local declarations, isClass = vm:getTypeDeclarations(uri, name, true)
    if #declarations == 0 then return nil end
    local ranges = {}
    for _, declaration in ipairs(declarations) do
        local ast = vm.files[declaration.uri]
        if not ast or declaration.factory then return {} end
        local group
        if isClass then
            group = declarationBody(ast, declaration.node)
        else
            group = genericAliasBody(ast, declaration.node)
        end
        local min, max = 0, 0
        local constrained
        if ast.kind[group] == 'cat-generics' then
            local entry = ast.first[group]
            while entry do
                if ast.data[entry] == 'pack' or ast.kind[ast.first[entry]] ~= 'cat-entry-name' then
                    return {}
                end
                local _, constraint, default = ls.vm.genericParameter(ast, entry)
                if not isClass and constraint then constrained = true end
                max = max + 1
                if not default then min = max end
                entry = ast.next[entry]
            end
        end
        ranges[#ranges+1] = { min = min, max = max, constrained = constrained }
    end
    return ranges
end

--- 解析泛型类声明及其形参名称。
---@async
---@param vm VM
---@param uri Uri
---@param name string
---@return VM.TypeDeclaration? declaration
---@return string[]? parameters
---@return table<integer, integer>? defaults
local function genericClassDeclaration(vm, uri, name)
    local declarations, isClass = vm:getTypeDeclarations(uri, name, true)
    if not isClass or #declarations ~= 1 then
        return nil, nil
    end
    local declaration = declarations[1]
    return declaration, genericParameters(vm, declaration)
end

---@alias VM.GenericAliasDeclaration { declaration: VM.TypeDeclaration, parameters: string[], defaults?: table<integer, integer>, constraints?: table<integer, integer> }

--- 解析泛型别名声明及其形参名称。
---@async
---@param vm VM
---@param uri Uri
---@param name string
---@param arity integer
---@param declarations? VM.TypeDeclaration[]
---@return VM.GenericAliasDeclaration[]? declarations
local function genericAliasDeclarations(vm, uri, name, arity, declarations)
    if not declarations then
        local isClass
        declarations, isClass = vm:getTypeDeclarations(uri, name, true)
        if isClass or #declarations == 0 then
            return nil
        end
    end
    local result = {}
    for _, declaration in ipairs(declarations) do
        local ast = assert(vm.files[declaration.uri])
        local group = genericAliasBody(ast, declaration.node)
        local parameters, defaults, constraints
        if group then
            parameters, defaults, constraints = genericParameterNames(ast, group, 'collect')
        elseif arity == 0 then
            parameters = {}
        end
        if parameters and acceptsArity(parameters, defaults, arity) then
            result[#result+1] = {
                declaration = declaration, parameters = parameters, defaults = defaults, constraints = constraints,
            }
        end
    end
    if #result == 0 then
        return nil
    end
    return result
end

---@alias VM.AliasMismatch { index: integer, expected?: VM.Value, actual?: VM.Value }

--- 判断类型或联合成员是否仍含未绑定的类型名。
---@param value? VM.Value
---@return boolean
function ls.vm.hasUnboundType(value)
    local t = ls.vm.asType(value)
    if t then
        return not t.classes and not t.aliases and not ls.vm.isBasicType(t.type)
    end
    local members = ls.vm.asUnion(value)
    if members then
        for _, member in members:each() do
            if ls.vm.hasUnboundType(member) then return true end
        end
    end
    return false
end

---@async
local function mismatchAt(index, actual, expected, seen)
    local source, known = ls.vm.expandAliases(actual, seen)
    if not known or ls.vm.hasUnboundType(source) then return nil end
    local target, resolved = ls.vm.expandAliases(expected, seen)
    if not resolved or ls.vm.hasUnboundType(target) then return nil end
    if ls.vm.canCast(source, target) == false then
        return { index = index, actual = actual, expected = expected }
    end
    return nil
end

---@async
---@param vm VM
---@param candidate VM.GenericAliasDeclaration
---@param arguments VM.ValuePack
---@param seen table
---@param callUri? Uri
---@param signature? VM.Signature
---@return boolean?
---@return VM.AliasMismatch?
local function checkAlias(vm, candidate, arguments, seen, callUri, signature)
    local declaration = candidate.declaration
    local uri, id = declaration.uri, declaration.node
    local visited = seen[uri] or {}
    if visited[id] then return nil end
    seen[uri] = visited
    visited[id] = true
    local bindings, values = bindTypeArguments(vm, uri, candidate.parameters, candidate.defaults, arguments, seen, callUri)
    if not bindings or not values then
        visited[id] = nil
        return nil
    end
    for index = 1, values.n do
        local constraint = candidate.constraints?[index]
        if constraint then
            local expected, complete = ls.vm.evaluateType(vm, uri, constraint, seen, bindings, callUri)
            if not complete then
                visited[id] = nil
                return nil
            end
            local mismatch = mismatchAt(index, values[index], expected, seen)
            if mismatch then
                visited[id] = nil
                return false, mismatch
            end
            if signature and index <= arguments.n then
                signature.parameters[index] = { type = ls.vm.valueType(expected), value = expected }
            end
        end
    end
    visited[id] = nil
    return true
end

--- 按类型实参及默认值筛选同名别名，约束只参与匹配，保留实参原值。
---@async
---@param vm VM
---@param candidates VM.GenericAliasDeclaration[]
---@param arguments VM.ValuePack
---@param seen? table<Uri, table<integer, true?>>
---@param callUri? Uri
---@return VM.GenericAliasDeclaration[]?
---@return VM.AliasMismatch?
local function filterAliases(vm, candidates, arguments, seen, callUri)
    if #candidates == 1 then
        local only = candidates[1]
        if only.constraints then
            local valid, mismatch = checkAlias(vm, only, arguments, seen or {}, callUri)
            if not valid then return nil, mismatch end
        end
        return candidates
    end
    seen = seen or {}
    local signatures, owners = {}, {}
    local best, mismatch
    for _, candidate in ipairs(candidates) do
        local cost = #candidate.parameters - arguments.n
        if best and cost > best then goto continue end
        ---@type VM.Signature
        local signature = { parameters = {}, returns = {}, generics = {} }
        if candidate.constraints then
            local valid, failure = checkAlias(vm, candidate, arguments, seen, callUri, signature)
            if valid == nil then return nil end
            if not valid then
                if failure and (not mismatch or failure.index > mismatch.index) then mismatch = failure end
                goto continue
            end
        end
        if best and cost < best then signatures = {} end
        best = cost
        for i = 1, arguments.n do
            signature.parameters[i] = signature.parameters[i] or { type = 'any', value = ls.vm.typeValue('any') }
        end
        signatures[#signatures+1] = signature
        owners[signature] = candidate
        ::continue::
    end
    if #signatures == 0 then return nil, mismatch end
    local selected = ls.vm.selectOverloadSignatures(signatures, arguments)
    if not selected then return nil end
    local result = {}
    for i, signature in ipairs(selected) do
        result[i] = owners[signature]
    end
    return result
end

---@async
local function selectAliases(vm, candidates, arguments, seen, callUri)
    local selected, mismatch = filterAliases(vm, candidates, arguments, seen, callUri)
    if not selected then return nil, mismatch end
    local declarations = {}
    for index, candidate in ipairs(selected) do
        declarations[index] = candidate.declaration
    end
    return declarations
end

--- 检查声明中可独立确定的默认类型，依赖实参的约束在实例化时检查。
---@async
---@param vm VM
---@param uri Uri
---@param alias integer
---@param report async fun(node: integer, name: string, mismatch: VM.AliasMismatch)
function ls.vm.checkAliasDefaults(vm, uri, alias, report)
    local ast = assert(vm.files[uri])
    local group = genericAliasBody(ast, alias)
    if not group then return end
    local entry, index = ast.first[group], 0
    while entry do
        local _, constraint, default = ls.vm.genericParameter(ast, entry)
        index = index + 1
        if constraint and default then
            local seen = { [uri] = { [alias] = true } }
            local actual, known = ls.vm.evaluateType(vm, uri, default, seen)
            local expected, resolved = ls.vm.evaluateType(vm, uri, constraint, seen)
            if known and resolved then
                local mismatch = mismatchAt(index, actual, expected, seen)
                if mismatch then
                    local name = ast.first[alias]
                    if ast.kind[name] == 'cat-attributes' then name = ast.next[name] end
                    report(default, ast.data[name], mismatch)
                end
            end
        end
        entry = ast.next[entry]
    end
end

--- 检查已写全的别名实参，只有全部可用声明都不匹配时才返回差异。
---@async
---@param vm VM
---@param uri Uri
---@param head integer
---@param arity integer
---@return VM.AliasMismatch?
---@return integer? node
function ls.vm.aliasArgumentMismatch(vm, uri, head, arity)
    local ast = assert(vm.files[uri])
    local candidates = genericAliasDeclarations(vm, uri, ast.data[head], arity)
    if not candidates then return nil end
    local arguments = { n = arity }
    local node = ast.next[head]
    for index = 1, arity do
        local value, complete = ls.vm.evaluateType(vm, uri, node)
        if not complete then return nil end
        arguments[index] = value
        node = ast.next[node]
    end
    local _, mismatch = filterAliases(vm, candidates, arguments)
    if not mismatch or mismatch.index > arity then return nil end
    node = head
    for _ = 1, mismatch.index do node = ast.next[node] end
    return mismatch, node
end

--- 按已填写的实参解析当前别名参数的约束，供注解补全使用。
---@async
---@param vm VM
---@param uri Uri
---@param head integer
---@param index integer
---@return VM.Union?
function ls.vm.aliasArgumentConstraints(vm, uri, head, index)
    local ast = assert(vm.files[uri])
    local declarations, isClass = vm:getTypeDeclarations(uri, ast.data[head], true)
    if isClass then return nil end
    local values = ls.vm.createUnion()
    for _, declaration in ipairs(declarations) do
        local target = assert(vm.files[declaration.uri])
        local group = genericAliasBody(target, declaration.node)
        local names, _, constraints = genericParameterNames(target, group, 'collect')
        if not names or not constraints?[index] then goto continue end
        local bindings = {}
        local node = ast.next[head]
        for i = 1, index - 1 do
            local value, complete = ls.vm.evaluateType(vm, uri, node)
            if not complete then goto continue end
            if constraints[i] then
                local expected, known = ls.vm.evaluateType(vm, declaration.uri, constraints[i], {}, bindings)
                if known and mismatchAt(i, value, expected, {}) then goto continue end
            end
            bindings[names[i]] = { value, n = 1 }
            node = ast.next[node]
        end
        local value, complete = ls.vm.evaluateType(vm, declaration.uri, constraints[index], {}, bindings)
        if complete then
            local expanded, resolved = ls.vm.expandAliases(value)
            if resolved then values:add(expanded) end
        end
        ::continue::
    end
    if values.n > 0 then return values end
end

--- 取得泛型类唯一索引字段中的键和值形参名。
---@param vm VM
---@param declaration VM.TypeDeclaration
---@return string? key
---@return string? value
local function genericClassIndexField(vm, declaration)
    local ast = assert(vm.files[declaration.uri])
    local generics = declarationBody(ast, declaration.node)
    local base = ast.next[generics]
    if base and ast.kind[base] ~= 'cat-tail' then
        return nil, nil
    end
    local group = ast.annotationGroups[declaration.node]
    local annotation = ast.next[declaration.node]
    local keyName, valueName
    while group and annotation and ast.annotationGroups[annotation] == group and ast.kind[annotation] ~= 'class' do
        if ast.kind[annotation] == 'cat-field' then
            if keyName then
                return nil, nil
            end
            local entry = ast.first[annotation]
            if ast.kind[entry] == 'cat-visibility' then
                entry = ast.next[entry]
            end
            local key = ast.first[entry]
            local value = ast.next[key]
            if ast.data[entry] ~= 'index' or ast.kind[key] ~= 'cat-name' or ast.kind[value] ~= 'cat-name' then
                return nil, nil
            end
            keyName, valueName = ast.data[key], ast.data[value]
        end
        annotation = ast.next[annotation]
    end
    return keyName, valueName
end

---@param vm VM
---@param name string
---@param classes VM.TypeDeclaration[]
---@param arguments VM.ValuePack
---@return VM.Type
local function classInstance(vm, name, classes, arguments)
    local result = ls.vm.createType(name, classes)
    result.arguments = arguments
    result.owner = vm
    result.generation = vm.valueGeneration
    return result
end

---@async
---@param vm VM
---@param name string
---@param declarations VM.TypeDeclaration[]
---@param arguments VM.ValuePack
---@param seen? table<Uri, table<integer, true?>>
---@param callUri? Uri
---@return VM.Type?
---@return boolean
local function instantiateClass(vm, name, declarations, arguments, seen, callUri)
    local classes = {}
    local prototypes = {}
    local candidates = {}
    for _, declaration in ipairs(declarations) do
        local parameters, defaults = genericParameters(vm, declaration)
        if parameters and acceptsArity(parameters, defaults, arguments.n) then
            local targetAst = assert(vm.files[declaration.uri])
            local generics = declarationBody(targetAst, declaration.node)
            local entry = targetAst.first[generics]
            local signature = { parameters = {}, returns = {}, generics = {} }
            seen = seen or {}
            local visited = seen[declaration.uri] or {}
            if visited[declaration.node] then
                return nil, false
            end
            seen[declaration.uri] = visited
            visited[declaration.node] = true
            local classBindings, values = bindTypeArguments(vm, declaration.uri, parameters, defaults, arguments, seen, callUri)
            if not classBindings then
                visited[declaration.node] = nil
                return nil, false
            end
            if #declarations == 1 and values then
                visited[declaration.node] = nil
                return classInstance(vm, name, declarations, values), true
            end
            for index = 1, arguments.n do
                local _, constraint = ls.vm.genericParameter(targetAst, entry)
                local value = ls.vm.typeValue('any')
                if constraint then
                    local complete
                    value, complete = ls.vm.evaluateType(vm, declaration.uri, constraint, seen, classBindings)
                    if not complete then
                        visited[declaration.node] = nil
                        return nil, false
                    end
                end
                signature.parameters[index] = {
                    type = ls.vm.valueType(value),
                    value = value,
                }
                entry = targetAst.next[entry]
            end
            visited[declaration.node] = nil
            prototypes[#prototypes+1] = signature
            candidates[signature] = {
                declaration = declaration,
                arguments = values,
                bindings = values ~= arguments and classBindings or nil,
            }
        elseif not parameters then
            local targetAst = assert(vm.files[declaration.uri])
            if targetAst.kind[declarationBody(targetAst, declaration.node)] == 'cat-generics' then
                return nil, false
            end
        end
    end
    local selected = ls.vm.selectOverloadSignatures(prototypes, arguments)
    if not selected then
        return nil, false
    end
    for _, prototype in ipairs(selected) do
        local candidate = assert(candidates[prototype])
        local declaration = candidate.declaration
        if #selected > 1 and candidate.bindings then
            -- 同名声明可有不同默认类型，避免借用第一条声明的补全结果。
            local copy = ls.util.tableMerge({}, declaration)
            copy.classBindings = candidate.bindings
            declaration = copy
        end
        classes[#classes+1] = declaration
    end
    if #classes == 0 then
        return nil, false
    end
    return classInstance(vm, name, classes, #selected == 1 and candidates[selected[1]].arguments or arguments), true
end

---@param vm VM
---@param declaration VM.TypeDeclaration
---@param arguments? VM.ValuePack
---@return table<string, VM.ValuePack>?
local function classBindings(vm, declaration, arguments)
    if declaration.classBindings then
        return declaration.classBindings
    end
    arguments = declaration.instanceArguments or arguments
    if not arguments then
        return nil
    end
    local parameters = genericParameters(vm, declaration)
    if not parameters or #parameters ~= arguments.n then
        return nil
    end
    local bindings = {}
    for index, name in ipairs(parameters) do
        bindings[name] = { arguments[index], n = 1 }
    end
    return bindings
end

--- 只补充未取得推断结果的函数泛型。默认表达式的节点按声明顺序生成。
---@async
---@param vm VM
---@param uri Uri
---@param defaults table<string, integer>
---@param bindings table<string, VM.ValuePack?>
---@param outer? table<string, VM.ValuePack?>
---@param seen? table<Uri, table<integer, true?>>
---@param callUri? Uri
---@return boolean
local function applyFunctionDefaults(vm, uri, defaults, bindings, outer, seen, callUri)
    local pending = {}
    for name in pairs(defaults) do
        if not bindings[name] then
            pending[#pending+1] = name
        end
    end
    if #pending == 0 then
        return true
    end
    table.sort(pending, function (a, b) return defaults[a] < defaults[b] end)
    local visible = bindings
    if outer then
        visible = {}
        for name, binding in pairs(outer) do
            visible[name] = binding
        end
        for name, binding in pairs(bindings) do
            visible[name] = binding
        end
    end
    for _, name in ipairs(pending) do
        local value, complete = ls.vm.evaluateType(vm, uri, defaults[name], seen, visible, callUri)
        if not complete then
            return false
        end
        bindings[name] = { value, n = 1 }
        visible[name] = bindings[name]
    end
    return true
end

---@class VM.AnnotationHelpers
---@field applyFunctionDefaults async fun(vm: VM, uri: Uri, defaults: table<string, integer>, bindings: table<string, VM.ValuePack?>, outer?: table<string, VM.ValuePack?>, seen?: table<Uri, table<integer, true?>>, callUri?: Uri): boolean
---@field classBindings fun(vm: VM, declaration: VM.TypeDeclaration, arguments?: VM.ValuePack): table<string, VM.ValuePack>?
---@field bindTypeArguments async fun(vm: VM, uri: Uri, names: string[], defaults: table<integer, integer>?, arguments: VM.ValuePack, seen: table<Uri, table<integer, true?>>, callUri?: Uri): table<string, VM.ValuePack>?, VM.ValuePack?
---@field instantiateClass async fun(vm: VM, name: string, declarations: VM.TypeDeclaration[], arguments: VM.ValuePack, seen?: table<Uri, table<integer, true?>>, callUri?: Uri): VM.Type?, boolean
---@field declarationBody fun(ast: LuaParser.Ast, node: integer): integer?
---@field classBody fun(vm: VM, declaration: VM.TypeDeclaration): (LuaParser.Ast, integer?, Uri)
---@field genericAliasBody fun(ast: LuaParser.Ast, node: integer): integer?, integer?
---@field genericClassDeclaration async fun(vm: VM, uri: Uri, name: string): VM.TypeDeclaration?, string[]?, table<integer, integer>?
---@field genericParameters fun(vm: VM, declaration: VM.TypeDeclaration): string[]?, table<integer, integer>?
---@field genericClassIndexField fun(vm: VM, declaration: VM.TypeDeclaration): string?, string?
---@field filterAliases async fun(vm: VM, candidates: VM.GenericAliasDeclaration[], arguments: VM.ValuePack, seen?: table<Uri, table<integer, true?>>, callUri?: Uri): VM.GenericAliasDeclaration[]?, VM.AliasMismatch?
---@field selectAliases async fun(vm: VM, candidates: VM.GenericAliasDeclaration[], arguments: VM.ValuePack, seen?: table<Uri, table<integer, true?>>, callUri?: Uri): VM.TypeDeclaration[]?, VM.AliasMismatch?
---@field genericAliasDeclarations async fun(vm: VM, uri: Uri, name: string, arity: integer, declarations?: VM.TypeDeclaration[]): VM.GenericAliasDeclaration[]?
---@field genericAliasParameters fun(vm: VM, declaration: VM.TypeDeclaration): string[]?, table<integer, integer>?
local helpers = {
    applyFunctionDefaults = applyFunctionDefaults,
    classBindings = classBindings,
    bindTypeArguments = bindTypeArguments,
    instantiateClass = instantiateClass,
    declarationBody = declarationBody,
    classBody = classBody,
    genericAliasBody = genericAliasBody,
    genericClassDeclaration = genericClassDeclaration,
    genericParameters = genericParameters,
    genericClassIndexField = genericClassIndexField,
    filterAliases = filterAliases,
    selectAliases = selectAliases,
    genericAliasDeclarations = genericAliasDeclarations,
    genericAliasParameters = genericAliasParameters,
}

return helpers
