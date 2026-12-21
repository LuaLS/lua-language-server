---@meta _

---@alias(nonempty) Lua.NonEmptyArray<T> T[]

--[[@@@ alias(transparent) Partial<T>
local result = {}
for field in c.args.T:fields() do
    result[#result+1] = field:optional()
end
return c.record(result)
]]

--[[@@@ alias(transparent) Required<T>
local result = {}
for field in c.args.T:fields() do
    result[#result+1] = field:required()
end
return c.record(result)
]]

--[[@@@ alias(transparent) Readonly<T>
local result = {}
for field in c.args.T:fields() do
    result[#result+1] = field:readonly()
end
return c.record(result)
]]

--[[@@@ alias(transparent) Pick<T, K>
local result = {}
for field in c.args.T:fields() do
    if field:matchesKey(c.args.K) then
        result[#result+1] = field
    end
end
return c.record(result)
]]

--[[@@@ alias(transparent) Omit<T, K>
local result = {}
for field in c.args.T:fields() do
    if not field:matchesKey(c.args.K) then
        result[#result+1] = field
    end
end
return c.record(result)
]]

--[[@@@ alias(transparent) Lua.ByteLength<S>
local text = c.args.S:literal()
if type(text) ~= 'string' then return c.type 'integer' end
return c.value(#text)
]]

--[[@@@ alias(transparent) Lua.Unpack<T, I, J>
local first = math.tointeger(c.args.I:literal())
local last = math.tointeger(c.args.J:literal())
return c.args.T:every(function (t)
    local n = t:len()
    local finish = last or n
    if not n and (not finish or not first) then
        local item, status = t:get(1)
        if item and first == 1 then return t end
        if item then return item:array() end
        if status == 'missing' then finish = 0 end
    end
    if not finish or not first then return c.type('any'):array() end
    if finish < first then return c.tuple {} end
    if first == 1 and finish == n then return t end
    local span = finish - first
    if span < 0 or span >= 256 then return c.type('any'):array() end
    local result = {}
    for i = first, finish do
        local node, status = t:get(i)
        if status == 'missing' then node = c.value(nil) end
        result[#result+1] = node or c.type 'any'
    end
    return c.tuple(result)
end)
]]

--[[@@@ alias(transparent) Lua.RawMember<T, K>
local raw = c.args.T:raw()
if not raw then return c.type 'any' end
local member, status = raw:get(c.args.K)
if member then return member end
if status == 'missing' then return c.value(nil) end
return c.type 'any'
]]

--[[@@@ alias(transparent) Lua.WithFallback<T, F>
return c.args.T:fallback(c.args.F)
]]

--[[@@@ alias(transparent) Lua.Constructor<T, Method, Fallback = never>
local method, status = c.args.T:get(c.args.Method)
if status == 'missing' then
    return c.args.Fallback:signature()
end
if not method then return nil end
return method:signature { omitReceiver = true, returns = { c.args.T } }
]]

--[[@@@ alias(transparent) Lua.Module<T>
return c.moduleReturn(c.args.T)
]]

--[[@@@ alias(transparent) Lua.FileReturn<T>
return c.fileReturn(c.args.T)
]]

--[[@@@ alias(transparent) Lua.FileReturns<T, Mode = 'bt'>
local mode = c.args.Mode:literal()
if mode == 't' or mode == 'bt' or mode == 'tb' then
    local results = c.fileReturns(c.args.T)
    if results then return results end
end
return c.type('any'):array()
]]

---@alias Lua.LoadResult<R> [fun(...): (...R)] | [nil, string]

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
