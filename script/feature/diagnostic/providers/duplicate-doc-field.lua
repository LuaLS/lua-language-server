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
---@param param Feature.Diagnostic.Param
---@param callback fun(diag: Feature.Diagnostic)
local function duplicateDocFieldProvider(param, callback)
    local ast = param.ast
    local reported = {}
    for node, kind in ipairs(ast.kind) do
        if kind == 'class' then
            local group = ast.annotationGroups[node]
            ---@type table<string, { key: integer, start: integer, finish: integer }[]>
            local groups = {}
            local annotation = ast.next[node]
            while group and annotation and ast.annotationGroups[annotation] == group
            and ast.kind[annotation] ~= 'class'
            do
                if ast.kind[annotation] == 'cat-field' then
                    local entry = ast.first[annotation]
                    local keyText, keyNode = M.keyOf(ast, entry)
                    if keyNode then
                        local value = ast.next[keyNode]
                        if  keyText
                        and not (value and ast.kind[value] == 'cat-function')
                        then
                            local list = groups[keyText]
                            if not list then
                                list = {}
                                groups[keyText] = list
                            end
                            local start, finish = guide.getRange(ast, keyNode)
                            list[#list+1] = { key = keyNode, start = start, finish = finish }
                        end
                    end
                end
                annotation = ast.next[annotation]
            end
            for keyText, list in pairs(groups) do
                if #list >= 2 then
                    for index, item in ipairs(list) do
                        if not reported[item.key] then
                            reported[item.key] = true
                            local other = index == 1 and list[2] or list[1]
                            callback {
                                code    = 'duplicate-doc-field',
                                level   = 0,
                                start   = item.start,
                                finish  = item.finish,
                                message = 'Duplicate field `{}`.' % { keyText },
                                related = { {
                                    uri     = param.uri,
                                    start   = other.start,
                                    finish  = other.finish,
                                    message = 'Previous field definition.',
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
