local guide = require 'parser.guide'
local newCheckpoint = require 'feature.diagnostic.checkpoint'
local assignment = require 'feature.diagnostic.assignment'

--- 判断声明的第 `index` 个名字是否能取到值。
---@param ast LuaParser.Ast
---@param values integer[]
---@param index integer
---@return boolean
local function hasValue(ast, values, index)
    if index <= #values then
        return true
    end
    return values[1] ~= nil and assignment.expands(ast, values)
end

---@async
---@param param Feature.Diagnostic.Param
---@param callback fun(diag: Feature.Diagnostic)
local function closeNonObjectProvider(param, callback)
    local ast = param.ast
    local checkpoint = newCheckpoint(500)
    for node, kind in ipairs(ast.kind) do
        checkpoint()
        if kind == 'local' then
            local _, values = assignment.split(ast, node)
            local name = ast.first[node]
            local index = 0
            while name and ast.kind[name] == 'name' do
                checkpoint()
                index = index + 1
                local attribute = ast.first[name]
                if  ast.kind[attribute] == 'attribute'
                and ast.data[attribute] == 'close'
                and not hasValue(ast, values, index) then
                    local start, finish = guide.getRange(ast, name)
                    callback {
                        code    = 'close-non-object',
                        level   = 0,
                        start   = start,
                        finish  = finish,
                        message = 'Cannot close a value of this type. (Unless set `__close` meta method)',
                    }
                end
                name = ast.next[name]
            end
        end
    end
end

ls.feature.provider.diagnostic(closeNonObjectProvider)
