---@async
---@param vm VM
---@param uri Uri
---@param name string
---@param count? integer
---@param generics table<string, true|integer>
---@param bindings? table<string, VM.ValuePack?>
---@return boolean
local function rejects(vm, uri, name, count, generics, bindings)
    if generics[name] or bindings?[name] or not count and ls.vm.isBasicType(name) then return false end
    local ranges = ls.vm.typeArgumentRanges(vm, uri, name)
    if not ranges or #ranges == 0 then return false end
    local supplied = count or 0
    for _, range in ipairs(ranges) do
        if range.min <= supplied and supplied <= range.max then return false end
    end
    return true
end

--- 只识别当前签名槽内数量确定的类型实参错误，嵌套函数自行处理各槽。
---@async
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param node? integer
---@param generics table<string, true|integer>
---@param bindings? table<string, VM.ValuePack?>
---@return boolean
local function hasTypeArgumentCountError(vm, uri, ast, node, generics, bindings)
    if not node or ast.incompleteTypeArguments?[node] then return false end
    local kind = ast.kind[node]
    if kind == 'cat-name' then
        return rejects(vm, uri, ast.data[node], nil, generics, bindings)
    end
    if kind == 'cat-function' then return false end
    if kind == 'cat-subtract' and ls.vm.resolveCompactTypeName(vm, uri, node) then return false end
    local child = ast.first[node]
    if kind == 'cat-generic' and ast.kind[child] == 'cat-name' then
        local count, last = 0, child
        while ast.next[last] do
            last = ast.next[last]
            count = count + 1
        end
        if rejects(vm, uri, ast.data[child], count, generics, bindings) then return true end
        child = ast.next[child]
    elseif kind == 'cat-call' then
        child = ast.next[child]
    end
    while child do
        if hasTypeArgumentCountError(vm, uri, ast, child, generics, bindings) then return true end
        child = ast.next[child]
    end
    return false
end

return hasTypeArgumentCountError
