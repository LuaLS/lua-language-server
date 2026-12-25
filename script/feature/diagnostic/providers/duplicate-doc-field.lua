local guide = require 'parser.guide'

---@class Feature.Diagnostic.DuplicateDocField
local M = {}

--- 取得字段键的展示用标识；无法识别时返回 nil。
---@param ast LuaParser.Ast
---@param entry integer
---@return string?
---@return integer?
function M.keyOf(ast, entry)
    local key = ast.first[entry]
    if ast.kind[key] == 'cat-visibility' then
        key = ast.next[key]
    end
    if not key then
        return nil
    end
    if ast.kind[key] == 'cat-entry-name' then
        return ast.data[key], key
    end
    if ast.data[entry] == 'index' or ast.data[entry] == 'index-optional' then
        local data = ast.data[key]
        if type(data) == 'string' or type(data) == 'number' then
            return '[{}]' % { data }, key
        end
    end
end

---@async
---@param ast LuaParser.Ast
---@param left integer
---@param right integer
---@param checkpoint async fun()
---@return boolean
local function sameFunctionType(ast, left, right, checkpoint)
    local pending = { {
        left   = left,
        right  = right,
        parent = nil,
    } }
    local index = 1
    while index <= #pending do
        checkpoint()
        local pair = pending[index]
        index = index + 1
        local leftKind = ast.kind[pair.left]
        local rightKind = ast.kind[pair.right]
        if leftKind ~= rightKind then
            return false
        end
        local isParameterOrReturnName = leftKind == 'cat-entry-name'
            and (pair.parent == 'cat-param'
              or pair.parent == 'cat-return'
              or pair.parent == 'cat-return-entry')
        if not isParameterOrReturnName and ast.data[pair.left] ~= ast.data[pair.right] then
            return false
        end
        local leftChild = ast.first[pair.left]
        local rightChild = ast.first[pair.right]
        while leftChild and rightChild do
            checkpoint()
            pending[#pending+1] = {
                left   = leftChild,
                right  = rightChild,
                parent = leftKind,
            }
            leftChild = ast.next[leftChild]
            rightChild = ast.next[rightChild]
        end
        if leftChild ~= rightChild then
            return false
        end
    end
    return true
end

---@param ast LuaParser.Ast
---@param node integer
---@return string?
local function firstStringParameter(ast, node)
    local group = ast.first[node]
    while group and ast.kind[group] == 'cat-generics' do group = ast.next[group] end
    if not group or ast.kind[group] ~= 'cat-params' then return nil end
    local entry = ast.first[group]
    while entry do
        local value = ast.first[entry]
        if ast.kind[value] == 'cat-entry-name' then value = ast.next[value] end
        if ast.kind[value] == 'cat-string' then return ast.data[value] end
        entry = ast.next[entry]
    end
end

---@async
---@param param Feature.Diagnostic.Param
---@param callback fun(diag: Feature.Diagnostic)
local function duplicateDocFieldProvider(param, callback)
    local ast = param.ast
    local reported = {}
    local checkpoint = ls.await.step(500)
    for _, node in ipairs(param.nodes.annotations) do
        local kind = ast.kind[node]
        checkpoint()
        if kind == 'class' or kind == 'cat-declareclass' then
            local group = ast.annotationGroups[node]
            ---@type table<string, { key: integer, start: integer, finish: integer, direction?: string, literal?: string, functionType?: integer }[]>
            local groups = {}
            local annotation = ast.next[node]
            while group and annotation and ast.annotationGroups[annotation] == group
            and ast.kind[annotation] ~= 'class' and ast.kind[annotation] ~= 'cat-declareclass'
            do
                checkpoint()
                if ast.kind[annotation] == 'cat-field' then
                    local entry = ast.first[annotation]
                    if entry then
                        local keyText, keyNode = M.keyOf(ast, entry)
                        if keyNode then
                            local value = ast.next[keyNode]
                            if keyText then
                                local list = groups[keyText]
                                if not list then
                                    list = {}
                                    groups[keyText] = list
                                end
                                local start, finish = guide.getRange(ast, keyNode)
                                list[#list+1] = {
                                    key          = keyNode,
                                    direction    = ast.data[annotation],
                                    literal      = value and ast.kind[value] == 'cat-function' and firstStringParameter(ast, value) or nil,
                                    start        = start,
                                    finish       = finish,
                                    functionType = value and ast.kind[value] == 'cat-function' and value or nil,
                                }
                            end
                        end
                    end
                end
                annotation = ast.next[annotation]
            end
            for keyText, list in pairs(groups) do
                checkpoint()
                if #list >= 2 then
                    for index, item in ipairs(list) do
                        local other
                        for otherIndex, candidate in ipairs(list) do
                            checkpoint()
                            if index ~= otherIndex
                            and item.literal == candidate.literal
                            and not (item.direction == 'set' and candidate.direction == 'get')
                            and not (item.direction == 'get' and candidate.direction == 'set') then
                                local itemFunctionType = item.functionType
                                local candidateFunctionType = candidate.functionType
                                if itemFunctionType then
                                    if candidateFunctionType then
                                        if sameFunctionType(ast, itemFunctionType, candidateFunctionType, checkpoint) then
                                            other = candidate
                                            break
                                        end
                                    end
                                elseif not candidateFunctionType then
                                    other = candidate
                                    break
                                end
                            end
                        end
                        if other and not reported[item.key] then
                            reported[item.key] = true
                            callback {
                                code    = 'cats-duplicate-field',
                                level   = 0,
                                start   = item.start,
                                finish  = item.finish,
                                message = ~'Duplicate field `{}`.' % { keyText },
                                related = { {
                                    uri     = param.uri,
                                    start   = other.start,
                                    finish  = other.finish,
                                    message = ~'Previous field definition.',
                                } },
                            }
                        end
                    end
                end
            end
        end
    end
end

ls.feature.provider.diagnostic(duplicateDocFieldProvider)

return M
