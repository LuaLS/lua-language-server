test.includeUri = ls.uri.encode(test.rootPath .. '/include.lua')

test.includeCodes = {}

local indexSource = assert(ls.fs.read(ls.env.ROOT_URI / 'meta/template/tools.lua'))
test.includeCodes.indexTable = assert(indexSource:match('%-%-%-@alias table<[^\r\n]+'))
local indexAst = require 'parser'.parse(test.includeCodes.indexTable)

--- 只加载全局工具模板中的索引表声明，隔离其他库和测试文件。
---@param enableCustomAliases? boolean
---@param resolveModule? VM.ModuleResolver
---@return VM
function test.newIndexVM(enableCustomAliases, resolveModule)
    local vm = ls.vm.create(enableCustomAliases, resolveModule)
    vm:publish(test.includeUri, indexAst)
    return vm
end

test.includeCodes['globalenvironment'] = [[
_G = _ENV
]]

test.includeCodes['stringmethods'] = [[
---@class string: StringMethodFixture
---@class StringMethodFixture
string = {}
---@param self string
---@param start integer
---@return string
function string.sub(self, start) end
]]

test.includeCodes['setmetatable'] = [[
---@generic T: table, MT: table|nil, V
---@overload fun(t: T, (readonly) mt: { __index: fun(self: T, key: any): V }): T & { [any]: V }
---@param t T
---@param (readonly) mt MT
---@return T & MT['__index']
function setmetatable(t, mt) end
]]

test.includeCodes['deprecatedmeta'] = [[
---@class DeprecatedMeta
---@deprecated
---@field old fun()

DeprecatedMeta = {}

---@deprecated
function DeprecatedMeta.init() end
]]

test.includeCodes['select'] = [[
---@overload fun(index: "#", (readonly) ...):integer
---@overload fun<T: any[]>(index: integer, (readonly) ...T):...T
---@nodiscard
function select(...) end
]]

test.includeCodes['tableremove'] = [[
table = {}

---@generic T
---@param list T[]
---@param pos? integer
---@return T
function table.remove(list, pos) end
]]

test.includeCodes['tablemove'] = [[
table = {}

---@generic T: table
---@param a1  T
---@param f   integer
---@param e   integer
---@param t   integer
---@param a2? T
---@return T a2
function table.move(a1, f, e, t, a2) end
]]

test.includeCodes['mathmaxmin'] = [[
math = {}

---@generic Number: number
---@param x Number
---@param ... Number
---@return Number
---@nodiscard
function math.max(x, ...) end

---@generic Number: number
---@param x Number
---@param ... Number
---@return Number
---@nodiscard
function math.min(x, ...) end
]]

test.includeCodes['pcall'] = [[
---@overload async[f] fun<...P, ...R>(f: async fun(...P): (...R), ...P): (true, ...R)
---@overload async[f] fun<...P>(f: async fun(...P), ...P): (false, any)
function pcall(...) end

---@overload async[f] fun<...P, ...R>(f: async fun(...P): (...R), msgh: function, ...P): (true, ...R)
---@overload async[f] fun<...P, H>(f: async fun(...P), msgh: fun(err: any): H, ...P): (false, H)
function xpcall(...) end
]]

test.includeCodes['tonumber'] = [[
---@overload fun<T: number>(e: T):T
---@overload fun(e: string, base?: integer):number?
---@nodiscard
function tonumber(e) end
]]

test.includeCodes['cowrap'] = [[
coroutine = {}

---@generic ...R
---@param f async fun(...): (...R)
---@return async fun(...): (...R)
---@nodiscard
function coroutine.wrap(f) end
]]

test.includeCodes['osdate'] = [[
os = {}

---@class osdate
---@field year  integer|string

---@overload fun(format: "*t", time?: integer):osdate
---@param format? string
---@param time?   integer
---@return string?
---@nodiscard
function os.date(format, time) end
]]

test.includeCodes['tableinsert'] = [[
table = {}

---@generic T
---@overload fun(list: T[], (readonly) value: T)
---@param list T[]
---@param pos integer
---@param (readonly) value T
---@writes list [] value
function table.insert(list, pos, value) end
]]

test.includeCodes['tablepack'] = [[
table = {}

---@param (readonly) ...T any
---@return T & { n: integer }
function table.pack(...) end
]]

test.includeCodes['tableunpack'] = [[
---@generic T: any[]
---@param (readonly) list T
---@param i?   integer
---@param j?   integer
---@return ...T
function table.unpack(list, i, j) end
]]

test.includeCodes['require'] = [[
---@generic T: string
---@param modname T
---@return Lua.Module<T>
function require(modname) end
]]

test.includeCodes['assert'] = [[
---@generic T
---@param (readonly) v? T
---@param (readonly) message? any
---@param (readonly) ... any
---@return T
---@return any ...
---@narrow v
function assert(v, message, ...) end
]]

test.includeCodes['binary'] = [[
---@alias op.add<A: any, B: any> number
---@alias op.add<A: integer, B: integer> integer
]]

test.includeCodes['unary'] = [[
---@alias op.len<A: any> integer
]]

test.includeCodes['type'] = [[
---@overload fun(x: nil): 'nil'
---@overload fun(x: boolean): 'boolean'
---@overload fun(x: number): 'number'
---@overload fun(x: string): 'string'
---@overload fun((readonly) x: table): 'table'
---@overload fun(x: function): 'function'
---@overload fun(x: thread): 'thread'
---@overload fun(x: userdata): 'userdata'
function type(...) end
]]

test.includeCodes['type2'] = [[
---@alias TypeViewMap {
---    [nil]: 'nil',
---    [boolean]: 'boolean',
---    [number]: 'number',
---    [string]: 'string',
---    [table]: 'table',
---    [function]: 'function',
---    [thread]: 'thread',
---    [userdata]: 'userdata',
---}

---@generic T
---@param (readonly) obj T
---@return TypeViewMap[T]
function type(obj) end
]]

test.includeCodes['type3'] = [[
---@alias TypeViewMap {
---    [nil]: 'nil',
---    [boolean]: 'boolean',
---    [number]: 'number',
---    [string]: 'string',
---    [table]: 'table',
---    [function]: 'function',
---    [thread]: 'thread',
---    [userdata]: 'userdata',
---}

---@alias TypeView<T> TypeViewMap[T]

---@generic T
---@param (readonly) obj T
---@return TypeView<T>
function type(obj) end
]]

test.includeCodes['pairs'] = [[
---@generic K, V
---@param (readonly) t table<K, V>
---@return fun((readonly) t: table<K, V>, (readonly) k?: K): K, V
---@return table<K, V>
---@return K?
function pairs(t) end
]]

test.includeCodes['pairslib'] = [[
---@generic T: table, K, V
---@param (readonly) t T
---@return fun((readonly) table: table<K, V>, (readonly) index?: K):K, V
---@return T
function pairs(t) end

---@generic T: table, V
---@param (readonly) t T
---@return fun((readonly) table: V[], i?: integer):integer, V
---@return T
---@return integer i
function ipairs(t) end
]]

test.includeCodes['print'] = [[
---@param (readonly) ... any
function print(...) end
]]

test.includeCodes['collectgarbage'] = [[
---@alias gcoptions
---| "param"
---| "collect"
---| "incremental"
---| "stop"

---@param opt? gcoptions
---@param ... any
function collectgarbage(opt, ...) end
]]

test.includeCodes['packagesearchpath'] = [[
package = { path = '' }

---@param name string
---@param path string
---@param sep? string
---@param rep? string
---@return string? filename
---@return string? errmsg
function package.searchpath(name, path, sep, rep) end
]]

test.includeCodes['ioopen'] = [[
io = {}

---@param filename string
function io.open(filename) end
]]

test.includeCodes['iolib'] = [[
---@class iolib
---@field stdin any
---@field stdout any
---@field stderr any
]]

---@alias Test.IncludeFields { uri: Uri, file: File, scope: Scope }

local includeMethods = {}
includeMethods.__index = includeMethods

---@param self Test.IncludeFields
function includeMethods.close(self)
    self.scope.vm:publish(self.uri, nil)
    self.scope.vm:flushPublications()
    self.file:remove()
end

includeMethods.__close = includeMethods.close

--- 加载生成的内置文件，关闭夹具时撤回快照。
---@async
---@param scope Scope
---@param uri Uri
---@return Test.IncludeFields
function test.openBuiltin(scope, uri)
    local file = ls.file.setServerText(uri, assert(ls.afs.read(uri)))
    assert(scope:awaitSnapshot(uri))
    return setmetatable({ uri = uri, file = file, scope = scope }, includeMethods)
end

--- 根据测试标记创建独立的预定义代码片段文件。
---@param script string
---@param scope Scope
---@return { uri: Uri, file: File, scope: Scope, close: fun(self: table) }?
---@return string? errorMessage
function test.checkInclude(script, scope)
    local buf = {}
    local indexPattern = '%f[%w_]table%s*<'
    local needsIndex = script:find(indexPattern)
    for include in script:gmatch('%-%-!include%s+([%w_]+)') do
        local code = test.includeCodes[include]
        if not code then
            local message = 'Include file not found: ' .. include
            test.failures[#test.failures+1] = message
            return nil, message
        end
        buf[#buf+1] = code
        needsIndex = needsIndex or code:find(indexPattern)
    end
    if needsIndex then
        buf[#buf+1] = test.includeCodes.indexTable
    end

    if #buf == 0 then
        return nil
    end

    local uri = scope.uri / '__test_include.lua'
    assert(not ls.file.get(uri), 'Include file already exists: ' .. uri)
    local file = ls.file.setServerText(uri, table.concat(buf, '\n'))
    local include = setmetatable({ uri = uri, file = file, scope = scope }, includeMethods)
    return include
end
