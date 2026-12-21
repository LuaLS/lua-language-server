---@meta io

---#DES 'io'
---@class Lua.IoLib
---#DES 'io.stdin'
---@field stdin  Lua.File
---#DES 'io.stdout'
---@field stdout Lua.File
---#DES 'io.stderr'
---@field stderr Lua.File
io = {}

---@alias Lua.OpenMode
---| "r"   # ---#DESTAIL 'openmode.r'
---| "w"   # ---#DESTAIL 'openmode.w'
---| "a"   # ---#DESTAIL 'openmode.a'
---| "r+"  # ---#DESTAIL 'openmode.r+'
---| "w+"  # ---#DESTAIL 'openmode.w+'
---| "a+"  # ---#DESTAIL 'openmode.a+'
---| "rb"  # ---#DESTAIL 'openmode.rb'
---| "wb"  # ---#DESTAIL 'openmode.wb'
---| "ab"  # ---#DESTAIL 'openmode.ab'
---| "r+b" # ---#DESTAIL 'openmode.r+b'
---| "w+b" # ---#DESTAIL 'openmode.w+b'
---| "a+b" # ---#DESTAIL 'openmode.a+b'

---#DES 'io.close'
---@param file? Lua.File
---@return boolean?  suc
---@return Lua.ExitCode? exitcode
---@return integer?  code
function io.close(file) end

---#DES 'io.flush'
---@return boolean? success
---@return string? errmsg
---@return integer? code
function io.flush() end

---#DES 'io.input'
---@overload fun():Lua.File
---@param file string|Lua.File
---@return Lua.File
function io.input(file) end

--[[@@@ alias(transparent) Lua.ReadResults<F, Iterate = false>
local text = c.type 'string'
local num = c.type 'number'
local empty = c.value(nil)
local iterate = c.args.Iterate:literal()
return c.args.F:every(function(formats)
    local n = formats:len()
    if not n or n > 32 then return c.type('any'):array() end
    local result
    if not iterate then
        result = c.tuple { empty, text, c.type 'integer' }
    end
    local prefix = {}
    for i = 1, math.max(n, 1) do
        local mode
        if n == 0 then
            mode = '*l'
        else
            local format = formats:get(i)
            if not format then return c.type('any'):array() end
            mode = format:literal()
            if mode == nil and format:valueType() == 'integer' then mode = 0 end
        end
        if mode ~= '*a' and mode ~= 'a' then
            prefix[i] = empty
            local stopped = c.tuple(prefix)
            result = result and result | stopped or stopped
        end
        if mode == '*n' or mode == 'n' then
            prefix[i] = num
        elseif mode == nil then
            prefix[i] = text | num
        else
            prefix[i] = text
        end
    end
    local success = c.tuple(prefix)
    return result and success | result or success
end)
]]

---@alias Lua.LineIterator fun(): string?
---@alias Lua.LineIterator<F> fun(): (...Lua.ReadResults<F, true>)

---#if VERSION >= 5.4 then
---#DES 'io.lines>5.4'
---#else
---#DES 'io.lines'
---#end
---#if VERSION == 5.1 and not JIT then
---@param filename? string
---@return Lua.LineIterator
function io.lines(filename) end
---#elseif VERSION >= 5.4 then
---@overload fun<...F: Lua.ReadMode>(filename: string, ...F): (Lua.LineIterator<F>, nil, nil, Lua.File)
---@generic ...F: Lua.ReadMode
---@param filename? nil
---@param ...F
---@return Lua.LineIterator<F>
function io.lines(filename, ...) end
---#else
---@generic ...F: Lua.ReadMode
---@param filename? string
---@param ...F
---@return Lua.LineIterator<F>
function io.lines(filename, ...) end
---#end

---#DES 'io.open'
---@param filename string
---@param mode?    Lua.OpenMode
---@return Lua.File?
---@return string? errmsg
---@return integer? code
---@nodiscard
function io.open(filename, mode) end

---#DES 'io.output'
---@overload fun():Lua.File
---@param file string|Lua.File
---@return Lua.File
function io.output(file) end

---@alias Lua.PopenMode
---| "r" # ---#DESTAIL 'popenmode.r'
---| "w" # ---#DESTAIL 'popenmode.w'

---#DES 'io.popen'
---@param prog  string
---@param mode? Lua.PopenMode
---@return Lua.File?
---@return string? errmsg
function io.popen(prog, mode) end

---#DES 'io.read'
---@alias Lua.ReadOption Lua.ReadMode
---@generic ...F: Lua.ReadMode
---@param ...F
---@return ...Lua.ReadResults<F>
---@nodiscard
function io.read(...) end

---#DES 'io.tmpfile'
---@return Lua.File
---@nodiscard
function io.tmpfile() end

---@alias Lua.FileType
---| "file"        # ---#DESTAIL 'filetype.file'
---| "closed file" # ---#DESTAIL 'filetype.closed file'
---| nil         # ---#DESTAIL 'filetype.nil'

---#DES 'io.type'
---@param file any
---@return Lua.FileType
---@nodiscard
function io.type(file) end

---#DES 'io.write'
---@param ... string|number
---#if VERSION == 5.1 then
---@return boolean? success
---#else
---@return Lua.File? file
---#end
---@return string? errmsg
---@return integer? code
function io.write(...) end

---#DES 'file'
---@class Lua.File
local file = {}

---@alias Lua.ReadMode integer
---| "*n" # ---#DESTAIL 'readmode.n'
---| "*a" # ---#DESTAIL 'readmode.a'
---| "*l" # ---#DESTAIL 'readmode.l'
---#if VERSION >= 5.2 or JIT then
---| "*L" # ---#DESTAIL 'readmode.L'
---#end
---#if VERSION >= 5.3 or JIT then
---| "n"  # ---#DESTAIL 'readmode.n'
---| "a"  # ---#DESTAIL 'readmode.a'
---| "l"  # ---#DESTAIL 'readmode.l'
---| "L"  # ---#DESTAIL 'readmode.L'
---#end

---@alias Lua.ExitCode "exit"|"signal"

---#DES 'file:close'
---@return boolean?  suc
---@return Lua.ExitCode? exitcode
---@return integer?  code
function file:close() end

---#DES 'file:flush'
---@return boolean? success
---@return string? errmsg
---@return integer? code
function file:flush() end

---#DES 'file:lines'
---#if VERSION == 5.1 and not JIT then
---@return Lua.LineIterator
function file:lines() end
---#else
---@generic ...F: Lua.ReadMode
---@param ...F
---@return Lua.LineIterator<F>
function file:lines(...) end
---#end

---#DES 'file:read'
---@generic ...F: Lua.ReadMode
---@param ...F
---@return ...Lua.ReadResults<F>
---@nodiscard
function file:read(...) end

---@alias Lua.SeekWhence
---| "set" # ---#DESTAIL 'seekwhence.set'
---| "cur" # ---#DESTAIL 'seekwhence.cur'
---| "end" # ---#DESTAIL 'seekwhence.end'

---#DES 'file:seek'
---@param whence? Lua.SeekWhence
---@param offset? integer
---@return integer? offset
---@return string? errmsg
function file:seek(whence, offset) end

---@alias Lua.VBuf
---| "no"   # ---#DESTAIL 'vbuf.no'
---| "full" # ---#DESTAIL 'vbuf.full'
---| "line" # ---#DESTAIL 'vbuf.line'

---#DES 'file:setvbuf'
---@param mode Lua.VBuf
---@param size? integer
---@return boolean? success
---@return string? errmsg
---@return integer? code
function file:setvbuf(mode, size) end

---#DES 'file:write'
---@param ... string|number
---#if VERSION == 5.1 then
---@return boolean? success
---#else
---@return Lua.File? file
---#end
---@return string? errmsg
---@return integer? code
function file:write(...) end

return io
