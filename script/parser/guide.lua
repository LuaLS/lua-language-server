local guide = {}
local maxOffset = 0xFFFFFFFF

--- 保存节点的零基字节范围，左闭右开。
---@param ast LuaParser.Ast
---@param nodeId integer
---@param start number # 非整数返回 false
---@param finish number # 非整数返回 false
---@return boolean success
function guide.setRange(ast, nodeId, start, finish)
    if  math.type(start) ~= 'integer'
    or  math.type(finish) ~= 'integer'
    or  start < 0
    or  start > finish
    or  finish > maxOffset then
        return false
    end
    ast.positions[nodeId] = (start << 32) | finish
    return true
end

--- 读取节点的零基字节范围，左闭右开。
---@param ast LuaParser.Ast
---@param nodeId integer
---@return integer start
---@return integer finish
function guide.getRange(ast, nodeId)
    local packed = ast.positions[nodeId]
    return packed >> 32, packed & maxOffset
end

--- 按原节点号顺序遍历指定种类，压缩快照直接跳过无关编号。
---@param ast LuaParser.Ast
---@param a string
---@param b? string
---@param c? string
---@return fun(): integer?, string?
function guide.eachKind(ast, a, b, c)
    local kinds = ast.kind
    local selectIndices = getmetatable(kinds)?.selectIndices
    if selectIndices and not next(kinds) then
        local iter = selectIndices(a, b, c)
        if iter then return iter end
    end
    local node = 0
    return function ()
        while true do
            node = node + 1
            local kind = kinds[node]
            if not kind then return nil, nil end
            if kind == a or kind == b or kind == c then
                return node, kind
            end
        end
    end
end

--- 查找解包目标在来源表上对应的字段读取。
---@param ast LuaParser.Ast
---@param offset integer
---@return integer?
function guide.unpackFieldAt(ast, offset)
    if not ast.unpackings then return nil end
    for statement, unpacking in pairs(ast.unpackings) do
        if offset < unpacking.keyword and offset >= guide.getRange(ast, statement) then
            for key, field in pairs(unpacking.fields) do
                local start, finish = guide.getRange(ast, key)
                if start <= offset and offset <= finish then return field end
            end
        end
    end
    return nil
end

--- 读取注解的可选原因，支持说明前的井号分隔符。
---@param ast LuaParser.Ast
---@param node integer
---@return string?
function guide.annotationReason(ast, node)
    local payload = ast.first[node]
    if ast.kind[payload] ~= 'cat-payload' then return nil end
    local text = ast.data[payload]:gsub('^#[ \t]+', ''):gsub('[ \t]+$', '')
    if text == '' or text == '#' then return nil end
    return text
end

return guide
