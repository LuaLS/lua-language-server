local class = require 'class'
local guide = require 'parser.guide'

---@alias VM.Snapshot.ParseInput { text: string, version: integer, configRevision: integer, options?: LuaParser.CompileOptions }
---@class VM.Snapshot.Graph
---@field initializers table<integer, integer|false|nil>
---@field definitions table<integer, integer?>
---@field environments table<integer, integer|boolean|nil>
---@field implicitEnvironment? integer|false
---@field globalWrites? table<integer, { initializer: integer|boolean, finish: integer }>
---@alias VM.Snapshot.Declarations table<Uri, integer[]>
---@alias VM.Snapshot.Value number|boolean|string|table
---@alias VM.Snapshot.Evaluation { vm: VM.Snapshot, thread: thread, active: table<Uri, table<integer, true>> }

---@class VM.Snapshot
---@field files table<Uri, LuaParser.AstSnapshot?>
---@field graphs table<Uri, VM.Snapshot.Graph?>
---@field values table<Uri, table<integer, VM.Snapshot.Value?>?>
---@field declarations table<string, VM.Snapshot.Declarations?>
local VM = class.declare 'VM.Snapshot'

--- 创建独立的快照 VM，可提供模块名解析函数。
---@param resolveModule? fun(uri: Uri, name: string): Uri?
---@return VM.Snapshot
local function new(resolveModule)
    return class.new 'VM.Snapshot' (resolveModule)
end

function VM:__init(resolveModule)
    self.files = {}
    self.fileStates = {}
    self.graphs = {}
    self.values = {}
    self.pending = {}
    self.parseRequests = {}
    self.parseStates = {}
    self.evaluations = {}
    self.declarations = {}
    self.fileDeclarations = {}
    self.environment = {}
    self.resolveModule = resolveModule
end

local function firstLocalName(ast, statement)
    local first = ast.first[statement]
    return ast.kind[first] == 'prefix-attribute' and ast.next[first] or first
end

local function globalAnnotationName(ast, nodeId, nameNode)
    local attributes = ast.first[nodeId]
    if ast.kind[attributes] == 'cat-attributes' then
        local attribute = ast.first[attributes]
        while attribute do
            if ast.data[attribute] == 'local' then
                return nil
            end
            attribute = ast.next[attribute]
        end
        if not nameNode then
            nameNode = ast.next[attributes]
        end
    end
    return ast.data[nameNode or attributes]
end

local function environmentName(ast, nodeId)
    local kind = ast.kind[nodeId]
    if kind == 'read' then
        return ast.data[nodeId]
    end
    if kind == 'field' then
        local receiver = ast.first[nodeId]
        local field = ast.next[receiver]
        if ast.kind[receiver] == 'read' and ast.data[receiver] == '_ENV' and ast.kind[field] == 'field-name' then
            return ast.data[field], receiver
        end
    end
end

local function collectDeclarations(ast)
    local declarations = {}
    local function add(name, nodeId)
        local nodes = declarations[name] or {}
        nodes[#nodes+1] = nodeId
        declarations[name] = nodes
    end
    for nodeId, kind in ipairs(ast.kind) do
        if kind == 'class' then
            local name = globalAnnotationName(ast, nodeId, nodeId)
            if name then
                add('class:' .. name, nodeId)
            end
        elseif kind == 'cat-alias' then
            local name = globalAnnotationName(ast, nodeId)
            if name then
                add('alias:' .. name, nodeId)
            end
        elseif kind == 'assign' then
            local target = ast.first[nodeId]
            for _ = 1, ast.data[nodeId] do
                local name = environmentName(ast, target)
                if name then
                    add('global:' .. name, target)
                end
                target = ast.next[target]
            end
        elseif kind == 'global' then
            local name = firstLocalName(ast, nodeId)
            while ast.kind[name] == 'name' do
                add('global:' .. ast.data[name], name)
                name = ast.next[name]
            end
        elseif kind == 'function-declaration' or kind == 'global-function' then
            local target = ast.first[nodeId]
            local name = environmentName(ast, target)
            if name then
                add('global:' .. name, target)
            end
        end
    end
    local statement = ast.first[ast.root]
    while statement do
        local kind = ast.kind[statement]
        if kind == 'local' then
            local name = firstLocalName(ast, statement)
            while ast.kind[name] == 'name' do
                add(ast.data[name], name)
                name = ast.next[name]
            end
        end
        statement = ast.next[statement]
    end
    return declarations
end

--- 应用待发布的快照，并在快照变化时清除绑定和求值缓存。
function VM:flushPublications()
    if next(self.pending) == nil then
        return
    end
    local changed = false
    for uri, change in pairs(self.pending) do
        local current = not change.request or self.parseRequests[uri] == change.request
        if current and change.request then
            self.parseRequests[uri] = nil
        end
        if current and self.files[uri] ~= change.ast then
            local previous = self.fileDeclarations[uri]
            if previous then
                for name in pairs(previous) do
                    local files = self.declarations[name]
                    ---@cast files VM.Snapshot.Declarations
                    files[uri] = nil
                    if next(files) == nil then
                        self.declarations[name] = nil
                    end
                end
            end
            if change.declarations then
                for name, nodes in pairs(change.declarations) do
                    local files = self.declarations[name] or {}
                    files[uri] = nodes
                    self.declarations[name] = files
                end
            end
            self.fileDeclarations[uri] = change.declarations
            self.files[uri] = change.ast
            self.fileStates[uri] = change.request and self.parseStates[uri] or nil
            changed = true
        end
    end
    self.pending = {}
    if changed then
        self.graphs = {}
        self.values = {}
    end
end

local function queuePublication(self, uri, ast, request)
    if not self.pending[uri] and self.files[uri] == ast then
        return
    end
    self.pending[uri] = { ast = ast, declarations = ast and collectDeclarations(ast), request = request }
    if next(self.evaluations) == nil then
        self:flushPublications()
    end
end

--- 发布或移除文件快照，求值期间延后生效。
---@param uri Uri
---@param ast? LuaParser.AstSnapshot # nil 表示移除
function VM:publish(uri, ast)
    self.parseRequests[uri] = nil
    if not ast then
        self.parseStates[uri] = nil
    end
    queuePublication(self, uri, ast)
end

--- 登记当前文档版本和解析配置修订号，作废旧请求。
---@param uri Uri
---@param version integer
---@param configRevision integer
function VM:setParseState(uri, version, configRevision)
    local state = self.parseStates[uri]
    if state?.version == version and state?.configRevision == configRevision then
        return
    end
    self.parseStates[uri] = { version = version, configRevision = configRevision }
    self.parseRequests[uri] = nil
end

--- 请求解析快照，并将仍对应当前版本的结果排入发布队列。
---@async
---@param worker Async.Master|{ awaitRequest: fun(self: table, method: 'parse', input: VM.Snapshot.ParseInput): LuaParser.AstSnapshot? }
---@param uri Uri
---@param input VM.Snapshot.ParseInput
---@return boolean queued # 是否接受解析结果进入发布队列
function VM:parseSnapshot(worker, uri, input)
    local state = self.parseStates[uri]
    if not state or state.version ~= input.version or state.configRevision ~= input.configRevision then
        return false
    end
    local request = {}
    self.parseRequests[uri] = request
    local ast = worker:awaitRequest('parse', input)
    if self.parseRequests[uri] ~= request then
        return false
    end
    if not ast or self.files[uri] == ast and not self.pending[uri] then
        self.parseRequests[uri] = nil
        return false
    end
    queuePublication(self, uri, ast, request)
    return true
end

--- 按文件查询指定名称的声明节点。
---@param name string
---@return VM.Snapshot.Declarations?
function VM:getDeclarations(name)
    return self.declarations[name]
end

--- 获取与当前文档版本和解析配置相符的已发布快照。
---@param uri Uri
---@return LuaParser.AstSnapshot?
function VM:getCurrentSnapshot(uri)
    local state = self.parseStates[uri]
    if state and self.fileStates[uri] == state then
        return self.files[uri]
    end
    return nil
end

--- 按文件查询指定类名的声明节点。
---@param name string
---@return VM.Snapshot.Declarations?
function VM:getClassDeclarations(name)
    return self.declarations['class:' .. name]
end

--- 按文件查询指定全局别名的声明节点。
---@param name string
---@return VM.Snapshot.Declarations?
function VM:getAliasDeclarations(name)
    return self.declarations['alias:' .. name]
end

local evaluationGuard = {
    __close = function (context)
        local vm = context.vm
        vm.evaluations[context.thread] = nil
        if next(vm.evaluations) == nil then
            vm:flushPublications()
        end
    end,
}

local function runEvaluation(vm, thread, callback, ...)
    local context <close> = setmetatable({ vm = vm, thread = thread, active = {} }, evaluationGuard)
    vm.evaluations[thread] = context
    return pcall(callback, context, ...)
end

local function unwrapEvaluation(ok, ...)
    if not ok then
        error((...), 0)
    end
    return ...
end

--- 在当前求值上下文中执行回调，并原样返回回调的结果。
---@param callback fun(context: VM.Snapshot.Evaluation, ...: any): ...any
---@param ... any
---@return ... any
function VM:withEvaluation(callback, ...)
    local thread = coroutine.running()
    local current = self.evaluations[thread]
    if current then
        return callback(current, ...)
    end
    return unwrapEvaluation(runEvaluation(self, thread, callback, ...))
end

local bindBlock

local function isolatedBindings(graph)
    return {
        definitions = graph.definitions,
        environments = graph.environments,
        initializers = {},
        implicitEnvironment = graph.implicitEnvironment,
    }
end

local function bindFunction(ast, nodeId, locals, graph)
    local parameters = ast.first[nodeId]
    local body = parameters and ast.next[parameters]
    if not body then
        return
    end

    local functionLocals = setmetatable({}, { __index = locals })
    local parameter = ast.first[parameters]
    while parameter do
        local name = ast.kind[parameter] == 'param' and parameter or ast.first[parameter]
        if name then
            functionLocals[ast.data[name]] = name
        end
        parameter = ast.next[parameter]
    end
    bindBlock(ast, body, functionLocals, isolatedBindings(graph))
end

local function bindEnvironment(locals, graph)
    local environment = locals._ENV
    if environment then
        return graph.initializers[environment] or false
    end
    if graph.implicitEnvironment ~= nil then
        return graph.implicitEnvironment
    end
    return true
end

local function bindExpression(ast, nodeId, locals, graph)
    while ast.kind[nodeId] == 'paren' or ast.kind[nodeId] == 'unary' do
        nodeId = ast.first[nodeId]
    end
    if not nodeId then
        return
    end
    if ast.kind[nodeId] == 'function' then
        bindFunction(ast, nodeId, locals, graph)
        return
    end
    if ast.kind[nodeId] == 'read' then
        local declaration = locals[ast.data[nodeId]]
        graph.definitions[nodeId] = declaration
        graph.initializers[nodeId] = declaration and graph.initializers[declaration]
        if not declaration then
            graph.environments[nodeId] = bindEnvironment(locals, graph)
        end
        return
    end
    local child = ast.first[nodeId]
    while child do
        bindExpression(ast, child, locals, graph)
        child = ast.next[child]
    end
end

local function bindAssignment(ast, statement, locals, graph)
    local first = ast.first[statement]
    local count = ast.data[statement]
    local value = first
    for _ = 1, count do
        bindExpression(ast, value, locals, graph)
        value = ast.next[value]
    end
    local current = value
    while current do
        bindExpression(ast, current, locals, graph)
        current = ast.next[current]
    end
    local target = first
    local pendingTail = false
    local _, finish = guide.getRange(ast, statement)
    for _ = 1, count do
        local initializer = value
        if initializer == nil then
            initializer = not pendingTail
        end
        if ast.kind[target] == 'read' then
            local declaration = graph.definitions[target]
            if declaration then
                local localInitializer = initializer
                if localInitializer == true then
                    localInitializer = nil
                end
                graph.initializers[declaration] = localInitializer
                graph.initializers[target] = localInitializer
            elseif ast.data[target] == '_ENV' then
                if initializer == true then
                    initializer = false
                end
                graph.implicitEnvironment = initializer
            end
        end
        local name, receiver = environmentName(ast, target)
        if graph.globalWrites and name and (receiver or name ~= '_ENV') and graph.environments[receiver or target] == true then
            graph.globalWrites[target] = { initializer = initializer, finish = finish }
        end
        if value then
            local following = ast.next[value]
            pendingTail = not following and ast.kind[value] == 'call'
            value = following
        end
        target = ast.next[target]
    end
end

local function bindConditionAndBody(ast, child, locals, graph)
    if child and ast.kind[child] ~= 'block' then
        bindExpression(ast, child, locals, graph)
        child = ast.next[child]
    end
    if child then
        bindBlock(ast, child, setmetatable({}, { __index = locals }), graph)
    end
end

local function bindFor(ast, child, locals, graph)
    local loopLocals = setmetatable({}, { __index = locals })
    while ast.kind[child] == 'name' do
        loopLocals[ast.data[child]] = child
        child = ast.next[child]
    end
    while child and ast.kind[child] ~= 'block' do
        bindExpression(ast, child, locals, graph)
        child = ast.next[child]
    end
    if child then
        bindBlock(ast, child, loopLocals, graph)
    end
end

function bindBlock(ast, parent, locals, graph)
    local statement = ast.first[parent]
    while statement do
        local child = ast.first[statement]
        local kind = ast.kind[statement]
        if kind == 'local' or kind == 'global' then
            child = firstLocalName(ast, statement)
            local value = child
            while ast.kind[value] == 'name' do
                value = ast.next[value]
            end
            local initializer = value
            while initializer do
                bindExpression(ast, initializer, locals, graph)
                initializer = ast.next[initializer]
            end
            local pendingTail = false
            local _, finish = guide.getRange(ast, statement)
            while ast.kind[child] == 'name' do
                local name = ast.data[child]
                local valueNode = value
                if not valueNode then
                    valueNode = not pendingTail
                end
                if kind == 'local' then
                    if valueNode ~= true then
                        graph.initializers[child] = valueNode
                    end
                    locals[name] = child
                elseif graph.globalWrites and bindEnvironment(locals, graph) == true then
                    graph.globalWrites[child] = { initializer = valueNode, finish = finish }
                end
                if value then
                    local following = ast.next[value]
                    pendingTail = not following and ast.kind[value] == 'call'
                    value = following
                end
                child = ast.next[child]
            end
        elseif ast.kind[statement] == 'local-function' then
            if ast.kind[child] == 'name' then
                local functionNode = ast.next[child]
                locals[ast.data[child]] = child
                graph.initializers[child] = functionNode
                bindExpression(ast, functionNode, locals, graph)
            else
                bindExpression(ast, child, locals, graph)
            end
        elseif kind == 'function-declaration' or kind == 'global-function' then
            local functionNode = child and ast.next[child]
            if not functionNode then
                bindExpression(ast, child, locals, graph)
            else
                if kind == 'function-declaration' or ast.kind[child] ~= 'read' then
                    bindExpression(ast, child, locals, graph)
                else
                    graph.environments[child] = bindEnvironment(locals, graph)
                end
                local declaration = graph.definitions[child]
                local name, receiver = environmentName(ast, child)
                if declaration then
                    graph.initializers[declaration] = functionNode
                elseif graph.globalWrites and name and name ~= '_ENV' and graph.environments[receiver or child] == true then
                    local _, finish = guide.getRange(ast, statement)
                    graph.globalWrites[child] = { initializer = functionNode, finish = finish }
                end
                bindExpression(ast, functionNode, locals, graph)
            end
        elseif ast.kind[statement] == 'return' then
            while child do
                bindExpression(ast, child, locals, graph)
                child = ast.next[child]
            end
        elseif ast.kind[statement] == 'do' then
            bindBlock(ast, statement, setmetatable({}, { __index = locals }), graph)
        elseif kind == 'if' then
            while child do
                bindConditionAndBody(ast, ast.first[child], locals, isolatedBindings(graph))
                child = ast.next[child]
            end
        elseif kind == 'while' then
            bindConditionAndBody(ast, child, locals, isolatedBindings(graph))
        elseif kind == 'repeat' and child then
            local loopLocals = setmetatable({}, { __index = locals })
            local loopBindings = isolatedBindings(graph)
            bindBlock(ast, child, loopLocals, loopBindings)
            bindExpression(ast, ast.next[child], loopLocals, loopBindings)
        elseif kind == 'for-numeric' or kind == 'for-in' then
            bindFor(ast, child, locals, isolatedBindings(graph))
        elseif ast.kind[statement] == 'call' then
            bindExpression(ast, statement, locals, graph)
        elseif ast.kind[statement] == 'assign' then
            bindAssignment(ast, statement, locals, graph)
        end
        statement = ast.next[statement]
    end
end

local function bind(ast)
    local graph = { initializers = {}, definitions = {}, environments = {}, globalWrites = {} }
    bindBlock(ast, ast.root, {}, graph)
    return graph
end

--- 获取文件快照的绑定图，首次访问时构建。
---@param uri Uri
---@return VM.Snapshot.Graph?
function VM:getGraph(uri)
    local graph = self.graphs[uri]
    if not graph and self.files[uri] then
        graph = bind(self.files[uri])
        self.graphs[uri] = graph
    end
    return graph
end

local function sharedEnvironmentWrites(vm, uri, nodeId, name)
    local candidates = vm:getDeclarations('global:' .. name)
    if not candidates then
        return nil
    end
    local offset = guide.getRange(vm.files[uri], nodeId)
    local writes = {}
    for source, nodes in pairs(candidates) do
        local graph = vm:getGraph(source)
        local lastFinish = -1
        for _, target in ipairs(nodes) do
            local write = graph?.globalWrites?[target]
            if write and write.finish >= lastFinish and (source ~= uri or write.finish <= offset) then
                writes[source] = target
                lastFinish = write.finish
            end
        end
    end
    return writes
end

--- 查询读取节点的词法声明或共享环境写入位置。
---@param uri Uri
---@param nodeId integer
---@return VM.Snapshot.Declarations?
function VM:getDefinitions(uri, nodeId)
    local ast = self.files[uri]
    local graph = self:getGraph(uri)
    if not ast or not graph then
        return nil
    end
    local declaration = graph.definitions[nodeId]
    if declaration then
        return { [uri] = { declaration } }
    end
    local name, receiver = environmentName(ast, nodeId)
    if not name or graph.environments[receiver or nodeId] ~= true then
        return nil
    end
    local writes = sharedEnvironmentWrites(self, uri, nodeId, name)
    if not writes or next(writes) == nil then
        return nil
    end
    local locations = {}
    for source, target in pairs(writes) do
        locations[source] = { target }
    end
    return locations
end

local function collectVisibleLocals(ast, parent, offset, visible)
    local statement = ast.first[parent]
    while statement do
        local start, finish = guide.getRange(ast, statement)
        if start >= offset then
            return
        end
        local kind = ast.kind[statement]
        if kind == 'local' and finish < offset then
            local declaration = firstLocalName(ast, statement)
            while ast.kind[declaration] == 'name' do
                visible[ast.data[declaration]] = declaration
                declaration = ast.next[declaration]
            end
        elseif kind == 'do' and offset < finish then
            collectVisibleLocals(ast, statement, offset, visible)
            return
        end
        statement = ast.next[statement]
    end
end

--- 查询指定位置可见的局部变量，返回名称到声明节点的映射。
---@param uri Uri
---@param offset integer # 零基字节偏移
---@return table<string, integer>
function VM:getVisibleLocals(uri, offset)
    local ast = self.files[uri]
    local visible = {}
    if ast then
        collectVisibleLocals(ast, ast.root, offset, visible)
    end
    return visible
end

local evaluateNode

local unaryOperators = {
    ['not'] = function (value) return not value end,
    ['#'] = function (value) return #value end,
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
    ['..'] = function (left, right) return left .. right end,
    ['&'] = function (left, right) return left & right end,
    ['|'] = function (left, right) return left | right end,
    ['~'] = function (left, right) return left ~ right end,
    ['<<'] = function (left, right) return left << right end,
    ['>>'] = function (left, right) return left >> right end,
    ['=='] = function (left, right) return left == right end,
    ['~='] = function (left, right) return left ~= right end,
    ['<'] = function (left, right) return left < right end,
    ['<='] = function (left, right) return left <= right end,
    ['>'] = function (left, right) return left > right end,
    ['>='] = function (left, right) return left >= right end,
}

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
    local ok, value
    if kind == 'unary' then
        ok, value = pcall(unaryOperators[operator], left)
    else
        if operator == 'and' or operator == 'or' then
            if operator == 'and' and not left or operator == 'or' and left then
                return left, true
            end
            return evaluateNode(context, uri, ast.next[child])
        end
        local right, rightComplete = evaluateNode(context, uri, ast.next[child])
        if not rightComplete then
            return nil, false
        end
        ok, value = pcall(binaryOperators[operator], left, right)
    end
    if not ok then
        return nil, false
    end
    return value, true
end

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
function VM:getMainReturn(uri)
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
                return nil, false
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

local function evaluateEnvironmentField(context, uri, nodeId, name)
    local vm = context.vm
    local writes = sharedEnvironmentWrites(vm, uri, nodeId, name)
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

local function evaluateField(context, uri, ast, nodeId)
    local receiver = ast.first[nodeId]
    local base, complete = evaluateNode(context, uri, receiver)
    if not complete or type(base) ~= 'table' then
        return nil, false
    end
    local keyNode = ast.next[receiver]
    local key
    if ast.kind[keyNode] == 'field-name' then
        key = ast.data[keyNode]
    else
        local keyComplete
        key, keyComplete = evaluateNode(context, uri, keyNode)
        if not keyComplete then
            return nil, false
        end
    end
    if base == context.vm.environment and type(key) == 'string' then
        return evaluateEnvironmentField(context, uri, nodeId, key)
    end
    return base[key], true
end

local function evaluateInitializer(context, uri, nodeId)
    local vm = context.vm
    local ast = vm.files[uri]
    local kind = ast.kind[nodeId]
    if kind == 'table' then
        return evaluateTable(context, uri, ast, nodeId)
    end
    local graph = vm:getGraph(uri)
    if kind == 'call' then
        local callee = ast.first[nodeId]
        if ast.kind[callee] ~= 'read' or ast.data[callee] ~= 'require' or graph.definitions[callee] or not vm.resolveModule then
            return nil, false
        end
        local name, complete = evaluateNode(context, uri, ast.next[callee])
        if not complete or type(name) ~= 'string' then
            return nil, false
        end
        local targetUri = vm.resolveModule(uri, name)
        if not targetUri then
            return nil, false
        end
        return vm:getMainReturn(targetUri)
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
    return evaluateNode(context, uri, initializer)
end

function evaluateNode(context, uri, nodeId)
    local self = context.vm
    local ast = self.files[uri]
    if not ast then
        return nil, false
    end
    local kind = ast.kind[nodeId]
    if kind == 'paren' or kind == 'unary' or kind == 'binary' then
        return evaluateOperation(context, uri, ast, nodeId, kind)
    end
    if kind == 'field' or kind == 'method' then
        return evaluateField(context, uri, ast, nodeId)
    end
    if kind == 'integer' or kind == 'float' or kind == 'boolean' or kind == 'nil' or kind == 'string' then
        return ast.data[nodeId], true
    end
    if kind ~= 'read' and kind ~= 'call' and kind ~= 'table' then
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
function VM:evaluate(uri, nodeId)
    return self:withEvaluation(evaluateNode, uri, nodeId)
end

return { new = new }
