---@meta _

---@alias(nonempty) Lua.NonEmptyArray<T> T[]

--[[@@@ alias(transparent) Partial<T>
local result = {}
for field in c.fields(c.args.T) do
    result[#result+1] = c.optional(field)
end
return c.record(result)
]]

--[[@@@ alias(transparent) Required<T>
local result = {}
for field in c.fields(c.args.T) do
    result[#result+1] = c.required(field)
end
return c.record(result)
]]

--[[@@@ alias(transparent) Readonly<T>
local result = {}
for field in c.fields(c.args.T) do
    result[#result+1] = c.readonly(field)
end
return c.record(result)
]]

--[[@@@ alias(transparent) Pick<T, K>
local result = {}
for field in c.fields(c.args.T) do
    if c.matchesKey(field, c.args.K) then
        result[#result+1] = field
    end
end
return c.record(result)
]]

--[[@@@ alias(transparent) Omit<T, K>
local result = {}
for field in c.fields(c.args.T) do
    if not c.matchesKey(field, c.args.K) then
        result[#result+1] = field
    end
end
return c.record(result)
]]

--[[@@@ alias(transparent) Lua.RawMember<T, K>
local member, status = c.member(c.raw(c.args.T), c.args.K)
if member then return member end
if status == 'missing' then return c.value(nil) end
return c.type 'any'
]]

--[[@@@ alias(transparent) Lua.WithFallback<T, F>
return c.fallback(c.args.T, c.args.F)
]]

--[[@@@ alias(transparent) Lua.Constructor<T, Method, Fallback = never>
local method, status = c.member(c.args.T, c.args.Method)
if status == 'missing' then
    return c.signature(c.args.Fallback)
end
return c.signature(method, { omitReceiver = true, returns = { c.args.T } })
]]

--[[@@@ alias(transparent) Lua.Module<T>
return c.moduleReturn(c.args.T)
]]

--[[@@@ alias(transparent) Lua.FileReturn<T>
return c.fileReturn(c.args.T)
]]

--[[@@@ alias Lua.FilePath string
@definition
return c.findFiles(c.text):map(c.definition)
@hover
local matches = c.findFiles(c.text)
local description
for i = 1, #matches do
    local item = matches[i].documentation
    description = description and markdown.concat(description, item) or item
end
if description then
    return { label = '文件', description = description }
end
@completion
local matches = c.completeFiles(c.prefix)
local items = {}
for i = 1, #matches do
    local match = matches[i]
    items[i] = {
        label = match.name,
        kind = c.kind.File,
        detail = match.path,
        documentation = match.documentation,
    }
end
return items
]]

--[[@@@ alias Lua.ModName string
@definition
return c.findModules(c.text):map(c.definition)
@hover
local matches = c.findModules(c.text)
local description
for i = 1, #matches do
    local item = matches[i].documentation
    description = description and markdown.concat(description, item) or item
end
if #matches > 0 then
    return { label = '模块', description = description }
end
@completion
local matches = c.completeModules(c.prefix)
local items = {}
for i = 1, #matches do
    local match = matches[i]
    items[i] = {
        label = match.name,
        kind = c.kind.Module,
        detail = match.path,
        documentation = match.documentation,
    }
end
return items
]]
