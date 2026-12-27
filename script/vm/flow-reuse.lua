local writePrefix = require 'vm.flow-write-prefix'
local createCoverIndex = require 'vm.flow-cover'
local guide = require 'parser.guide'

---@class VM.PreviousFlow
---@field graph VM.Graph
---@field limit integer

--- 只认两棵树中相同的完整顶层语句。解析器按源码顺序分配节点号，
--- 不跨越编辑点、错误恢复或发生变化的语句复用旧节点号。
---@param old LuaParser.Ast
---@param ast LuaParser.Ast
---@param prefix integer
---@return integer limit
---@return integer? previous
---@return integer? statement
function ls.vm.unchangedStatements(old, ast, prefix)
    for _, tree in ipairs { old, ast } do
        for _, problem in ipairs(tree.errors) do
            prefix = math.min(prefix, problem.start)
        end
    end
    local limit = 0
    local statement = ast.first[ast.root]
    local previous = old.first[old.root]
    while statement and statement == previous and old.kind[statement] == ast.kind[statement] do
        local start, finish = guide.getRange(ast, statement)
        local oldStart, oldFinish = guide.getRange(old, statement)
        if finish > prefix or start ~= oldStart or finish ~= oldFinish then
            break
        end
        limit = statement
        statement = ast.next[statement]
        previous = old.next[previous]
    end
    return limit, previous, statement
end

---@param graph VM.Graph
---@param owner integer
---@param declaration integer
---@return boolean
local function stable(graph, owner, declaration)
    return graph.localOwners[declaration] == owner
        or not graph.reassignedLocals[declaration] and not graph.capturedWrites[declaration]
        and not graph.castTargets[declaration]
end

--- 文件仍做一次词法绑定。只有完整的叶函数可跳过局部求解，外部写入与转换
--- 在新旧两侧都要检查。声明点的继承事实和根作用域调用写入走完整分析。
---@param previous VM.PreviousFlow
---@param graph VM.Graph
---@return table<integer, integer[]>
function ls.vm.reusableFunctions(previous, graph)
    local old = previous.graph
    local eligible = {}
    if next(graph.implicitEnvironmentWrites) or next(old.implicitEnvironmentWrites) then
        return eligible
    end
    for owner, parent in pairs(graph.functionParents) do
        if owner < previous.limit and old.functionParents[owner] == parent
        and old.returnFlows[owner] and not old.inheritedFlows?[owner]
        and not old.capturedArrayWriters?[owner] then
            eligible[owner] = {}
        end
    end
    for _, parent in pairs(graph.functionParents) do
        eligible[parent] = nil
    end
    for _, write in ipairs(old.fieldWrites or {}) do
        if write.castActions or not graph.fieldWritesByNode[write.target] then
            eligible[write.scope] = nil
        end
    end
    for node, global in pairs(old.globalWrites or {}) do
        local owner = old.fieldReadScopes[node]
        if owner and global.flowWrite then
            eligible[owner] = nil
        end
    end
    for node, owner in pairs(graph.fieldReadScopes) do
        local reads = eligible[owner]
        if reads then
            local declaration = graph.definitions[node]
            if old.fieldReadScopes[node] ~= owner or old.definitions[node] ~= declaration
            or graph.environmentBindings[node] or old.environmentBindings[node]
            or declaration and (not stable(graph, owner, declaration) or not stable(old, owner, declaration)) then
                eligible[owner] = nil
            else
                reads[#reads+1] = node
            end
        end
    end
    return eligible
end

--- 叶函数没有捕获写入。只有它可能调用或暴露可追踪的局部函数时，
--- collectFunctionSites 才需要它的流点。局部表也可能通过字段间接暴露函数。
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param proofs VM.ClosureReadProofs
---@param reads integer[]
---@return boolean
function ls.vm.needsCallBlock(ast, graph, proofs, reads)
    for _, node in ipairs(reads) do
        local declaration = graph.definitions[node]
        if declaration then
            local kind = ast.kind[graph.declaredInitializers[declaration]]
            if proofs.functions[declaration] or kind == 'table' or kind == 'function' then
                return true
            end
        end
    end
    return false
end

--- 覆盖关系的键是写入对象，必须和新图中的写入共享身份。
---@param graph VM.Graph
---@param writes? table<VM.FieldWrite, true>
---@param coverIndex? table
---@return table<VM.FieldWrite, true>?
local function remap(graph, writes, coverIndex)
    if not writes then
        return nil
    end
    local mapped = {}
    if coverIndex then setmetatable(mapped, coverIndex) end
    for write in pairs(writes) do
        mapped[graph.fieldWritesByNode[write.target]] = true
    end
    return mapped
end

---@param old VM.Graph
---@param graph VM.Graph
---@param owner integer
---@param reads integer[]
function ls.vm.restoreFunctionFlow(old, graph, owner, reads)
    graph.returnFlows[owner] = old.returnFlows[owner]
    local remapped = {}
    local coverIndex
    for _, node in ipairs(reads) do
        local binding = graph.definitions[node]
        local arguments = old.tableArguments?[node]
        if arguments then
            graph.tableArguments = graph.tableArguments or {}
            graph.tableArguments[node] = arguments
        end
        local plan = binding and old.arrayPlans?[binding]
        if plan and graph.localOwners[binding] == owner then
            graph.arrayPlans = graph.arrayPlans or {}
            graph.arrayPlans[binding] = plan
        end
        graph.flowReads[node] = old.flowReads[node]
        graph.typeReads[node] = old.typeReads[node]
        graph.castReads[node] = old.castReads[node]
        graph.valueReads[node] = old.valueReads[node]
        graph.implicitEnvironmentReads[node] = old.implicitEnvironmentReads[node]
        local writes = old.fieldReadWrites[node]
        if writes then
            local mapped = remapped[writes] or writePrefix.restore(writes, graph, remapped)
            if not mapped then
                mapped = {}
                for i, entry in ipairs(writes) do
                    local write = graph.fieldWritesByNode[entry.write.target]
                    local packed = entry.coveredBy and getmetatable(entry.coveredBy)
                    if packed then
                        coverIndex = coverIndex or createCoverIndex()
                    end
                    mapped[i] = writePrefix.candidate(write, entry.rank, entry.conditional,
                        remap(graph, entry.coveredBy, packed and coverIndex), remap(graph, entry.coverage), entry.rebindings)
                    if entry.branch then mapped[i].branch = entry.branch end
                end
            end
            remapped[writes] = mapped
            graph.fieldReadWrites[node] = mapped
        end
    end
end
