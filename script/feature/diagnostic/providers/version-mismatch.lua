local guide = require 'parser.guide'
local writeTargets = require 'feature.write-targets'

---@alias Feature.VersionRule { library: string, operator: string, version: string }
---@alias Feature.VersionIndex { locals: table<integer, Feature.VersionRule>, globals: table<integer, Feature.VersionRule>, fields: table<integer, Feature.VersionRule> }
---@type table<LuaParser.Ast, Feature.VersionIndex>
local cache = setmetatable({}, { __mode = 'k' })

---@param version string
---@return boolean
local function valid(version)
    return version:find('^%d[.%d]*$') ~= nil
       and not version:find('..', 1, true)
       and version:sub(-1) ~= '.'
end

---@param current string
---@param rule Feature.VersionRule
---@return boolean
local function matches(current, rule)
    if not valid(current) then return true end
    local left = current:gmatch('%d+')
    local right = rule.version:gmatch('%d+')
    local order = 0
    while true do
        local a, b = left(), right()
        if not a and not b then break end
        local x, y = tonumber(a) or 0, tonumber(b) or 0
        if x ~= y then
            order = x < y and -1 or 1
            break
        end
    end
    local op = rule.operator
    if op == '>=' then return order >= 0 end
    if op == '<=' then return order <= 0 end
    if op == '>' then return order > 0 end
    if op == '<' then return order < 0 end
    return order == 0
end

local operators = { [''] = true, ['='] = true, ['=='] = true, ['<'] = true, ['>'] = true, ['<='] = true, ['>='] = true }

---@param ast LuaParser.Ast
---@param node integer
---@return Feature.VersionRule?
local function parseRule(ast, node)
    local payload = ast.data[ast.first[node]]
    if type(payload) ~= 'string' then return nil end
    local name, op, version = payload:match('^%s*([%w_%.%-]+)%s+([<>=]*)%s*([%d%.]+)%s*$')
    if name and operators[op] and valid(version) then
        return { library = name, operator = op, version = version }
    end
end

---@param ast LuaParser.Ast
---@param index Feature.VersionIndex
---@param node integer
---@param rule Feature.VersionRule
local function record(ast, index, node, rule)
    local group = ast.annotationGroups[node]
    local target = ast.next[node]
    while target and ast.kind[target]:sub(1, 4) == 'cat-' do
        if ast.annotationGroups[target] ~= group then return end
        if ast.kind[target] == 'cat-field' then
            local entry = ast.first[target]
            if ast.kind[entry] == 'cat-visibility' then entry = ast.next[entry] end
            local field = ast.first[entry]
            if field and type(ast.data[field]) == 'string' then index.fields[field] = rule end
            return
        end
        target = ast.next[target]
    end
    if not target then return end
    local kind = ast.kind[target]
    local name = ast.first[target]
    if not name then return end
    if kind == 'local-function' or kind == 'local' then
        index.locals[name] = rule
    elseif kind == 'global' or kind == 'function-declaration' or kind == 'global-function' or kind == 'assign' then
        if ast.kind[name] == 'read' or ast.kind[name] == 'name' then
            index.globals[name] = rule
        elseif ast.kind[name] == 'field' or ast.kind[name] == 'method' or ast.kind[name] == 'index' then
            local key = ast.next[ast.first[name]]
            if key and (ast.kind[key] == 'field-name' or ast.kind[key] == 'string') then
                index.fields[key] = rule
            end
        end
    end
end

---@async
---@param ast LuaParser.Ast
---@param nodes integer[]
---@param checkpoint async fun()
---@return Feature.VersionIndex
local function declarations(ast, nodes, checkpoint)
    local known = cache[ast]
    if known then return known end
    local index = { locals = {}, globals = {}, fields = {} }
    for _, node in ipairs(nodes) do
        checkpoint()
        local rule = parseRule(ast, node)
        if rule then record(ast, index, node, rule) end
    end
    cache[ast] = index
    return index
end

---@async
---@param param Feature.Diagnostic.Param
---@param callback fun(diag: Feature.Diagnostic)
local function check(param, callback)
    local versions = param.scope.config:get(param.uri, 'Lua.runtime.libraryVersions')
    if not versions or not next(versions) then return end
    local vm, ast, uri = param.scope.vm, param.ast, param.uri
    local tagged = vm:getDeclarations('version:declaration')
    if not tagged then return end
    local graph = vm:getGraph(uri)
    if not graph then return end
    local checkpoint = ls.await.step(500)
    local fields, globals, indexes = {}, {}, {}
    local sources = {}
    for source, nodes in pairs(tagged) do
        sources[source] = { ast = vm.files[source], nodes = nodes }
    end
    local locals = {}
    for source, entry in pairs(sources) do
        checkpoint()
        local snapshot = entry.ast
        local index = declarations(snapshot, entry.nodes, checkpoint)
        if source == uri then locals = index.locals end
        indexes[source] = index
        for node in pairs(index.globals) do
            globals[snapshot.data[node]] = true
        end
        for key in pairs(index.fields) do
            fields[snapshot.data[key]] = true
        end
    end

    local targets = writeTargets.getAsync(ast, checkpoint)
    local function report(node, rule)
        if not rule then return end
        local value = versions[rule.library]
        if type(value) ~= 'string' or matches(value, rule) then return end
        local start, finish = guide.getRange(ast, node)
        callback {
            code = 'version-mismatch',
            level = 0,
            start = start,
            finish = finish,
            message = ~'Requires {} {}, but this workspace uses {}.' % {
                rule.library, rule.operator .. rule.version, value,
            },
        }
    end
    ---@async
    local function resolvedRule(node, kind)
        local definitions = vm:getDefinitions(uri, node)
        if not definitions then return nil end
        local source, nodes = next(definitions)
        if not source or not nodes or next(definitions, source) or #nodes ~= 1 then return nil end
        return indexes[source]?[kind]?[nodes[1]]
    end
    for _, node in ipairs(param.nodes.read or {}) do
        checkpoint()
        if not targets.assignments[node] and not targets.functions[node] then
            local declaration = graph.definitions[node]
            if declaration then
                report(node, locals[declaration])
            elseif globals[ast.data[node]] then
                report(node, resolvedRule(node, 'globals'))
            end
        end
    end
    if not next(fields) then return end
    for _, kind in ipairs { 'field', 'method', 'safe-field', 'safe-method', 'index', 'safe-index' } do
        for _, node in ipairs(param.nodes[kind] or {}) do
            checkpoint()
            local key = ast.next[ast.first[node]]
            if  key and (ast.kind[key] == 'field-name' or ast.kind[key] == 'string')
            and fields[ast.data[key]]
            and not targets.assignments[node] and not targets.functions[node] then
                report(key, resolvedRule(node, 'fields'))
            end
        end
    end
end

ls.feature.provider.diagnostic(check, 'version-mismatch')
