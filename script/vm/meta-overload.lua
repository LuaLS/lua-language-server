local declarations = require 'vm.declarations'

---@class VM.Graph
---@field metaOverloads? table<integer, integer[]>

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param target integer
---@return integer?
local function declaredFunction(ast, graph, target)
    local field = graph.fieldWritesByNode[target]
    local declared = graph.declaredTypes[target] or field?.declaredType
    if declared and ast.kind[declared] ~= 'cat-function' then return nil end
    local fn = graph.globalWrites[target]?.initializer or field?.initializer
    if type(fn) ~= 'number' or ast.kind[fn] ~= 'function' then return nil end
    if ast.kind[graph.signatures[fn]] == 'cat-reference' then return nil end
    return fn
end

---@alias VM.MetaFields { [string|number|boolean]: integer|VM.MetaFields }

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param roots VM.MetaFields
---@param target integer
---@return VM.MetaFields?
---@return string|number|boolean?
local function slot(ast, graph, roots, target)
    if graph.globalWrites[target] then
        return roots, declarations.environmentName(ast, target) or ast.data[target]
    end
    local root, path = declarations.environmentRoot(ast, target)
    if not root or not path then return end
    local key = graph.definitions[root] or graph.environments[root] == true and ast.data[root]
    if not key then return end
    local fields = roots
    for _, part in ipairs(path) do
        local nested = fields[key]
        if type(nested) ~= 'table' then
            nested = {}
            fields[key] = nested
        end
        fields, key = nested, part
    end
    return fields, key
end

--- 在显式元数据文件中按绑定和静态路径收集同名函数，重新赋值会截断先前的声明。
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param groups table<integer, integer[]>
local function index(ast, graph, groups)
    local roots = {}
    local statement = ast.first[ast.root]
    while statement do
        local kind = ast.kind[statement]
        local count = 0
        if kind == 'function-declaration' or kind == 'global-function' then
            count = 1
        elseif kind == 'assign' or kind == 'compound-assign' then
            count = ast.data[statement]
        end
        local target = ast.first[statement]
        if kind == 'compound-assign' then target = ast.next[target] end
        for _ = 1, count do
            if not target then break end
            local fields, key = slot(ast, graph, roots, target)
            if fields and key ~= nil then
                local fn = declaredFunction(ast, graph, target)
                local previous = fields[key]
                if fn then
                    if type(previous) == 'number' then
                        local group = groups[previous] or { previous }
                        group[#group+1] = fn
                        groups[previous], groups[fn] = group, group
                    end
                    fields[key] = fn
                else
                    fields[key] = nil
                end
            end
            target = ast.next[target]
        end
        statement = ast.next[statement]
    end
end

return index
