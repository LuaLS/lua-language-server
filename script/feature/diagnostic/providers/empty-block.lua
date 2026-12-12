local guide = require 'parser.guide'
local newCheckpoint = require 'feature.diagnostic.checkpoint'

---@class Feature.Diagnostic.EmptyBlock
local M = {}

--- 取得语句子节点中的块。
---@param ast LuaParser.Ast
---@param nodeId integer
---@return integer?
function M.blockOf(ast, nodeId)
    local child = ast.first[nodeId]
    while child do
        if ast.kind[child] == 'block' then
            return child
        end
        child = ast.next[child]
    end
end

--- 判断块内是否有实际语句（注解不算）。
---@param ast LuaParser.Ast
---@param block integer
---@return boolean
function M.hasStatements(ast, block)
    local child = ast.first[block]
    while child do
        local kind = ast.kind[child]
        if kind ~= 'class' and kind:sub(1, 3) ~= 'cat' then
            return true
        end
        child = ast.next[child]
    end
    return false
end

---@param callback fun(diag: Feature.Diagnostic)
---@param ast LuaParser.Ast
---@param nodeId integer
local function push(callback, ast, nodeId)
    local start, finish = guide.getRange(ast, nodeId)
    callback {
        code    = 'empty-block',
        level   = 0,
        start   = start,
        finish  = finish,
        message = 'Empty block.',
        tags    = { ls.spec.DiagnosticTag.Unnecessary },
    }
end

---@async
---@param param Feature.Diagnostic.Param
---@param callback fun(diag: Feature.Diagnostic)
local function emptyBlockProvider(param, callback)
    local ast = param.ast
    local loopKinds = { ['while'] = true, ['repeat'] = true, ['for-numeric'] = true, ['for-in'] = true }
    local checkpoint = newCheckpoint(500)
    for node, kind in ipairs(ast.kind) do
        checkpoint()
        if loopKinds[kind] then
            local block = M.blockOf(ast, node)
            if block and not M.hasStatements(ast, block) then
                push(callback, ast, node)
            end
        elseif kind == 'if' then
            local allEmpty = true
            local branch = ast.first[node]
            while branch do
                checkpoint()
                if ast.kind[branch] == 'branch' then
                    local block = M.blockOf(ast, branch)
                    if block and M.hasStatements(ast, block) then
                        allEmpty = false
                        break
                    end
                end
                branch = ast.next[branch]
            end
            if allEmpty then
                push(callback, ast, node)
            end
        end
    end
end

ls.feature.provider.diagnostic(emptyBlockProvider)
