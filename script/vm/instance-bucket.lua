---@class VM.Graph
---@field instanceBuckets? table<integer, VM.FieldWrite[]|false>

local fieldKey = require 'vm.field-key'
local append = require 'vm.flow-append'
local guide = require 'parser.guide'

local M = {}

--- 取按动态键读取实例子表并以空表兜底的左值。
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param expression integer
---@return integer?
function M.fallback(ast, graph, expression)
    if ast.kind[expression] ~= 'binary' or ast.data[expression] ~= 'or' then return nil end
    local left = ast.first[expression]
    local right = ast.next[left]
    local base = ast.first[left]
    if ast.kind[left] ~= 'field' or ast.kind[right] ~= 'table' or ast.first[right]
    or ast.kind[base] ~= 'field' or not graph.implicitMethodReads[ast.first[base]] then return nil end
    return left
end

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param left integer
---@param right integer
---@return boolean
local function sameBucket(ast, graph, left, right)
    local base = ast.first[left]
    local original = ast.first[right]
    if not base or not original or not fieldKey.samePath(ast, graph, base, original) then return false end
    local key, source = ast.next[base], ast.next[original]
    if not key or not source or not fieldKey.samePath(ast, graph, key, source) then return false end
    local root = ls.vm.fieldPathRoot(ast, key)
    local binding = root and graph.definitions[root]
    if not binding or graph.reassignedLocals[binding] or graph.capturedWrites[binding]
    or graph.castTargets[binding] then return false end
    if key ~= root and graph.fieldReadWrites[key] then
        local start = guide.getRange(ast, source)
        local finish = guide.getRange(ast, key)
        local named = type(ls.vm.getFixedFieldKey(ast, ast.first[key])) == 'string'
        for _, entry in ipairs(graph.fieldReadWrites[key]) do
            local write = entry.write
            if write.target ~= right and write.finish > start and write.finish < finish then
                local receiver = ast.first[write.target]
                if not named or not receiver or not append.isAppendIndex(ast, receiver, graph) then return false end
            end
        end
    end
    return true
end

---@param graph VM.Graph
---@param target integer
---@param write VM.FieldWrite
---@param valid boolean
local function record(graph, target, write, valid)
    local buckets = graph.instanceBuckets or {}
    graph.instanceBuckets = buckets
    local list = buckets[target]
    if list == false then return end
    if not valid then
        buckets[target] = false
    else
        list = list or {}
        list[#list+1] = write
        buckets[target] = list
    end
end

--- 记录从同一实例字段按相同动态键取得的列表追加。
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param owner integer
---@param receiver integer
---@param write VM.FieldWrite
function M.index(ast, graph, owner, receiver, write)
    local key = ast.next[ast.first[owner]]
    if ast.kind[key] ~= 'read' and ast.kind[key] ~= 'field' then return end
    local binding = graph.definitions[receiver]
    if owner ~= receiver and binding and ast.kind[graph.declaredInitializers[binding]] == 'binary' then
        record(graph, binding, write, append.isAppendIndex(ast, receiver, graph))
        return
    end
    local sources = graph.fieldReadWrites[owner]
    if not sources then return end
    for _, entry in ipairs(sources) do
        local init = entry.write
        local value = init.initializer
        if init.scope ~= write.scope or init.declaredType or init.effect
        or type(value) ~= 'number' or ast.kind[value] ~= 'table' or ast.first[value]
        or init.finish > guide.getRange(ast, owner)
        or not sameBucket(ast, graph, owner, init.target) then goto continue end
        local target = append.appendTarget(ast, receiver)
        local valid = target and (owner == receiver and sameBucket(ast, graph, target, owner)
                   or fieldKey.samePath(ast, graph, target, receiver))
        record(graph, init.target, write, valid or false)
        ::continue::
    end
end

--- 取原地追加或经稳定别名写回同一键的元素来源。
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param write VM.FieldWrite
---@return VM.FieldWrite[]?
function M.additions(ast, graph, write)
    local buckets = graph.instanceBuckets
    if not buckets then return nil end
    local value = write.initializer
    if type(value) ~= 'number' or write.declaredType then return nil end
    if ast.kind[value] == 'table' then return buckets[write.target] or nil end
    if ast.kind[value] ~= 'read' then return nil end
    local binding = graph.definitions[value]
    local entries = buckets[binding]
    if not entries or graph.localOwners[binding] ~= write.scope or graph.assumedReads?[value] then return nil end
    local source = graph.declaredInitializers[binding]
    local left = source and M.fallback(ast, graph, source)
    if left and sameBucket(ast, graph, write.target, left) then return entries end
    return nil
end

return M
