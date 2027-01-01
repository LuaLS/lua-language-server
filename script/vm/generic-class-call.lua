---@class VM.Type
---@field inferClassArguments? true # 类表的默认类型实参在实际调用中可由实参替换

---@class VM.GenericClassCall
---@field class VM.Type
---@field uri Uri
---@field origin? VM.GenericClassCall
---@field aliases? table<string, string>
---@field expressions? table<table, integer>
---@field projections? table<string, { node: integer, value: VM.Value }>
---@field symbols? table<VM.Type, string>
---@field arguments? table<string, VM.ValuePack>
---@field names string[]
---@field generics table<string, true|integer>
---@field defaults table<string, integer>

---@class VM.Signature
---@field classCall? VM.GenericClassCall

local generic = require 'vm.generic'
local M = {}

--- 查原表实际绑定的类声明。
---@param vm VM
---@param operand? VM.Value
---@return Uri?
---@return integer?
function M.owner(vm, operand)
    local source = type(operand) == 'table' and vm.tableSources[operand]
    if not source then return nil end
    local graph = vm:getBindings(source.uri)
    local binding = graph?.tableClassBindings[source.node]
    local owner = binding and graph?.classTypes[binding]
    if owner then return source.uri, owner end
    return nil
end

---@class VM.Graph
---@field wrappedClassTables? table<integer, integer>

--- 仅当调用结果保留了实参表的来源时，沿该表查找初始化位置声明的类。
---@param vm VM
---@param value VM.Type
---@return Uri?
---@return integer?
function M.wrappedOwner(vm, value)
    local source = value.original and vm.tableSources[value.original]
    if not source then return nil end
    local graph = vm:getBindings(source.uri)
    if not graph or not next(graph.classTypes) then return nil end
    local tables = graph.wrappedClassTables
    if not tables then
        local ast = assert(vm.files[source.uri])
        tables = {}
        for binding, class in pairs(graph.classTypes) do
            local init = graph.declaredInitializers[binding] or graph.fieldWritesByNode[binding]?.initializer
                      or graph.globalWrites?[binding]?.initializer
            if ast.kind[init] ~= 'call' then goto continue end
            local arg = ast.next[ast.first[init]]
            while arg do
                if ast.kind[arg] == 'table' then tables[arg] = class end
                arg = ast.next[arg]
            end
            ::continue::
        end
        graph.wrappedClassTables = tables
    end
    local owner = tables[source.node]
    if owner then return source.uri, owner end
    return nil
end

---@param ast LuaParser.Ast
---@param node integer
---@return boolean
local function hasCalls(ast, node)
    local group = ast.annotationGroups[node]
    local current = ast.next[node]
    while group and current and ast.annotationGroups[current] == group and ast.kind[current] ~= 'class' do
        if ast.kind[current] == 'cat-overload'
        or ast.kind[current] == 'cat-operator' and ast.data[current] == 'call' then
            return true
        end
        current = ast.next[current]
    end
    return false
end

--- 解析类表值，保留直接调用时尚能推断的类型参数。
---@async
---@param vm VM
---@param uri Uri
---@param node integer
---@return VM.Value?
---@return boolean
function M.tableType(vm, uri, node)
    local ast = assert(vm.files[uri])
    local value, complete = ls.vm.evaluateType(vm, uri, node)
    local group = generic.declarationBody(ast, node)
    if ast.kind[group] ~= 'cat-generics' then return value, complete end
    if not hasCalls(ast, node) and not ast.next[group] then return value, complete end
    local class = ls.vm.asType(value)
    if class and class.classes then
        local copy = ls.util.tableMerge(ls.vm.createType(class.type), class)
        copy.inferClassArguments = true
        return copy, true
    end
    local bound = ls.vm.createType(ast.data[node], vm:getBoundClasses(uri, uri, node))
    bound.owner, bound.generation = vm, vm.valueGeneration
    return bound, true
end

--- 从实例或原表绑定的声明取得具名类类型，供泛型推断使用。
---@async
---@param vm VM
---@param value? VM.Value
---@return VM.Type?
function M.argumentClass(vm, value)
    local class = ls.vm.asType(value)
    if not class then
        local uri, owner = M.owner(vm, value)
        if not uri or not owner then return nil end
        local named, complete = M.tableType(vm, uri, owner)
        if not complete then return nil end
        class = ls.vm.asType(named)
    end
    if class?.classes then return class end
    return nil
end

--- 将类声明的形参和默认值作为本次调用签名的外层泛型。
---@param ast LuaParser.Ast
---@param uri Uri
---@param group integer
---@param class VM.Type
---@return VM.GenericClassCall
function M.template(ast, uri, group, class)
    ---@type VM.GenericClassCall
    local template = { class = class, uri = uri, names = {}, generics = { self = true }, defaults = {} }
    local entry = ast.first[group]
    while entry do
        local name, constraint, default = ls.vm.genericParameter(ast, entry)
        template.names[#template.names+1] = name
        template.generics[name] = constraint or true
        template.defaults[name] = default
        entry = ast.next[entry]
    end
    return template
end

--- 用独立占位值区分传给父类的类型参数与固定实参。
---@param template? VM.GenericClassCall
---@param bindings? table<string, VM.ValuePack>
---@return table<string, VM.ValuePack>?
function M.baseBindings(template, bindings)
    if not template then return bindings end
    if template.arguments then return template.arguments end
    local symbols, arguments = {}, ls.util.tableMerge({}, bindings or {})
    for _, name in ipairs(template.names) do
        local symbol = bindings?[name]?[1] or ls.vm.createType('any')
        symbols[symbol] = name
        arguments[name] = { symbol, n = 1 }
    end
    template.symbols = symbols
    template.arguments = arguments
    return arguments
end

--- 记录含有类参数的复合父类实参，按实参值的身份追踪直接转交。
---@async
---@param template? VM.GenericClassCall
---@param ast LuaParser.Ast
---@param base integer
---@param parent? VM.Type
function M.rememberExpressions(template, ast, base, parent)
    if not template or ast.kind[base] ~= 'cat-generic' or not parent?.arguments then return end
    local node = ast.next[ast.first[base]]
    local index = 1
    while node do
        local value = parent.arguments[index]
        if type(value) == 'table' and not template.symbols?[value] and ast.kind[node] ~= 'cat-name' then
            for _, name in ipairs(template.names) do
                if ls.vm.signatureUsesGeneric(ast, node, name) then
                    template.expressions = template.expressions or {}
                    template.expressions[value] = node
                    break
                end
            end
        end
        index = index + 1
        node = ast.next[node]
    end
end

--- 按传入父类的实参对应关系映射当前重载中的类型参数。
---@param origin VM.GenericClassCall
---@param uri Uri
---@param bindings? table<string, VM.ValuePack>
---@param ast LuaParser.Ast
---@param group? integer
---@return VM.GenericClassCall
function M.inherited(origin, uri, bindings, ast, group)
    local aliases, generics, names = {}, { self = true }, {}
    local projections
    for name, binding in pairs(bindings or {}) do
        local value = binding[1]
        local source = origin.symbols?[value]
        local expression = origin.expressions?[value]
        if source then
            aliases[name] = source
            generics[name] = origin.generics[source]
            names[#names+1] = name
        elseif expression then
            projections = projections or {}
            projections[name] = { node = expression, value = value }
            generics[name] = expression
            names[#names+1] = name
        end
    end
    if group and ast.kind[group] == 'cat-generics' then
        local entry = ast.first[group]
        while entry do
            local name, constraint = ls.vm.genericParameter(ast, entry)
            if constraint and generics[name] == true then
                generics[name] = constraint
            end
            entry = ast.next[entry]
        end
    end
    return {
        class = origin.class, uri = uri, origin = origin, aliases = aliases, projections = projections,
        names = names, generics = generics, defaults = {},
    }
end

---@param ast LuaParser.Ast
---@param node? integer
---@param template VM.GenericClassCall
---@return VM.GenericClassCall
local function unshadowed(ast, node, template)
    local group = ast.first[node]
    local shadowed
    while group do
        if ast.kind[group] == 'cat-generics' then
            local entry = ast.first[group]
            while entry do
                local name = ls.vm.genericParameter(ast, entry)
                if template.generics[name] then
                    shadowed = shadowed or {}
                    shadowed[name] = true
                end
                entry = ast.next[entry]
            end
        end
        group = ast.next[group]
    end
    if not shadowed then return template end
    local aliases, generics, names, projections = {}, {}, {}, {}
    if not shadowed.self then generics.self = true end
    for _, name in ipairs(template.names) do
        if not shadowed[name] then
            if template.projections?[name] then
                projections[name] = template.projections[name]
            else
                aliases[name] = template.aliases?[name] or name
            end
            generics[name] = template.generics[name]
            names[#names+1] = name
        end
    end
    return {
        class = template.class, uri = template.uri, origin = template.origin or template,
        aliases = aliases, projections = projections, names = names, generics = generics, defaults = {},
    }
end

--- 补入仅由默认表达式或实例返回值引用的类参数。
---@param signature VM.Signature
---@param template VM.GenericClassCall
---@param ast LuaParser.Ast
function M.attach(signature, template, ast)
    if not next(signature.generics) then return end
    template = unshadowed(ast, signature.node, template)
    for name in pairs(signature.generics) do
        if template.generics[name] then
            signature.classCall = template
            break
        end
    end
    if not signature.classCall then return end
    for _, name in ipairs(template.names) do
        if not signature.generics[name] then
            signature.generics[name] = template.generics[name]
            if template.defaults[name] then
                signature.genericDefaults = signature.genericDefaults or {}
                signature.genericDefaults[name] = template.defaults[name]
            end
        end
    end
end

--- 取得泛型约束所在文件，继承的调用签名可能使用来自子类的约束。
---@param signature { uri?: Uri, classCall?: VM.GenericClassCall }
---@param name string
---@return Uri?
---@return VM.Value? projection
function ls.vm.genericConstraintSource(signature, name)
    local template = signature.classCall
    while template and template.origin do
        local projection = template.projections?[name]
        if projection then return template.origin.uri, projection.value end
        local source = template.aliases?[name]
        if not source or type(template.origin.generics[source]) ~= 'number' then break end
        template, name = template.origin, source
    end
    return template?.uri or signature.uri
end

--- 计算继承传参附带的数组层数，合并读点后再推断元素类型。
---@param signature VM.Signature
---@param name string
---@return integer
function M.arrayDepth(signature, name)
    local _, value = ls.vm.genericConstraintSource(signature, name)
    local depth = 0
    local array = ls.vm.asType(value)?.array
    while array do
        depth = depth + 1
        array = ls.vm.asType(array[1])?.array
    end
    return depth
end

--- 求泛型约束，复合父类实参已在子类声明处代入占位类型。
---@async
---@param vm VM
---@param signature { uri?: Uri, classCall?: VM.GenericClassCall }
---@param name string
---@param node integer
---@param bindings? table<string, VM.ValuePack?>
---@param seen? table<Uri, table<integer, true?>>
---@return VM.Value?
---@return boolean
function ls.vm.evaluateGenericConstraint(vm, signature, name, node, bindings, seen)
    local source, projection = ls.vm.genericConstraintSource(signature, name)
    if projection ~= nil then return projection, true end
    if not source then return nil, false end
    return ls.vm.evaluateType(vm, source, node, seen, bindings)
end

---@async
---@param inference VM.SignatureInference
---@param origin VM.GenericClassCall
---@param values table<string, VM.ValuePack?>
---@param arguments VM.ValuePack
---@param literals table<integer, true?>
---@param offset integer
---@param incompleteArgument? integer
---@return boolean
local function inferProjections(inference, origin, values, arguments, literals, offset, incompleteArgument)
    local template = assert(inference.signature.classCall)
    ---@type VM.Signature
    local source = {
        uri = origin.uri, generics = origin.generics, parameters = {}, returns = {},
        genericDefaults = origin.defaults, classCall = origin,
    }
    local inputs, tables = { n = 0 }, {}
    local function add(node, value, literal)
        inputs.n = inputs.n + 1
        inputs[inputs.n] = value
        tables[inputs.n] = literal
        source.parameters[inputs.n] = { type = 'any', expression = node }
    end
    for _, name in ipairs(template.names) do
        local projection = template.projections?[name]
        if not projection then goto continue end
        local count = inputs.n
        for slot, parameter in ipairs(inference.signature.parameters) do
            local index = slot + offset
            if parameter.generic and parameter.type == name and not parameter.variadic
            and index <= arguments.n and index ~= incompleteArgument
            and (not parameter.optional or arguments[index] ~= nil) then
                add(projection.node, arguments[index], literals[index])
            end
        end
        local candidate = inference.bindings[name]
        if inputs.n == count and candidate then
            local node = inference.tableValueNodes?[candidate[1]]
            local literal = node and inference.vm.files[inference.callUri]?.kind[node] == 'table'
            add(projection.node, candidate[1], literal or nil)
        end
        ::continue::
    end
    local inner = New 'VM.SignatureInference' (inference.vm, source, inference.callUri, inference.tableValueNodes)
    inner.bindings = values
    return inner:inferTypeArguments(inputs, tables) ~= nil
end

--- 在声明文件中求继承的默认值，再用本次参数构造 self。
---@async
---@param inference VM.SignatureInference
---@param arguments VM.ValuePack
---@param literals table<integer, true?>
---@param offset integer
---@param incompleteArgument? integer
---@return boolean
function M.finish(inference, arguments, literals, offset, incompleteArgument)
    local vm, signature, bindings = inference.vm, inference.signature, inference.bindings
    local template = assert(signature.classCall)
    local values = bindings
    local origin = template.origin
    if origin then
        values = {}
        for name, source in pairs(template.aliases or {}) do
            local value, previous = bindings[name], values[source]
            if value and previous and not inference:sameArgumentType(previous[1], value[1]) then
                values[source] = { ls.vm.typeValue('any'), n = 1 }
            elseif value then
                values[source] = value
            end
        end
        if origin.origin or template.projections and next(template.projections) then
            if not inferProjections(inference, origin, values, arguments, literals, offset, incompleteArgument) then
                return false
            end
        else
            for _, name in ipairs(origin.names) do
                if not values[name] and not origin.defaults[name] then
                    values[name] = { ls.vm.typeValue('any'), n = 1 }
                end
            end
            if not generic.applyFunctionDefaults(vm, origin.uri, origin.defaults, values) then return false end
        end
        for name, source in pairs(template.aliases or {}) do
            bindings[name] = values[source]
        end
        for name, projection in pairs(template.projections or {}) do
            local value, ready = ls.vm.evaluateType(vm, origin.uri, projection.node, nil, values)
            if not ready then return false end
            bindings[name] = { value, n = 1 }
        end
    end
    if not signature.generics.self or not template.generics.self then return true end
    if origin and values.self then
        bindings.self = values.self
        return true
    end
    local class = template.class
    local instance = ls.vm.createType(class.type, class.classes)
    instance.owner, instance.generation = class.owner, class.generation
    local names = (origin or template).names
    local typeArguments = { n = #names }
    for i, name in ipairs(names) do
        typeArguments[i] = values[name]?[1]
    end
    instance.arguments = typeArguments
    bindings.self = { instance, n = 1 }
    return true
end

return M
