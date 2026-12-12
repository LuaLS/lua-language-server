local guide = require 'parser.guide'
local blockScope = require 'feature.diagnostic.block-scope'
local docType = require 'feature.diagnostic.doc-type'
local newCheckpoint = require 'feature.diagnostic.checkpoint'

--- 收集块内声明的泛型名。
---@async
---@param ast LuaParser.Ast
---@param blocks Feature.Diagnostic.BlockScope
---@return table<integer, { name: string, start: integer }[]>
local function collectGenerics(ast, blocks)
    local generics = {}
    local checkpoint = newCheckpoint(500)
    for node, kind in ipairs(ast.kind) do
        checkpoint()
        if kind == 'cat-generics' or kind == 'cat-generic' then
            local entry = ast.first[node]
            while entry do
                checkpoint()
                if ast.kind[entry] == 'cat-type-parameter' then
                    local nameNode = ast.first[entry]
                    if nameNode and ast.kind[nameNode] == 'cat-entry-name' then
                        local start, finish = guide.getRange(ast, nameNode)
                        local block = blockScope.ownerOf(blocks, start, finish)
                        if block then
                            local list = generics[block]
                            if not list then
                                list = {}
                                generics[block] = list
                            end
                            list[#list+1] = {
                                name  = ast.data[nameNode],
                                start = start,
                            }
                        end
                    end
                end
                entry = ast.next[entry]
            end
        end
    end
    return generics
end

--- 判断泛型名在指定位置是否可见。
---@param blocks Feature.Diagnostic.BlockScope
---@param generics table<integer, { name: string, start: integer }[]>
---@param block? integer
---@param name string
---@param offset integer
---@return boolean
local function isGenericVisible(blocks, generics, block, name, offset)
    while block do
        for _, declaration in ipairs(generics[block] or {}) do
            if declaration.name == name and declaration.start < offset then
                return true
            end
        end
        block = blocks.parent[block]
    end
    return false
end

---@param ranges { [1]: integer, [2]: integer }[]
---@param start integer
---@param finish integer
---@return boolean
local function insideRanges(ranges, start, finish)
    for _, range in ipairs(ranges) do
        if range[1] <= start and finish <= range[2] then
            return true
        end
    end
    return false
end

---@async
---@param param Feature.Diagnostic.Param
---@param callback fun(diag: Feature.Diagnostic)
local function undefinedDocNameProvider(param, callback)
    local ast = param.ast
    local vm, uri = param.scope.vm, param.uri
    local types = docType.fileTypes(ast)
    local blocks = blockScope.get(param)
    local generics = collectGenerics(ast, blocks)
    local compactParts = {}

    ---@param name string
    ---@param node integer
    ---@return boolean
    local function isGeneric(name, node)
        local start, finish = guide.getRange(ast, node)
        return isGenericVisible(blocks, generics, blockScope.ownerOf(blocks, start, finish), name, start)
    end

    local skipRanges = {}
    local checkpoint = newCheckpoint(500)
    for node, kind in ipairs(ast.kind) do
        checkpoint()
        if kind == 'class' then
            for _, base in ipairs(docType.classBases(ast, node)) do
                local start, finish = guide.getRange(ast, base)
                skipRanges[#skipRanges+1] = { start, finish }
            end
        elseif kind == 'cat-field' then
            local start, finish = guide.getRange(ast, node)
            skipRanges[#skipRanges+1] = { start, finish }
        elseif kind == 'cat-subtract' then
            local _, parts = ls.vm.resolveCompactTypeName(vm, uri, node, isGeneric)
            for _, part in ipairs(parts or {}) do
                compactParts[part] = true
            end
        end
    end

    for node, kind in ipairs(ast.kind) do
        checkpoint()
        if kind == 'cat-name' and not compactParts[node] then
            local name = ast.data[node]
            if  name ~= '...'
            and name ~= '_'
            and name ~= 'self'
            and not name:find('`', 1, true)
            and not docType.isDefined(vm, uri, types, name) then
                local start, finish = guide.getRange(ast, node)
                if  not insideRanges(skipRanges, start, finish)
                and not isGeneric(name, node) then
                    callback {
                        code    = 'undefined-doc-name',
                        level   = 0,
                        start   = start,
                        finish  = finish,
                        message = 'Undefined type or alias `{}`.' % { name },
                    }
                end
            end
        end
    end
end

ls.feature.provider.diagnostic(undefinedDocNameProvider)
