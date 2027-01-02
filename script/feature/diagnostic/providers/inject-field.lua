local guide = require 'parser.guide'
local classInitializer = require 'vm.class-initializer'
local missingTupleKey = require 'vm.field-type'.missingTupleKey

---@param ast LuaParser.Ast
---@param node? integer
---@return string|number|boolean?
local function literalKey(ast, node)
    local kind = ast.kind[node]
    if kind == 'field-name' or kind == 'string' or kind == 'integer' or kind == 'float' or kind == 'boolean' then
        return ast.data[node]
    end
end

---@async
---@param param Feature.Diagnostic.Param
---@param callback fun(diag: Feature.Diagnostic)
local function injectField(param, callback)
    local ast, uri, vm = param.ast, param.uri, param.scope.vm
    local graph = assert(vm:getGraph(uri))
    local checkpoint = ls.await.step(1)
    local function report(node, key)
        local start, finish = guide.getRange(ast, node)
        if ast.kind[node] == 'table-name' then
            finish = start + #key
        end
        callback {
            code = 'inject-field',
            level = 0,
            start = start,
            finish = finish,
            message = ~'Cannot add undeclared field `{}`.' % { key },
        }
    end
    for _, write in ipairs(graph.fieldWrites or {}) do
        checkpoint()
        local target = write.target
        local node = ast.next[ast.first[target]]
        local key = literalKey(ast, node)
        if key ~= nil then
            if vm:getFieldWriteStatus(uri, target, key) == 'missing' then report(node, key) end
        elseif node then
            local missing = missingTupleKey(vm, uri, target)
            if missing ~= nil then report(node, missing) end
        end
    end
    for binding, class in pairs(graph.classTypes) do
        local node = classInitializer.getInitializer(graph, binding)
        if ast.kind[node] == 'table' and classInitializer.isExact(ast, class) then
            local value = ls.vm.evaluateType(vm, uri, class)
            local field = ast.first[node]
            local position = 0
            while field do
                checkpoint()
                local name, key = field, ast.data[field]
                if ast.kind[field] == 'table-index' then
                    name = ast.first[field]
                    key = literalKey(ast, name)
                elseif ast.kind[field] == 'table-item' then
                    position = position + 1
                    key = position
                end
                if key ~= nil and vm:getDeclaredClassFieldStatus(value, key) == 'missing' then
                    report(name, key)
                end
                field = ast.next[field]
            end
        end
    end
end

ls.feature.provider.diagnostic(injectField, 'inject-field')
