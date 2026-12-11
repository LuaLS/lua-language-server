local guide = require 'parser.guide'
local info = require 'feature.diagnostic.signature-info'

---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param flow { returns: integer[] }
---@return integer?
local function inferredRequiredReturns(vm, uri, ast, flow)
    local required
    for _, statement in ipairs(flow.returns) do
        local values = info.returnValues(ast, statement)
        local count = 0
        if #values > 0 then
            local expanded = info.expandedReturns(vm, uri, ast, values[#values])
            if expanded then
                count = #values - 1 + expanded
            end
        end
        if required == nil or count < required then
            required = count
        end
    end
    return required
end

---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param node integer
---@param flow { returns: integer[] }
---@return integer?
local function requiredReturns(vm, uri, ast, node, flow)
    local required
    local uncertain = false
    local found = info.each(vm:evaluate(uri, node), function (signature)
        local count
        if signature.canInferReturns then
            count = inferredRequiredReturns(vm, uri, ast, flow)
        else
            count = info.requiredReturns(signature)
        end
        if count == nil then
            uncertain = true
            return
        end
        if required == nil or count < required then
            required = count
        end
    end)
    if not found or uncertain then
        return nil
    end
    return required
end

---@param ast LuaParser.Ast
---@param node integer
---@param body integer
---@param text string
---@return integer
local function reportPosition(ast, node, body, text)
    local last = ast.first[body]
    if last then
        local child = ast.next[last]
        while child do
            last = child
            child = ast.next[last]
        end
        local _, finish = guide.getRange(ast, last)
        return finish
    end
    local _, finish = guide.getRange(ast, node)
    local start = finish - #'end'
    if start >= 0 and text:sub(start + 1, finish) == 'end' then
        return start
    end
    return finish
end

---@async
---@param param Feature.Diagnostic.Param
---@param callback fun(diag: Feature.Diagnostic)
local function missingReturnProvider(param, callback)
    local ast, uri, text = param.ast, param.uri, param.text
    local vm = param.scope.vm
    local graph = vm:getGraph(uri)
    if not graph then
        return
    end
    local root = param.scope:findRoot(uri)
    for node, kind in ipairs(ast.kind) do
        if kind == 'function' then
            local parameters = ast.first[node]
            local body = parameters and ast.next[parameters]
            local flow = graph.returnFlows[node]
            if body and flow and flow.fallsThrough
            and not (root and root.kind == 'meta' and not ast.first[body]) then
                local required = requiredReturns(vm, uri, ast, node, flow)
                if required and required > 0 and vm:canFallThrough(uri, node) then
                    local position = reportPosition(ast, node, body, text)
                    callback {
                        code    = 'missing-return',
                        level   = 0,
                        start   = position,
                        finish  = position,
                        message = 'This function may finish without returning.',
                    }
                end
            end
        end
    end
end

ls.feature.provider.diagnostic(missingReturnProvider)
