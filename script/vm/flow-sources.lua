---@alias VM.FieldProof { effects?: VM.FieldWrite[], requiresTable?: true, factories?: integer[] }
local M = {}

---@param result VM.CapturedWrites
---@param writes VM.CapturedWrites
local function mergeWrites(result, writes)
    for id, proof in pairs(writes) do
        local previous = result[id]
        if previous == nil or previous == true or proof == false then
            result[id] = proof
        elseif type(previous) == 'table' and type(proof) == 'table' then
            if #previous + #proof > 12 then
                result[id] = false
            else
                result[id] = table.move(proof, 1, #proof, #previous + 1, { table.unpack(previous) })
            end
        end
    end
end

--- 合并文件内同一捕获变量的所有赋值，供内联回调验证非空性。
---@param build VM.FlowBuild
---@param declaration integer
---@return boolean|integer[]|nil
function M.callbackWriteProof(build, declaration)
    local proofs = build.proofs
    if not proofs then return nil end
    if not proofs.callbackWrites then
        local combined = {}
        for _, writes in pairs(assert(build.graph.capturedWriters)) do
            mergeWrites(combined, writes)
        end
        proofs.callbackWrites = combined
    end
    return proofs.callbackWrites[declaration]
end

--- 合并直接调用和回调的捕获写入。仅多个写入者同时出现时复制记录。
---@param build VM.FlowBuild
---@param node integer
---@param callee? integer
---@param stableFunction fun(build: VM.FlowBuild, node?: integer): integer?
---@return VM.CapturedWrites?
function M.callWrites(build, node, callee, stableFunction)
    local writers = assert(build.graph.capturedWriters)
    local writes = writers[callee]
    local combined
    local ast = build.ast
    local argument = ast.next[ast.first[node]]
    while argument do
        local callback = writers[stableFunction(build, argument)]
        if callback and callback ~= writes then
            if not writes then
                writes = callback
            else
                if not combined then
                    combined = {}
                    mergeWrites(combined, writes)
                end
                mergeWrites(combined, callback)
            end
        end
        argument = ast.next[argument]
    end
    return combined or writes
end

--- 只识别隐式默认环境中的全局表名。
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param receiver? integer
---@return string?
function M.globalName(ast, graph, receiver)
    if ast.kind[receiver] == 'read' and graph.environments[receiver] == true
    and not graph.environmentBindings[receiver] and ast.data[receiver] ~= '_ENV' then
        return ast.data[receiver]
    end
end

--- 按函数索引可能读到外部表的字段，仅在需要继承回调事实时构建。
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param proofs VM.ClosureReadProofs
---@return table<integer, integer[]>
function M.callbackFields(ast, graph, proofs)
    if not proofs.callbackReads then
        local reads = {}
        for node, owner in pairs(graph.fieldReadScopes) do
            if owner == ast.root or ast.kind[node] ~= 'field' and ast.kind[node] ~= 'method' then
                goto continue
            end
            local receiver = ast.first[node]
            if ast.kind[receiver] == 'read' and graph.localOwners[graph.definitions[receiver]] ~= owner then
                local list = reads[owner] or {}
                list[#list+1] = node
                reads[owner] = list
            end
            ::continue::
        end
        proofs.callbackReads = reads
    end
    return proofs.callbackReads
end

--- 取单个闭包可能继承的外部字段读点。
---@param build VM.FlowBuild
---@param closure integer
---@return integer[]?
function M.callbackReads(build, closure)
    if not build.proofs then return nil end
    return M.callbackFields(build.ast, build.graph, build.proofs)[closure]
end

--- 判断已知调用是否改写字段或替换整个全局表。
---@param effects? VM.FlowFieldEffects
---@param subject VM.FlowKeyedSubject
---@param nonNilOnly? boolean
---@return boolean
function M.affectsField(effects, subject, nonNilOnly)
    if not effects or effects == true then return effects == true end
    local changed = effects.keys?[subject.key]
    return changed == true
        or changed == 'private' and (subject.root ~= 0 or subject.global ~= nil)
        or subject.global ~= nil and effects.keys?[subject.global] == true
        or effects.numeric == true and type(subject.key) == 'number'
        or effects.nonNil == true and (not nonNilOnly or subject.global ~= nil)
end

---@param build VM.FlowBuild
---@param node? integer
---@return integer?
local function bindingRoot(build, node)
    local ast, graph = build.ast, build.graph
    local root
    for _ = 1, 12 do
        while ast.kind[node] == 'paren' do node = ast.first[node] end
        if ast.kind[node] ~= 'read' or not graph.definitions[node] then break end
        root = graph.definitions[node]
        local source = graph.declaredInitializers[root]
        if type(source) ~= 'number' then break end
        node = source
    end
    return root
end

---@alias VM.FlowOrigins table<integer|string|integer[], true>
---@alias VM.FlowAliasFields table<VM.FlowKey, table<integer, integer[]>|false>
---@alias VM.FlowAliases {
---    cache: table<integer, VM.FlowOrigins|false>,
---    fields?: VM.FlowAliasFields,
---    bindingsOnly?: true,
--- }

---@type fun(build: VM.FlowBuild): VM.FlowAliasFields
local indexAliasFields

---@param fields VM.FlowAliasFields
---@param key VM.FlowKey
---@param root integer
---@return integer[]?
local function fieldOrigins(fields, key, root)
    local byRoot = fields[key]
    if byRoot == false then return nil end
    if not byRoot then
        byRoot = {}
        fields[key] = byRoot
    end
    local list = byRoot[root]
    if not list then
        list = {}
        byRoot[root] = list
    end
    return list
end

---@param build VM.FlowBuild
---@param aliases VM.FlowAliases
---@param node integer
---@param declaration? boolean
---@return VM.FlowOrigins|false
local function origins(build, aliases, node, declaration)
    local cached = aliases.cache[node]
    if cached ~= nil then return cached end
    local ast, graph = build.ast, build.graph
    local budget = 64
    ---@type VM.FlowOrigins
    local result = {}
    ---@param id? integer
    ---@param key? VM.FlowKey
    ---@param binding? boolean
    local function visit(id, key, binding)
        budget = budget - 1
        if budget < 0 or not id then return end
        local kind = ast.kind[id]
        if binding or kind == 'read' then
            local root = binding and id or graph.definitions[id]
            if not root then
                local name = M.globalName(ast, graph, id)
                if name then result[name] = true end
                return
            end
            ---@type integer|integer[]
            local token = root
            if key ~= nil then
                local fields = aliases.fields or indexAliasFields(build)
                aliases.fields = fields
                local values = fieldOrigins(fields, key, root)
                if not values then
                    budget = -1
                    return
                end
                token = values
            end
            if result[token] then return end
            result[token] = true
            if type(token) == 'table' then
                for _, value in ipairs(token) do
                    visit(value)
                    if budget < 0 then return end
                end
            end
            local source = graph.declaredInitializers[root]
            if type(source) == 'number' then visit(source, key) end
            local receiver = graph.receiverAliases[root]
            if receiver then visit(receiver, key, ast.kind[receiver] ~= 'read') end
            if graph.reassignedLocals[root] or graph.capturedWrites[root] then
                for _, target in ipairs(assert(build.proofs).writeSources(graph, root)) do
                    if target ~= root then visit(graph.declaredInitializers[target] or nil, key) end
                    if budget < 0 then return end
                end
            end
        elseif kind == 'paren' then
            visit(ast.first[id], key)
        elseif kind == 'binary' then
            local op, left = ast.data[id], ast.first[id]
            if op == 'or' or op == '??' then visit(left, key) end
            if op == 'or' or op == '??' or op == 'and' then visit(ast.next[left], key) end
        elseif kind == 'field' and key == nil and not aliases.bindingsOnly then
            local owner = ast.first[id]
            local name = ls.vm.getFixedFieldKey(ast, owner)
            if name ~= nil then visit(owner, name) end
        elseif kind == 'table' and key ~= nil then
            local field, index = ast.first[id], 0
            while field and budget >= 0 do
                budget = budget - 1
                local item, value = ast.kind[field], ast.first[field]
                if item == 'table-name' and ast.data[field] == key then
                    visit(value)
                elseif item == 'table-index' and ast.data[value] == key then
                    visit(ast.next[value])
                elseif item == 'table-item' then
                    index = index + 1
                    if index == key then visit(value) end
                end
                field = ast.next[field]
            end
        end
    end
    visit(node, nil, declaration)
    local sources = budget >= 0 and result or false
    aliases.cache[node] = sources
    return sources
end

indexAliasFields = function (build)
    local ast, graph = build.ast, build.graph
    ---@type VM.FlowAliasFields
    local fields = {}
    ---@type VM.FlowAliases
    local owners = { cache = {}, bindingsOnly = true }
    for _, write in ipairs(graph.fieldWrites) do
        local source = write.initializer
        if ast.kind[write.target] ~= 'field' or type(source) ~= 'number' then goto continue end
        local kind = ast.kind[source]
        if kind ~= 'read' and kind ~= 'field' and kind ~= 'paren' and kind ~= 'binary' then goto continue end
        local owner = ast.first[write.target]
        local root = graph.definitions[owner]
        local key = ls.vm.getFixedFieldKey(ast, owner)
        if not root or key == nil or fields[key] == false then goto continue end
        local bindings = origins(build, owners, root, true)
        if not bindings then
            fields[key] = false
            goto continue
        end
        for binding in pairs(bindings) do
            if type(binding) == 'number' then
                local list = fieldOrigins(fields, key, binding)
                if list then list[#list+1] = source end
            end
        end
        ::continue::
    end
    return fields
end

--- 判断动态下标写入是否可能覆盖已收窄的字段。
---@param event VM.FlowEvent
---@param root integer
---@return boolean
function M.affectsDynamicField(event, root)
    if event.isolatedRoot then return event.isolatedRoot == root end
    local build = event.dynamic
    if root == 0 or not build or not build.proofs or not event.write then return true end
    local ast, graph = build.ast, build.graph
    local receiver = ast.first[event.write.target]
    while ast.kind[receiver] == 'paren' do receiver = ast.first[receiver] end
    local owner = receiver
    if ast.kind[receiver] == 'field' then
        owner = ast.first[receiver]
        if ls.vm.getFixedFieldKey(ast, owner) == nil then return true end
    end
    if not graph.definitions[owner] then return true end
    if not event.childRoot and graph.definitions[owner] == root then return true end
    ---@type VM.FlowAliases
    local aliases = build.proofs.aliases or { cache = {} }
    build.proofs.aliases = aliases
    local written = origins(build, aliases, receiver)
    local tracked = origins(build, aliases, root, true)
    if not written or not tracked then return true end
    for source in pairs(written) do
        if tracked[source] then return true end
    end
    return false
end

--- 识别子表写入的父绑定，排除直接或经局部别名指回自身的字段。
---@param build VM.FlowBuild
---@param receiver integer
---@return integer?
function M.childRoot(build, receiver)
    local ast, graph, proofs = build.ast, build.graph, build.proofs
    local parent = ast.first[receiver]
    if not proofs or ast.kind[parent] ~= 'read' then return nil end
    local root = graph.definitions[parent]
    local key = ls.vm.getFixedFieldKey(ast, parent)
    if not root or key == nil then return nil end
    if not proofs.selfLinks then
        local links = {}
        for _, write in ipairs(graph.fieldWrites) do
            local source = write.initializer
            if ast.kind[write.target] ~= 'field' or type(source) ~= 'number' then goto continue end
            local owner = ast.first[write.target]
            local id = bindingRoot(build, owner)
            if id and links[id] ~= true and id == bindingRoot(build, source) then
                local name = ls.vm.getFixedFieldKey(ast, owner)
                if name == nil then
                    links[id] = true
                else
                    local fields = links[id] or {}
                    fields[name] = true
                    links[id] = fields
                end
            end
            ::continue::
        end
        proofs.selfLinks = links
    end
    local aliases = proofs.selfLinks[bindingRoot(build, parent)]
    if aliases == true or aliases?[key] then return nil end
    return root
end

---@param build VM.FlowBuild
---@param read integer
---@param target integer
---@return boolean
local function sameSlot(build, read, target)
    local ast, graph = build.ast, build.graph
    local left, right = ast.first[read], ast.first[target]
    local key, other = ast.next[left], ast.next[right]
    local index = graph.definitions[key]
    if ast.kind[key] ~= 'read' or ast.kind[other] ~= 'read' or not index or index ~= graph.definitions[other]
    or graph.reassignedLocals[index] or graph.capturedWrites[index] then
        return false
    end
    if ast.kind[left] == 'field' and ast.kind[right] == 'field' then
        left, right = ast.first[left], ast.first[right]
        local name = ls.vm.getFixedFieldKey(ast, left)
        if name == nil or name ~= ls.vm.getFixedFieldKey(ast, right) then return false end
    end
    local root = graph.definitions[left]
    return ast.kind[left] == 'read' and ast.kind[right] == 'read' and root ~= nil
       and root == graph.definitions[right] and not graph.reassignedLocals[root] and not graph.capturedWrites[root]
end

--- 标记同一动态下标只在原值为假时才写入的直线分支。
---@param build VM.FlowBuild
---@param condition integer
---@param entry VM.FlowPoint
function M.markFill(build, condition, entry)
    local ast = build.ast
    if ast.kind[condition] == 'binary' and ast.data[condition] == 'and' then
        condition = ast.first[condition]
    end
    if ast.kind[condition] ~= 'unary' or ast.data[condition] ~= 'not' then return end
    local read = ast.first[condition]
    if not read or ast.kind[read] ~= 'field' or ast.kind[ast.next[ast.first[read]]] ~= 'read' then return end
    local point = entry
    while point and ast.kind[point.node] == 'assign' and ast.data[point.node] == 1 do
        local target = ast.first[point.node]
        local value = ast.next[target]
        if ast.kind[target] ~= 'field' or ast.next[value] then return end
        if sameSlot(build, read, target) then
            point.fillsMissing = true
            return
        end
        if point.firstCall or not point.events?[point.firstFieldWrite]?.childRoot then return end
        local following = ast.next[point.node]
        point = point.edges[1]?.target
        if not following or point?.node ~= following then return end
    end
end

---@param build VM.FlowBuild
---@param point VM.FlowPoint
---@param subject VM.FlowValueSubject
---@param checks? VM.FieldProof
---@param limit? integer
---@return integer|false|nil
---@return boolean? crossedCall
---@return VM.FieldProof? checks
local function lastWriteSource(build, point, subject, checks, limit)
    if point.casts?[subject] or type(subject) == 'table' and point.casts?[subject.root] then return false end
    if not point.firstCall and not point.firstFieldWrite and not point.firstWrite then return nil, nil, checks end
    local events = assert(point.events)
    local crossedCall
    for i = limit and limit - 1 or #events, 1, -1 do
        local event = events[i]
        if event.kind == 'call' then
            if type(subject) == 'number' then
                local proof = event.capturedWrites?[subject]
                if proof == false then return false end
                if type(proof) == 'table' then
                    checks = checks or {}
                    local factories = checks.factories or {}
                    if #factories + #proof > 12 then return false end
                    checks.factories = table.move(proof, 1, #proof, #factories + 1, factories)
                end
            elseif build.graph.capturedWrites[subject.root] or event.effects and M.affectsField(event.effects, subject) then
                return false
            end
            crossedCall = true
        elseif type(subject) == 'number' then
            if event.kind == 'write' and event.declaration == subject then
                local target = event.source
                local source = build.graph.declaredInitializers[target]
                if type(source) == 'number' and (build.graph.declaredReturnSlots[target]?.index or 1) == 1 then
                    return source, crossedCall, checks
                end
                return false
            end
        elseif event.kind == 'write' and event.declaration == subject.root then
            return false
        elseif event.kind == 'clear-fields' and not event.write?.effect
        and M.affectsDynamicField(event, subject.root) then
            if not point.fillsMissing then return false end
            checks = checks or {}
            checks.requiresTable = true
        elseif event.kind == 'field-write'
        and (event.key == subject.key or event.key == nil or event.key == subject.global) then
            local write = event.write
            if write?.effect then
                checks = checks or {}
                local effects = checks.effects or {}
                effects[#effects+1] = write
                checks.effects = effects
                goto continue
            elseif event.key == nil then
                goto continue
            end
            local source = write?.initializer
            if  write and type(source) == 'number' and (write.returnIndex or 1) == 1
            and not write.castActions and not write.opaqueTable
            and event.key == subject.key and build.ast.kind[write.target] ~= 'read' then
                local receiver = build.ast.first[write.target]
                if build.graph.definitions[receiver] == subject.root
                or subject.global and M.globalName(build.ast, build.graph, receiver) == subject.global then
                    return source, crossedCall, checks
                end
            end
            return false
        end
        ::continue::
    end
    return nil, crossedCall, checks
end

---@param defaults integer[]
---@param checks? VM.FieldProof
---@return integer[]
local function includeCapturedWrites(defaults, checks)
    local factories = checks?.factories
    if factories then
        table.move(factories, 1, #factories, #defaults + 1, defaults)
    end
    return defaults
end

---@param build VM.FlowBuild
---@param subject VM.FlowValueSubject
---@param predecessors table<VM.FlowPoint, VM.FlowPoint[]>
---@param readers table<VM.FlowPoint, VM.FlowReader>
---@param point VM.FlowPoint
---@param budget integer
---@return integer[], integer
local function readPath(build, subject, predecessors, readers, point, budget)
    local path = { readers[point].call }
    if next(readers) == point and not next(readers, point) then return path, budget end
    while budget > 0 do
        local incoming = predecessors[point]
        if not incoming or #incoming ~= 1 or incoming[1].edges[1]?.clear then break end
        local source, _, checks = lastWriteSource(build, point, subject)
        if source ~= nil or checks then break end
        budget = budget - 1
        local previous = incoming[1]
        local reader = readers[previous]
        if reader and reader.target == point then path[#path+1] = reader.call end
        point = previous
    end
    return path, budget
end

--- 反查所有可达前驱上的补值，同一汇合点只展开一次。
---@param build VM.FlowBuild
---@param point VM.FlowPoint
---@param subject VM.FlowValueSubject
---@param predecessors table<VM.FlowPoint, VM.FlowPoint[]>
---@param entry VM.FlowPoint
---@param guardedPath fun(graph: VM.Graph, from: VM.FlowPoint, target: VM.FlowPoint, subject: VM.FlowValueSubject): boolean, boolean?
---@param order? integer 有调用先于本次读取时，检查当前流点的前缀
---@param readers? table<VM.FlowPoint, VM.FlowReader>
---@param calls? integer[][]
---@return integer? source
---@return integer[]? defaults
---@return VM.FieldWrite[]? effects
---@return true? guardedTruthy
function M.writeSources(build, point, subject, predecessors, entry, guardedPath, order, readers, calls)
    local field = type(subject) == 'table'
    local budget = field and 64 or 12
    ---@type VM.FlowPoint[]?
    local pending
    ---@type table<VM.FlowPoint, true>?
    local expanded
    ---@type integer[]?
    local defaults
    ---@type VM.FieldProof?
    local checks
    local crossedCall
    if order then
        local source
        source, crossedCall, checks = lastWriteSource(build, point, subject, nil, order)
        if source ~= nil then return nil end
    end
    local guarded, alwaysTruthy = false, true
    while point ~= entry and budget > 0 do
        local incoming = predecessors[point]
        if not incoming or #incoming > budget then return nil end
        budget = budget - #incoming
        local nextPoint
        if #incoming > 1 then
            if type(subject) == 'table' and build.graph.capturedWrites[subject.root] then return nil end
            defaults = defaults or {}
            expanded = expanded or {}
            expanded[point] = true
        end
        for _, from in ipairs(incoming) do
            if from.edges[1]?.clear then return nil end
            if #incoming > 1 or checks?.effects then
                local present, truthy = guardedPath(build.graph, from, point, subject)
                if present then
                    guarded = true
                    if not truthy then alwaysTruthy = false end
                    goto continue
                end
            end
            local reader = readers?[from]
            if reader and reader.target == point and calls then
                calls[#calls+1], budget = readPath(build, subject, predecessors, readers, from, budget)
                guarded = true
                goto continue
            end
            local source, called
            source, called, checks = lastWriteSource(build, from, subject, checks)
            if source == false then return nil end
            crossedCall = crossedCall or called
            if source then
                if not defaults then
                    if checks?.requiresTable and build.ast.kind[source] ~= 'table' then return nil end
                    if crossedCall or checks then
                        return nil, includeCapturedWrites({ source }, checks), checks?.effects
                    end
                    return source
                end
                defaults[#defaults+1] = source
            elseif not expanded?[from] then
                if nextPoint then
                    pending = pending or {}
                    pending[#pending+1] = from
                else
                    nextPoint = from
                end
            end
            ::continue::
        end
        local previous = nextPoint
        while not previous and pending and #pending > 0 do
            local candidate = table.remove(pending)
            if not expanded?[candidate] then previous = candidate end
        end
        if not previous then
            if checks?.requiresTable then
                if guarded or not defaults then return nil end
                for _, source in ipairs(defaults) do
                    if build.ast.kind[source] ~= 'table' then return nil end
                end
            end
            if defaults and #defaults > 0 then
                return nil, includeCapturedWrites(defaults, checks), checks?.effects
            end
            if guarded and (checks?.effects or calls and #calls > 0) then
                return nil, {}, checks?.effects, not readers and alwaysTruthy or nil
            end
            return nil
        end
        point = previous
    end
end

return M
