local guide = require 'parser.guide'
local overload = require 'vm.signature-overload'
local info = require 'feature.diagnostic.signature-info'
local newCheckpoint = require 'feature.diagnostic.checkpoint'

---@async
---@param param Feature.Diagnostic.Param
---@return table<integer, table<integer, boolean>>
local function callbackTypes(param)
    local ast = param.ast
    local vm = param.scope.vm
    local known = {}
    local checkpoint = newCheckpoint()
    for call, kind in ipairs(ast.kind) do
        checkpoint()
        if ls.vm.isCall(kind) then
            local arg = ast.next[ast.first[call]]
            local position = 1
            while arg do
                if ast.kind[arg] == 'function' then
                    local values = vm:withEvaluation(overload.evaluateCallParameterValues, param.uri, ast, call, position, position)
                    local slots = {}
                    for index = 1, values?.n or 0 do
                        local value = ls.vm.expandAliases(values[index])
                        info.each(value, function (signature)
                            for i, entry in ipairs(signature.parameters) do
                                if entry.type ~= 'any' or entry.sourceType then
                                    slots[i] = true
                                end
                            end
                        end)
                    end
                    known[arg] = slots
                end
                position = position + 1
                arg = ast.next[arg]
            end
        end
    end
    return known
end

---@async
---@param param Feature.Diagnostic.Param
---@param accept fun(diag: Feature.Diagnostic)
local function provide(param, accept)
    local ast, vm, uri = param.ast, param.scope.vm, param.uri
    local graph = vm:getGraph(uri)
    if not graph then
        return
    end
    local checkpoint = newCheckpoint()
    local callbacks
    local function report(node)
        local start, finish = guide.getRange(ast, node)
        accept {
            code = 'cannot-infer-type',
            level = 0, start = start, finish = finish,
            message = "Cannot infer the type of '{}'. Consider adding a type annotation." % { ast.data[node] },
        }
    end
    for node, kind in ipairs(ast.kind) do
        checkpoint()
        local slot = graph.parameters[node]
        if slot and not slot.typeNode and not graph.receiverAliases[node] then
            local annotation = graph.signatures[slot.functionNode]
            if ast.kind[annotation] == 'cat-function' or ast.kind[annotation] == 'cat-reference' then
                goto continue
            end
            local value, complete = vm:evaluateDeclaration(uri, node)
            if not complete or ls.vm.asType(value)?.type == 'any' then
                callbacks = callbacks or callbackTypes(param)
                if not callbacks[slot.functionNode]?[slot.index] then
                    report(node)
                end
            end
        elseif kind == 'name' and not graph.declaredTypes[node] and not graph.classTypes[node] then
            local initializer = graph.initializers[node] or graph.declaredInitializers[node]
            if type(initializer) == 'number' then
                while ast.kind[initializer] == 'paren' do
                    initializer = ast.first[initializer]
                end
                if ast.kind[initializer] ~= 'read' and ast.kind[initializer] ~= 'annotated-expression' then
                    local _, complete = vm:evaluateDeclaration(uri, node)
                    if not complete then
                        report(node)
                    end
                end
            end
        end
        ::continue::
    end
end

ls.feature.provider.diagnostic(provide, 'cannot-infer-type')
