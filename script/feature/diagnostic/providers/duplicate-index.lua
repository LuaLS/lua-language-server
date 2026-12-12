local guide = require 'parser.guide'
local newCheckpoint = require 'feature.diagnostic.checkpoint'

local TAG_UNNECESSARY = ls.spec.DiagnosticTag.Unnecessary

--- 返回字面量键值，非字面量返回 `nil`。
---@param ast LuaParser.Ast
---@param node? integer
---@return string|number|boolean?
local function literalValue(ast, node)
    local kind = ast.kind[node]
    if kind == 'string' or kind == 'integer' or kind == 'float' or kind == 'boolean' then
        return ast.data[node]
    end
end

---@async
---@param param Feature.Diagnostic.Param
---@param callback fun(diag: Feature.Diagnostic)
local function duplicateIndexProvider(param, callback)
    local ast = param.ast
    local checkpoint = newCheckpoint(500)
    for node, kind in ipairs(ast.kind) do
        checkpoint()
        if kind == 'table' then
            ---@type table<string|number|boolean, { start: integer, finish: integer }[]>
            local keys = {}
            local order = {}
            local position = 0
            local field = ast.first[node]
            while field do
                checkpoint()
                local fieldKind = ast.kind[field]
                local key, start, finish
                if fieldKind == 'table-name' then
                    key = ast.data[field]
                    start = guide.getRange(ast, field)
                    finish = start + #key
                elseif fieldKind == 'table-index' then
                    local keyNode = ast.first[field]
                    key = literalValue(ast, keyNode)
                    if keyNode then
                        start, finish = guide.getRange(ast, keyNode)
                    end
                elseif fieldKind == 'table-item' then
                    position = position + 1
                    key = position
                    local value = ast.first[field]
                    if value then
                        start, finish = guide.getRange(ast, value)
                    end
                end
                if key ~= nil and start and finish then
                    local defs = keys[key]
                    if not defs then
                        defs = {}
                        keys[key] = defs
                        order[#order+1] = key
                    end
                    defs[#defs+1] = {
                        start  = start,
                        finish = finish,
                    }
                end
                field = ast.next[field]
            end
            for _, key in ipairs(order) do
                checkpoint()
                local defs = keys[key]
                if #defs > 1 then
                    local related = {}
                    for index, def in ipairs(defs) do
                        checkpoint()
                        related[index] = {
                            uri     = param.uri,
                            start   = def.start,
                            finish  = def.finish,
                            message = 'Also defined here.',
                        }
                    end
                    local message = 'Duplicate index `{}`.' % { tostring(key) }
                    for index = 1, #defs - 1 do
                        checkpoint()
                        local def = defs[index]
                        callback {
                            code    = 'duplicate-index',
                            level   = 0,
                            start   = def.start,
                            finish  = def.finish,
                            message = message,
                            tags    = { TAG_UNNECESSARY },
                            related = related,
                        }
                    end
                    local def = defs[#defs]
                    callback {
                        code    = 'duplicate-index',
                        level   = 0,
                        start   = def.start,
                        finish  = def.finish,
                        message = message,
                        related = related,
                    }
                end
            end
        end
    end
end

ls.feature.provider.diagnostic(duplicateIndexProvider)
