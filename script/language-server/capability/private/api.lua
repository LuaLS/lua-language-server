local identifier = require 'feature.identifier'

local function valid(name)
    return type(name) == 'string' and identifier.valid(name, 'Lua 5.4')
end

local function typeName(name)
    if type(name) == 'string' and name ~= '' and not name:find('[\r\n]') then
        return name
    end
    return 'any'
end

local function describe(lines, item)
    if type(item.comment) == 'string' and item.comment ~= '' then
        for line in item.comment:gmatch('[^\r\n]+') do
            lines[#lines+1] = '--- ' .. line
        end
    end
    if type(item.location) == 'string' and not item.location:find('[\r\n]') and item.location ~= '' then
        lines[#lines+1] = '---@source ' .. item.location:gsub('#', ':')
    end
end

local function addMethod(lines, owner, method)
    if type(method) ~= 'table' or not valid(method.name) or type(method.params or {}) ~= 'table' then
        return
    end
    local names, annotations = {}, {}
    for _, param in ipairs(method.params or {}) do
        if type(param) ~= 'table' or not valid(param.name) then
            return
        end
        names[#names+1] = param.name
        annotations[#annotations+1] = '---@param {} {}' % { param.name, typeName(param.typeName) }
    end
    describe(lines, method)
    for _, annotation in ipairs(annotations) do
        lines[#lines+1] = annotation
    end
    if method.returnTypeName and method.returnTypeName ~= '' and method.returnTypeName ~= 'Void' then
        lines[#lines+1] = '---@return ' .. typeName(method.returnTypeName)
    end
    lines[#lines+1] = 'function {}{}{}({}) end' % { owner, method.isStatic and '.' or ':', method.name, table.concat(names, ', ') }
end

local function build(api)
    if type(api) ~= 'table' or not valid(api.root) or type(api.classes) ~= 'table' then
        return nil
    end
    local lines = { '---@meta', '---@class ' .. api.root, api.root .. ' = {}' }
    local spaces = {}
    for _, item in ipairs(api.classes) do
        if type(item) ~= 'table' or not valid(item.name) or type(item.namespace or '') ~= 'string'
        or type(item.fields or {}) ~= 'table' or type(item.methods or {}) ~= 'table' then
            return nil
        end
        local prefix = ''
        for part in (item.namespace or ''):gmatch('[^.]+') do
            if not valid(part) then
                return nil
            end
            prefix = prefix .. part .. '.'
            if not spaces[prefix] then
                lines[#lines+1] = api.root .. '.' .. prefix:sub(1, -2) .. ' = {}'
                spaces[prefix] = true
            end
        end
        local class = prefix .. item.name
        local owner = api.root .. '.' .. class
        describe(lines, item)
        local base = item.baseClass and item.baseClass ~= '' and ': ' .. typeName(item.baseClass) or ''
        lines[#lines+1] = '---@class ' .. class .. base
        for _, field in ipairs(item.fields or {}) do
            if type(field) == 'table' and valid(field.name) then
                describe(lines, field)
                lines[#lines+1] = '---@field {} {}' % { field.name, typeName(field.typeName) }
            end
        end
        lines[#lines+1] = owner .. ' = {}'
        for _, method in ipairs(item.methods or {}) do
            addMethod(lines, owner, method)
        end
    end
    return table.concat(lines, '\n')
end

local nextId = ls.util.counter()
local reports = ls.util.weakKTable()

ls.capability.register('$/api/report', function (server, params, task) ---@async
    local scope = server.scopes[1]
    local source = build(params)
    if not scope or not source or type(params.name or '') ~= 'string' then
        task:reject { code = ls.spec.ErrorCodes.InvalidParams, message = 'Invalid API report or missing workspace.' }
        return
    end
    local names = reports[scope] or {}
    reports[scope] = names
    local key = params.name or 'default'
    local uri = names[key] or 'luals-api:///report/{}.lua' % { nextId() }
    names[key] = uri
    scope.apiDocuments[uri] = true
    ls.file.setServerText(uri, source)
    if scope:awaitSnapshot(uri) then
        scope.diagnostic?:refreshAfter(0.35)
        task:resolve(true)
    end
end)
