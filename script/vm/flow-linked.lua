local guide = require 'parser.guide'
local M = {}

---@alias VM.FlowLinkedWrite { point: VM.FlowPoint, target: integer, sequence?: integer, scope?: integer }
---@alias VM.PairedSource fun(declaration: integer, facts: table<VM.FlowSubject, integer?>, read: integer): integer?
---@alias VM.FlowLinks table<integer, table<integer, integer>>

--- 只跟踪初值为 nil、同一函数内仅有一个写入点的局部变量。
---@param build VM.FlowBuild
---@param point VM.FlowPoint
---@param declaration integer
---@param target integer
---@param sequence? integer
function M.write(build, point, declaration, target, sequence)
    local ast, graph = build.ast, build.graph
    if ast.kind[declaration] ~= 'name' or graph.capturedWrites[declaration]
    or graph.loopVariables[declaration] or graph.castTargets[declaration]
    or graph.declaredReturnSlots[declaration] then
        return
    end
    local initial = graph.declaredInitializers[declaration]
    if initial and ast.kind[initial] ~= 'nil' then return end
    local writes = build.linkedWrites or {}
    build.linkedWrites = writes
    writes[declaration] = writes[declaration] == nil and { point = point, target = target, sequence = sequence } or false
end

--- 将同一段顺序执行的唯一赋值，按初始声明所在的作用域配对。
---@param build VM.FlowBuild
---@param guards table<integer, VM.FlowSourceGuards>
---@param nilBit integer
---@param nonNil integer
---@return VM.PairedSource?
function M.pairWrites(build, guards, nilBit, nonNil)
    local writes = assert(build.linkedWrites)
    local sequences
    for flag in pairs(guards) do
        local write = writes[flag]
        if write and write.sequence and write.scope then
            sequences = sequences or {}
            local scopes = sequences[write.sequence] or {}
            local flags = scopes[write.scope] or {}
            flags[#flags+1] = flag
            scopes[write.scope] = flags
            sequences[write.sequence] = scopes
        end
    end
    if not sequences then return nil end
    local ast = build.ast
    local paired
    for declaration, write in pairs(writes) do
        if not write or not write.sequence or not write.scope then goto continue end
        local flags = sequences[write.sequence]?[write.scope]
        if flags and (#flags > 1 or flags[1] ~= declaration) then
            local _, finish = guide.getRange(ast, write.sequence)
            paired = paired or {}
            paired[declaration] = { target = write.target, finish = finish, flags = flags }
        end
        ::continue::
    end
    if not paired then return nil end
    return function (declaration, facts, read)
        local pair = paired[declaration]
        if not pair or guide.getRange(ast, read) < pair.finish then return nil end
        for _, flag in ipairs(pair.flags) do
            local fact = facts[flag]
            if flag ~= declaration and fact and fact & nilBit == 0 and fact & nonNil ~= 0 then
                return pair.target
            end
        end
        return nil
    end
end

--- 用唯一写入点的真值事实关联条件和稳定局部变量。
---@param build VM.FlowBuild
---@param point VM.FlowPoint
---@param flag integer
---@param truthy integer
---@param mask integer
function M.guard(build, point, flag, truthy, mask)
    local test = point.truthTest
    local write = build.linkedWrites?[flag]
    if not test or not write then return end
    local facts = write.point.facts
    if not facts then return end
    local graph, ast = build.graph, build.ast
    if guide.getRange(ast, test) <= guide.getRange(ast, write.target) then return end
    local related
    for subject, fact in pairs(facts) do
        if type(subject) == 'number' and fact & mask == truthy
        and graph.localOwners[subject] == graph.localOwners[flag]
        and not graph.reassignedLocals[subject] and not graph.capturedWrites[subject]
        and not graph.castTargets[subject] and not graph.loopVariables[subject]
        and (not build.mayRepeat or guide.getRange(ast, subject) < guide.getRange(ast, flag))
        and not point.facts?[subject] then
            local links = build.links or {}
            build.links = links
            local guards = links[subject] or {}
            links[subject] = guards
            guards[flag] = guards[flag] and flag or test
            related = related or {}
            related[#related+1] = subject
        end
    end
    if related then
        table.sort(related)
        local read = graph.flowReads[test] or {}
        read.implies = related
        graph.flowReads[test] = read
    end
end

--- 在仍能证明条件为真的读点取回关联来源。
---@param guards table<integer, integer>
---@param point VM.FlowPoint
---@param truthy integer
---@param mask integer
---@return integer?
function M.source(guards, point, truthy, mask)
    local source
    for flag, test in pairs(guards) do
        local fact = point.facts?[flag]
        if fact and fact & mask == truthy and (not source or test < source) then
            source = test
        end
    end
    return source
end

---@alias VM.LinkedCondition { point: VM.FlowPoint, flag: integer, flagTruthy: boolean, edge: VM.FlowEdge }

--- 将条件结果能证明的局部事实接在对应分支上，可能重写时延后校验。
---@param build VM.FlowBuild
---@param point VM.FlowPoint
---@param flag integer
---@param target VM.FlowPoint
---@param subject integer
---@param fact integer
---@param flagTruthy boolean
---@return VM.FlowPoint
function M.condition(build, point, flag, target, subject, fact, flagTruthy)
    local edge = { target = target, subject = subject, fact = fact }
    local mutable = build.graph.reassignedLocals
    if mutable[flag] or mutable[subject] then
        local pending = build.pendingConditions or {}
        build.pendingConditions = pending
        pending[#pending+1] = { point = point, flag = flag, flagTruthy = flagTruthy, edge = edge }
    end
    return { edges = { edge } }
end

---@param build VM.FlowBuild
---@param source integer
---@param flagTruthy boolean
---@return boolean
local function excludesBranch(build, source, flagTruthy)
    local ast = build.ast
    local node = build.graph.declaredInitializers[source]
    while ast.kind[node] == 'paren' do node = ast.first[node] end
    local kind = ast.kind[node]
    if kind == 'boolean' then return ast.data[node] ~= flagTruthy end
    return kind == 'nil' and flagTruthy
end

---@param previous VM.FlowPoint
---@param point VM.FlowPoint
---@param subject VM.FlowSubject
---@param required integer
---@param mask integer
---@return boolean
local function hasDirectGuard(previous, point, subject, required, mask)
    if not previous.events then return false end
    for _, edge in ipairs(previous.edges) do
        if edge.target == point then
            if edge.subject ~= subject or edge.clear or not edge.fact
            or edge.fact & mask & ~required ~= 0 then
                return false
            end
        end
    end
    return true
end

---@param build VM.FlowBuild
---@param link VM.LinkedCondition
---@param predecessors table<VM.FlowPoint, VM.FlowPoint[]>
---@param entry VM.FlowPoint
---@param mask integer
---@return boolean
local function validateCondition(build, link, predecessors, entry, mask)
    local subject = assert(link.edge.subject)
    local queue, seen = { link.point }, { [link.point] = true }
    ---@type VM.FlowPoint[]?
    local writes
    local found = false
    local remaining = 128
    for _, point in ipairs(queue) do
        if point == entry then return false end
        for _, previous in ipairs(predecessors[point]) do
            if seen[previous] then goto continue end
            remaining = remaining - 1
            if remaining < 0 then return false end
            seen[previous] = true
            if previous.firstWrite then
                local events = assert(previous.events)
                local source
                for i = previous.firstWrite, #events do
                    local event = events[i]
                    if event.kind == 'write' then
                        if event.declaration == subject then return false end
                        if event.declaration == link.flag then
                            if source then return false end
                            source = assert(event.source)
                        end
                    end
                end
                if source then
                    found = true
                    if source ~= link.flag and not excludesBranch(build, source, link.flagTruthy) then
                        writes = writes or {}
                        writes[#writes+1] = previous
                    end
                    goto continue
                end
            end
            queue[#queue+1] = previous
            ::continue::
        end
    end
    if not writes then return found end

    local required = assert(link.edge.fact)
    local checked = {}
    for _, point in ipairs(writes) do checked[point] = true end
    for _, point in ipairs(writes) do
        if point == entry then return false end
        for _, previous in ipairs(predecessors[point]) do
            if checked[previous] then goto continue end
            remaining = remaining - 1
            if remaining < 0 then return false end
            if hasDirectGuard(previous, point, subject, required, mask) then goto continue end
            if previous.firstWrite then
                local events = assert(previous.events)
                for i = previous.firstWrite, #events do
                    local event = events[i]
                    if event.kind == 'write' and event.declaration == subject then return false end
                end
            end
            checked[previous] = true
            writes[#writes+1] = previous
            ::continue::
        end
    end
    return true
end

--- 回溯标记的可达赋值，逐个验证当前分支所需的局部事实。
---@param build VM.FlowBuild
---@param entry VM.FlowPoint
---@param mask integer
function M.validate(build, entry, mask)
    local links = assert(build.pendingConditions)
    local points = { entry }
    ---@type table<VM.FlowPoint, VM.FlowPoint[]>
    local predecessors = { [entry] = {} }
    for _, point in ipairs(points) do
        for _, edge in ipairs(point.edges) do
            local target = edge.target
            local incoming = predecessors[target]
            if not incoming then
                incoming = {}
                predecessors[target] = incoming
                points[#points+1] = target
            end
            incoming[#incoming+1] = point
        end
    end
    for _, link in ipairs(links) do
        if not predecessors[link.point] or not validateCondition(build, link, predecessors, entry, mask) then
            link.edge.subject = nil
            link.edge.fact = nil
        end
    end
end

---@alias VM.FlowTagTest { yes: VM.FlowCallComparison, no: VM.FlowCallComparison }
---@alias VM.FlowTags table<integer, table<VM.FlowKey, VM.FlowTagTest>>

local function stable(graph, binding)
    return binding and not graph.reassignedLocals[binding]
       and not graph.capturedWrites[binding] and not graph.castTargets[binding]
end

--- 将局部标签的字面量比较与初始化调用的稳定实参关联。
---@param build VM.FlowBuild
---@param tag integer
---@param test integer
---@param value VM.FlowKey
---@param equal boolean
function M.tag(build, tag, test, value, equal)
    local ast, graph = build.ast, build.graph
    local call = graph.declaredInitializers[tag]
    while ast.kind[call] == 'paren' do call = ast.first[call] end
    if ast.kind[call] ~= 'call' or not stable(graph, tag) or ls.vm.hasSafeChain(ast, call) then return end
    local callee = ast.first[call]
    local argument = ast.next[callee]
    if not argument or ast.next[argument] or ast.kind[callee] == 'method' then return end
    while ast.kind[argument] == 'paren' do argument = ast.first[argument] end
    if ast.kind[argument] ~= 'read' then return end
    local root = graph.definitions[argument]
    while ast.kind[test] == 'paren' do test = ast.first[test] end
    if not root or not stable(graph, root) or graph.readOwners[test] ~= graph.localOwners[tag]
    or graph.localOwners[root] ~= graph.localOwners[tag] then
        return
    end
    local tags = build.tags or {}
    build.tags = tags
    local related = tags[root] or {}
    tags[root] = related
    local tests = related[tag] or {}
    related[tag] = tests
    local pair = tests[value]
    if not pair then
        pair = {
            yes = { call = call, value = value, equal = true, tag = test },
            no = { call = call, value = value, equal = false, tag = test },
        }
        tests[value] = pair
    else
        pair.yes.tag = tag
        pair.no.tag = tag
    end
    local read = graph.flowReads[test] or {}
    read.tagTest = equal and pair.yes or pair.no
    graph.flowReads[test] = read
end

--- 按标签在当前读点的有效限制反推原实参，合流的多个候选不能同时成立。
---@param tags VM.FlowTags
---@param state VM.FlowComparisonState
---@param read VM.FlowRead|VM.PackCondition
function M.applyTags(tags, state, read)
    local calls = read.callComparisons
    for tag, tests in pairs(tags) do
        local restriction = state[tag]
        if restriction then
            local included = restriction.included
            if included then
                local value = next(included)
                if value ~= nil and next(included, value) == nil and tests[value] then
                    calls = calls or {}
                    calls[#calls+1] = tests[value].yes
                end
            else
                for value in pairs(restriction.excluded) do
                    local pair = tests[value]
                    if pair then
                        calls = calls or {}
                        calls[#calls+1] = pair.no
                    end
                end
            end
        end
    end
    read.callComparisons = calls
end

--- 根据未改写的局部条件判断条件构造的表是否存在。
---@param build VM.FlowBuild
---@param point VM.FlowPoint
---@param binding integer
---@param truthy integer
---@param mask integer
---@return boolean
function M.createdTable(build, point, binding, truthy, mask)
    local ast, graph = build.ast, build.graph
    local value = graph.declaredInitializers[binding]
    if ast.kind[value] ~= 'binary' or graph.reassignedLocals[binding]
    or graph.capturedWrites[binding] or graph.castTargets[binding] then return false end
    if ast.data[value] == 'or' then
        local left = ast.first[value]
        if ast.kind[ast.next[left]] ~= 'nil' then return false end
        value = left
    end
    if ast.kind[value] ~= 'binary' or ast.data[value] ~= 'and' then return false end
    local condition = ast.first[value]
    if ast.kind[condition] ~= 'read' or ast.kind[ast.next[condition]] ~= 'table' then return false end
    local flag = graph.definitions[condition]
    if not flag or graph.localOwners[flag] ~= graph.localOwners[binding]
    or graph.reassignedLocals[flag] or graph.capturedWrites[flag] or graph.castTargets[flag] then return false end
    local fact = point.facts?[flag]
    return fact ~= nil and fact & mask == truthy
end

return M
