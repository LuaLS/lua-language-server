local guide = require 'parser.guide'
local newCheckpoint = require 'feature.diagnostic.checkpoint'

--- 判断注解节点是否带 `partial` 属性。
---@param ast LuaParser.Ast
---@param attributes integer
---@return boolean
local function isPartial(ast, attributes)
    local attribute = ast.first[attributes]
    while attribute do
        if ast.kind[attribute] == 'cat-attribute' and ast.data[attribute] == 'partial' then
            return true
        end
        attribute = ast.next[attribute]
    end
    return false
end

---@async
---@param param Feature.Diagnostic.Param
---@param callback fun(diag: Feature.Diagnostic)
local function duplicateDocAliasProvider(param, callback)
    local ast = param.ast

    ---@type table<string, { start: integer, finish: integer }[]>
    local aliasDefs = {}
    ---@type table<string, integer>
    local defCount = {}
    ---@type table<string, true>
    local partial = {}

    local checkpoint = newCheckpoint(500)
    for node, kind in ipairs(ast.kind) do
        checkpoint()
        local name, nameNode, isAlias
        if kind == 'class' then
            name = ast.data[node]
            nameNode = node
            isAlias = false
        elseif kind == 'cat-alias' then
            local key = ast.first[node]
            if key and ast.kind[key] == 'cat-attributes' then
                if isPartial(ast, key) then
                    local nameNode2 = ast.next[key]
                    if nameNode2 and ast.kind[nameNode2] == 'cat-entry-name' then
                        partial[ast.data[nameNode2]] = true
                    end
                end
                key = ast.next[key]
            end
            if key and ast.kind[key] == 'cat-entry-name' then
                name = ast.data[key]
                nameNode = key
                isAlias = true
            end
        end
        if name and nameNode then
            defCount[name] = (defCount[name] or 0) + 1
            if isAlias then
                local group = aliasDefs[name]
                if not group then
                    group = {}
                    aliasDefs[name] = group
                end
                local start, finish = guide.getRange(ast, nameNode)
                group[#group+1] = { start = start, finish = finish }
            end
        end
    end

    for name, group in pairs(aliasDefs) do
        checkpoint()
        if not partial[name] and (defCount[name] or 0) >= 2 then
            for _, pos in ipairs(group) do
                checkpoint()
                callback {
                    code    = 'duplicate-doc-alias',
                    level   = 0,
                    start   = pos.start,
                    finish  = pos.finish,
                    message = 'Duplicate alias `{}`.' % { name },
                }
            end
        end
    end
end

ls.feature.provider.diagnostic(duplicateDocAliasProvider)
