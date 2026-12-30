local guide = require 'parser.guide'
local M = {}

--- 沿局部别名和固定键查找表的读点，分别标识直接来源和子表路径的根。
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param owner integer
---@param expression integer
---@return integer? read
---@return integer? source
---@return integer? parent
function M.origin(ast, graph, owner, expression)
    while ast.kind[expression] == 'paren' do expression = ast.first[expression] end
    local node = expression
    local nested = false
    for _ = 1, 12 do
        while ast.kind[node] == 'paren' do node = ast.first[node] end
        local kind = ast.kind[node]
        if nested and (kind == 'table' or kind == 'call') then return expression, nil, node end
        if kind == 'table' then return expression, node end
        if kind == 'field' then
            local receiver = ast.first[node]
            if not receiver or ls.vm.getFixedFieldKey(ast, receiver) == nil then return nil end
            nested = true
            node = receiver
        elseif kind == 'read' then
            local binding = graph.definitions[node]
            if not binding or graph.localOwners[binding] ~= owner or graph.reassignedLocals[binding]
            or graph.capturedWrites[binding] or graph.castTargets[binding] then return nil end
            local initializer = graph.declaredInitializers[binding] or graph.declaredReturnSlots[binding]?.call
            if type(initializer) ~= 'number' then return nil end
            node = initializer
            while ast.kind[node] == 'paren' do node = ast.first[node] end
            if ast.kind[node] ~= 'table' and (graph.declaredTypes[binding] or graph.classTypes[binding]) then return nil end
            if ast.kind[node] == 'call' and not nested then return expression, binding end
        else
            return nil
        end
    end
    return nil
end

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param owner integer
---@param callee integer
---@return VM.FieldWrite? write
---@return VM.FlowKey? key
local function capturedWrite(ast, graph, owner, callee)
    if graph.functionParents[callee] ~= owner then return nil end
    local body = ast.next[ast.first[callee]]
    local statement = ast.first[body]
    if ast.kind[statement] ~= 'assign' or ast.data[statement] ~= 1 or ast.next[statement] then return nil end
    local target = ast.first[statement]
    local write = graph.fieldWritesByNode[target]
    if not write or write.castActions or ast.kind[target] ~= 'field' then return nil end
    local receiver = ast.first[target]
    if not receiver then return nil end
    local key = ls.vm.getFixedFieldKey(ast, receiver)
    if key == nil then return nil end
    if M.origin(ast, graph, owner, receiver) then return write, key end
    return nil
end

--- 把可直接确认的闭包赋值放到实际调用位置，按调用方的路径计算返回字段。
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param owner integer
---@param reached VM.FlowPoint[]
---@param tableReads table<integer, true>
function M.linkCalls(ast, graph, owner, reached, tableReads)
    for _, point in ipairs(reached) do
        local events = point.events
        if not events or not point.firstCall then goto continue end
        for i = #events, point.firstCall, -1 do
            local event = events[i]
            if event.callee and event.node and event.effects then
                local write, key = capturedWrite(ast, graph, owner, event.callee)
                if write then
                    local transfer = ls.util.tableMerge({}, write)
                    transfer.scope = owner
                    local _, finish = guide.getRange(ast, event.node)
                    transfer.finish = finish
                    table.insert(events, i + 1, { kind = 'field-write', key = key, write = transfer })
                    local receiver = ast.first[write.target]
                    while ast.kind[receiver] == 'paren' do receiver = ast.first[receiver] end
                    if ast.kind[receiver] == 'field' then
                        transfer.receiverSite = event.node
                        graph.fieldReadScopes[event.node] = owner
                        tableReads[event.node] = true
                        table.insert(events, i + 1, { kind = 'read', node = event.node })
                    end
                end
            end
        end
        ::continue::
    end
end

---@alias VM.ReturnedTablePlan { uri: Uri, owner: integer, exit: integer, points: integer[] }
---@alias VM.ReturnedInstance { uri: Uri, owner: integer, caller: Uri, site: integer, copies: table<table, table> }

---@param graph VM.Graph
---@param uri Uri
---@param owner integer
---@param source VM.TableSource
---@return boolean
local function createdHere(graph, uri, owner, source)
    local instance = source.instance
    if instance then
        return instance.caller == uri and graph.fieldReadScopes[instance.site] == owner
    end
    return source.uri == uri and graph.fieldReadScopes[source.node] == owner
end

--- 选择返回时的字段读点，多返回槽和复合表达式在全部求值后读取。
---@param ast LuaParser.Ast
---@param statement integer
---@return integer?
function M.readPoint(ast, statement)
    local node = ast.first[statement]
    if not node then return nil end
    if ast.next[node] then return statement end
    while ast.kind[node] == 'paren' do node = ast.first[node] end
    local kind = ast.kind[node]
    if kind == 'read' or kind == 'table' or kind == 'field' or kind == 'safe-field' then return node end
    if ls.vm.isCall(kind) or kind == 'binary' and (ast.data[node] == 'or' or ast.data[node] == 'and')
    or kind == 'ternary' then return statement end
    return nil
end

--- 记录由当前函数直接创建或调用工厂创建的返回值，保留各返回点的可达写入。
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param owner integer
---@param statement integer
---@param value? VM.Value
---@param plans table<table, VM.ReturnedTablePlan>
function M.record(vm, uri, ast, graph, owner, statement, value, plans)
    if type(value) ~= 'table' then return end
    local literal = ls.vm.asType(value)?.fieldInitializer?.literal or value
    local source = vm.tableSources[literal]
    if not source then
        local union = ls.vm.asUnion(value)
        if union then
            for _, member in union:each() do
                M.record(vm, uri, ast, graph, owner, statement, member, plans)
            end
        end
        return
    end
    if not createdHere(graph, uri, owner, source) then return end
    local plan = plans[literal] or { uri = uri, owner = owner, exit = statement, points = {} }
    local read = M.readPoint(ast, statement)
    if read and graph.fieldReadWrites[read] and plan.points[#plan.points] ~= read then
        plan.points[#plan.points+1] = read
    end
    plans[literal] = plan
end

---@param vm VM
---@param instance VM.ReturnedInstance
---@param value table
---@param points integer[]
---@return table
local function copyTable(vm, instance, value, points)
    local source = ls.util.tableMerge({}, assert(vm.tableSources[value]))
    if source.instance and not points[1] then points = { source.instance.site } end
    source.returns = points
    source.returnedBase = value
    source.instance = instance
    local record = ls.vm.asType(value)
    local copy = ls.util.tableMerge(record and ls.vm.createType(record.type) or {}, value)
    instance.copies[value] = copy
    vm.tableSources[copy] = source
    return copy
end

---@param vm VM
---@param instance VM.ReturnedInstance
---@param value table
---@param literal table
---@param points integer[]
---@return table
local function instanceValue(vm, instance, value, literal, points)
    local copy = instance.copies[literal] or copyTable(vm, instance, literal, points)
    if literal == value then return copy end
    local source = assert(vm.tableSources[copy])
    local declared = ls.vm.createType('table')
    declared.fieldInitializer = { uri = source.uri, node = source.node, literal = copy }
    instance.copies[value] = declared
    return declared
end

--- 按返回点实例化同一函数内新建的子表，保留外部表的身份。
---@async
---@param context VM.Evaluation
---@param source VM.TableSource
---@param value? VM.Value
---@return VM.Value?
function M.member(context, source, value)
    local vm = context.vm
    local instance = source.instance
    if not instance or type(value) ~= 'table' then return value end
    if instance.copies[value] then return instance.copies[value] end
    local literal = value
    local origin = ls.vm.asType(value)?.fieldInitializer
    if origin then
        local ast = assert(vm.files[instance.uri])
        local raw = ls.vm.declaredTableLiteral(context, instance.uri, ast, nil, value)
        if not raw then return value end
        literal = raw
    end
    local child = vm.tableSources[literal]
    if child then
        local graph = assert(vm:getGraph(instance.uri))
        if createdHere(graph, instance.uri, instance.owner, child) then
            return instanceValue(vm, instance, value, literal, assert(source.returns))
        end
    else
        local union = ls.vm.asUnion(value)
        if union then
            local members = ls.vm.createUnion()
            for _, member in union:each() do members:add(M.member(context, source, member)) end
            return members:result()
        end
    end
    return value
end

--- 为本次调用新建独立的返回表，同一张表占用的多个返回槽共用副本。
---@param vm VM
---@param caller Uri
---@param ast LuaParser.Ast
---@param site integer
---@param templates table<table, VM.ReturnedTablePlan>
---@param results VM.ValuePack
---@return VM.ValuePack
function M.instantiate(vm, caller, ast, site, templates, results)
    while ast.kind[site] == 'paren' do site = ast.first[site] end
    ---@type table<integer, VM.ReturnedInstance>
    local groups = {}
    ---@param value? VM.Value
    ---@return VM.Value?
    local function instance(value)
        if type(value) ~= 'table' then return value end
        local literal = ls.vm.asType(value)?.fieldInitializer?.literal or value
        local plan = templates[literal]
        if plan then
            local group = groups[plan.exit]
            if not group then
                group = { uri = plan.uri, owner = plan.owner, caller = caller, site = site, copies = {} }
                groups[plan.exit] = group
            end
            return group.copies[value] or instanceValue(vm, group, value, literal, plan.points)
        end
        local union = ls.vm.asUnion(value)
        if not union then return value end
        local members = ls.vm.createUnion()
        for _, member in union:each() do members:add(instance(member)) end
        return members:result()
    end
    ---@param pack VM.ValuePack
    ---@return VM.ValuePack
    local function copyPack(pack)
        local result = ls.util.tableMerge({}, pack)
        for i = 1, pack.n do result[i] = instance(pack[i]) end
        if pack.alternatives then
            local alternatives = {}
            for i, branch in ipairs(pack.alternatives) do alternatives[i] = copyPack(branch) end
            result.alternatives = alternatives
        end
        return result
    end
    return copyPack(results)
end

return M
