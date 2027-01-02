local guide = require 'parser.guide'
local constructor = require 'vm.constructor-check'
local M = {}

---@async
---@param value? VM.Value
---@return string?
local function callbackView(value)
    local union = ls.vm.asUnion(value)
    local optional = false
    if union and union.n == 2 then
        for index = 1, 2 do
            if union[index] == nil then
                value = union[3 - index]
                optional = true
                break
            end
        end
    end
    if not ls.vm.isSignature(value) then return nil end
    local label, lines = ls.vm.viewSignature(value):gsub('%s*\n%s*', ' ')
    if not optional then return label end
    if lines > 0 then return '(' .. label .. ') | nil' end
    return label .. ' | nil'
end

--- 在类型不匹配消息中展开可辨认的回调签名，保留可空分支。
---@async
---@param value? VM.Value
---@param fallback? string
---@return string
function M.typeView(value, fallback)
    return callbackView(value) or fallback or ls.vm.viewValue(value)
end

--- 显示赋值检查实际采用的类名，保留匿名表和回调的原始表示。
---@async
---@param vm VM
---@param uri Uri
---@param node integer
---@param value? VM.Value
---@return string
function M.sourceView(vm, uri, node, value)
    return M.typeView(constructor.assignmentClass(vm, uri, node, value) or value)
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
            if mismatch.tupleAppend then
                lines[1] = ~'Cannot append to fixed-length tuple `{}`.' % { M.typeView(mismatch.actual) }
                break
            end
            if mismatch.undeclaredKey then
                node = mismatch.node
                lines[#lines+1] = ~'Cannot add undeclared field `{}`.' % { mismatch.key }
                break
            end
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
    if ast.kind[node] == 'global-wildcard' then return targets, values end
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
