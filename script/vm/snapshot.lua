local class = require 'class'
local guide = require 'parser.guide'

---@alias VM.Snapshot.ParseInput { text: string, version: integer, configRevision: integer, options?: LuaParser.CompileOptions }
---@class VM.Snapshot.Graph
---@field initializers table<integer, integer|false|nil>
---@field definitions table<integer, integer?>
---@field declaredTypes table<integer, integer?>
---@field nonNilReads table<integer, integer?>
---@field nonNilLocals? table<integer, true?>
---@field capturedWrites table<integer, true?>
---@field outerLocals? table<string, integer?>
---@field localTypes table<string, integer[]?>
---@field environments table<integer, integer|boolean|nil>
---@field signatures table<integer, integer>
---@field returnSlots table<integer, { call: integer, index: integer }>
---@field fieldWrites? { target: integer, finish: integer, initializer: integer|boolean, returnIndex?: integer }[]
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

--- 创建独立的快照 VM。
---@return VM.Snapshot
local function new()
    return class.new 'VM.Snapshot' ()
end

function VM:__init()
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
end

local function firstLocalName(ast, statement)
    local first = ast.first[statement]
    return ast.kind[first] == 'prefix-attribute' and ast.next[first] or first
end

local function annotationName(ast, nodeId, nameNode)
    local attributes = ast.first[nodeId]
    local fileLocal = false
    if ast.kind[attributes] == 'cat-attributes' then
        local attribute = ast.first[attributes]
        while attribute do
            if ast.data[attribute] == 'local' then
                fileLocal = true
            end
            attribute = ast.next[attribute]
        end
        if not nameNode then
            nameNode = ast.next[attributes]
        end
    end
    return ast.data[nameNode or attributes], fileLocal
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
            local name, fileLocal = annotationName(ast, nodeId, nodeId)
            if name and not fileLocal then
                add('class:' .. name, nodeId)
            end
        elseif kind == 'cat-alias' then
            local name, fileLocal = annotationName(ast, nodeId)
            if name and not fileLocal then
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
        declaredTypes = graph.declaredTypes,
        nonNilReads = graph.nonNilReads,
        capturedWrites = graph.capturedWrites,
        outerLocals = graph.outerLocals,
        environments = graph.environments,
        signatures = graph.signatures,
        returnSlots = graph.returnSlots,
        initializers = {},
        declaredInitializers = graph.declaredInitializers,
        declaredReturnSlots = graph.declaredReturnSlots,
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
    local bindings = isolatedBindings(graph)
    bindings.outerLocals = locals
    bindBlock(ast, body, functionLocals, bindings)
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
        local name = ast.data[nodeId]
        local declaration = locals[name]
        graph.definitions[nodeId] = declaration
        if declaration then
            if graph.nonNilLocals?[declaration] then
                graph.nonNilReads[nodeId] = declaration
            end
            local declaredInitializer = name ~= '_ENV' and graph.declaredInitializers[declaration]
            local declaredSlot = name ~= '_ENV' and graph.declaredReturnSlots[declaration]
            if declaredInitializer or declaredSlot then
                graph.initializers[nodeId] = declaredInitializer or nil
                graph.returnSlots[nodeId] = declaredSlot or nil
            else
                graph.initializers[nodeId] = graph.initializers[declaration]
                graph.returnSlots[nodeId] = graph.returnSlots[declaration]
            end
        else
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

local function invalidateNonNil(graph, declaration, name)
    if graph.nonNilLocals then
        graph.nonNilLocals[declaration] = nil
    end
    if graph.outerLocals?[name] == declaration then
        graph.capturedWrites[declaration] = true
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
    local tailCall, tailIndex
    local _, finish = guide.getRange(ast, statement)
    for _ = 1, count do
        local initializer = value
        if initializer == nil then
            initializer = not tailCall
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
                local slot = not value and tailCall and { call = tailCall, index = tailIndex } or nil
                graph.returnSlots[declaration] = slot
                graph.returnSlots[target] = slot
                invalidateNonNil(graph, declaration, ast.data[target])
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
        elseif graph.fieldWrites and ast.kind[target] == 'field' then
            graph.fieldWrites[#graph.fieldWrites+1] = {
                target = target,
                finish = finish,
                initializer = not value and tailCall or initializer,
                returnIndex = not value and tailIndex or nil,
            }
        end
        if value then
            local following = ast.next[value]
            if not following and ast.kind[value] == 'call' then
                tailCall, tailIndex = value, 1
            end
            value = following
        end
        if tailIndex then
            tailIndex = tailIndex + 1
        end
        target = ast.next[target]
    end
end

local function hasGoto(ast, node)
    if ast.kind[node] == 'goto' then
        return true
    end
    if ast.kind[node] == 'function' then
        return false
    end
    local child = ast.first[node]
    while child do
        if hasGoto(ast, child) then
            return true
        end
        child = ast.next[child]
    end
    return false
end

local function nonNilCondition(ast, condition, locals)
    if ast.kind[condition] ~= 'binary' or ast.data[condition] ~= '~=' then
        return nil
    end
    local left = ast.first[condition]
    if ast.kind[left] == 'read' and ast.kind[ast.next[left]] == 'nil' then
        local declaration = locals[ast.data[left]]
        local body = ast.next[condition]
        if declaration and body and not hasGoto(ast, body) then
            return declaration
        end
    end
end

local function bindConditionAndBody(ast, child, locals, graph, guard)
    if child and ast.kind[child] ~= 'block' then
        bindExpression(ast, child, locals, graph)
        child = ast.next[child]
    end
    if guard then
        graph.nonNilLocals = graph.nonNilLocals or {}
        graph.nonNilLocals[guard] = true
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
    local declaredType
    local signature
    local signatureGroup
    while statement do
        local child = ast.first[statement]
        local kind = ast.kind[statement]
        if kind == 'local' or kind == 'global' then
            child = firstLocalName(ast, statement)
            if kind == 'local' and declaredType and ast.kind[child] == 'name'
            and ast.kind[ast.next[child]] ~= 'name' then
                graph.declaredTypes[child] = declaredType
            end
            local value = child
            while ast.kind[value] == 'name' do
                value = ast.next[value]
            end
            local initializer = value
            if kind == 'local' and signature and ast.kind[value] == 'function' then
                graph.signatures[value] = signature
            end
            while initializer do
                bindExpression(ast, initializer, locals, graph)
                initializer = ast.next[initializer]
            end
            local tailCall, tailIndex
            local _, finish = guide.getRange(ast, statement)
            while ast.kind[child] == 'name' do
                local name = ast.data[child]
                local valueNode = value
                if not valueNode then
                    valueNode = not tailCall
                end
                if kind == 'local' then
                    if valueNode ~= true then
                        graph.initializers[child] = valueNode
                    end
                    graph.declaredInitializers[child] = value
                    locals[name] = child
                    if not value and tailCall then
                        local slot = { call = tailCall, index = tailIndex }
                        graph.returnSlots[child] = slot
                        graph.declaredReturnSlots[child] = slot
                    end
                elseif graph.globalWrites and bindEnvironment(locals, graph) == true then
                    graph.globalWrites[child] = { initializer = valueNode, finish = finish }
                end
                if value then
                    local following = ast.next[value]
                    if not following and ast.kind[value] == 'call' then
                        tailCall, tailIndex = value, 1
                    end
                    value = following
                end
                if tailIndex then
                    tailIndex = tailIndex + 1
                end
                child = ast.next[child]
            end
        elseif ast.kind[statement] == 'local-function' then
            if ast.kind[child] == 'name' then
                local functionNode = ast.next[child]
                locals[ast.data[child]] = child
                graph.initializers[child] = functionNode
                graph.declaredInitializers[child] = functionNode
                graph.signatures[functionNode] = signature or signatureGroup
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
                    graph.returnSlots[declaration] = nil
                    invalidateNonNil(graph, declaration, ast.data[child])
                elseif graph.globalWrites and name and name ~= '_ENV' and graph.environments[receiver or child] == true then
                    local _, finish = guide.getRange(ast, statement)
                    graph.globalWrites[child] = { initializer = functionNode, finish = finish }
                elseif graph.fieldWrites and (ast.kind[child] == 'field' or ast.kind[child] == 'method') then
                    local _, finish = guide.getRange(ast, statement)
                    graph.fieldWrites[#graph.fieldWrites+1] = { target = child, finish = finish, initializer = functionNode }
                end
                graph.signatures[functionNode] = signature or (ast.kind[child] == 'read' and signatureGroup or nil)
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
            local firstBranch = child
            local invalidated = {}
            while child do
                local condition = ast.first[child]
                local branch = isolatedBindings(graph)
                if graph.nonNilLocals then
                    branch.nonNilLocals = {}
                    for declaration in pairs(graph.nonNilLocals) do
                        branch.nonNilLocals[declaration] = true
                    end
                end
                local guard = child == firstBranch and nonNilCondition(ast, condition, locals) or nil
                bindConditionAndBody(ast, condition, locals, branch, guard)
                if graph.nonNilLocals then
                    for declaration in pairs(graph.nonNilLocals) do
                        if not branch.nonNilLocals?[declaration] then
                            invalidated[declaration] = true
                        end
                    end
                end
                child = ast.next[child]
            end
            for declaration in pairs(invalidated) do
                graph.nonNilLocals[declaration] = nil
            end
        elseif kind == 'while' then
            bindConditionAndBody(ast, child, locals, isolatedBindings(graph))
            graph.nonNilLocals = nil
        elseif kind == 'repeat' and child then
            local loopLocals = setmetatable({}, { __index = locals })
            local loopBindings = isolatedBindings(graph)
            bindBlock(ast, child, loopLocals, loopBindings)
            bindExpression(ast, ast.next[child], loopLocals, loopBindings)
            graph.nonNilLocals = nil
        elseif kind == 'for-numeric' or kind == 'for-in' then
            bindFor(ast, child, locals, isolatedBindings(graph))
            graph.nonNilLocals = nil
        elseif ast.kind[statement] == 'call' then
            bindExpression(ast, statement, locals, graph)
        elseif ast.kind[statement] == 'assign' then
            bindAssignment(ast, statement, locals, graph)
        end
        local annotation = kind == 'cat-type' and firstLocalName(ast, statement) or nil
        signature = ast.kind[annotation] == 'cat-function' and annotation or nil
        declaredType = ast.kind[annotation] == 'cat-name' and annotation or nil
        local group = ast.annotationGroups[statement]
        if not group or group ~= ast.annotationGroups[signatureGroup] then
            signatureGroup = nil
        end
        if not signatureGroup and (kind == 'cat-param' or kind == 'cat-return')
        and not ast.trailingAnnotations[statement] then
            signatureGroup = statement
        end
        statement = ast.next[statement]
    end
end

local function bind(ast)
    local graph = {
        initializers = {}, definitions = {}, environments = {}, signatures = {},
        returnSlots = {}, globalWrites = {}, fieldWrites = {},
        declaredInitializers = {}, declaredReturnSlots = {},
        declaredTypes = {},
        nonNilReads = {},
        capturedWrites = {},
        localTypes = {},
    }
    for nodeId, kind in ipairs(ast.kind) do
        if kind == 'class' or kind == 'cat-alias' then
            local name, fileLocal = annotationName(ast, nodeId, kind == 'class' and nodeId or nil)
            if name and fileLocal then
                local nodes = graph.localTypes[name] or {}
                nodes[#nodes+1] = nodeId
                graph.localTypes[name] = nodes
            end
        end
    end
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

local function numericExpression(ast, nodeId)
    local kind = ast.kind[nodeId]
    while kind == 'paren' do
        nodeId = ast.first[nodeId]
        kind = ast.kind[nodeId]
    end
    return kind == 'integer' or kind == 'float' or kind == 'unary' or kind == 'binary'
end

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
    if operator == '==' or operator == '~=' or operator == '<' or operator == '<=' or operator == '>' or operator == '>=' then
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
    if type(left) == 'number' and type(right) == 'number' and numericExpression(ast, child) and numericExpression(ast, rightNode) then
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

local function evaluateFieldKey(context, uri, ast, receiver)
    local keyNode = ast.next[receiver]
    if ast.kind[keyNode] == 'field-name' then
        return ast.data[keyNode], true
    end
    return evaluateNode(context, uri, keyNode)
end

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

local function declarationBody(ast, node)
    local child = ast.first[node]
    if ast.kind[child] == 'cat-attributes' then
        return ast.next[child]
    end
    return child
end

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

local function evaluateClassField(vm, classes, key)
    if type(key) ~= 'string' then
        return nil, false
    end
    local queue = {}
    local visited = {}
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

local function fixedSignatureNode(ast, entry, typeNode)
    if not ast.data[entry] and ast.kind[typeNode] == 'cat-name' then
        return typeNode
    end
end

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

local function typeDeclarations(vm, uri, name)
    local classes, aliases = {}, {}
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
    table.sort(declarations, function (left, right)
        if left.filename ~= right.filename then
            return left.filename < right.filename
        end
        if left.uri ~= right.uri then
            return left.uri < right.uri
        end
        return left.node < right.node
    end)
    return declarations, #classes > 0
end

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

local function withoutNil(value)
    local members = type(value) == 'table' and getmetatable(value) == abstractType and value.members
    if not members then
        return value
    end
    local retained = { n = 0 }
    for index = 1, members.n do
        local member = members[index]
        if member ~= nil then
            retained.n = retained.n + 1
            retained[retained.n] = member
        end
    end
    if retained.n == 0 or retained.n == members.n then
        return value
    end
    return unionValue(retained)
end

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
        local graph = self.graphs[uri]
        local declaration = graph.nonNilReads[nodeId]
        if declaration and not graph.capturedWrites[declaration] then
            value = withoutNil(value)
        end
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
