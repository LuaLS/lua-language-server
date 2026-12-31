local constructor = require 'vm.constructor-check'

---@class VM.ParameterQuery
---@field [integer] table<VM.Signature, VM.Signature>
---@field alternatives? VM.ParameterQuery[] # 每条实参序列独立复用对应的尾部

---@class VM.CallArguments
---@field incompleteTail? boolean
---@field deferredCallbacks? boolean
---@field unresolvedSlots? integer[] # 求回调输入时只能按 any 占位的单值实参
---@field ambiguousCallbacks? table<integer, true> # 各组实参未能共同确定输入的回调位置
---@field contextArgument? integer # 仅用其他实参确定此位置的签名
---@field editingArgument? integer # 签名帮助中光标所在的实参
---@field signatureHelp? boolean # 展示尚未填入的形参
---@field requireMatch? boolean # 没有匹配的重载时不回退到候选列表
---@field parameterQuery? VM.ParameterQuery # 本次形参查询中共享同一段尾实参的转发结果
---@field arguments VM.ValuePack
---@field tableLiterals table<integer, true?>
---@field literalBases? table<integer, VM.LiteralBase>
---@field tableValueNodes table<table, integer>

--- 为一条实参序列保留原有表来源，查询选项由调用方单独指定。
---@param call VM.CallArguments
---@param arguments VM.ValuePack
---@param ambiguous? table<integer, true>
---@return VM.CallArguments
local function branch(call, arguments, ambiguous)
    return {
        arguments = arguments,
        ambiguousCallbacks = ambiguous,
        tableLiterals = call.tableLiterals,
        literalBases = call.literalBases,
        tableValueNodes = call.tableValueNodes,
    }
end

--- 在同一查询内替换实参，保留已有上下文和转发结果。
---@param call VM.CallArguments
---@param arguments VM.ValuePack
---@return VM.CallArguments
local function withArguments(call, arguments)
    local view = ls.util.tableMerge({}, call)
    view.arguments = arguments
    return view
end

--- 仅在本次上下文筛选中忽略待推断的位置。
---@param call VM.CallArguments
---@param position? integer
---@return VM.CallArguments
local function forContext(call, position)
    local view = ls.util.tableMerge({}, call)
    view.contextArgument = position
    return view
end

--- 为每条需要转发的实参序列分配独立的查询结果。
---@param call VM.CallArguments
---@param signature VM.Signature
---@return VM.ParameterQuery[]?
local function alternativeQueries(call, signature)
    if not signature.forwarding then return nil end
    if call.signatureHelp and not call.parameterQuery then call.parameterQuery = {} end
    local query = call.parameterQuery
    if not query then return nil end
    query.alternatives = query.alternatives or {}
    return query.alternatives
end

--- 实例化时继承编辑位置，并仅复用当前实参序列的转发结果。
---@param call VM.CallArguments
---@param arguments VM.ValuePack
---@param ambiguous? table<integer, true>
---@param queries? VM.ParameterQuery[]
---@param index integer
---@return VM.CallArguments
local function forInstance(call, arguments, ambiguous, queries, index)
    local input = branch(call, arguments, ambiguous)
    input.signatureHelp = call.signatureHelp
    input.editingArgument = call.editingArgument
    input.incompleteTail = call.incompleteTail
    if queries then
        queries[index] = queries[index] or {}
        input.parameterQuery = queries[index]
    end
    return input
end

--- 判断实参去掉括号后是否为表构造式。
---@param ast LuaParser.Ast
---@param nodeId? integer
---@return true?
local function isTableLiteral(ast, nodeId)
    while ast.kind[nodeId] == 'paren' do
        nodeId = ast.first[nodeId]
    end
    return ast.kind[nodeId] == 'table' or nil
end

--- 记录表值和对应构造式的来源节点。
---@param ast LuaParser.Ast
---@param tableValueNodes table<table, integer>
---@param value? VM.Value
---@param node integer
local function recordTableValue(ast, tableValueNodes, value, node)
    while ast.kind[node] == 'paren' do
        node = ast.first[node]
    end
    if type(value) ~= 'table' then return end
    if ls.vm.asType(value)?.tuple or ls.vm.asUnion(value) then
        tableValueNodes[value] = node
        return
    end
    local literal = ls.vm.speculativeBase(value)
    if type(literal) == 'table' and getmetatable(literal) == nil
    and not ls.vm.asType(literal) and not ls.vm.isSignature(literal) then
        tableValueNodes[value] = node
    end
end

--- 将末位调用的各条返回路径追加到已有实参。
---@async
---@param arguments VM.ValuePack
---@param tail VM.ValuePack
---@return VM.ValuePack
function ls.vm.appendCallTail(arguments, tail)
    local prefixes = arguments.alternatives
    if prefixes then
        if not ls.vm.canCombinePacks(prefixes, tail.alternatives) then
            tail = table.move(tail, 1, tail.n, 1, { n = tail.n, variadic = tail.variadic })
        end
        local combinations = {}
        for _, prefix in ipairs(prefixes) do
            local copy = table.move(prefix, 1, prefix.n, 1, { n = prefix.n })
            combinations[#combinations+1] = ls.vm.appendCallTail(copy, tail)
        end
        return ls.vm.mergeReturnPacks(combinations)
    end
    if not tail.alternatives then
        for index = 1, tail.n do
            arguments.n = arguments.n + 1
            arguments[arguments.n] = tail[index]
        end
        arguments.variadic = tail.variadic
        return arguments
    end
    local alternatives = {}
    for _, values in ipairs(tail.alternatives) do
        local combined = { n = arguments.n, variadic = values.variadic }
        for index = 1, arguments.n do
            combined[index] = arguments[index]
        end
        for index = 1, values.n do
            combined.n = combined.n + 1
            combined[combined.n] = values[index]
        end
        alternatives[#alternatives+1] = combined
    end
    return ls.vm.mergeReturnPacks(alternatives)
end

--- 形成调用的规范化实参，并登记每个表值的来源节点。
---@async
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param callee? integer
---@param incompleteArgument? integer
---@param allowUnknown? boolean 用 any 补齐无法求值的单值实参，保留其他已知实参
---@param deferCallbacks? boolean
---@return VM.CallArguments? call
---@return boolean complete
function ls.vm.evaluateCallArguments(context, uri, ast, callee, incompleteArgument, allowUnknown, deferCallbacks)
    local graph = incompleteArgument and context.callbacks and context.vm:getBindings(uri)
    local deferred
    local tableValueNodes = {}
    local arguments = { n = 0 }
    local tableLiterals = {}
    local literalBases
    if ast.kind[callee] == 'method' or ast.kind[callee] == 'safe-method' then
        local receiverNode = assert(ast.first[callee])
        local receiver, complete = ls.vm.evaluateNode(context, uri, receiverNode)
        if not complete then
            return nil, false
        end
        if ast.kind[callee] == 'safe-method' or ls.vm.hasSafeChain(ast, receiverNode) then
            local hasValue, ignored
            receiver, hasValue, ignored, complete = ls.vm.splitChain(
                context.vm, uri, receiverNode, receiver, ast.kind[callee] == 'safe-method', context.fieldQuery)
            if not complete or not hasValue then
                return nil, false
            end
        end
        arguments.n = 1
        arguments[1] = receiver
        tableLiterals[1] = isTableLiteral(ast, receiverNode)
        recordTableValue(ast, tableValueNodes, receiver, receiverNode)
    end
    local offset = arguments.n
    local unresolved = 0
    local unresolvedSlots
    local argument = ast.next[callee]
    while argument do
        local following = ast.next[argument]
        local expand = not following and ls.vm.isCall(ast.kind[argument])
        local value, complete
        local recursionCount = context.recursionCount
        if arguments.n + 1 == incompleteArgument then
            value, complete = ls.vm.typeValue('any'), true
            expand = false
        elseif graph then
            local node = argument
            while ast.kind[node] == 'paren' do node = ast.first[node] end
            local fn = ast.kind[node] == 'function' and node or graph.declaredInitializers[graph.definitions[node]]
            local site = graph.uniqueCalls?[fn]
            if site and site.callee == callee and (deferCallbacks or context.callbacks?[site] == false) then
                value, complete = ls.vm.typeValue('function'), true
                deferred = deferCallbacks
                expand = false
            end
        end
        if not complete then
            value, complete = ls.vm.evaluateNode(context, uri, argument, expand and 0 or nil)
        end
        if not complete then
            if not allowUnknown or context.recursionCount ~= recursionCount
            or expand or not following and ast.kind[argument] == 'varargs' then
                return nil, false
            end
            unresolved = unresolved + 1
            if incompleteArgument and context.callbacks then
                unresolvedSlots = unresolvedSlots or {}
                unresolvedSlots[unresolved] = arguments.n + 1
            end
            value = ls.vm.typeValue('any')
        end
        if expand then
            if type(value) ~= 'table' then
                return nil, false
            end
            if value.signature?.inferredReturnCount ~= 0 then
                for index = 1, value.n do
                    recordTableValue(ast, tableValueNodes, value[index], argument)
                end
                arguments = ls.vm.appendCallTail(arguments, value)
            end
        else
            arguments.n = arguments.n + 1
            arguments[arguments.n] = value
            -- 末尾裸 ... 可以展开为零至多个值，括号和非末尾位置只传一个。
            if not following and ast.kind[argument] == 'varargs' and arguments.n ~= incompleteArgument then
                arguments.variadic = true
            end
            tableLiterals[arguments.n] = isTableLiteral(ast, argument)
            local base, kept = constructor.literalSource(context.vm, uri, ast, argument, value)
            if base and kept == nil then
                literalBases = literalBases or {}
                literalBases[arguments.n] = base
            end
            recordTableValue(ast, tableValueNodes, value, argument)
        end
        argument = following
    end
    if unresolved > 0 and arguments.n == offset + unresolved then
        return nil, false
    end
    if not incompleteArgument then
        arguments = ls.vm.projectPackReads(context.vm, uri, ast, ast.next[callee], offset, arguments)
    end
    return {
        arguments = arguments,
        tableLiterals = tableLiterals,
        unresolvedSlots = unresolvedSlots,
        deferredCallbacks = deferred,
        literalBases = literalBases,
        tableValueNodes = tableValueNodes,
    }, true
end

--- 截取实参包尾部，保留各个分支及可变长信息。
---@async
---@param pack VM.ValuePack
---@param first integer
---@return VM.ValuePack
local function packTail(pack, first)
    if first == 1 then return pack end
    if pack.alternatives then
        local tails = {}
        for index, alternative in ipairs(pack.alternatives) do
            tails[index] = packTail(alternative, first)
        end
        return ls.vm.mergeReturnPacks(tails)
    end
    if pack.variadic and first > pack.n then
        return { pack[pack.n], n = 1, variadic = true }
    end
    local tail = { n = math.max(0, pack.n - first + 1), variadic = pack.variadic }
    table.move(pack, first, pack.n, 1, tail)
    return tail
end

--- 截取转发给内层调用的实参，保留字面量和表值的来源。
---@async
---@param call VM.CallArguments
---@param first integer
---@return VM.CallArguments
function ls.vm.forwardedCall(call, first)
    local values = call.arguments
    local tail = packTail(values, first)
    ---@type VM.ParameterQuery?
    local query = call.parameterQuery
    if query and values.alternatives and tail.alternatives and #values.alternatives ~= #tail.alternatives then
        query = {}
    end
    local literals = {}
    if call.tableLiterals then
        table.move(call.tableLiterals, first, values.n, 1, literals)
    end
    local bases = call.literalBases and table.move(call.literalBases, first, values.n, 1, {})
    local position = call.editingArgument
    return {
        arguments = tail,
        ambiguousCallbacks = call.ambiguousCallbacks and table.move(call.ambiguousCallbacks, first, values.n, 1, {}),
        incompleteTail = call.incompleteTail,
        signatureHelp = call.signatureHelp,
        editingArgument = position and position >= first and position - first + 1 or nil,
        tableLiterals = literals,
        literalBases = bases,
        tableValueNodes = call.tableValueNodes,
        deferredCallbacks = call.deferredCallbacks,
        parameterQuery = query,
    }
end

return {
    branch = branch,
    withArguments = withArguments,
    forContext = forContext,
    alternativeQueries = alternativeQueries,
    forInstance = forInstance,
    packTail = packTail,
    isTableLiteral = isTableLiteral,
    recordTableValue = recordTableValue,
}
