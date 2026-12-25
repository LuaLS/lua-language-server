local classInitializer = require 'vm.class-initializer'

local M = {}

---@alias VM.GlobalPreference { source: Uri, target: integer, class?: string }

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
---@return integer? rank
---@return string? class
local function declarationRank(ast, graph, target, write)
    local declared = unwrap(ast, graph.declaredTypes[target])
    if declared then
        if ast.kind[declared] == 'cat-function' then
            return signatureRank(ast, declared)
        end
        return isBroad(ast, declared) and broad or explicit
    end
    if graph.classTypes[target] then
        local class = classInitializer.globalTableClass(ast, graph, target)
        local name = class and ast.data[class]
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
    local best, tied
    local highest, count = 0, 0
    local otherKind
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
                local rank, class = declarationRank(ast, graph, target, write)
                if not rank then return nil end
                if  rank == inferred
                and ast.kind[write.initializer] ~= 'table'
                and not ls.vm.isCall(ast.kind[write.initializer]) then
                    otherKind = true
                end
                if rank > highest then
                    best = { source = source, target = target, class = class }
                    highest, tied = rank, false
                elseif rank == highest then
                    if class and best and best.class == class then
                        if source < best.source then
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
        return best
    end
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
---@param vm VM
---@param uri Uri
---@param name string
---@return VM.GlobalPreference?
function M.get(vm, uri, name)
    local candidates = vm:getDeclarations('global:' .. name)
    if not candidates or candidates[uri] then return nil end
    local first = next(candidates)
    if not first or not next(candidates, first) then return nil end
    local preferred = vm.preferredGlobals[name]
    if preferred == nil then
        preferred = choose(vm, candidates) or false
        vm.preferredGlobals[name] = preferred
    end
    return preferred or nil
end

return M
