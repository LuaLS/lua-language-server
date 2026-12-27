local guide = require 'parser.guide'
local returnVisitor = require 'feature.diagnostic.return-visitor'

---@async
---@param ast LuaParser.Ast
---@param node integer
---@param first? integer
---@param text string
---@return integer
local function reportPosition(ast, node, first, text)
    local last = first
    if last then
        local checkpoint = ls.await.step(500)
        local child = ast.next[last]
        while child do
            checkpoint()
            if not ast.annotationGroups[child] then last = child end
            child = ast.next[child]
        end
        local _, finish = guide.getRange(ast, last)
        return finish
    end
    local _, finish = guide.getRange(ast, node)
    local start = finish - #'end'
    if start >= 0 and text:sub(start + 1, finish) == 'end' then
        return start
    end
    return finish
end

---@async
---@param param Feature.Diagnostic.Param
---@param callback fun(diag: Feature.Diagnostic)
local function missingReturnProvider(param, callback)
    local ast, uri, text = param.ast, param.uri, param.text
    local vm = param.scope.vm
    local graph = vm:getGraph(uri)
    if not graph then
        return
    end
    local root = param.scope:findRoot(uri)
    local isMeta = root?.kind == 'builtin'
    local statement = ast.first[ast.root]
    local checkpoint = ls.await.step(500)
    local beforeQuery = ls.await.step(1)
    while statement and not isMeta do
        checkpoint()
        isMeta = ast.kind[statement] == 'cat-meta'
        statement = ast.next[statement]
    end
    for _, node in ipairs(param.nodes['function'] or {}) do
        checkpoint()
        local parameters = ast.first[node]
        local body = parameters and ast.next[parameters]
        local flow = graph.returnFlows[node]
        local first = body and ast.first[body]
        while first and ast.annotationGroups[first] do
            checkpoint()
            first = ast.next[first]
        end
        if body and flow and flow.fallsThrough and (first or not isMeta) then
            local code = returnVisitor.missingExitCode(vm, uri, ast, node, flow)
            if code then
                beforeQuery()
            end
            if code and vm:canFallThrough(uri, node) then
                local position = reportPosition(ast, node, first, text)
                callback {
                    code    = code,
                    level   = 0,
                    start   = position,
                    finish  = position,
                    message = code == 'missing-return' and ~'This function may finish without returning.'
                        or ~'This function returns values on some paths but may finish without an explicit return.',
                }
            end
        end
    end
end

ls.feature.provider.diagnostic(missingReturnProvider, 'missing-return')
