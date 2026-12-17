local guide = require 'parser.guide'
local textUtil = require 'feature.diagnostic.text'
local annotations = require 'feature.diagnostic.annotation-scope'
local mergeVisibility = require 'parser.visibility'
local M = {}

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param id integer
---@return integer?
local function binding(ast, graph, id)
    local seen = {}
    while id and not seen[id] do
        seen[id] = true
        local kind = ast.kind[id]
        if kind == 'paren' then
            id = ast.first[id]
        elseif kind == 'read' then
            local value = graph.initializers[id]
            if type(value) ~= 'number' then
                return nil
            end
            id = value
        else
            return id
        end
    end
    return nil
end

---@param param Feature.Diagnostic.Param
---@return fun(id: integer): integer
local function rowLookup(param)
    return function (id)
        local start = guide.getRange(param.ast, id)
        return textUtil.rowOf(param, start)
    end
end

--- 为诊断提供模块首返回值、本文件绑定、字段来源和文档查询。
---@param env table
---@param param Feature.Diagnostic.Param
---@param node Meta.WrapNode
---@param range Meta.WrapRange
function M.install(env, param, node, range)
    local ast, uri = param.ast, param.uri
    local row = rowLookup(param)
    ---@type table<integer, string?>
    local comments = {}
    local indexed = false
    local function documentation(id)
        if not indexed then
            indexed = true
            for _, comment in ipairs(ast.comments) do
                local start, finish = guide.getRange(ast, comment)
                local raw = param.text:sub(start + 1, finish)
                local body = raw:match('^%-%-%-[ \t]*(.*)')
                if body then
                    comments[row(comment)] = body
                end
            end
        end
        local line = row(id) - 1
        while comments[line] do
            local body = comments[line]
            if body:find('%S') and not body:match('^@') then
                return true
            end
            local name = body:match('^@([%w%-]+)')
            if name == 'param' or name == 'return' or name == 'type' or name == 'overload' then
                return true
            end
            line = line - 1
        end
        return false
    end

    local function visibility(id)
        local scope = annotations.get(param)
        local group = annotations.groupAbove(scope, row(id))
        local access
        for _, annotation in ipairs(scope.groups[group] or {}) do
            access = mergeVisibility(access, ast.kind[annotation]:sub(5))
        end
        return access or 'public'
    end

    env.moduleReturns = function ()
        local current = param.scope.vm:getGraph(uri)
        if not current then return function () return nil end end
        ---@type VM.Graph
        local graph = current
        local returns = graph.returnFlows[ast.root]?.returns or {}
        local index = 0
        local function source(id)
            local result = node(uri, id)
            result.kind = ast.kind[id]
            result.hasDoc = function ()
                return documentation(id)
            end
            result.visibility = function ()
                return visibility(id)
            end
            result.binding = function ()
                local target = binding(ast, graph, id)
                if not target then return nil end
                local item = source(target)
                local declaration = graph.definitions[id]
                if declaration and ast.next[declaration] == target then
                    item.declaration = node(uri, declaration)
                end
                item.moduleLevel = graph.functionParents[target] == ast.root
                return item
            end
            return result
        end

        local function fields(id, point)
            local list = {}
            local function put(key, value, target, keyStart, keyFinish)
                if type(key) ~= 'string' then return end
                if type(value) ~= 'number' then
                    list[key] = nil
                    return
                end
                local field = source(value)
                field.name = key
                field.origin = source(target)
                field.key = range(uri, keyStart, keyFinish)
                list[key] = field
            end
            local field = ast.first[id]
            while field do
                local child = ast.first[field]
                if ast.kind[field] == 'table-name' then
                    local start = guide.getRange(ast, field)
                    local name = ast.data[field]
                    put(name, child, field, start, start + #name)
                elseif ast.kind[field] == 'table-index' and ast.kind[child] == 'string' then
                    put(ast.data[child], ast.next[child], field, guide.getRange(ast, child))
                end
                field = ast.next[field]
            end
            local start = guide.getRange(ast, point)
            for _, write in ipairs(graph.fieldWrites or {}) do
                local target = write.target
                local receiver = ast.first[target]
                if write.scope == ast.root and write.finish <= start and receiver
                and binding(ast, graph, receiver) == id then
                    local key = ls.vm.getFixedFieldKey(ast, receiver)
                    local name = ast.next[receiver]
                    if name and key then
                        put(key, not write.conditional and write.initializer, target, guide.getRange(ast, name))
                    end
                end
            end
            local cursor
            return function ()
                local value
                cursor, value = next(list, cursor)
                return value
            end
        end

        return function ()
            while index < #returns do
                index = index + 1
                local id = ast.first[returns[index]]
                if id then
                    local result = source(id)
                    result.fields = function ()
                        local value = binding(ast, graph, id)
                        if value and ast.kind[value] == 'table' then
                            return fields(value, id)
                        end
                        return function () return nil end
                    end
                    return result
                end
            end
            return nil
        end
    end
end

return M
