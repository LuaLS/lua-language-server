---@class VM
local VM = Class 'VM'

---@param ast LuaParser.Ast
---@param callee integer
---@param index integer
---@return integer?
local function literalArgument(ast, callee, index)
    local argument = ast.next[callee]
    for _ = 2, index do
        argument = ast.next[argument]
    end
    if ast.kind[argument] == 'string' and type(ast.data[argument]) == 'string' and ast.data[argument] ~= '' then
        return argument
    end
    return nil
end

--- 取得声明类名的字符串实参，冒号调用的隐式接收者不占书写位置。
---@param ast LuaParser.Ast
---@param callee integer
---@param signature VM.Signature
---@return integer?
function ls.vm.factoryNameNode(ast, callee, signature)
    local index = signature.classFactory?.index
    if not index then
        return nil
    end
    return literalArgument(ast, callee, index)
end

---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param callee integer
---@return boolean
local function mayDeclareClass(vm, uri, ast, graph, callee)
    while ast.kind[callee] == 'read' do
        local binding = graph.definitions[callee]
        if not binding or graph.reassignedLocals[binding] or graph.capturedWrites[binding]
        or graph.declaredTypes[binding] or graph.castTargets[binding] then
            return true
        end
        local initializer = graph.declaredInitializers[binding]
        if type(initializer) ~= 'number' then return true end
        callee = initializer
    end
    if ast.kind[callee] == 'field' then
        local source, initializer = vm:findStaticFunction(uri, callee)
        if not source or not initializer then return true end
        graph = assert(vm:getBindings(source))
        uri = source
        ast = assert(vm.files[source])
        callee = initializer
    end
    return ast.kind[callee] ~= 'function'
        or ast.kind[graph.signatures[callee]] == 'cat-reference'
        or vm.fileDeclarations[uri]?['factory:declaration'] ~= nil
end

---@param vm VM
---@param declarations table<Uri, integer[]>
---@return integer?
local function commonPosition(vm, declarations)
    local uri, markers = next(declarations)
    if not uri or next(declarations, uri) then return nil end
    local ast = assert(vm.files[uri])
    local graph = assert(vm:getBindings(uri))
    local functions = {}
    for fn, annotation in pairs(graph.signatures) do
        local group = ast.annotationGroups[annotation]
        if group and ast.kind[fn] == 'function' then
            functions[group] = functions[group] == nil and fn or false
        end
    end
    local position
    for _, marker in ipairs(markers) do
        local fn = functions[ast.annotationGroups[marker]]
        if not fn then return nil end
        local name = ls.vm.factoryParameterName(ast, marker)
        if not name then return nil end
        local index = 0
        local param = ast.first[ast.first[fn]]
        while param do
            if ast.kind[param] == 'param' then
                index = index + 1
                if ast.data[param] == name then break end
            end
            param = ast.next[param]
        end
        if not param or position and position ~= index then return nil end
        position = index
    end
    return position
end

---@param vm VM
---@param source Uri
---@param node integer
---@param index integer
local function observePosition(vm, source, node, index)
    local declarations = vm.declarations['factory:declaration']
    if not declarations or vm.factoryPosition ~= nil then return end
    local positions = vm.factoryPositions[source]
    if not positions then
        positions = {}
        vm.factoryPositions[source] = positions
    end
    if positions[node] then return end
    positions[node] = index
    for uri, nodes in pairs(declarations) do
        for _, id in ipairs(nodes) do
            local other = vm.factoryPositions[uri]?[id]
            if not other then return end
            if other ~= index then
                vm.factoryPosition = false
                return
            end
        end
    end
    vm.factoryPosition = index
end

---@async
---@param vm VM
---@param uri Uri
---@param binding integer
---@return VM.TypeDeclaration|false|nil # false 表示已排除，nil 表示尚未完成
---@return true? pending
local function resolve(vm, uri, binding)
    local graph = assert(vm:getBindings(uri))
    local ast = assert(vm.files[uri])
    local standalone = ast.kind[binding] == 'call'
    local call = standalone and binding or graph.declaredInitializers[binding]
    local callee = ls.vm.isCall(ast.kind[call]) and ast.first[call]
    if not callee or not mayDeclareClass(vm, uri, ast, graph, callee) then
        return false
    end
    local signature, complete = vm:evaluate(uri, callee)
    if not complete then
        return nil, vm.evaluations[coroutine.running()]?.active[uri]?[callee]
    end
    if not ls.vm.isSignature(signature) then
        return false
    end
    local factory = signature.classFactory
    local source = signature.uri
    local literal = ls.vm.factoryNameNode(ast, callee, signature)
    if not factory or not source or not literal then
        return false
    end
    observePosition(vm, source, factory.node, factory.index)
    local explicit = graph.classTypes[binding]
    if explicit and ast.data[explicit] ~= ast.data[literal] then
        return false
    end
    local declaration = assert(vm.files[source])
    local base = factory.typed and declaration.next[declaration.first[factory.node]] or nil
    if base and explicit then
        local body = require('vm.generic').declarationBody(ast, explicit)
        if body and ast.kind[body] ~= 'cat-tail' then explicit = nil end
    end
    local arguments
    if base and factory.arguments then
        arguments = {}
        for index, name in pairs(factory.arguments) do
            local argument = literalArgument(ast, callee, index)
            if not argument then return false end
            arguments[name] = ast.data[argument]
        end
    end
    return {
        uri = uri,
        node = explicit or literal,
        defaultBase = base,
        binding = not standalone and factory.prototype and binding or nil,
        filename = uri:match('[^/\\]+$') or uri,
        factory = {
            uri = source,
            node = factory.node,
            filename = source:match('[^/\\]+$') or source,
            factoryGeneric = factory.generic,
            factoryArguments = arguments,
        },
    }
end

--- 区分已排除的类名和本轮仍无法确认的工厂候选。
---@async
---@param uri Uri
---@param binding integer
---@param name? string
---@return VM.TypeDeclaration?
---@return true? pending
---@return true? unstable
function VM:queryFactoryClass(uri, binding, name)
    local declarations = self.declarations['factory:declaration']
    if not declarations then
        return nil
    end
    if self.factoryGeneration ~= self.generation then
        self.factoryGeneration = self.generation
        self.factoryPosition = commonPosition(self, declarations) ---@type integer|false|nil
        self.factoryPositions = {} ---@type table<Uri, table<integer, integer>>
        self.factoryClasses = {} ---@type table<Uri, table<integer, VM.TypeDeclaration|boolean>>
    end
    local cache = self.factoryClasses[uri]
    if not cache then
        cache = {}
        self.factoryClasses[uri] = cache
    end
    local declaration = cache[binding]
    if declaration == nil then
        local position = self.factoryPosition
        if name and position then
            local ast = assert(self.files[uri])
            local call = ast.kind[binding] == 'call' and binding
                      or assert(self:getBindings(uri)).declaredInitializers[binding]
            local callee = ast.kind[call] == 'call' and ast.first[call]
            if callee then
                local literal = literalArgument(ast, callee, position)
                if not literal or ast.data[literal] ~= name then return nil end
            end
        end
        cache[binding] = true
        local pending
        declaration, pending = resolve(self, uri, binding)
        cache[binding] = declaration
        if declaration == nil then return nil, pending, true end
    end
    if declaration == true then
        return nil, true
    end
    if not declaration then return nil end
    if name then
        if self.files[uri]?.data[declaration.node] ~= name then return nil end
    elseif not declaration.binding then
        return nil
    end
    return declaration
end

--- 按需验证局部初始化或独立调用的实际签名，发布快照时不求值。
---@async
---@param uri Uri
---@param binding integer 局部绑定或独立调用节点
---@param name? string # 按类名查找声明，省略时仅查询局部变量绑定的原型。
---@return VM.TypeDeclaration?
---@return true? pending
function VM:getFactoryClass(uri, binding, name)
    local declaration, pending = self:queryFactoryClass(uri, binding, name)
    if pending then return nil, true end
    return declaration
end

--- 按调用处解析类名实参，父类表达式中的固定名称仍在声明处绑定。
---@async
---@param vm VM
---@param declaration VM.TypeDeclaration
---@param source Uri
---@param node integer
---@param seen? table<Uri, table<integer, true?>>
---@param bindings? table<string, VM.ValuePack>
---@return VM.Value?
---@return boolean
function ls.vm.evaluateClassBase(vm, declaration, source, node, seen, bindings)
    local factory = declaration.factory
    if factory and factory.factoryArguments and declaration.defaultBase == node then
        if not factory.classBindings then
            local arguments = {}
            for name, literal in pairs(factory.factoryArguments) do
                local value, ready = ls.vm.evaluateNamedType(vm, declaration.uri, literal, nil, seen)
                if not ready then return nil, false end
                arguments[name] = { value, n = 1 }
            end
            factory.classBindings = arguments
        end
        bindings = factory.classBindings
    end
    return ls.vm.evaluateType(vm, source, node, seen, bindings)
end
