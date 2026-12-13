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
