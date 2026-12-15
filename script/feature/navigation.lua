local guide = require 'parser.guide'

local declarationKinds = {
    ['name']         = true,
    ['param']        = true,
    ['vararg-param'] = true,
}

local fieldKinds = {
    ['field']       = true,
    ['safe-field']  = true,
    ['method']      = true,
    ['safe-method'] = true,
}

--- 查找包含指定位置的最内层表构造。
---@param ast LuaParser.Ast
---@param offset integer
---@return integer?
local function enclosingTable(ast, offset)
    local found, foundSize
    for node, kind in ipairs(ast.kind) do
        if kind == 'table' then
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

--- 表的原始归属取自声明绑定，不能用随后赋值更新过的 initializers。
---@param ast LuaParser.Ast
---@param graph? VM.Graph
---@param offset integer
---@return integer?
local function tableOwner(ast, graph, offset)
    if not graph then
        return nil
    end
    local node = enclosingTable(ast, offset)
    if not node then
        return nil
    end
    for declaration, initializer in pairs(graph.declaredInitializers) do
        if initializer == node then
            return declaration
        end
    end
end

---@param param Feature.References.Param|Feature.Implementation.Param
---@param nodeId integer
---@param action Feature.ProviderActions<Location>
---@return fun(start: integer, finish: integer)
---@return integer start
---@return integer finish
local function localLocations(param, nodeId, action)
    local start, finish = guide.getRange(param.snapshot, nodeId)
    ---@type Range
    local originRange = { start, finish }
    return function (targetStart, targetFinish)
        action.push {
            uri = param.uri,
            range = { targetStart, targetFinish },
            originRange = originRange,
        }
    end, start, finish
end

return {
    declarationKinds = declarationKinds,
    fieldKinds       = fieldKinds,
    tableOwner       = tableOwner,
    localLocations   = localLocations,
}
