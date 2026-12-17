---@meta os

---#DES 'os'
---@class Lua.OsLib
os = {}

---#DES 'os.clock'
---@return number
---@nodiscard
function os.clock() end

---@class Lua.OsDate
---#DES 'osdate.year'
---@field year  integer|string
---#DES 'osdate.month'
---@field month integer|string
---#DES 'osdate.day'
---@field day   integer|string
---#DES 'osdate.hour'
---@field hour  integer|string
---#DES 'osdate.min'
---@field min   integer|string
---#DES 'osdate.sec'
---@field sec   integer|string
---#DES 'osdate.wday'
---@field wday  integer|string
---#DES 'osdate.yday'
---@field yday  integer|string
---#DES 'osdate.isdst'
---@field isdst boolean

---#DES 'os.date'
---@overload fun(format: "*t"|"!*t", time?: integer):Lua.OsDate
---@overload fun(format?: string, time?: integer):string
---@param format? string
---@param time?   integer
---@nodiscard
function os.date(format, time) end

---#DES 'os.difftime'
---@param t2 integer
---@param t1 integer
---@return number
---@nodiscard
function os.difftime(t2, t1) end

---#if DISABLED 'io' and VERSION > 5.1 then
---@alias Lua.ExitCode "exit"|"signal"
---#end

---#DES 'os.execute'
---#if VERSION == 5.1 then
---@param command? string
---@return integer code
function os.execute(command) end
---#else
---@overload fun(): boolean
---@param command string
---@return boolean?  suc
---@return Lua.ExitCode? exitcode
---@return integer?  code
function os.execute(command) end
---#end

---#if VERSION <= 5.1 and not JIT then
---#DES 'os.exit<5.1'
---@param code? integer
---@return never
function os.exit(code) end
---#else
---#DES 'os.exit>5.2'
---@param code?  boolean|integer
---@param close? boolean
---@return never
function os.exit(code, close) end
---#end

---#DES 'os.getenv'
---@param varname string
---@return string?
---@nodiscard
function os.getenv(varname) end

---#DES 'os.remove'
---@param filename string
---@return boolean? suc
---@return string? errmsg
---@return integer? code
function os.remove(filename) end

---#DES 'os.rename'
---@param oldname string
---@param newname string
---@return boolean? suc
---@return string? errmsg
---@return integer? code
function os.rename(oldname, newname) end

---@alias Lua.LocaleCategory
---| "all"
---| "collate"
---| "ctype"
---| "monetary"
---| "numeric"
---| "time"

---#DES 'os.setlocale'
---@param locale    string|nil
---@param category? Lua.LocaleCategory
---@return string? localecategory
function os.setlocale(locale, category) end

---@class Lua.OsDateParam
---#DES 'osdate.year'
---@field year  integer|string
---#DES 'osdate.month'
---@field month integer|string
---#DES 'osdate.day'
---@field day   integer|string
---#DES 'osdate.hour'
---@field hour  (integer|string)?
---#DES 'osdate.min'
---@field min   (integer|string)?
---#DES 'osdate.sec'
---@field sec   (integer|string)?
---#DES 'osdate.wday'
---@field wday  (integer|string)?
---#DES 'osdate.yday'
---@field yday  (integer|string)?
---#DES 'osdate.isdst'
---@field isdst boolean?

---#DES 'os.time'
---@param date? Lua.OsDateParam
---@return integer
---@nodiscard
function os.time(date) end

---#DES 'os.tmpname'
---@return string
---@nodiscard
function os.tmpname() end

return os
