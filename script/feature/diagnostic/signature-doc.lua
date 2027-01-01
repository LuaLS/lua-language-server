local guide = require 'parser.guide'
local textUtil = require 'feature.diagnostic.text'
local annotationScope = require 'feature.diagnostic.annotation-scope'
local documentation = require 'feature.documentation'
local M = {}
local noExports = {}

---@param param Feature.Diagnostic.Param
---@param node integer
---@return table<string, true> params
---@return number width
---@return boolean hasSignature
local function signature(param, node)
    local ast = param.ast
    local annotations = annotationScope.get(param)
    local start = guide.getRange(ast, node)
    local group = annotationScope.groupAbove(annotations, textUtil.rowOf(param, start))
    local params, width = {}, 0
    local hasSignature = false
    for _, annotation in ipairs(annotations.groups[group] or {}) do
        local kind = ast.kind[annotation]
        if kind == 'cat-param' then
            local entry = ast.first[annotation]
            local key = entry and ast.first[entry]
            if key and ast.kind[key] == 'cat-entry-name' then
                params[ast.data[key]] = true
            end
            hasSignature = true
        elseif kind == 'cat-return' then
            local entry = ast.first[annotation]
            while entry do
                if ast.kind[entry] == 'cat-return-entry' then
                    width = width + annotationScope.returnWidth(ast, entry)
                end
                entry = ast.next[entry]
            end
            hasSignature = true
        end
    end
    return params, width, hasSignature
end

--- 检查当前函数缺失的签名槽位，按返回位置合并多条分支。
---@async
---@param param Feature.Diagnostic.Param
---@param callback fun(diag: Feature.Diagnostic)
---@param graph VM.Graph
---@param node integer
---@param code string
---@param entry? Feature.Diagnostic.SignatureTarget
function M.check(param, callback, graph, node, code, entry)
    local ast = param.ast
    local parameters = ast.first[node]
    if not parameters then return end
    local params, width, hasSignature = signature(param, entry?.declaration or node)
    if code == 'cats-incomplete-signature' and not hasSignature then return end
    local function report(id, message)
        local start, finish = guide.getRange(ast, id)
        if ast.kind[id] == 'table-name' then finish = start + #ast.data[id] end
        callback {
            code = code, level = 0, start = start, finish = finish, message = message,
            signatureExports = entry?.exports or noExports,
        }
    end

    local checkpoint = ls.await.step(500)
    local parameter = ast.first[parameters]
    local hasInputs = false
    while parameter do
        checkpoint()
        local key = ast.kind[parameter] == 'param' and parameter or ast.first[parameter]
        if key then
            local name = ast.data[key]
            if name ~= 'self' and name ~= '_' then
                hasInputs = true
                if not params[name] then
                    report(key, ~'Missing documentation for parameter `{}`.' % { name })
                end
            end
        elseif ast.kind[parameter] == 'vararg-param' then
            hasInputs = true
            if not params['...'] and code ~= 'cats-missing-global' then
                report(parameter, ~'Missing documentation for parameter `...`.')
            end
        end
        parameter = ast.next[parameter]
    end

    local missing = {}
    local hasReturn = false
    for _, statement in ipairs(graph.returnFlows[node]?.returns or {}) do
        local value = ast.first[statement]
        local index = 0
        while value do
            checkpoint()
            hasReturn = true
            index = index + 1
            if index > width then
                local slot = index - width
                local previous = missing[slot]
                if not previous or guide.getRange(ast, value) < guide.getRange(ast, previous) then
                    missing[slot] = value
                end
            end
            value = ast.next[value]
        end
    end
    for slot, value in ipairs(missing) do
        report(value, ~'Missing documentation for return value #{}.' % { width + slot })
    end
    if hasSignature or hasInputs or hasReturn or not entry then return end
    local target = entry.target
    if code == 'cats-missing-global' and ast.first[parameters] then return end
    if documentation.hasDescription(ast, param.text, entry.declaration or target) then return end
    if code == 'cats-missing-global' then
        report(target, ~'Missing documentation for global function.')
    else
        report(target, ~'Missing documentation for function.')
    end
end

return M
