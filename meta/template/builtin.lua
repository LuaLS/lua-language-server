---@meta _

---@class unknown
---@class any
---@class nil
---@class boolean
---@class true: boolean
---@class false: boolean
---@class number
---@class integer: number
---@class thread
---@class table<K, V>: { [K]: V }
---@class string: stringlib
---@class userdata
---@class lightuserdata
---@class function

--[[@@@ alias(transparent) Constructor<T, Method, Fallback = never>
local method, status = c.member(c.args.T, c.args.Method)
if status == 'missing' then
    return c.signature(c.args.Fallback)
end
return c.signature(method, { omitReceiver = true, returns = { c.args.T } })
]]

--[[@@@diagnostic missing-local-export-doc { status = 'None', severity = 'Warning', group = 'luadoc' }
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
