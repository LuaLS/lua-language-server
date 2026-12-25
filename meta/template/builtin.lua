---@meta _

--[[@@@diagnostic cats-missing-local-export { status = 'None', severity = 'Warning' }
    local seen = {}
    local function check(value, origin, key)
        local fn = value:binding()
        if not fn or fn.kind ~= 'function' or not fn.moduleLevel then return end
        if fn:visibility() ~= 'public' or fn:hasDoc() then return end
        if origin and (origin:visibility() ~= 'public' or origin:hasDoc()) then return end
        local target = key or (fn.declaration or fn):range()
        local start = target[1]
        if seen[start] then return end
        seen[start] = true
        push(target, 'Missing documentation for exported function.')
    end
    for result in moduleReturns() do
        check(result)
        for field in result:fields() do
            check(field, field.origin, field.key)
        end
    end
]]
