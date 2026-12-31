local guide = require 'parser.guide'
local editor = require 'metaprogram.editor'
local targets = require 'feature.write-targets'
local symbols = require 'feature.semantic.symbols'
local annotations = require 'feature.semantic.annotations'
local syntax = require 'feature.semantic.syntax'

local M = {}

M.legend = {
    'variable', 'parameter', 'property', 'function', 'method', 'class', 'type', 'keyword',
    'typeParameter', 'operator', 'number', 'namespace', 'struct', 'event', 'comment', 'string',
}
M.modifiers = require 'feature.semantic.modifiers'.names

---@type table<string, integer>
local types = {}
for i, name in ipairs(M.legend) do types[name] = i - 1 end

---@class Feature.Semantic.Token
---@field start integer
---@field finish integer
---@field token integer
---@field mods integer

---@alias Feature.Semantic.Add fun(start: integer, finish: integer, kind: string, mods?: integer)
---@alias Feature.Semantic.Pages<T> table<integer, T[]>

---@class Feature.Semantic.Index
---@field parents table<integer, integer>
---@field variables Feature.Semantic.Pages<integer>
---@field annotations? Feature.Semantic.Pages<Feature.Semantic.Token>
---@field syntax? Feature.Semantic.Pages<Feature.Semantic.Token>

---@type table<LuaParser.Ast, Feature.Semantic.Index>
local indexes = ls.util.weakKTable()
local pageSize = 2048
local identifiers = ls.util.arrayToHash { 'name', 'read', 'param', 'field-name', 'table-name' }

---@generic T
---@param pages Feature.Semantic.Pages<T>
---@param start integer
---@param value T
local function insert(pages, start, value)
    local key = start // pageSize
    local page = pages[key]
    if not page then
        page = {}
        pages[key] = page
    end
    page[#page+1] = value
end

---@async
---@param ast LuaParser.Ast
---@return Feature.Semantic.Index
local function index(ast)
    local cached = indexes[ast]
    if cached then return cached end
    local step = ls.await.step(500)
    local parents, variables = {}, {}
    for node, kind in ipairs(ast.kind) do
        step()
        if identifiers[kind] then
            insert(variables, guide.getRange(ast, node), node)
        end
        local child = ast.first[node]
        while child do
            parents[child] = node
            child = ast.next[child]
        end
    end
    local data = { parents = parents, variables = variables }
    indexes[ast] = data
    return data
end

---@param pages Feature.Semantic.Pages<Feature.Semantic.Token>
---@return Feature.Semantic.Add
local function writer(pages)
    return function (start, finish, kind, mods)
        if finish > start then
            insert(pages, start, {
                start = start, finish = finish, token = types[kind], mods = mods or 0,
            })
        end
    end
end

---@class Feature.Semantic.Request
---@field scope Scope
---@field uri Uri
---@field first integer
---@field last integer
---@field variable boolean
---@field annotation boolean
---@field keyword boolean
---@field tokens Feature.Semantic.Token[]

---@async
---@param request Feature.Semantic.Request
---@param vm VM
---@param ast LuaParser.Ast
---@param text string
---@param base integer
---@param aliasLocals? Meta.AliasLocals
local function collect(request, vm, ast, text, base, aliasLocals)
    local uri = request.uri
    local data = index(ast)
    local first = math.max(0, request.first - base)
    local last = math.min(#text, request.last - base)
    local tokens = request.tokens
    local beginPage = first // pageSize
    local endPage = last // pageSize
    local step = ls.await.step(100)
    ---@param pages Feature.Semantic.Pages<Feature.Semantic.Token>
    local function include(pages)
        for page = beginPage, endPage do
            for _, token in ipairs(pages[page] or {}) do
                if token.start >= first and token.finish <= last then
                    if base == 0 then
                        tokens[#tokens+1] = token
                    else
                        tokens[#tokens+1] = {
                            start = base + token.start, finish = base + token.finish, token = token.token, mods = token.mods,
                        }
                    end
                end
            end
        end
    end
    if request.annotation then
        if not data.annotations then
            local pages = {}
            annotations(ast, text, data.parents, writer(pages))
            data.annotations = pages
        end
        include(data.annotations)
    end
    if request.keyword then
        if not data.syntax then
            local pages = {}
            syntax(ast, text, data.parents, writer(pages))
            data.syntax = pages
        end
        include(data.syntax)
    end
    if not request.variable or vm.files[uri] ~= ast then return end
    local graph = vm:getBindings(uri)
    if not graph then return end
    ---@type Feature.Semantic.State
    local state = {
        vm = vm, scope = request.scope, uri = uri, ast = ast, graph = graph, parents = data.parents,
        writes = targets.getAsync(ast, step), libraries = {}, aliasLocals = aliasLocals,
    }
    for page = beginPage, endPage do
        for _, node in ipairs(data.variables[page] or {}) do
            if ast.unpackings and ast.kind[node] == 'field-name'
            and ast.kind[ast.first[data.parents[node]]] == 'unpack-source' then goto continue end
            local start, finish = guide.getRange(ast, node)
            if ast.kind[node] == 'table-name' then
                finish = start + #ast.data[node]
            end
            if start >= first and finish > start and finish <= last then
                step()
                if vm.files[uri] ~= ast then return end
                local kind, mods = symbols(state, node)
                tokens[#tokens+1] = {
                    start = base + start, finish = base + finish, token = types[kind], mods = mods,
                }
            end
            ::continue::
        end
    end
end

--- 按请求范围查询符号的实际类型，返回按绝对字节位置排列的语义标记。
---@async
---@param scope Scope
---@param uri Uri
---@param ast LuaParser.Ast
---@param text string
---@param first integer
---@param last integer
---@return Feature.Semantic.Token[]
function M.tokens(scope, uri, ast, text, first, last)
    local enabled, configUri = ls.feature.helper.enabled(scope, uri, 'Lua.semantic.enable')
    if not enabled or first >= last then return {} end
    local config = scope.config
    ---@type Feature.Semantic.Request
    local request = {
        scope = scope, uri = uri, first = first, last = last, tokens = {},
        variable = config:get(configUri, 'Lua.semantic.variable'),
        annotation = config:get(configUri, 'Lua.semantic.annotation'),
        keyword = config:get(configUri, 'Lua.semantic.keyword'),
    }
    if not (request.variable or request.annotation or request.keyword) then return {} end
    local vm = scope.vm
    collect(request, vm, ast, text, 0)
    if vm.files[uri] ~= ast then return {} end
    editor.eachContext(vm, uri, first, last, function (inner, base, body, aliasLocals) ---@async
        local snapshot = inner.files[uri]
        if snapshot then collect(request, inner, snapshot, body or text, base, aliasLocals) end
    end)
    if vm.files[uri] ~= ast then return {} end
    table.sort(request.tokens, function (a, b)
        if a.start == b.start then return a.finish < b.finish end
        return a.start < b.start
    end)
    return request.tokens
end

return M
