---@meta io

---#DES 'io'
---@class Lua.IOLib
---#DES 'io.stdin'
---@field stdin  Lua.File
---#DES 'io.stdout'
---@field stdout Lua.File
---#DES 'io.stderr'
---@field stderr Lua.File
io = {}

---@alias Lua.OpenMode
---|>"r"   # ---#DESTAIL 'openmode.r'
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

---#if VERSION >= 5.2 then
---@alias Lua.CloseResult Lua.FileResult<true> | [nil, string] | [true, 'exit', 0]
---#else
---@alias Lua.CloseResult Lua.FileResult<true> | [nil, string]
---#end

---#DES 'io.close'
---@param file? Lua.File
---@return ...Lua.CloseResult
function io.close(file) end

---#DES 'io.flush'
---@return ...Lua.FileResult<true>
function io.flush() end

---#DES 'io.input'
---@param file? nil
---@return Lua.File
---@nodiscard
function io.input(file) end

---#DES 'io.input'
---@param file string|Lua.File
---@return Lua.File
function io.input(file) end

---@alias Lua.LineIterator fun(): string?
---@alias Lua.LineIterator<F: table> fun(): (...Lua.ReadResults<F, true>)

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
---@return ...Lua.FileResult<Lua.File>
---@nodiscard
function io.open(filename, mode) end

---#DES 'io.output'
---@param file? nil
---@return Lua.File
---@nodiscard
function io.output(file) end

---#DES 'io.output'
---@param file string|Lua.File
---@return Lua.File
function io.output(file) end

---@alias Lua.PopenMode
---|>"r" # ---#DESTAIL 'popenmode.r'
---| "w" # ---#DESTAIL 'popenmode.w'

---#DES 'io.popen'
---@param prog  string
---@param mode? Lua.PopenMode
---@return ...Lua.FileResult<Lua.File>
function io.popen(prog, mode) end

---#DES 'io.read'
---@alias Lua.ReadOption Lua.ReadMode
---@generic ...F: Lua.ReadMode
---@param ...F
---@return ...Lua.ReadResults<F>
---@nodiscard
function io.read(...) end

---#DES 'io.tmpfile'
---@return ...Lua.FileResult<Lua.File>
---@nodiscard
function io.tmpfile() end

---@alias Lua.FileType
---| "file"        # ---#DESTAIL 'filetype.file'
---| "closed file" # ---#DESTAIL 'filetype.closed file'
---| nil         # ---#DESTAIL 'filetype.nil'

---#DES 'io.type'
---@param (readonly) file any
---@return Lua.FileType
---@nodiscard
function io.type(file) end

---#DES 'io.write'
---#if AVAILABLE('string.buffer', 'JIT', true) then
---@param ... string|number|Lua.StringBuffer
---#else
---@param ... string|number
---#end
---#if VERSION == 5.1 then
---@return ...Lua.FileResult<true>
---#else
---@return ...Lua.FileResult<Lua.File>
---#end
function io.write(...) end

---#DES 'file'
---@class Lua.File: userdata
local file = {}

---@alias Lua.ReadMode integer
---| "*n" # ---#DESTAIL 'readmode.n'
---| "*a" # ---#DESTAIL 'readmode.a'
---#if VERSION >= 5.3 or JIT then
---| "*l" # ---#DESTAIL 'readmode.l'
---#else
---|>"*l" # ---#DESTAIL 'readmode.l'
---#end
---#if VERSION >= 5.2 or JIT then
---| "*L" # ---#DESTAIL 'readmode.L'
---#end
---#if VERSION >= 5.3 or JIT then
---| "n"  # ---#DESTAIL 'readmode.n'
---| "a"  # ---#DESTAIL 'readmode.a'
---|>"l"  # ---#DESTAIL 'readmode.l'
---| "L"  # ---#DESTAIL 'readmode.L'
---#end

---@alias Lua.ExitCode "exit"|"signal"

---#DES 'file:close'
---@return ...Lua.CloseResult
function file:close() end

---#DES 'file:flush'
---@return ...Lua.FileResult<true>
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
---|>"cur" # ---#DESTAIL 'seekwhence.cur'
---| "end" # ---#DESTAIL 'seekwhence.end'

---#DES 'file:seek'
---@return ...Lua.FileResult<integer>
---@nodiscard
function file:seek() end

---#DES 'file:seek'
---@param whence? Lua.SeekWhence
---@param offset? integer
---@return ...Lua.FileResult<integer>
function file:seek(whence, offset) end

---@alias Lua.VBuf
---| "no"   # ---#DESTAIL 'vbuf.no'
---| "full" # ---#DESTAIL 'vbuf.full'
---| "line" # ---#DESTAIL 'vbuf.line'

---#DES 'file:setvbuf'
---@param mode Lua.VBuf
---@param size? integer
---@return ...Lua.FileResult<true>
function file:setvbuf(mode, size) end

---#DES 'file:write'
---#if AVAILABLE('string.buffer', 'JIT', true) then
---@param ... string|number|Lua.StringBuffer
---#else
---@param ... string|number
---#end
---#if VERSION == 5.1 then
---@return ...Lua.FileResult<true>
---#else
---@return ...Lua.FileResult<Lua.File>
---#end
function file:write(...) end

return io
