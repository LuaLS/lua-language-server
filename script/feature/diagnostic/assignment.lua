local guide = require 'parser.guide'
local M = {}

---@async
---@param value? VM.Value
---@return string?
local function callbackView(value)
    local union = ls.vm.asUnion(value)
    if union and union.n == 2 then
        for index = 1, 2 do
            if union[index] == nil then
                local view = callbackView(union[3 - index])
                if view then return view .. ' | nil' end
            end
        end
    end
    if ls.vm.isSignature(value) then
        ---@cast value VM.Signature
        return (ls.vm.viewSignature(value):gsub('%s*\n%s*', ' '))
    end
    return nil
end

--- 在类型不匹配消息中展开可辨认的回调签名，保留可空分支。
---@async
---@param value? VM.Value
---@param fallback? string
---@return string
function M.typeView(value, fallback)
    return callbackView(value) or fallback or ls.vm.viewValue(value)
end

--- 追加构造式中失败的字段路径，定位到最内层的错误值或禁止写入的键。
---@async
---@param ast LuaParser.Ast
---@param code string
---@param node integer
---@param message string
---@param mismatch? VM.FieldMismatch
---@return Feature.Diagnostic
function M.mismatch(ast, code, node, message, mismatch)
    if mismatch then
        local lines = { message }
        while mismatch do
            if mismatch.forbiddenKey then
                if code == 'assign-type-mismatch' then node = mismatch.node end
                break
            end
            node = mismatch.node
            lines[#lines+1] = ~'Field `{}` expects `{}`, but got `{}`.' % {
                mismatch.key, M.typeView(mismatch.expected), M.typeView(mismatch.actual),
            }
            mismatch = mismatch.cause
        end
        message = table.concat(lines, '\n')
    end
    local start, finish = guide.getRange(ast, node)
    if ast.kind[node] == 'table-name' then finish = start + #ast.data[node] end
    return { code = code, level = 0, start = start, finish = finish, message = message }
end

--- 拆分声明或赋值语句的目标与值序列。
---@param ast LuaParser.Ast
---@param statement integer
---@return integer[] targets
---@return integer[] values
function M.split(ast, statement)
    local targets = {}
    local values = {}
    local node = ast.first[statement]
    if ast.kind[statement] == 'assign' then
        for _ = 1, ast.data[statement] do
            if not node then
                break
            end
            targets[#targets+1] = node
            node = ast.next[node]
        end
        while node do
            values[#values+1] = node
            node = ast.next[node]
        end
        return targets, values
    end
    if ast.kind[node] == 'prefix-attribute' then
        node = ast.next[node]
    end
    while node and ast.kind[node] == 'name' do
        targets[#targets+1] = node
        node = ast.next[node]
    end
    while node do
        values[#values+1] = node
        node = ast.next[node]
    end
    return targets, values
end

--- 判断值序列末尾是否能展开为多个值。
---@param ast LuaParser.Ast
---@param values integer[]
---@return boolean
function M.expands(ast, values)
    local last = values[#values]
    local kind = ast.kind[last]
    return ls.vm.isCall(kind) or kind == 'varargs'
end

return M
