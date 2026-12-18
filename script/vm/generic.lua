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
---@param allowConstraints? boolean
---@return string[]? parameters
---@return table<integer, integer>? defaults
local function genericParameterNames(ast, group, allowConstraints)
    if ast.kind[group] ~= 'cat-generics' then
        return nil
    end
    local parameters = {}
    local defaults
    local entry = ast.first[group]
    while entry do
        local name, constraint, default = ls.vm.genericParameter(ast, entry)
        if ast.kind[ast.first[entry]] ~= 'cat-entry-name' or constraint and not allowConstraints then
            return nil
        end
        parameters[#parameters+1] = name
        if default then
            defaults = defaults or {}
            defaults[#parameters] = default
        end
        entry = ast.next[entry]
    end
    return parameters, defaults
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
    return genericParameterNames(ast, group, true)
end

---@param vm VM
---@param declaration VM.TypeDeclaration
---@return string[]? parameters
---@return table<integer, integer>? defaults
local function genericAliasParameters(vm, declaration)
    local ast = assert(vm.files[declaration.uri])
    local group = genericAliasBody(ast, declaration.node)
    return genericParameterNames(ast, group)
end

---@alias VM.TypeArgumentRange { min: integer, max: integer }

--- 取得可见类型声明允许的实参数量，未定义时返回 nil，无法确定时返回空列表。
---@param vm VM
---@param uri Uri
---@param name string
---@return VM.TypeArgumentRange[]?
function ls.vm.typeArgumentRanges(vm, uri, name)
    local declarations, isClass = vm:getTypeDeclarations(uri, name)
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
        if ast.kind[group] == 'cat-generics' then
            local entry = ast.first[group]
            while entry do
                if ast.data[entry] == 'pack' or ast.kind[ast.first[entry]] ~= 'cat-entry-name' then
                    return {}
                end
                local default = select(3, ls.vm.genericParameter(ast, entry))
                max = max + 1
                if not default then min = max end
                entry = ast.next[entry]
            end
        end
        ranges[#ranges+1] = { min = min, max = max }
    end
    return ranges
end

--- 解析泛型类声明及其形参名称。
---@param vm VM
---@param uri Uri
---@param name string
---@return VM.TypeDeclaration? declaration
---@return string[]? parameters
---@return table<integer, integer>? defaults
local function genericClassDeclaration(vm, uri, name)
    local declarations, isClass = vm:getTypeDeclarations(uri, name)
    if not isClass or #declarations ~= 1 then
        return nil, nil
    end
    local declaration = declarations[1]
    local ast = assert(vm.files[declaration.uri])
    return declaration, genericParameterNames(ast, declarationBody(ast, declaration.node))
end

---@alias VM.GenericAliasDeclaration { declaration: VM.TypeDeclaration, parameters: string[], defaults?: table<integer, integer> }

--- 解析泛型别名声明及其形参名称。
---@param vm VM
---@param uri Uri
---@param name string
---@param arity integer
---@param declarations? VM.TypeDeclaration[]
---@return VM.GenericAliasDeclaration[]? declarations
local function genericAliasDeclarations(vm, uri, name, arity, declarations)
    if not declarations then
        local isClass
        declarations, isClass = vm:getTypeDeclarations(uri, name)
        if isClass or #declarations == 0 then
            return nil
        end
    end
    local result = {}
    local best
    for _, declaration in ipairs(declarations) do
        local ast = assert(vm.files[declaration.uri])
        local group = genericAliasBody(ast, declaration.node)
        local parameters, defaults
        if group then
            parameters, defaults = genericParameterNames(ast, group)
        elseif arity == 0 then
            parameters = {}
        end
        if parameters and acceptsArity(parameters, defaults, arity) then
            local cost = #parameters - arity
            if not best or cost < best then
                best = cost
                result = {}
            end
            if cost == best then
                result[#result+1] = { declaration = declaration, parameters = parameters, defaults = defaults }
            end
        end
    end
    if #result == 0 then
        return nil
    end
    return result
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
        local candidate = candidates[prototype]
        local declaration = candidate.declaration
        if #selected > 1 and candidate.bindings then
            -- 同名声明可有不同默认类型，避免借用第一条声明的补全结果。
            local copy = {}
            for key, field in pairs(declaration) do
                copy[key] = field
            end
            copy.classBindings = candidate.bindings
            declaration = copy
        end
        classes[#classes+1] = declaration
    end
    if #classes == 0 then
        return nil, false
    end
    local result = ls.vm.createType(name, classes)
    result.arguments = #selected == 1 and candidates[selected[1]].arguments or arguments
    result.owner = vm
    result.generation = vm.valueGeneration
    return result, true
end

---@param vm VM
---@param declaration VM.TypeDeclaration
---@param arguments? VM.ValuePack
---@return table<string, VM.ValuePack>?
local function classBindings(vm, declaration, arguments)
    if declaration.classBindings then
        return declaration.classBindings
    end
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
---@field applyFunctionDefaults fun(vm: VM, uri: Uri, defaults: table<string, integer>, bindings: table<string, VM.ValuePack?>, outer?: table<string, VM.ValuePack?>, seen?: table<Uri, table<integer, true?>>, callUri?: Uri): boolean
---@field classBindings fun(vm: VM, declaration: VM.TypeDeclaration, arguments?: VM.ValuePack): table<string, VM.ValuePack>?
---@field bindTypeArguments fun(vm: VM, uri: Uri, names: string[], defaults: table<integer, integer>?, arguments: VM.ValuePack, seen: table<Uri, table<integer, true?>>, callUri?: Uri): table<string, VM.ValuePack>?, VM.ValuePack?
---@field instantiateClass fun(vm: VM, name: string, declarations: VM.TypeDeclaration[], arguments: VM.ValuePack, seen?: table<Uri, table<integer, true?>>, callUri?: Uri): VM.Type?, boolean
---@field declarationBody fun(ast: LuaParser.Ast, node: integer): integer?
---@field genericAliasBody fun(ast: LuaParser.Ast, node: integer): integer?, integer?
---@field genericClassDeclaration fun(vm: VM, uri: Uri, name: string): VM.TypeDeclaration?, string[]?, table<integer, integer>?
---@field genericParameters fun(vm: VM, declaration: VM.TypeDeclaration): string[]?, table<integer, integer>?
---@field genericClassIndexField fun(vm: VM, declaration: VM.TypeDeclaration): string?, string?
---@field genericAliasDeclarations fun(vm: VM, uri: Uri, name: string, arity: integer, declarations?: VM.TypeDeclaration[]): VM.GenericAliasDeclaration[]?
---@field genericAliasParameters fun(vm: VM, declaration: VM.TypeDeclaration): string[]?, table<integer, integer>?
return {
    applyFunctionDefaults = applyFunctionDefaults,
    classBindings = classBindings,
    bindTypeArguments = bindTypeArguments,
    instantiateClass = instantiateClass,
    declarationBody = declarationBody,
    genericAliasBody = genericAliasBody,
    genericClassDeclaration = genericClassDeclaration,
    genericParameters = genericParameters,
    genericClassIndexField = genericClassIndexField,
    genericAliasDeclarations = genericAliasDeclarations,
    genericAliasParameters = genericAliasParameters,
}
