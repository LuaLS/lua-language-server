local guide = require 'parser.guide'
local M = {}
local positions = setmetatable({}, { __mode = 'k' })
local members = setmetatable({}, { __mode = 'k' })

local function check(request)
    if request.expired() then error('Expired semantic snapshot', 0) end
end

--- 将位置令牌还原为宿主范围，调用方无法伪造其他文件的位置。
---@param handle unknown
---@param request table
---@return table?
function M.position(handle, request)
    local pos = positions[handle]
    if pos and pos.vm == request.vm and pos.generation == request.vm.generation
    and pos.epoch == request.vm.metaEpoch then return pos end
end

---@async
local function sources(vm, uri, id, result, seen)
    local ast = vm.files[uri]
    if not ast or not id then return end
    seen[uri] = seen[uri] or {}
    if seen[uri][id] then return end
    seen[uri][id] = true
    local kind = ast.kind[id]
    if kind == 'string' or kind == 'integer' or kind == 'float' or kind == 'boolean' or kind == 'nil' then
        result[#result+1] = { uri = uri, id = id }
    elseif kind == 'paren' then
        sources(vm, uri, ast.first[id], result, seen)
    elseif kind == 'binary' and (ast.data[id] == 'and' or ast.data[id] == 'or') then
        local left = ast.first[id]
        sources(vm, uri, left, result, seen)
        sources(vm, uri, ast.next[left], result, seen)
    elseif kind == 'read' or kind == 'field' or kind == 'name' then
        local bindings = vm:getBindings(uri)
        local target = bindings?.definitions[id] or id
        local initial = bindings?.initializers[target]
        if initial then
            sources(vm, uri, initial, result, seen)
        elseif kind ~= 'name' then
            for file, nodes in pairs(vm:getDefinitions(uri, id) or {}) do
                for _, node in ipairs(nodes) do
                    sources(vm, file, node, result, seen)
                end
            end
        end
    end
end

local function textAt(param, uri)
    if param.uri == uri then return param.text end
    return param.scope:getDocument(uri)?.text
end

--- 为一次回调构造带有快照检查的节点和范围工厂。
---@param param table
---@param request table
---@return function
---@return function
function M.create(param, request)
    local vm = param.scope.vm
    request.vm = vm
    local function range(uri, start, finish)
        check(request)
        local text = textAt(param, uri)
        if not text or math.type(start) ~= 'integer' or math.type(finish) ~= 'integer'
        or start < 0 or finish < start or finish > #text then return nil end
        local token = { start, finish }
        token.range = function ()
            check(request)
            return token
        end
        positions[token] = { uri = uri, start = start, finish = finish, vm = vm,
            generation = vm.generation, epoch = vm.metaEpoch }
        return token
    end
    ---@async
    local function evaluate(item)
        if not ls.vm.isCall(vm.files[item.uri].kind[item.id]) then
            return vm:withEvaluation(ls.vm.evaluateNode, item.uri, item.id, 1)
        end
        local pack, complete = vm:evaluateReturns(item.uri, item.id)
        if not complete or not pack then return nil, false end
        if pack.signature?.inferredReturnCount == 0 then return nil, true end
        if item.slot and item.slot > pack.n and not pack.variadic then return nil, false end
        return ls.vm.selectPackValue(pack, item.slot or 1), true
    end
    ---@async
    local function resolve(item)
        check(request)
        if not item.done then
            item.value, item.complete = evaluate(item)
            item.done = true
        end
        return item.value, item.complete
    end
    ---@async
    local function expand(items)
        local result = {}
        for _, item in ipairs(items) do
            local value = resolve(item)
            local union = ls.vm.asUnion(value)
            if union then
                for _, branch in union:each() do
                    result[#result+1] = { uri = item.uri, id = item.id, done = true, complete = true, value = branch }
                end
            else
                result[#result+1] = item
            end
        end
        return result
    end
    local function wrap(items)
        if not items[1] then return nil end
        local first = items[1]
        local uri, id = first.uri, first.id
        local ast = vm.files[uri]
        local start, finish = guide.getRange(ast, id)
        local node = {}
        members[node] = items
        ---@async
        local function each()
            check(request)
            local current = expand(items)
            local i = 0
            return function ()
                check(request)
                i = i + 1
                if current[i] then return wrap { current[i] } end
                return nil
            end
        end
        node.each = each
        ---@async
        node.every = function (_, callback)
            local all = {}
            for candidate in each() do
                local returned = callback(candidate)
                for _, item in ipairs(members[returned] or {}) do all[#all+1] = item end
            end
            return wrap(all)
        end
        node.range = function () return range(uri, start, finish) end
        node.viewCode = function ()
            check(request)
            return textAt(param, uri)?:sub(start+1, finish)
        end
        --- 取得当前表达式已知的值类型，无法求值时返回空值。
        ---@async
        ---@return string?
        node.valueType = function ()
            local value, complete = resolve(first)
            if not complete then return nil end
            return ls.vm.valueType(value)
        end
        ---@async
        node.viewLiteral = function ()
            local value = resolve(first)
            local union = ls.vm.asUnion(value)
            if union then value = union[1] end
            if type(value) ~= 'table' then return value end
            return nil
        end
        ---@async
        node.asString = function ()
            local filtered = {}
            for _, item in ipairs(expand(items)) do
                local value, complete = resolve(item)
                if complete and ls.vm.valueType(value) == 'string' then filtered[#filtered+1] = item end
            end
            return wrap(filtered)
        end
        ---@async
        node.literalSource = function ()
            check(request)
            local result, seen = {}, {}
            for _, item in ipairs(expand(items)) do
                local candidates = {}
                local value, complete = resolve(item)
                if complete and type(value) ~= 'table' then
                    sources(vm, item.uri, item.id, candidates, {})
                    for _, candidate in ipairs(candidates) do
                        local literal, known = resolve(candidate)
                        local key = candidate.uri .. '#' .. candidate.id
                        if known and value == literal and not seen[key] then
                            result[#result+1] = candidate
                            seen[key] = true
                        end
                    end
                end
            end
            return wrap(result)
        end
        node.codeRange = function (_, a, b)
            if math.type(a) ~= 'integer' or math.type(b) ~= 'integer' or a < 1 or b < a or b > finish-start then return nil end
            return range(uri, start+a-1, start+b)
        end
        local source
        node.literalRange = function (_, a, b)
            check(request)
            local text = textAt(param, uri)
            if not text or ast.kind[id] ~= 'string' then return nil end
            source = source or ls.feature.sourceNode(ast, text, id)
            local span = source:stringRange(a, b)
            if span then return range(uri, span[1], span[2]) end
            return nil
        end
        return node
    end
    local function node(uri, id, slot)
        check(request)
        if vm.files[uri]?.kind[id] then return wrap { { uri = uri, id = id, slot = slot } } end
        return nil
    end
    return node, range
end

return M
