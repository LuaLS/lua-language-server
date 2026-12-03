local guide = require 'parser.guide'
local blockScope = require 'feature.diagnostic.block-scope'

--- 收集块内显式 `global` 声明。
---@param ast LuaParser.Ast
---@param block integer
---@param declarations table<string, table<integer, { name: string, start: integer }>>
local function collectGlobalDeclarations(ast, block, declarations)
    local statement = ast.first[block]
    while statement do
        local kind = ast.kind[statement]
        local name
        if kind == 'global' then
            name = ast.first[statement]
            if ast.kind[name] == 'prefix-attribute' then
                name = ast.next[name]
            end
            while name do
                if ast.kind[name] ~= 'name' then
                    break
                end
                declarations[block] = declarations[block] or {}
                local list = declarations[block]
                list[#list+1] = {
                    name  = ast.data[name],
                    start = guide.getRange(ast, name),
                }
                name = ast.next[name]
            end
        elseif kind == 'global-function' then
            name = ast.first[statement]
            if name and ast.kind[name] == 'read' then
                declarations[block] = declarations[block] or {}
                local list = declarations[block]
                list[#list+1] = {
                    name  = ast.data[name],
                    start = guide.getRange(ast, name),
                }
            end
        end
        statement = ast.next[statement]
    end
end

--- 判断名字在指定位置之前是否已被显式声明为全局。
---@param blocks Feature.Diagnostic.BlockScope
---@param declarations table<string, table<integer, { name: string, start: integer }>>
---@param block? integer
---@param name string
---@param offset integer
---@return boolean
local function isDeclaredGlobal(blocks, declarations, block, name, offset)
    while block do
        for _, declaration in ipairs(declarations[block] or {}) do
            if declaration.name == name and declaration.start < offset then
                return true
            end
        end
        block = blocks.parent[block]
    end
    return false
end

---@async
---@param param Feature.Diagnostic.Param
---@param callback fun(diag: Feature.Diagnostic)
local function unknownCastVariableProvider(param, callback)
    local ast = param.ast
    local graph = param.scope.vm:getGraph(param.uri)
    local blocks = blockScope.build(ast)
    local declarations = {}
    for _, info in ipairs(blocks.list) do
        collectGlobalDeclarations(ast, info.node, declarations)
    end
    for node, kind in ipairs(ast.kind) do
        if kind == 'cat-cast' then
            local target = ast.first[node]
            if target and ast.kind[target] == 'read' then
                local name = ast.data[target]
                local start, finish = guide.getRange(ast, target)
                if  name ~= '_ENV'
                and not (graph and graph.definitions[target])
                and not isDeclaredGlobal(blocks, declarations,
                        blockScope.ownerOf(blocks, start, finish), name, start) then
                    callback {
                        code    = 'unknown-cast-variable',
                        level   = 0,
                        start   = start,
                        finish  = finish,
                        message = 'Undefined variable `{}`.' % { name },
                    }
                end
            end
        end
    end
end

ls.feature.provider.diagnostic(unknownCastVariableProvider)
