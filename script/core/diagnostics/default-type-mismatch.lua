local files        = require 'files'
local lang         = require 'language'
local guide        = require 'parser.guide'
local vm           = require 'vm'
local await        = require 'await'

local checkedKinds = {
    integer = true,
    number  = true,
    string  = true,
    boolean = true,
    table   = true,
}

---@param uri uri
---@param rawNode vm.node
---@param depth? integer
---@return vm.node?
local function prepareDefNode(uri, rawNode, depth)
    depth = depth or 0
    if depth > 4 then
        return nil
    end
    local defNode
    for dn in rawNode:eachObject() do
        if dn.type == 'global' and dn.cate == 'type' then
            ---@cast dn vm.global
            if dn.name == 'any'
            or dn.name == 'unknown'
            or (not guide.isBasicType(dn.name) and #dn:getSets(uri) == 0) then
                return nil
            end
        elseif dn.type == 'doc.generic.name' then
            ---@cast dn parser.object
            local limits = dn.generic and dn.generic.extends
            if not limits then
                return nil
            end
            local limitNode = prepareDefNode(uri, vm.compileNode(limits), depth + 1)
            if not limitNode then
                return nil
            end
            if not defNode then
                defNode = rawNode:copy()
            end
            defNode:removeObject(dn)
            defNode:merge(limitNode)
        end
    end
    return defNode or rawNode
end

---@param default parser.doc.default
---@return vm.node
local function makeLiteralNode(default)
    local lit = {
        type   = default.kind,
        parent = default,
    }
    if default.kind ~= 'table' then
        lit[1] = default[1]
    end
    return vm.createNode(lit)
end

---@async
return function (uri, callback)
    local state = files.getState(uri)
    if not state or not state.ast.docs then
        return
    end

    ---@async
    guide.eachSourceType(state.ast, 'doc.default', function (source)
        ---@cast source parser.doc.default
        if not checkedKinds[source.kind] then
            return
        end
        local parent = source.parent
        if not parent or not parent.extends then
            return
        end
        await.delay()

        local rawDefNode = vm.compileNode(parent.extends)
        local defNode = prepareDefNode(uri, rawDefNode)
        if not defNode then
            return
        end
        local defInfer = vm.getInfer(defNode)
        if defInfer:hasAny(uri) or defInfer:view(uri) == 'unknown' then
            return
        end

        local refNode = makeLiteralNode(source)
        local errs = {}
        if vm.isSubType(uri, refNode, defNode, {}, errs) then
            return
        end

        local message = lang.script('DIAG_DEFAULT_TYPE_MISMATCH', {
            def = vm.getInfer(rawDefNode):view(uri),
            ref = vm.getInfer(refNode):view(uri),
        })
        local detail = vm.viewTypeErrorMessage(uri, errs)
        if detail ~= '' then
            message = message .. '\n' .. detail
        end
        callback {
            start   = source.start,
            finish  = source.finish,
            message = message,
        }
    end)
end
