---@class VM
local VM = Class 'VM'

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
    local argument = ast.next[callee]
    for _ = 2, index do
        argument = ast.next[argument]
    end
    if ast.kind[argument] == 'string' and type(ast.data[argument]) == 'string' and ast.data[argument] ~= '' then
        return argument
    end
    return nil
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
---@param uri Uri
---@param binding integer
---@return VM.TypeDeclaration?
local function resolve(vm, uri, binding)
    local graph = assert(vm:getBindings(uri))
    local ast = assert(vm.files[uri])
    local call = graph.declaredInitializers[binding]
    local callee = ls.vm.isCall(ast.kind[call]) and ast.first[call]
    if not callee or not mayDeclareClass(vm, uri, ast, graph, callee) then
        return nil
    end
    local signature, complete = vm:evaluate(uri, callee)
    if not complete or not ls.vm.isSignature(signature) then
        return nil
    end
    ---@cast signature VM.Signature
    local factory = signature.classFactory
    local source = signature.uri
    local literal = ls.vm.factoryNameNode(ast, callee, signature)
    if not factory or not source or not literal then
        return nil
    end
    local explicit = graph.classTypes[binding]
    if explicit and ast.data[explicit] ~= ast.data[literal] then
        return nil
    end
    return {
        uri = uri,
        node = explicit or literal,
        binding = binding,
        filename = uri:match('[^/\\]+$') or uri,
        factory = {
            uri = source,
            node = factory.node,
            filename = source:match('[^/\\]+$') or source,
            factoryGeneric = factory.generic,
        },
    }
end

--- 仅在查询候选名称时验证局部变量的初始化调用，不在快照发布时求值。
---@param uri Uri
---@param binding integer
---@param name? string # 通过已绑定的工厂调用查询时无需按名称过滤。
---@return VM.TypeDeclaration?
function VM:getFactoryClass(uri, binding, name)
    if not self.declarations['factory:declaration'] then
        return nil
    end
    if self.factoryGeneration ~= self.generation then
        self.factoryGeneration = self.generation
        self.factoryClasses = {} ---@type table<Uri, table<integer, VM.TypeDeclaration|false>>
    end
    local cache = self.factoryClasses[uri]
    if not cache then
        cache = {}
        self.factoryClasses[uri] = cache
    end
    local declaration = cache[binding]
    if declaration == nil then
        cache[binding] = false
        declaration = resolve(self, uri, binding)
        cache[binding] = declaration or false
    end
    if declaration and (not name or self.files[uri]?.data[declaration.node] == name) then
        return declaration
    end
    return nil
end
