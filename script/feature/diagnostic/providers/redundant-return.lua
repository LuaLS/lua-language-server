local guide = require 'parser.guide'

--- 查找包含指定位置的最内层块。
---@param ast LuaParser.Ast
---@param offset integer
---@return integer?
local function enclosingBlock(ast, offset)
    local found, foundSize
    for node, kind in ipairs(ast.kind) do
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

--- 判断块是否为某函数的函数体。
---@param ast LuaParser.Ast
---@param block integer
---@return boolean
local function isFunctionBody(ast, block)
    for node, kind in ipairs(ast.kind) do
        if kind == 'function' then
            local parameters = ast.first[node]
            if parameters and ast.next[parameters] == block then
                return true
            end
        end
    end
    return false
end

---@async
---@param param Feature.Diagnostic.Param
---@param callback fun(diag: Feature.Diagnostic)
local function redundantReturnProvider(param, callback)
    local ast = param.ast
    for node, kind in ipairs(ast.kind) do
        if kind == 'return' and not ast.first[node] then
            local start = guide.getRange(ast, node)
            local block = enclosingBlock(ast, start)
            if block and isFunctionBody(ast, block) then
                local last
                local child = ast.first[block]
                while child do
                    last = child
                    child = ast.next[child]
                end
                if last == node then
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
