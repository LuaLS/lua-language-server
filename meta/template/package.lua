---@meta package

---@alias Lua.RequireName Lua.ModName

---#if VERSION >=5.4 then
---#DES 'require>5.4'
---@generic T: Lua.RequireName
---@param modname T
---@return Lua.Module<T>
---@return unknown? loaderdata
function require(modname) end
---#else
---#DES 'require<5.3'
---@generic T: Lua.RequireName
---@param modname T
---@return Lua.Module<T>
function require(modname) end
---#end

---#DES 'package'
---@class Lua.PackageLib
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

---@version 5.1, JIT
---#DES 'package.loaders'
package.loaders = {}

---#DES 'package.loadlib'
---@param libname string
---@param funcname string
---#if VERSION >= 5.2 then
---@overload fun(libname: string, funcname: '*'): (true?, string?, string?)
---#end
---@return function? loader
---@return string? errmsg
---@return string? where
function package.loadlib(libname, funcname) end

---#DES 'package.searchers'
---@version 5.2, 5.3, 5.4, 5.5
package.searchers = {}

---#DES 'package.searchpath'
---@version 5.2, 5.3, 5.4, 5.5, JIT
---@param name string
---@param path string
---@param sep? string
---@param rep? string
---@return string? filename
---@return string? errmsg
---@nodiscard
function package.searchpath(name, path, sep, rep) end

---#DES 'package.seeall'
---@version 5.1, JIT
---@param module table
function package.seeall(module) end

return package
