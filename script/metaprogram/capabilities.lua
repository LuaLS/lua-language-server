local registry = require 'metaprogram.registry'
local host = require 'metaprogram.host'
local guide = require 'parser.guide'

local function collect(vm, inner, entry)
    local ast = assert(inner.files[entry.uri])
    local bindings = assert(inner:getBindings(entry.uri))
    local calls, guarded = {}, {}
    local function resolve(id)
        if ast.kind[id] == 'read' and bindings.environments[id] == true then
            local name = ast.data[id]
            return name, registry.lookup(vm, entry.uri, name)
        end
        if ast.kind[id] == 'field' then
            local receiver = ast.first[id]
            if ast.data[receiver] == 'api' and bindings.environments[receiver] == true then
                return ast.data[ast.next[receiver]], nil
            end
        end
        return nil, nil
    end
    local function visit(node, callee)
        local kind = ast.kind[node]
        if kind == 'function' then return end
        if kind == 'read' or kind == 'field' then
            local name, target = resolve(node)
            if name and (target and target.fn or not target and host.shared[name]) then
                if callee then
                    calls[#calls+1] = { id = node, name = name, target = target }
                elseif not target then
                    guarded[name] = true
                end
            end
        end
        local first = ast.first[node]
        local child = first
        while child do
            visit(child, kind == 'call' and child == first)
            child = ast.next[child]
        end
    end
    visit(ast.next[ast.first[entry.editorFunction]])
    return { calls = calls, guarded = guarded }
end

--- 从入口的直接调用沿可见共享函数查找必需的宿主查询能力。
---@param vm VM
---@param inner VM
---@param entries table[]
---@param emit fun(diag: Feature.Diagnostic)
local function check(vm, inner, entries, emit)
    local all = registry.get(vm)
    if not all then return end
    all.dependencies = all.dependencies or {}
    local function dependencies(entry)
        local cached = all.dependencies[entry]
        if not cached then
            cached = collect(vm, inner, entry)
            all.dependencies[entry] = cached
        end
        return cached
    end
    local function missing(entry, inputs, seen)
        if seen[entry] or not entry.editorFunction then return nil end
        seen[entry] = true
        local info = dependencies(entry)
        for _, call in ipairs(info.calls) do
            if call.target then
                local name = missing(call.target, inputs, seen)
                if name then return name end
            elseif not inputs[call.name] and not info.guarded[call.name] then
                return call.name
            end
        end
        return nil
    end
    for _, entry in ipairs(entries) do
        local inputs = host.inputs(entry)
        if entry.fn and entry.editorFunction and entry.block.kind ~= 'function' and inputs then
            local ast = assert(inner.files[entry.uri])
            for _, call in ipairs(dependencies(entry).calls) do
                if call.target then
                    local name = missing(call.target, inputs, {})
                    if name then
                        local start, finish = guide.getRange(ast, call.id)
                        emit {
                            code = 'metaprogram', start = start, finish = finish, level = 0,
                            message = ~'This entry cannot provide `{}` to `{}`.' % { name, call.name },
                        }
                    end
                end
            end
        end
    end
end

return check
