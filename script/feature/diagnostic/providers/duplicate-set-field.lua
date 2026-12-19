local guide = require 'parser.guide'

local boundaries = {
    ['if'] = true, ['while'] = true, ['repeat'] = true,
    ['for-in'] = true, ['for-numeric'] = true,
    ['goto'] = true, ['label'] = true, ['break'] = true, ['continue'] = true,
    ['return'] = true,
}

---@async
---@param param Feature.Diagnostic.Param
---@param callback fun(diag: Feature.Diagnostic)
local function duplicateSetField(param, callback)
    local ast, uri = param.ast, param.uri
    if param.scope:findRoot(uri)?.kind == 'builtin' then
        return
    end
    local graph = assert(param.scope.vm:getBindings(uri))
    local checkpoint = ls.await.step(300)
    local statement = ast.first[ast.root]
    while statement do
        checkpoint()
        if ast.kind[statement] == 'cat-meta' then
            return
        end
        statement = ast.next[statement]
    end

    local function report(target, other)
        local start, finish = guide.getRange(ast, target)
        callback {
            code = 'duplicate-set-field',
            level = 0,
            start = start,
            linkedStart = guide.getRange(ast, other),
            finish = finish,
            message = ~'Method redefined before its previous definition was read.',
        }
    end

    ---@param node integer
    ---@return integer|string?
    local function identity(node)
        if graph.implicitMethodReads[node] then
            return graph.readOwners[node]
        end
        if ast.kind[node] == 'read' then
            return graph.definitions[node] or graph.environments[node] == true and ast.data[node] or nil
        end
        return nil
    end

    ---@type table<integer|string, table<string, integer>>
    local pending = {}
    ---@async
    local function visit(node)
        checkpoint()
        local kind = ast.kind[node]
        if kind == 'function' then
            return
        end
        local child = ast.first[node]
        if kind == 'field' or kind == 'method' or kind == 'index' then
            local object = child and identity(child)
            if object then
                local name = ast.next[child]
                if (ast.kind[name] == 'field-name' or ast.kind[name] == 'string') and ast.data[name] then
                    local key = ast.data[name]
                    local write = graph.fieldWritesByNode[node]
                    local methods = pending[object]
                    if write and ast.kind[write.initializer] == 'function' then
                        methods = methods or {}
                        pending[object] = methods
                        if methods[key] then
                            report(methods[key], node)
                            report(node, methods[key])
                        end
                        methods[key] = node
                    elseif methods then
                        methods[key] = nil
                    end
                    return
                end
            end
        elseif kind == 'read' then
            local object = identity(node)
            if object then
                pending[object] = nil
            end
        end
        while child do
            visit(child)
            child = ast.next[child]
        end
    end

    ---@async
    local function checkBlock(block)
        local current = ast.first[block]
        while current do
            checkpoint()
            local kind = ast.kind[current]
            if kind == 'do' then
                checkBlock(current)
            elseif boundaries[kind] then
                pending = {}
            else
                visit(current)
            end
            current = ast.next[current]
        end
    end
    for _, node in ipairs(param.nodes.declarations) do
        local kind = ast.kind[node]
        checkpoint()
        if node == ast.root or kind == 'block' then
            pending = {}
            checkBlock(node)
        end
    end
end

ls.feature.provider.diagnostic(duplicateSetField, 'duplicate-set-field')
