local guide = require 'parser.guide'

---@alias Feature.Diagnostic.Declaration { start: integer, node?: integer, name?: string }

--- 收集每个块直接声明的局部名，含参数与循环变量。
---@async
---@param ast LuaParser.Ast
---@param nodes Feature.Diagnostic.Nodes
---@return table<integer, Feature.Diagnostic.Declaration[]>
local function collectDeclarations(ast, nodes)
    local declarations = {}
    local checkpoint = ls.await.step(500)

    ---@param block? integer
    ---@param name? integer
    local function add(block, name)
        if not block or not name then
            return
        end
        local list = declarations[block]
        if not list then
            list = {}
            declarations[block] = list
        end
        list[#list+1] = {
            start = guide.getRange(ast, name),
            node  = name,
        }
    end

    ---@async
    ---@param block integer
    local function scanBlock(block)
        local statement = ast.first[block]
        while statement do
            checkpoint()
            local kind = ast.kind[statement]
            if kind == 'local' then
                local name = ast.first[statement]
                if ast.kind[name] == 'prefix-attribute' then
                    name = ast.next[name]
                end
                while name and ast.kind[name] == 'name' do
                    checkpoint()
                    add(block, name)
                    name = ast.next[name]
                end
            elseif kind == 'local-function' then
                add(block, ast.first[statement])
            end
            statement = ast.next[statement]
        end
    end

    scanBlock(ast.root)
    for _, node in ipairs(nodes.declarations) do
        local kind = ast.kind[node]
        checkpoint()
        if kind == 'block' or kind == 'do' then
            scanBlock(node)
        elseif kind == 'function' then
            local parameters = ast.first[node]
            local body = parameters and ast.next[parameters]
            local parameter = parameters and ast.first[parameters]
            while parameter do
                checkpoint()
                local name = ast.kind[parameter] == 'param' and parameter or ast.first[parameter]
                add(body, name)
                parameter = ast.next[parameter]
            end
        elseif kind == 'for-numeric' or kind == 'for-in' then
            local child = ast.first[node]
            local body
            local names = {}
            while child do
                checkpoint()
                if ast.kind[child] == 'name' then
                    names[#names+1] = child
                end
                body = child
                child = ast.next[child]
            end
            if ast.kind[body] == 'block' then
                for _, name in ipairs(names) do
                    add(body, name)
                end
            end
        elseif kind == 'function-declaration' then
            local target = ast.first[node]
            local functionNode = target and ast.next[target]
            if  target
            and ast.kind[target] == 'method'
            and ast.kind[functionNode] == 'function' then
                local parameters = ast.first[functionNode]
                local body = parameters and ast.next[parameters]
                local key = ast.next[ast.first[target]]
                if body and key then
                    local list = declarations[body]
                    if not list then
                        list = {}
                        declarations[body] = list
                    end
                    list[#list+1] = {
                        start = guide.getRange(ast, key),
                        name  = 'self',
                    }
                end
            end
        end
    end
    return declarations
end

---@async
---@param param Feature.Diagnostic.Param
---@param callback fun(diag: Feature.Diagnostic)
local function redefinedLocalProvider(param, callback)
    local ast = param.ast
    local checkpoint = ls.await.step(500)
    for _, declarations in pairs(collectDeclarations(ast, param.nodes)) do
        checkpoint()
        table.sort(declarations, function (a, b)
            return a.start < b.start
        end)
        local seen = {}
        for _, declaration in ipairs(declarations) do
            checkpoint()
            local node = declaration.node
            local name = node and ast.data[node] or declaration.name
            if name and name ~= '_' then
                if seen[name] then
                    if node then
                        local start, finish = guide.getRange(ast, node)
                        callback {
                            code    = 'redefined-local',
                            level   = 0,
                            start   = start,
                            finish  = finish,
                            message = ~'Redefined local `{}`.' % { name },
                        }
                    end
                else
                    seen[name] = true
                end
            end
        end
    end
end

ls.feature.provider.diagnostic(redefinedLocalProvider)
