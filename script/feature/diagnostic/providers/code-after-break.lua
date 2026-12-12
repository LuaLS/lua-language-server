local guide = require 'parser.guide'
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

---@async
---@param param Feature.Diagnostic.Param
---@param callback fun(diag: Feature.Diagnostic)
local function codeAfterBreakProvider(param, callback)
    local ast = param.ast
    local mark = {}
    local checkpoint = newCheckpoint(500)
    for node, kind in ipairs(ast.kind) do
        checkpoint()
        if kind == 'break' then
            local start = guide.getRange(ast, node)
            local block = enclosingBlock(ast, start)
            if block and not mark[block] then
                mark[block] = true
                local statements = {}
                local child = ast.first[block]
                while child do
                    checkpoint()
                    statements[#statements+1] = child
                    child = ast.next[child]
                end
                for index, statement in ipairs(statements) do
                    checkpoint()
                    if statement == node and statements[index + 1] then
                        local firstStart = guide.getRange(ast, statements[index + 1])
                        local _, lastFinish = guide.getRange(ast, statements[#statements])
                        callback {
                            code    = 'code-after-break',
                            level   = 0,
                            start   = firstStart,
                            finish  = lastFinish,
                            message = 'Unable to execute code after `break`.',
                            tags    = { ls.spec.DiagnosticTag.Unnecessary },
                        }
                        break
                    end
                end
            end
        end
    end
end

ls.feature.provider.diagnostic(codeAfterBreakProvider)
