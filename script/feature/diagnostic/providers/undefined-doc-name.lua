local guide = require 'parser.guide'
local blockScope = require 'feature.diagnostic.block-scope'
local docType = require 'feature.diagnostic.doc-type'

--- 收集块内声明的泛型名。
---@async
---@param ast LuaParser.Ast
---@param blocks Feature.Diagnostic.BlockScope
---@param nodes Feature.Diagnostic.Nodes
---@return table<integer, { name: string, start: integer }[]>
local function collectGenerics(ast, blocks, nodes)
    local generics = {}
    local checkpoint = ls.await.step(500)
    for _, node in ipairs(nodes.annotations) do
        local kind = ast.kind[node]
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

---@param ranges VM.TypeArgumentRange[]
---@param count integer
---@return string?
---@return boolean? constrained
local function expectedCounts(ranges, count)
    local accepted = false
    for _, range in ipairs(ranges) do
        if range.min <= count and count <= range.max then
            if range.constrained then return nil, true end
            accepted = true
        end
    end
    if accepted then return nil end
    if #ranges == 0 then return nil end
    local allowed = {}
    for _, range in ipairs(ranges) do
        local text = range.min == range.max and tostring(range.max) or '{}–{}' % { range.min, range.max }
        allowed[text] = true
    end
    return table.concat(ls.util.getTableKeys(allowed, ls.util.stringLess), ', ')
end

local indexTable = { { min = 2, max = 2 } }
local closeAngle = string.byte '>'

---@async
---@param param Feature.Diagnostic.Param
---@param callback fun(diag: Feature.Diagnostic)
local function undefinedDocNameProvider(param, callback)
    if not param.nodes['cat-name'] and not param.nodes['cat-alias'] then return end
    local ast = param.ast
    local vm, uri = param.scope.vm, param.uri
    local types = docType.fileTypes(ast)
    local blocks = blockScope.get(param)
    local generics = collectGenerics(ast, blocks, param.nodes)
    local compactParts = {}
    local counts = {}
    local shorthand = {}
    ---@type table<string, VM.TypeArgumentRange[]|false>
    local byName = {}

    ---@param name string
    ---@param node integer
    ---@return boolean
    local function isGeneric(name, node)
        local start, finish = guide.getRange(ast, node)
        return isGenericVisible(blocks, generics, blockScope.ownerOf(blocks, start, finish), name, start)
    end

    local function reportMismatch(argument, name, mismatch)
        local first, last = guide.getRange(ast, argument)
        callback {
            code    = 'doc-type-argument-mismatch',
            level   = 0,
            start   = first,
            finish  = last,
            message = ~'Type argument {} of `{}` must match `{}`, got `{}`.' % {
                mismatch.index, name, ls.vm.viewValue(mismatch.expected), ls.vm.viewValue(mismatch.actual),
            },
        }
    end

    local skipRanges = {}
    local checkpoint = ls.await.step(500)
    for _, node in ipairs(param.nodes.annotations) do
        local kind = ast.kind[node]
        checkpoint()
        if kind == 'cat-alias' then
            ls.vm.checkAliasDefaults(vm, uri, node, reportMismatch)
        elseif kind == 'class' then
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
        elseif kind == 'cat-generic' then
            local head = ast.first[node]
            if ast.kind[head] == 'cat-name' then
                local _, finish = guide.getRange(ast, node)
                if #param.errors == 0 or param.text:byte(finish) == closeAngle then
                    local count = 0
                    local arg = ast.next[head]
                    while arg do
                        count = count + 1
                        arg = ast.next[arg]
                    end
                    counts[head] = count
                else
                    counts[head] = false
                end
            end
        elseif kind == 'cat-call' and ast.first[node] then
            counts[ast.first[node]] = false
        elseif kind == 'cat-operator' then
            local info = ls.vm.operatorInfo(ast, node)
            if info.sameClassOperand and info.owner then
                local name = ast.data[info.owner]
                local ranges = shorthand[name] or {}
                ranges[#ranges+1] = { guide.getRange(ast, node) }
                shorthand[name] = ranges
            end
        end
    end

    for _, node in ipairs(param.nodes['cat-name'] or {}) do
        checkpoint()
        local name = ast.data[node]
        if compactParts[node] or name == '...' or name == '_' or name == 'self'
        or name:find('`', 1, true) then
            goto continue
        end
        local count = counts[node]
        local ranges = byName[name]
        if ls.vm.isBasicType(name) then
            if name ~= 'table' or not count then goto continue end
            ranges = indexTable
        elseif ranges == nil then
            ranges = ls.vm.typeArgumentRanges(vm, uri, name) or false
            byName[name] = ranges
        end
        if not ranges then
            if types[name] then goto continue end
            local start, finish = guide.getRange(ast, node)
            if insideRanges(skipRanges, start, finish) or isGeneric(name, node) then goto continue end
            callback {
                code    = 'undefined-doc-name',
                level   = 0,
                start   = start,
                finish  = finish,
                message = ~'Undefined type or alias `{}`.' % { name },
            }
        elseif count ~= false then
            local expected, constrained = expectedCounts(ranges, count or 0)
            if constrained and count and not isGeneric(name, node) then
                local mismatch, argument = ls.vm.aliasArgumentMismatch(vm, uri, node, count)
                if mismatch and argument then
                    reportMismatch(argument, name, mismatch)
                end
            end
            if not expected or isGeneric(name, node) then goto continue end
            local start, finish = guide.getRange(ast, node)
            if not count and shorthand[name] and insideRanges(shorthand[name], start, finish) then
                goto continue
            end
            callback {
                code    = 'doc-type-argument-count',
                level   = 0,
                start   = start,
                finish  = finish,
                message = ~'Type `{}` expects {} type argument(s), got {}.' % { name, expected, count or 0 },
            }
        end
        ::continue::
    end
end

ls.feature.provider.diagnostic(undefinedDocNameProvider)
