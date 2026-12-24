local guide = require 'parser.guide'
local M = {}

---@alias VM.FlowLinkedWrite { point: VM.FlowPoint, target: integer }
---@alias VM.FlowLinks table<integer, table<integer, integer>>

--- 只跟踪初值为 nil、同一函数内仅有一个写入点的局部变量。
---@param build VM.FlowBuild
---@param point VM.FlowPoint
---@param declaration integer
---@param target integer
function M.write(build, point, declaration, target)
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
    writes[declaration] = writes[declaration] == nil and { point = point, target = target } or false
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

---@alias VM.LinkedCondition { point: VM.FlowPoint, flag: integer, edge: VM.FlowEdge }

--- 将条件结果能证明的局部事实接在对应分支上，可能重写时延后校验。
---@param build VM.FlowBuild
---@param point VM.FlowPoint
---@param flag integer
---@param target VM.FlowPoint
---@param subject integer
---@param fact integer
---@return VM.FlowPoint
function M.condition(build, point, flag, target, subject, fact)
    local edge = { target = target, subject = subject, fact = fact }
    local mutable = build.graph.reassignedLocals
    if mutable[flag] or mutable[subject] then
        local pending = build.pendingConditions or {}
        build.pendingConditions = pending
        pending[#pending+1] = { point = point, flag = flag, edge = edge }
    end
    return { edges = { edge } }
end

---@param link VM.LinkedCondition
---@param predecessors table<VM.FlowPoint, VM.FlowPoint[]>
---@return boolean
local function stableUntilTest(link, predecessors)
    local queue, seen = { link.point }, { [link.point] = true }
    local declared = false
    for _, point in ipairs(queue) do
        if #queue > 128 then return false end
        for _, previous in ipairs(predecessors[point]) do
            if seen[previous] then goto continue end
            seen[previous] = true
            if previous.firstWrite then
                local events = assert(previous.events)
                for i = #events, previous.firstWrite, -1 do
                    local event = events[i]
                    if event.kind == 'write' then
                        if event.declaration == link.flag then
                            if event.source ~= link.flag then return false end
                            declared = true
                            goto continue
                        end
                        if event.declaration == link.edge.subject then return false end
                    end
                end
            end
            queue[#queue+1] = previous
            ::continue::
        end
    end
    return declared
end

--- 在控制流接好后，仅对可变条件回溯到声明处，排除途中写入和循环回边。
---@param links VM.LinkedCondition[]
---@param entry VM.FlowPoint
function M.validate(links, entry)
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
        if not predecessors[link.point] or not stableUntilTest(link, predecessors) then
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
---@param read VM.FlowRead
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

return M
