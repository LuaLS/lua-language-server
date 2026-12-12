---@meta package

--[[@@@ alias(local, transparent) Module<T>
return c.moduleReturn(c.args.T)
]]

--[[@@@ alias(local) ModName string
@definition
return c.findModules(c.text):map(c.definition)
@hover
local matches = c.findModules(c.text)
local description = ''
for i = 1, #matches do
    local match = matches[i]
    if i > 1 then
        description = description .. '\n'
    end
    description = description .. ('* [{}]({}) （搜索路径：`{}`）' % { match.path, match.uri, match.searcher:gsub('^[/\\]+', '') })
end
if #matches > 0 then
    return { label = '模块', description = description }
end
@completion
local matches = c.completeModules(c.prefix)
local items = {}
for i = 1, #matches do
    local match = matches[i]
    local description = '* [{}]({}) （搜索路径：`{}`）' % { match.path, match.uri, match.searcher:gsub('^[/\\]+', '') }
    items[i] = {
        label = match.name,
        kind = c.kind.Module,
        detail = match.path,
        documentation = { kind = 'markdown', value = description },
    }
end
return items
]]

---#if VERSION >=5.4 then
---#DES 'require>5.4'
---@generic T: ModName
---@param modname T
---@return Module<T>
---@return unknown? loaderdata
function require(modname) end
---#else
---#DES 'require<5.3'
---@generic T: ModName
---@param modname T
---@return Module<T>
function require(modname) end
---#end

---#DES 'package'
---@class packagelib
---#DES 'package.cpath'
---@field cpath     string
---#DES 'package.loaded'
---@field loaded    table
---#DES 'package.path'
---@field path      string
---#DES 'package.preload'
---@field preload   table
package = {}

---#DES 'package.config'
package.config = [[
/
;
?
!
-]]

---@version <5.1
---#DES 'package.loaders'
package.loaders = {}

---#DES 'package.loadlib'
---@param libname string
---@param funcname string
---@return any
function package.loadlib(libname, funcname) end

---#DES 'package.searchers'
---@version >5.2
package.searchers = {}

---#DES 'package.searchpath'
---@version >5.2,JIT
---@param name string
---@param path string
---@param sep? string
---@param rep? string
---@return string? filename
---@return string? errmsg
---@nodiscard
function package.searchpath(name, path, sep, rep) end

---#DES 'package.seeall'
---@version <5.1
---@param module table
function package.seeall(module) end

return package
