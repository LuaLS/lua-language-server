---@meta table

---#DES 'table'
---@class Lua.TableLib
table = {}

---#DES 'table.concat'
---@param (readonly) list any[]
---@param sep? string
---@param i?   integer
---@param j?   integer
---@return string
---@nodiscard
function table.concat(list, sep, i, j) end

---@version 5.5
---#DES 'table.create'
---@param nseq integer
---@param nrec? integer
---@return table
---@nodiscard
function table.create(nseq, nrec) end

---#DES 'table.insert'
---@generic T
---@overload fun(list: T[], (readonly) value: T)
---@param list T[]
---@param pos integer
---@param (readonly) value T
---@writes list [] value
function table.insert(list, pos, value) end

---@version 5.1, JIT
---#DES 'table.maxn'
---@param (readonly) table table
---@return integer
---@nodiscard
function table.maxn(table) end

---@version 5.3, 5.4, 5.5, JIT
---#DES 'table.move'
---@generic T: table
---@param a1  T
---@param f   integer
---@param e   integer
---@param t   integer
---@param a2? T
---@return T a2
function table.move(a1, f, e, t, a2) end

---@version 5.2, 5.3, 5.4, 5.5
---#DES 'table.pack'
---@param (readonly) ...T any
---@return T & { n: integer }
---@nodiscard
function table.pack(...) end

---#DES 'table.remove'
---@generic T
---@overload fun<A: any[]>((mutable) list: A, pos: 1): A[1]
---@overload fun((mutable) list: T[]): T
---@param (mutable) list T[]
---@param pos integer
---@return T?
function table.remove(list, pos) end

---@version 5.1
---#DES 'table.setn'
---@deprecated
---@param list table
---@param n integer
---@return never
function table.setn(list, n) end

---#DES 'table.sort'
---@generic T
---@param (mutable) list T[]
---@param comp? fun(a: T, b: T):boolean
function table.sort(list, comp) end

---@version 5.2, 5.3, 5.4, 5.5
---#DES 'table.unpack'
---@generic T: any[], I: integer = 1, J: integer = nil
---@param (readonly) list T
---@param i?   I
---@param j?   J
---@return ...Lua.Unpack<T, I, J>
---@nodiscard
function table.unpack(list, i, j) end

---@version 5.1, JIT
---#DES 'table.foreach'
---@generic T
---@param (readonly) list any
---@param callback fun(key: any, value: any):T|nil
---@return T|nil
---@deprecated
function table.foreach(list, callback) end

---@version 5.1, JIT
---#DES 'table.foreachi'
---@generic T
---@param (readonly) list any
---@param callback fun(key: integer, value: any):T|nil
---@return T|nil
---@deprecated
function table.foreachi(list, callback) end

---@version 5.1, JIT
---#DES 'table.getn'
---@generic T
---@param (readonly) list T[]
---@return integer
---@nodiscard
---@deprecated
function table.getn(list) end

return table
