local builder = require 'scope.meta-builder'
local guide = require 'parser.guide'

---@param scope Scope
---@param name string
---@param source? Uri
---@return string?
local function message(scope, name, source)
    for _, root in ipairs(scope.roots) do
        if root.kind == 'builtin' then
            if source then
                local library = source:match('/([^/]+)%.lua$')
                if not library or source ~= root.uri / (library .. '.lua') then return nil end
                name = library .. '.' .. name
            end
            local versions = builder.unavailable[root.uri]?[name]
            if versions then
                return ~'Standard library member `{}` is unavailable in {}. Supported runtimes include {}.' % {
                    name, scope.config:get(scope.uri, 'Lua.runtime.version'), versions,
                }
            end
            return nil
        end
    end
end

local M = {}

---@class Feature.Diagnostic.BuiltinChecks
---@field tests table<integer, true>
---@field globals table<string, integer[]>

---@async
---@param param Feature.Diagnostic.Param
---@param graph VM.Graph
---@return Feature.Diagnostic.BuiltinChecks
local function collectChecks(param, graph)
    local ast, nodes = param.ast, param.nodes
    local tests, globals = {}, {}
    local checkpoint = ls.await.step(500)

    local function unwrap(node)
        while ast.kind[node] == 'paren' do node = ast.first[node] end
        return node
    end

    local function check(node, positive, negative, compound)
        node = unwrap(node)
        local kind, op = ast.kind[node], ast.data[node]
        if kind == 'unary' and (op == 'not' or op == '!') then
            return check(ast.first[node], negative, positive, compound)
        end
        if compound and kind == 'binary' then
            local left = ast.first[node]
            if op == 'and' or op == '&&' then
                check(ast.next[left], positive, nil, true)
                return check(left, positive, nil, true)
            elseif op == 'or' or op == '||' then
                check(ast.next[left], nil, negative, true)
                return check(left, nil, negative, true)
            end
        end
        if kind == 'binary' and (op == '==' or op == '~=' or op == '!=') then
            local left = ast.first[node]
            local right = ast.next[left]
            if ast.kind[unwrap(left)] == 'nil' then
                left = right
            elseif ast.kind[unwrap(right)] ~= 'nil' then
                return
            end
            if op == '==' then positive = negative end
            node = unwrap(left)
            kind = ast.kind[node]
        end
        if kind ~= 'read' and kind ~= 'field' then return end
        tests[node] = true
        if positive and kind == 'read' and not graph.definitions[node] then
            local name = ast.data[node]
            local regions = globals[name] or {}
            regions[#regions+1] = positive
            globals[name] = regions
        end
    end

    for _, node in ipairs(nodes.binary or {}) do
        checkpoint()
        local op = ast.data[node]
        local left = ast.first[node]
        local right = ast.next[left]
        if op == 'or' or op == '||' then
            check(left, nil, right)
            check(right)
        elseif op == 'and' or op == '&&' then
            check(left, right)
        elseif op == '==' or op == '~=' or op == '!=' then
            check(node)
        end
    end
    for _, node in ipairs(nodes.unary or {}) do
        checkpoint()
        check(node)
    end
    for _, node in ipairs(nodes.branch or {}) do
        checkpoint()
        if ast.data[node] ~= 'else' then
            local condition = ast.first[node]
            local other = ast.next[node]
            check(condition, ast.next[condition], ast.data[other] == 'else' and ast.first[other] or nil, true)
        end
    end
    for _, node in ipairs(nodes['while'] or {}) do
        local condition = ast.first[node]
        check(condition, ast.next[condition], nil, true)
    end
    for _, node in ipairs(nodes['repeat'] or {}) do
        check(ast.next[ast.first[node]], nil, nil, true)
    end
    return { tests = tests, globals = globals }
end

--- 判断标准库读点是否用于兼容回退、存在性检查或受检查保护。
---@async
---@param param Feature.Diagnostic.Param
---@param node integer
---@return boolean
function M.isGuarded(param, node)
    local graph = param.scope.vm:getGraph(param.uri)
    if not graph then return false end
    local ast = param.ast
    if ast.kind[node] ~= 'read' and ls.vm.isGuardedFieldRead(graph, node) then return true end
    local checks = param.builtinChecks or collectChecks(param, graph)
    param.builtinChecks = checks
    if checks.tests[node] then return true end
    if ast.kind[node] ~= 'read' then return false end
    local regions = checks.globals[ast.data[node]]
    if not regions then return false end
    local start, finish = guide.getRange(ast, node)
    for _, region in ipairs(regions) do
        local first, last = guide.getRange(ast, region)
        if first <= start and finish <= last then return true end
    end
    return false
end

--- 解释当前工作区标准库中缺失的全局名。
---@param scope Scope
---@param name string
---@return string?
function M.global(scope, name)
    return message(scope, name)
end

---@param scope Scope
---@param name string
---@return boolean
local function mayBeUnavailable(scope, name)
    local suffix = '.' .. name
    for _, root in ipairs(scope.roots) do
        if root.kind == 'builtin' then
            for key in pairs(builder.unavailable[root.uri] or {}) do
                if key:sub(-#suffix) == suffix then return true end
            end
            return false
        end
    end
    return false
end

--- 只为能追溯到当前内置库的字段补充版本信息。
---@async
---@param param Feature.Diagnostic.Param
---@param receiver integer
---@param name string
---@return string?
function M.field(param, receiver, name)
    local scope, uri = param.scope, param.uri
    if not mayBeUnavailable(scope, name) then return nil end
    local vm = scope.vm
    local graph = vm:getGraph(uri)
    for _ = 1, 8 do
        local definitions = vm:getDefinitions(uri, receiver)
        if not definitions then return nil end
        local source, nodes = next(definitions)
        if not source or not nodes or next(definitions, source) then return nil end
        if source ~= uri then return message(scope, name, source) end
        if #nodes ~= 1 or not graph then return nil end
        local definition = nodes[1]
        local init = graph.declaredInitializers[definition]
        if type(init) ~= 'number' or param.ast.kind[init] ~= 'read' then return nil end
        local reads = graph.valueReads[receiver]
        if reads == false or reads and (#reads ~= 1 or reads[1] ~= definition) then return nil end
        receiver = init
    end
end

return M
