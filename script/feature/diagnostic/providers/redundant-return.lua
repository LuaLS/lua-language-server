local guide = require 'parser.guide'
local returnVisitor = require 'feature.diagnostic.return-visitor'
local newCheckpoint = require 'feature.diagnostic.checkpoint'

--- 查找包含指定位置的最内层块。
---@async
---@param ast LuaParser.Ast
---@param offset integer
---@return integer?
local function enclosingBlock(ast, offset)
    local checkpoint = newCheckpoint(500)
    local found, foundSize
    for node, kind in ipairs(ast.kind) do
        checkpoint()
        if kind == 'block' then
            local start, finish = guide.getRange(ast, node)
            if start <= offset and offset <= finish then
                local size = finish - start
                if not foundSize or size < foundSize then
                    found, foundSize = node, size
                end
            end
        end
    end
    return found
end

--- 取得以该块为函数体的函数。
---@async
---@param ast LuaParser.Ast
---@param block integer
---@return integer?
local function functionOwner(ast, block)
    local checkpoint = newCheckpoint(500)
    for node, kind in ipairs(ast.kind) do
        checkpoint()
        if kind == 'function' then
            local parameters = ast.first[node]
            if parameters and ast.next[parameters] == block then
                return node
            end
        end
    end
    return nil
end

---@async
---@param param Feature.Diagnostic.Param
---@param owner integer
---@param statement integer
---@return boolean
local function makesExitExplicit(param, owner, statement)
    local vm, uri = param.scope.vm, param.uri
    local flow = vm:getGraph(uri)?.returnFlows[owner]
    return flow ~= nil
       and ls.util.arrayHas(flow.returns, statement)
       and returnVisitor.missingExitCode(vm, uri, param.ast, owner, flow) == 'implicit-return'
end

---@async
---@param param Feature.Diagnostic.Param
---@param callback fun(diag: Feature.Diagnostic)
local function redundantReturnProvider(param, callback)
    local checkpoint = newCheckpoint(500)
    local ast = param.ast
    for node, kind in ipairs(ast.kind) do
        checkpoint()
        if kind == 'return' and not ast.first[node] then
            local start = guide.getRange(ast, node)
            local block = enclosingBlock(ast, start)
            local owner = block and functionOwner(ast, block)
            if block and owner then
                local last
                local child = ast.first[block]
                while child do
                    checkpoint()
                    last = child
                    child = ast.next[child]
                end
                if last == node and not makesExitExplicit(param, owner, node) then
                    local _, finish = guide.getRange(ast, node)
                    callback {
                        code    = 'redundant-return',
                        level   = 0,
                        start   = start,
                        finish  = finish,
                        message = 'Redundant return.',
                        tags    = { ls.spec.DiagnosticTag.Unnecessary },
                    }
                end
            end
        end
    end
end

ls.feature.provider.diagnostic(redundantReturnProvider)
