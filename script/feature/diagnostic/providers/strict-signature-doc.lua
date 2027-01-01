local assignment = require 'feature.diagnostic.assignment'
local signatureDoc = require 'feature.diagnostic.signature-doc'
local exports = require 'metaprogram.exports'

---@class Feature.Diagnostic.SignatureTarget
---@field isPublic boolean
---@field target integer
---@field declaration? integer
---@field exports? integer[]

---@class Feature.Diagnostic.Param
---@field signatureTargets? table<integer, Feature.Diagnostic.SignatureTarget>

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param target integer
---@return boolean
local function isGlobal(ast, graph, target)
    while ast.kind[target] == 'field' or ast.kind[target] == 'method' or ast.kind[target] == 'index' do
        target = ast.first[target]
    end
    return ls.vm.sharedGlobalName(graph, ast, target) ~= nil
end

---@async
---@param param Feature.Diagnostic.Param
---@param graph VM.Graph
---@return table<integer, Feature.Diagnostic.SignatureTarget>
local function collect(param, graph)
    if param.signatureTargets then return param.signatureTargets end
    local ast = param.ast
    local checkpoint = ls.await.step(500)
    local exported = exports.publicFunctions(param, graph)
    ---@type table<integer, Feature.Diagnostic.SignatureTarget>
    local targets = {}
    ---@param fn? integer
    ---@param name? integer
    ---@param declaration? integer
    ---@param globalField? boolean
    local function add(fn, name, declaration, globalField)
        if not fn or ast.kind[fn] ~= 'function' or not name then return end
        local kind = ast.kind[name]
        local global = globalField or isGlobal(ast, graph, name)
        local target = name
        if kind == 'field' or kind == 'method' or kind == 'index' then
            local receiver = ast.first[name]
            if not receiver or type(ls.vm.getFixedFieldKey(ast, receiver)) ~= 'string' then return end
            target = ast.next[receiver]
            if not target then return end
        elseif global and declaration and ast.kind[name] == 'read' and ast.kind[declaration] ~= 'assign' then
            target = declaration
        end
        targets[fn] = {
            target = target,
            declaration = declaration,
            isPublic = exported[fn] ~= nil or global and exports.visibility(param, declaration or fn) == 'public',
            exports = exported[fn],
        }
    end
    for _, kind in ipairs { 'local-function', 'function-declaration', 'global-function' } do
        for _, statement in ipairs(param.nodes[kind] or {}) do
            checkpoint()
            local name = ast.first[statement]
            if name then add(ast.next[name], name, statement) end
        end
    end
    local globalTables = {}
    for _, statement in ipairs(param.nodes.assignments) do
        checkpoint()
        local names, values = assignment.split(ast, statement)
        for i, value in ipairs(values) do
            local name = names[i]
            if name and ast.kind[value] == 'table' and isGlobal(ast, graph, name) then
                globalTables[value] = true
            else
                add(value, name, statement)
            end
        end
    end
    for _, tbl in ipairs(param.nodes.table or {}) do
        local field = ast.first[tbl]
        while field do
            checkpoint()
            local key = ast.first[field]
            if ast.kind[field] == 'table-name' then
                add(key, field, field, globalTables[tbl])
            elseif ast.kind[field] == 'table-index' and ast.kind[key] == 'string' then
                add(ast.next[key], key, field, globalTables[tbl])
            end
            field = ast.next[field]
        end
    end
    for _, statement in ipairs(graph.returnFlows[ast.root]?.returns or {}) do
        local fn = ast.first[statement]
        if fn and ast.kind[fn] == 'function' and exported[fn] then
            targets[fn] = { isPublic = true, target = fn, declaration = statement, exports = exported[fn] }
        end
    end
    for fn, sites in pairs(exported) do
        targets[fn] = targets[fn] or { isPublic = true, target = fn, exports = sites }
    end
    param.signatureTargets = targets
    return targets
end

---@param code string
---@param public boolean
local function register(code, public)
    ---@async
    ---@param param Feature.Diagnostic.Param
    ---@param callback fun(diag: Feature.Diagnostic)
    local function check(param, callback)
        local graph = param.scope.vm:getGraph(param.uri)
        if not graph then return end
        local targets = collect(param, graph)
        local checkpoint = ls.await.step(500)
        for _, node in ipairs(param.nodes['function'] or {}) do
            checkpoint()
            local entry = targets[node]
            if entry and entry.isPublic == public then
                signatureDoc.check(param, callback, graph, node, code, entry)
            end
        end
    end
    ls.feature.provider.diagnostic(check, code)
end

register('cats-missing-public-signature', true)
register('cats-missing-internal-signature', false)
