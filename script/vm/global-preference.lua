local valueCache = require 'vm.value-cache'
local classInitializer = require 'vm.class-initializer'
local fieldKeys = require 'vm.field-key'

local M = {}

---@alias VM.GlobalPreference { source: Uri, target: integer, class?: string, initializers?: table<Uri, integer>, tables?: table<Uri, integer> }

local broad, inferred, explicit = 1, 2, 3

---@param ast LuaParser.Ast
---@param node? integer
---@return integer?
local function unwrap(ast, node)
    while ast.kind[node] == 'cat-paren' or ast.kind[node] == 'cat-described' or ast.kind[node] == 'cat-optional' do
        node = ast.first[node]
    end
    return node
end

---@param ast LuaParser.Ast
---@param node integer
---@return boolean
local function isBroad(ast, node)
    return ast.kind[node] == 'cat-name' and (ast.data[node] == 'any' or ast.data[node] == 'unknown')
end

---@param ast LuaParser.Ast
---@param annotation integer
---@return integer
local function signatureRank(ast, annotation)
    local group = ast.annotationGroups[annotation]
    local rank = inferred
    if ast.kind[annotation] == 'cat-function' then
        annotation = ast.first[annotation]
        group = nil
    end
    while annotation and ast.annotationGroups[annotation] == group do
        local kind = ast.kind[annotation]
        if (kind == 'cat-return' or kind == 'cat-returns') and not ast.trailingAnnotations[annotation] then
            local entry = ast.first[annotation]
            while entry do
                local node = ast.first[entry]
                if ast.kind[node] == 'cat-entry-name' then
                    node = ast.next[node]
                end
                node = unwrap(ast, node)
                if node then
                    if not isBroad(ast, node) then return explicit end
                    rank = broad
                end
                entry = ast.next[entry]
            end
        end
        annotation = ast.next[annotation]
    end
    return rank
end

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param target integer
---@param write VM.GlobalWrite
---@param kind? string
---@return integer? rank
---@return string? class
local function declarationRank(ast, graph, target, write, kind)
    local declared = unwrap(ast, graph.declaredTypes[target])
    if declared then
        if ast.kind[declared] == 'cat-function' then
            return signatureRank(ast, declared)
        end
        return isBroad(ast, declared) and broad or explicit
    end
    if graph.classTypes[target] then
        if kind ~= 'table' and not ls.vm.isCall(kind) then return nil end
        if graph.castTargets[target] or (write.returnIndex or 1) ~= 1 then return nil end
        local name = ast.data[graph.classTypes[target]]
        if name and not graph.localTypes?[name] then
            return explicit, name
        end
        return nil
    end
    local initializer = write.initializer
    if type(initializer) == 'number' and ast.kind[initializer] == 'function' then
        local signature = graph.signatures[initializer]
        if signature then return signatureRank(ast, signature) end
    end
    return inferred
end

---@param vm VM
---@param candidates VM.Declarations
---@return VM.GlobalPreference?
local function choose(vm, candidates)
    local hasBuiltin
    for source in pairs(candidates) do
        if vm.resolveTypeRoot?(source)?.kind == 'builtin' then hasBuiltin = true break end
    end
    local best, tied
    local highest, count = 0, 0
    local otherKind, initializers, tables
    for source, nodes in pairs(candidates) do
        local graph = assert(vm:getBindings(source))
        local ast = assert(vm.files[source])
        local seen
        for _, target in ipairs(nodes) do
            local write = graph.globalWrites?[target]
            if write then
                if seen or write.conditional then return nil end
                seen = true
                count = count + 1
                local node = write.initializer
                if type(node) == 'number' then
                    node = fieldKeys.defaultInitializer(ast, graph, target, node)
                    while ast.kind[node] == 'paren' do node = ast.first[node] end
                end
                local kind = ast.kind[node]
                local rank, class = declarationRank(ast, graph, target, write, kind)
                if not rank then return nil end
                local declared = graph.declaredTypes[target]
                if hasBuiltin and kind == 'table' and graph.metaOverloads and declared
                and ast.kind[declared] == 'cat-name' and ast.data[declared] == 'table'
                and vm.resolveTypeRoot?(source)?.kind ~= 'builtin' then
                    rank = inferred
                end
                if rank == inferred
                and (kind ~= 'table' and not ls.vm.isCall(kind) or (write.returnIndex or 1) ~= 1 or graph.castTargets[target]) then
                    otherKind = true
                end
                if rank == inferred and kind == 'table' then
                    tables = tables or {}
                    tables[source] = target
                end
                if (class or rank == inferred) and type(node) == 'number'
                and (node ~= write.initializer or ls.vm.isCall(kind)) then
                    initializers = initializers or {}
                    initializers[source] = node
                end
                if rank > highest then
                    best = { source = source, target = target, class = class }
                    highest, tied = rank, false
                elseif rank == highest then
                    if class and best and best.class == class then
                        local priority = vm.resolveTypeRoot?(source)?.priority or 0
                        local previous = vm.resolveTypeRoot?(best.source)?.priority or 0
                        if priority > previous or priority == previous and source < best.source then
                            best.source, best.target = source, target
                        end
                    else
                        tied = true
                    end
                end
            end
        end
    end
    if count > 1 and not tied and best and not (best.class and otherKind) then
        if best.class then
            best.initializers = initializers
            best.tables = tables
        end
        return best
    end
end

---@async
---@param context VM.Evaluation
---@param preferred VM.GlobalPreference
---@return boolean?
local function compatibleFactories(context, preferred)
    local vm = context.vm
    local class = assert(vm:getBindings(preferred.source)).classTypes[preferred.target]
    for source, node in pairs(preferred.initializers or {}) do
        if not ls.vm.isCall(vm.files[source].kind[node]) then goto continue end
        local recursion = context.recursionCount
        local value, complete = ls.vm.evaluateNode(context, source, node)
        if context.recursionCount ~= recursion then return nil end
        if complete and (type(value) == 'table' and not getmetatable(value) or ls.vm.isBroadTable(ls.vm.asType(value))) then
            goto continue
        end
        local result, ready = classInitializer.factoryValue(vm, preferred.source, class, value, complete)
        if not ready then return nil end
        local expanded, known = ls.vm.expandAliases(result)
        local actual = known and ls.vm.asType(expanded)
        if not actual or not actual.classes or actual.prototype or actual.refinement or actual.fallback then
            return false
        end
        local declared, resolved = ls.vm.evaluateType(vm, preferred.source, class)
        local expected = resolved and ls.vm.asType(declared)
        if not expected or context.recursionCount ~= recursion then return nil end
        if not ls.vm.sameTypeMember(expected, actual)
        and not (ls.vm.classBase(actual, expected) and ls.vm.isSubtype(actual, expected)) then
            return false
        end
        ::continue::
    end
    return true
end

--- 查找导出到共享字段的稳定局部类，不把外部工厂的求值结果当作类声明。
---@param vm VM
---@param source Uri
---@param entry VM.GlobalFieldWrite
---@param initial? integer
---@return integer? class
function M.exportedClass(vm, source, entry, initial)
    local ast = vm.files[source]
    local node = initial or entry.initializer
    if not ast or type(node) ~= 'number' or ast.kind[node] ~= 'read' then return nil end
    local graph = assert(vm:getBindings(source))
    local write = graph.fieldWritesByNode[entry.target]
    if not write or write.conditional or write.scope ~= ast.root then return nil end
    local class, kind = classInitializer.stableLocalClass(ast, graph, node)
    if not class or kind ~= 'table' and not ls.vm.isCall(kind) then return nil end
    if initial then
        local key = entry.path[#entry.path]
        for _, target in ipairs(vm.fileDeclarations[source]?['field-write:' .. tostring(key)] or {}) do
            local previous = graph.globalFieldWritesByNode[target]
            if  previous and previous.finish < entry.finish and previous.name == entry.name
            and ls.vm.fieldPathsEqual(previous.path, entry.path) then
                return nil
            end
        end
    end
    return class
end

--- 仅在跨文件读取且声明有明确优先级时选择类型来源，不裁剪引用索引。
---@async
---@param vm VM
---@param uri? Uri 省略时核对全部声明，不采用当前文件的局部读点顺序
---@param name string
---@return VM.GlobalPreference?
function M.get(vm, uri, name)
    local candidates = vm:getDeclarations('global:' .. name)
    if not candidates or uri and candidates[uri] then return nil end
    local first = next(candidates)
    if not first or not next(candidates, first) then return nil end
    local store = valueCache.current(vm)
    local preferred = store.preferredGlobals[name]
    if preferred == nil then
        preferred = choose(vm, candidates) or false
        if preferred and preferred.initializers then
            local compatible = vm:withEvaluation(compatibleFactories, preferred)
            if compatible == nil then return nil end
            if not compatible then preferred = false end
        end
        store.preferredGlobals[name] = preferred
    end
    return preferred or nil
end

return M
