local snapshot = require 'parser'
local newVM    = ls.vm.create

---@param ast LuaParser.Ast
---@param name string
---@return integer[]
local function findReads(ast, name)
    local targets = {}
    for statement, kind in ipairs(ast.kind) do
        if kind == 'assign' then
            local target = ast.first[statement]
            for _ = 1, ast.data[statement] do
                if not target then
                    break
                end
                targets[target] = true
                target = ast.next[target]
            end
        end
    end
    local reads = {}
    for nodeId, kind in ipairs(ast.kind) do
        if kind == 'read' and ast.data[nodeId] == name and not targets[nodeId] then
            reads[#reads+1] = nodeId
        end
    end
    return reads
end

--- 逐条求值源码中指定名称的读取，同名按出现顺序递增。
---@async
---@param code string
---@param expected { name: string, view: string }[]
---@param options? LuaParser.CompileOptions
local function expectReadViews(code, expected, options)
    local vm = newVM()
    local ast = snapshot.parse(code, options)
    lt.assertEquals(#ast.errors, 0, code)
    vm:publish('test.lua', ast)
    local counters = {}
    for _, case in ipairs(expected) do
        counters[case.name] = (counters[case.name] or 0) + 1
        local reads = findReads(ast, case.name)
        local read = assert(reads[counters[case.name]], case.name)
        local value, complete = vm:evaluate('test.lua', read)
        lt.assertEquals(complete, true, code)
        value = ls.vm.expandAliases(value)
        lt.assertEquals(ls.vm.viewValue(value), case.view, code)
    end
end

--- 断言指定名称的读取求值不完成。
---@async
---@param code string
---@param name string
local function expectIncompleteRead(code, name)
    local vm = newVM()
    local ast = snapshot.parse(code)
    lt.assertEquals(#ast.errors, 0, code)
    vm:publish('test.lua', ast)
    local reads = findReads(ast, name)
    local value, complete = vm:evaluate('test.lua', assert(reads[1]))
    lt.assertEquals(complete, false, code)
    lt.assertEquals(value, nil, code)
end

-- 单值右值在多余位置上是 nil
expectReadViews([[
local a, b = 1
local first, second = a, b
]], {
    { name = 'a', view = '1' },
    { name = 'b', view = 'nil' },
})

-- 多个右值按位置对应，多余变量为 nil
expectReadViews([[
local a, b, c = 1, 'x'
local first, second, third = a, b, c
]], {
    { name = 'a', view = '1' },
    { name = 'b', view = '"x"' },
    { name = 'c', view = 'nil' },
})

-- 未知函数（any）的返回值个数未知：读点求值不完成
expectIncompleteRead([[
---@type any
local f
local a, b, c = f()
local first, second, third = a, b, c
]], 'a')

-- 表上的未知字段当函数调用：同样不完成
expectIncompleteRead([[
---@return table
local function injectBuildScript() end

local dirty_export = injectBuildScript()
local ok, outPaths, err = dirty_export.serializeAndExport({}, 'x')
local first, second, third = ok, outPaths, err
]], 'ok')

-- ---@type 按位置绑定多名 local
expectReadViews([[
---@type integer, boolean
local x, y
local first, second = x, y
]], {
    { name = 'x', view = 'integer' },
    { name = 'y', view = 'boolean' },
})

-- 单类型只绑定第一个变量
expectReadViews([[
---@type integer
local x, y
local first, second = x, y
]], {
    { name = 'x', view = 'integer' },
    { name = 'y', view = 'nil' },
})

-- 注解覆盖右侧推断结果
expectReadViews([[
---@type string?, integer
local x, y = unknownCall()
local first, second = x, y
]], {
    { name = 'x', view = 'string | nil' },
    { name = 'y', view = 'integer' },
})

-- 循环体内首句的 ---@type 也绑定到多值 local 的位置
expectReadViews([[
for i = 1, 10 do
    ---@type string?
    local key, tail = unknownCall()
    local first, second = key, tail
end
]], {
    { name = 'key', view = 'string | nil' },
})

-- 形参读取取 ---@param 声明的类型
expectReadViews([[
---@param u string
local function f(u)
    local first = u
end
]], {
    { name = 'u', view = 'string' },
})

-- 比较结果不收窄实参：被比较的调用不反推形参类型
expectReadViews([[
---@param u string?
---@param key string
---@return any
local function configGet(u, key) end

---@param u string
local function f(u)
    local t = configGet(u, 'k')
    if t == 'v' then
        local first = u
    end
end
]], {
    { name = 'u', view = 'string' },
})

-- 不反推形参类型：未注解的 args 保持 any
expectReadViews([[
---@param u string?
---@param key string
---@return any
local function configGet(u, key) end

---@param a? string
---@param b? string
---@return any
local function calc(a, b) end

local function f(args, other)
    if not args or not other then
        return
    end
    local t = calc(other, args)
    if t == 'x' then
        local first = args
    end
end
]], {
    { name = 'args', view = 'any' },
})

-- `?` 后缀的数组类型并入 nil
expectReadViews([[
---@type integer[]?
local a = unknownCall()
local first = a
]], {
    { name = 'a', view = 'integer[] | nil' },
})

-- `---@narrow` 无类型：调用后视参数为真值
expectReadViews([[
---@type string?
local value
---@param v any
---@narrow v
local function check(v) end
check(value)
use(value)
]], {
    { name = 'value', view = 'string | nil' },
    { name = 'value', view = 'string' },
})

-- `---@narrow` 带类型：调用后按声明类型收窄
expectReadViews([[
---@type string | integer
local value
---@param v any
---@narrow v string
local function toText(v) end
toText(value)
use(value)
]], {
    { name = 'value', view = 'string | integer' },
    { name = 'value', view = 'string' },
})

-- `do` 块内的全局写入对块外读取可见
expectReadViews([[
do
    ProbeDoValue = 1
end
local a = ProbeDoValue
]], {
    { name = 'ProbeDoValue', view = '1' },
})

-- `if` 分支内的全局写入在分支之后同样可见
expectReadViews([[
if true then
    ProbeBranchX = 1
elseif true then
    ProbeBranchY = 2
else
    ProbeBranchZ = 3
end
local a = ProbeBranchX
local b = ProbeBranchY
local c = ProbeBranchZ
]], {
    { name = 'ProbeBranchX', view = '1' },
    { name = 'ProbeBranchY', view = '2' },
    { name = 'ProbeBranchZ', view = '3' },
})

-- `---@return ... # 描述` 不吞换行，签名与调用结果保持
expectReadViews([[
---@return string # path of 'doc.json'
---@return string # path to be documented
function getPathDocUpdate()
    return './', '.'
end
local first, second = getPathDocUpdate()
use(first)
use(second)
]], {
    { name = 'first', view = 'string' },
    { name = 'second', view = 'string' },
})

-- 函数体返回推断：无注解时按 return 位置合并
expectReadViews([[
local function probeValues()
    return 1, 2
end
local first, second = probeValues()
use(first)
use(second)
]], {
    { name = 'first', view = '1' },
    { name = 'second', view = '2' },
})

-- 多个 return 位置按并集合并
expectReadViews([[
local function probeValues(flag)
    if flag then
        return 1, 2
    end
    return 3, 4
end
---@type boolean
local flag
local first, second = probeValues(flag)
local yes, yesValue = probeValues(true)
local no, noValue = probeValues(false)
use(first)
use(second)
use(yes)
use(yesValue)
use(no)
use(noValue)
]], {
    { name = 'first', view = '1 | 3' },
    { name = 'second', view = '2 | 4' },
    { name = 'yes', view = '1' },
    { name = 'yesValue', view = '2' },
    { name = 'no', view = '3' },
    { name = 'noValue', view = '4' },
})

-- 显式 nil 保留槽位
expectReadViews([[
local function probeSparse()
    return nil, 8, nil, 9
end
local first, second, third, fourth = probeSparse()
use(first)
use(second)
use(third)
use(fourth)
]], {
    { name = 'first', view = 'nil' },
    { name = 'second', view = '8' },
    { name = 'third', view = 'nil' },
    { name = 'fourth', view = '9' },
})

-- 末尾调用转发返回值包
expectReadViews([[
local function probeSource()
    return 8, 9
end
local function probeForward()
    return probeSource()
end
local first, second = probeForward()
use(first)
use(second)
]], {
    { name = 'first', view = '8' },
    { name = 'second', view = '9' },
})

-- 可正常退出的路径计入缺值
expectReadViews([[
local function probeOptional(flag)
    if flag then
        return 8
    end
end
---@type boolean
local flag
local first = probeOptional(flag)
local known = probeOptional(true)
use(first)
use(known)
]], {
    { name = 'first', view = '8 | nil' },
    { name = 'known', view = '8' },
})

-- 不可达语句不贡献返回路径
expectReadViews([[
local function probeTail()
    do return 8 end
    ::done::
end
local first = probeTail()
use(first)
]], {
    { name = 'first', view = '8' },
})

expectReadViews([[
local function probeTail()
    do return 8 end
    local unused = 0
end
local first = probeTail()
use(first)
]], {
    { name = 'first', view = '8' },
})

expectReadViews([[
local function probeJump()
    goto done
    do return 8 end
    ::done::
    return 9
end
local first = probeJump()
use(first)
]], {
    { name = 'first', view = '9' },
})

-- 泛型 for 的元素类型来自迭代函数返回
expectReadViews([[
local function probeNext()
    return 1, 2
end
for x, y in probeNext do
    ProbeLoopX = x
    ProbeLoopY = y
end
local a = ProbeLoopX
local b = ProbeLoopY
]], {
    { name = 'ProbeLoopX', view = '1' },
    { name = 'ProbeLoopY', view = '2' },
})

-- 泛型 for 的迭代器来自函数调用返回值
expectReadViews([[
local function probeNext()
    return 1, 2
end
local function probePairs()
    return probeNext
end
for x, y in probePairs() do
    ProbeCallX = x
    ProbeCallY = y
end
local a = ProbeCallX
local b = ProbeCallY
]], {
    { name = 'ProbeCallX', view = '1' },
    { name = 'ProbeCallY', view = '2' },
})

-- 别名泛型按实参实例化
expectReadViews([[
---@alias ProbeGenericFn<T> T[]
---@alias ProbeGenericArray ProbeGenericFn<number>
---@type ProbeGenericArray
local value
local first = value
]], {
    { name = 'value', view = 'number[]' },
})

-- 别名泛型的索引返回
expectReadViews([[
---@alias ProbeIndexFn<T> T['__index']
---@alias ProbeIndexValue ProbeIndexFn<{ __index: 1 }>
---@type ProbeIndexValue
local value
local first = value
]], {
    { name = 'value', view = '1' },
})

-- 类型注解作用于全局赋值：多返回按位置
expectReadViews([[
---@type fun(): (boolean, number)
ProbeTypedFn = xxx

ProbeTypedR1, ProbeTypedR2 = ProbeTypedFn()
local first, second = ProbeTypedR1, ProbeTypedR2
]], {
    { name = 'ProbeTypedR1', view = 'boolean' },
    { name = 'ProbeTypedR2', view = 'number' },
})

-- 类型注解作用于全局赋值：泛型按实参实例化
expectReadViews([[
---@type fun<T>(x: T): T[]
ProbeGenericFn = xxx

ProbeGenericResult = ProbeGenericFn(1)
local first = ProbeGenericResult
]], {
    { name = 'ProbeGenericResult', view = '1[]' },
})

-- ---@generic 声明的函数按实参实例化
expectReadViews([[
---@generic T
---@param x T
---@return T[]
function ProbeDeclaredGeneric(x) end

ProbeDeclaredResult = ProbeDeclaredGeneric(1)
local first = ProbeDeclaredResult
]], {
    { name = 'ProbeDeclaredResult', view = '1[]' },
})
