local globalScope = require 'feature.diagnostic.global-scope'
local guide = require 'parser.guide'

---@param ast LuaParser.Ast
---@param node integer
---@return integer? source
---@return integer? target
local function conversion(ast, node)
    local source = ast.first[node]
    local annotation = ast.next[source]
    if ast.kind[node] == 'annotated-expression' then
        if ast.kind[annotation] == 'cat-as' then
            return source, ast.first[annotation]
        end
    elseif ast.kind[annotation] == 'cat-cast-item' and not ast.data[annotation] then
        local target = ast.first[annotation]
        if ast.kind[target] ~= 'cat-cast-optional' then
            return source, target
        end
    end
end

---@async
---@param literal? VM.Value
---@param target? VM.Value
---@return boolean
local function overlapsLiteral(literal, target)
    local literals = ls.vm.asUnion(literal)
    local kinds = {}
    for index = 1, literals?.n or 1 do
        local value = literal
        if literals then value = literals[index] end
        local kind = type(value)
        if kind == 'number' or kind == 'string' or kind == 'boolean' then
            kinds[kind] = true
            if math.type(value) == 'integer' then kinds.integer = true end
        end
    end
    if not next(kinds) then return false end
    local union = ls.vm.asUnion(target)
    for index = 1, union?.n or 1 do
        local member = target
        if union then member = union[index] end
        local base = ls.vm.primitiveBase(member)
        if base and kinds[base] then return true end
    end
    return false
end

---@async
---@param param Feature.Diagnostic.Param
---@param accept fun(diag: Feature.Diagnostic)
local function provide(param, accept)
    local ast, vm, uri = param.ast, param.scope.vm, param.uri
    local checkpoint = ls.await.step(500)
    for _, node in ipairs(param.nodes.annotations) do
        local kind = ast.kind[node]
        checkpoint()
        if kind ~= 'cat-cast' and kind ~= 'annotated-expression' then
            goto continue
        end
        local source, target = conversion(ast, node)
        if not source or not target then
            goto continue
        end
        local _, unresolved = globalScope.missingCastTarget(param, source)
        if unresolved then
            goto continue
        end
        local from, resolved = vm:evaluate(uri, source)
        if not resolved or ls.vm.asType(from)?.type == 'never' then
            goto continue
        end
        local to, complete = ls.vm.evaluateType(vm, uri, target)
        if not complete then
            goto continue
        end
        local intersection, known = ls.vm.intersectTypes(from, to)
        if known and ls.vm.asType(intersection)?.type == 'never' then
            local expandedTo = ls.vm.expandAliases(to)
            if type(from) == 'table' and getmetatable(from) == nil
            and ls.vm.valueType(expandedTo) == 'table' then
                goto continue
            end
            local expandedFrom = ls.vm.expandAliases(from)
            if overlapsLiteral(expandedFrom, expandedTo) or overlapsLiteral(expandedTo, expandedFrom) then
                goto continue
            end
            local start, finish = guide.getRange(ast, target)
            accept {
                code = 'cast-type-mismatch',
                start = start, finish = finish, level = 0,
                message = ~'Cannot cast `{}` to `{}`. The types do not overlap.' % {
                    ls.vm.viewValue(from), ls.vm.viewValue(to),
                },
            }
        end
        ::continue::
    end
end

ls.feature.provider.diagnostic(provide, 'cast-type-mismatch')
