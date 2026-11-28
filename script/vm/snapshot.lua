local class = require 'class'
local guide = require 'parser.guide'

---@alias VM.Snapshot.ParseInput { text: string, version: integer, configRevision: integer, options?: LuaParser.CompileOptions }
---@alias VM.Snapshot.Graph { initializers: table<integer, integer|false|nil>, definitions: table<integer, integer?> }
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
    self.resolveModule = resolveModule
end

local function firstLocalName(ast, statement)
    local first = ast.first[statement]
    return ast.kind[first] == 'prefix-attribute' and ast.next[first] or first
end

local function collectDeclarations(ast)
    local declarations = {}
    local function add(name, nodeId)
        local nodes = declarations[name] or {}
        nodes[#nodes+1] = nodeId
        declarations[name] = nodes
    end
    local statement = ast?.first?[ast.root]
    while statement do
        local kind = ast.kind[statement]
        if kind == 'class' then
            add('class:' .. ast.data[statement], statement)
        elseif kind == 'local' then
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

local function bindExpression(ast, nodeId, locals, graph)
    while ast.kind[nodeId] == 'paren' or ast.kind[nodeId] == 'unary' do
        nodeId = ast.first[nodeId]
    end
    if not nodeId then
        return
    end
    if ast.kind[nodeId] == 'function' then
        return
    end
    if ast.kind[nodeId] == 'read' then
        local declaration = locals[ast.data[nodeId]]
        graph.definitions[nodeId] = declaration
        graph.initializers[nodeId] = declaration and graph.initializers[declaration]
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
    for _ = 1, count do
        if ast.kind[target] == 'read' then
            local declaration = graph.definitions[target]
            if declaration then
                local initializer = value
                if not initializer and pendingTail then
                    initializer = false
                end
                graph.initializers[declaration] = initializer
                graph.initializers[target] = initializer
            end
        end
        if value then
            local following = ast.next[value]
            pendingTail = not following and ast.kind[value] == 'call'
            value = following
        end
        target = ast.next[target]
    end
end

local function bindBlock(ast, parent, locals, graph)
    local statement = ast.first[parent]
    while statement do
        local child = ast.first[statement]
        if ast.kind[statement] == 'local' then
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
            while ast.kind[child] == 'name' do
                if value then
                    graph.initializers[child] = value
                    local following = ast.next[value]
                    pendingTail = not following and ast.kind[value] == 'call'
                    value = following
                elseif pendingTail then
                    graph.initializers[child] = false
                end
                locals[ast.data[child]] = child
                child = ast.next[child]
            end
        elseif ast.kind[statement] == 'return' then
            while child do
                bindExpression(ast, child, locals, graph)
                child = ast.next[child]
            end
        elseif ast.kind[statement] == 'do' then
            bindBlock(ast, statement, setmetatable({}, { __index = locals }), graph)
        elseif ast.kind[statement] == 'call' then
            bindExpression(ast, statement, locals, graph)
        elseif ast.kind[statement] == 'assign' then
            bindAssignment(ast, statement, locals, graph)
        end
        statement = ast.next[statement]
    end
end

local function bind(ast)
    local graph = { initializers = {}, definitions = {} }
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

local function evaluateField(context, uri, ast, nodeId)
    local receiver = ast.first[nodeId]
    local base, complete = evaluateNode(context, uri, receiver)
    if not complete or type(base) ~= 'table' then
        return nil, false
    end
    local keyNode = ast.next[receiver]
    if ast.kind[keyNode] == 'field-name' then
        return base[ast.data[keyNode]], true
    end
    local key, keyComplete = evaluateNode(context, uri, keyNode)
    if not keyComplete then
        return nil, false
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
        local target = vm.files[targetUri]
        if not target then
            return nil, false
        end
        local statement = firstReturn(target, target.root)
        local result = statement and target.first[statement]
        if not result then
            return nil, false
        end
        return evaluateNode(context, targetUri, result)
    end
    local initializer = graph.initializers[nodeId]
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
