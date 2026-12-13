local guide = require 'parser.guide'
local returnVisitor = require 'feature.diagnostic.return-visitor'
local newCheckpoint = require 'feature.diagnostic.checkpoint'

---@async
---@param ast LuaParser.Ast
---@param node integer
---@param body integer
---@param text string
---@return integer
local function reportPosition(ast, node, body, text)
    local last = ast.first[body]
    if last then
        local checkpoint = newCheckpoint(500)
        local child = ast.next[last]
        while child do
            checkpoint()
            last = child
            child = ast.next[last]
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
    local checkpoint = newCheckpoint(500)
    local beforeQuery = newCheckpoint(1)
    while statement and not isMeta do
        checkpoint()
        isMeta = ast.kind[statement] == 'cat-meta'
        statement = ast.next[statement]
    end
    for node, kind in ipairs(ast.kind) do
        checkpoint()
        if kind == 'function' then
            local parameters = ast.first[node]
            local body = parameters and ast.next[parameters]
            local flow = graph.returnFlows[node]
            if body and flow and flow.fallsThrough
            and not (isMeta and not ast.first[body]) then
                local code = returnVisitor.missingExitCode(vm, uri, ast, node, flow)
                if code then
                    beforeQuery()
                end
                if code and vm:canFallThrough(uri, node) then
                    local position = reportPosition(ast, node, body, text)
                    callback {
                        code    = code,
                        level   = 0,
                        start   = position,
                        finish  = position,
                        message = code == 'missing-return' and 'This function may finish without returning.'
                            or 'This function returns values on some paths but may finish without an explicit return.',
                    }
                end
            end
        end
    end
end

ls.feature.provider.diagnostic(missingReturnProvider)
