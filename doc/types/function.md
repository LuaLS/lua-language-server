# LuaLS V4 第 3 篇　函数

[类型系统](README.md) · [文档目录](../README.md) · [English](function.en.md)

[注解速查](#注解速查) · [参数和返回值](#参数和返回值) · [重载](#重载) · [回调](#回调) · [形参推断](#形参推断) · [表参数](#表参数) · [参数补全](advanced.md#参数补全)

## 注解速查

| 注解 | 用途 |
| --- | --- |
| [`@param`](#参数和返回值) | 指定参数的类型 |
| [`@vararg`](#可变参数) | 指定可变参数的类型 |
| [`@return`](#多个返回值) | 指定返回值的类型 |
| [`@overload`](#重载) | 给同一个函数添加其他调用方式 |
| [`@nodiscard`](#要求调用者使用返回值) | 要求调用者使用返回值 |
| [`@async`](#让出协程) | 标明函数可能让出协程 |
| [`@generic`](generic.md#泛型) | 声明泛型参数 |
| [`@narrow`](narrowing.md#收窄参数类型) | 指定函数正常返回后参数的类型 |
| [`@reads`](narrowing.md#根据返回值收窄字段类型) | 根据返回值收窄字段类型 |
| [`@writes`](narrowing.md#声明函数向实参写入的字段) | 指明函数会写入哪些字段 |

| `@param` 属性 | 用途 |
| --- | --- |
| [`readonly`](#只读参数) | 函数只读取表里的字段 |
| [`mutable`](#可能修改表的参数) | 函数可能修改字段或清空数组 |
| [`deferred`](#延迟执行的回调) | 回调可能稍后才执行 |

💡 展开函数的悬浮提示，可以看到参数上的这些属性。

## 参数和返回值

把光标放在还没有签名注解的函数头上，在重构菜单中选择「添加函数注解」。LuaLS 会在函数上方写入参数和能推断出的返回类型。想逐项编辑时，也可以在函数上一行输入 `---`，选择 `@param;@return` 补全。

用 `@param` 指定参数的类型，用 `@return` 指定返回值的类型。

```lua
---@param text string
---@return integer
local function byteCount(text)
    return #text
end

local size = byteCount('hello') -- integer
```

### 可选参数

参数名后面和类型后面都可以写 `?`。两种写法都允许调用者省略参数或传入 `nil`。在函数体内使用参数前，需要考虑它可能为 `nil`。

```lua
---@param name string
---@param title? string
local function greet(name, title)
    print((title or '') .. name)
end

greet('Alice')
greet('Alice', 'Dr. ')
```

如果函数有默认值，可以把它写在参数类型后面。悬浮、签名帮助和补全详情都会显示这个值。

```lua
---@param age integer = 18
local function create(age)
    age = age or 18
    return age + 1
end

create()
```

下面三个参数都可以省略，进入函数时都可能是 `nil`。注解只记录默认值，LuaLS 不会执行表达式或检查默认值的类型。函数仍要自己处理省略的参数。

```lua
---@param a? integer
---@param b integer = 18
---@param c integer?
local function compare(a, b, c) end
```

函数类型和重载也支持默认值。

```lua
---@type fun(limit: integer = 10)
local list

---@overload fun(name: string, limit: integer = 10)
local function search(...) end
```

默认值可以写数字、字符串、布尔值、`nil`、空表、名称或点分名称。用反引号包住其他表达式时，提示会省略外层反引号。

```lua
---@param start number = `os.clock()`
```

### 可变参数

在 `@param` 后面写 `...`，就能指定每个可变参数的类型。

```lua
---@param ... string
local function log(...)
    print(...)
end

log('ready')
log('player', 'joined')
```

💡 为了兼容旧写法，LuaLS 也支持 `@vararg`。上面的 `log` 也可以这样声明。

```lua
---@vararg string
local function log(...) end
```

### 多个返回值

按返回顺序写多个 `@return`，还可以给每个返回值起个名字。

```lua
---@param player { name: string, score: integer }
---@return string name
---@return integer score
local function getInfo(player)
    return player.name, player.score
end

local name, score = getInfo({ name = 'Alice', score = 10 }) -- string, integer
```

如果只写类型，也可以放在同一行，用逗号隔开。

```lua
---@return string, integer
```

### 函数类型

用 `fun` 描述一个函数。括号里写参数，冒号后面写返回值。

```lua
---@type fun(id: integer): string, integer
local getInfo

local name, score = getInfo(1) -- string, integer
```

💡 **给多个变量标注类型**

LuaLS 默认把冒号后面用逗号分隔的类型都当作返回值。如果接下来要写另一个变量的类型，可以用括号把函数类型括起来。

```lua
---@type (fun(): string), integer
local read, count -- read 是函数，count 是整数
```

### 元组的组装和拆包

用 `[]` 把多个类型组装成一个元组，用 `...` 把元组拆成多个参数或返回值。

```lua
fun(pair: [string, integer]) -- 接收一个元组
fun(...[string, integer])    -- 接收两个参数

fun(): [string, integer]     -- 返回一个元组
fun(): ...[string, integer]  -- 返回两个值
```

如果参数个数不固定，可以[用泛型接收参数包](generic.md#用泛型接收参数包)。

### 变长返回值

用 `...:` 表示同一种类型可以重复任意次。

```lua
fun(): ...: string            -- 返回零个或多个字符串
fun(): ...: [string, integer] -- 返回零个或多个元组
```

⚠️ 注意区别，去掉冒号后，`...` 会把元组拆成两个返回值。

```lua
fun(): ...[string, integer] -- 等价于 fun(): string, integer
```

固定长度的元组可以在中间展开，变长数组放在末尾展开。实际用法见 [string.unpack](metaprogramming.md#一个类型可以展开成多个返回值)。

💡 为了兼容 V3，LuaLS 会继续支持把 `...` 写在最后一个返回类型后面。下面两种写法都表示先返回一个整数，再返回零个或多个字符串。

```lua
---@return integer, string ...  # V3

---@return integer, ...: string # V4
```

### 多组返回值

用 `|` 分隔不同的返回结果。一次返回多个值时，用 `...` 展开元组。只返回一个值时，直接写它的类型即可。

```lua
-- 查找坐标，找到时返回两个数字，找不到时返回 nil
---@return ...[number, number] | nil

-- 解析数据，成功时返回 true 和解析结果，失败时返回 false 和错误消息
---@return ...[true, table] | ...[false, string]
```

函数体里的返回值也要符合其中一整组。比如，解析成功时第二个值必须是表，不能搭配失败时的错误消息。

```lua
---@return ...[true, table] | ...[false, string]
local function parse()
    return true, 'failed' -- 第二个值应为 table
end
```

调用方判断解析是否成功后，LuaLS 就能[根据第一个返回值收窄第二个返回值的类型](narrowing.md#收窄同一次调用的其他返回值)。

也可以把每组返回值都写成元组，再展开整个联合。下面两行分别等价于上面的两行。

```lua
---@return ...([number, number] | [nil])
---@return ...([true, table] | [false, string])
```

注意，带冒号的 `...:` 表示[变长返回值](#变长返回值)。下面的函数可以返回任意多个值，每个值都是一个完整的元组或 `nil`。

```lua
---@return ...: [number, number] | nil
```

## 重载

一个函数有多种调用方式时，可以用 `@overload` 分别标注。LuaLS 会根据传入的参数选择对应的返回类型。

比如，不传参数时读取设置，传入字符串时修改设置。下面省略函数实现。

```lua
---@overload fun(): string
---@param value string
---@return boolean
local function setting(value) end

local value = setting()       -- string
local ok = setting('compact') -- boolean
```

如果能从返回值判断参数的类型，还可以[用重载写类型守卫](narrowing.md#用重载写类型守卫)。

### 要求调用者使用返回值

给函数加上 `@nodiscard`，如果调用者丢弃了返回值，LuaLS 就会给出提示。这个标记也适用于写在同一份声明上的所有重载。

在标记后面写明原因，诊断会附上这段说明。如果匹配的重载给出不同原因，诊断只显示通用提示。

```lua
---@nodiscard 请保存计算出的字节数。
---@param text string
---@return integer
local function byteCount(text)
    return #text
end

local size = byteCount('abc') -- integer
byteCount('abc')              -- 警告：discard-returns
```

在声明文件里，类字段可以通过 [`$`](README.md#见证类型) 引用带 `@nodiscard` 的函数。下面的 `getPosition` 要求使用返回值。用冒号调用时，对象会自动传给 `self`。

```lua
---@meta
---@nodiscard
---@param self Item
---@return table
local function position(self) end

---@class Item
---@field getPosition $position
```

### 只要求使用读取结果

如果只有部分调用需要使用返回值，可以在同一个声明文件里分开写。

比如，读取设置时要用到返回值，修改设置时可以忽略返回的成功状态。

```lua
---@meta

---@nodiscard
---@return string
function setting() end

---@param value string
---@return boolean
function setting(value) end
```

在使用这份声明的代码里，只有读取设置时才需要接收返回值。

```lua
local value = setting() -- string
setting('compact')      -- 可以忽略写入结果
```

也可以用 [`$`](README.md#见证类型) 引用一个带 `@nodiscard` 的函数，把它作为重载。可调用的类表也支持这种写法。

```lua
---@nodiscard
---@return string
local function readSetting() end

---@overload $readSetting
---@param value string
---@return boolean
function setting(value) end
```

## 回调

用函数类型标注回调，LuaLS 就能推断出回调参数的类型。

```lua
---@param visit fun(name: string, score: integer)
local function eachPlayer(visit)
    visit('Alice', 10)
end

eachPlayer(function(name, score)
    -- name: string，score: integer
end)
```

回调也可以返回多个值。

```lua
---@param read fun(): string, integer
local function nextPair(read)
    local name, count = read() -- string, integer
    return name, count
end
```

### 延迟执行的回调

如果回调可能稍后才执行，给它加上 `deferred`。

比如，注册回调时用户还在登录状态，等到回调执行时，用户可能已经退出登录了。

```lua
---@class User

---@param (deferred) callback fun()
local function later(callback) end

---@type { user?: User }
local session

if session.user then
    later(function()
        local user = session.user -- User?
    end)
end
```

### 让出协程

用 `@async` 标明函数可能让出协程。如果这取决于传入的回调，就在 `@async` 后写上回调的名字。

```lua
---@async callback
---@param callback async fun()
local function run(callback)
    callback()
end
```

用 `fun` 写同一个签名时，把回调名放在方括号里。

```lua
---@type async[callback] fun(callback: async fun())
local run
```

`deferred` 说明回调什么时候执行，`async` 说明调用时能否让出协程。两者可以一起使用。

## 形参推断

### 根据实参推断

如果一个局部函数只在一处调用，LuaLS 可以根据传入的实参推断形参的类型。

```lua
local function show(player)
    print(player.name) -- 输入 player. 时补全 name 和 score
end

show({ name = 'Alice', score = 10 })
```

💡 如果用 `@param` 指定了形参的类型，LuaLS 会优先使用你写的类型，包括 `any`。

### 根据回调签名推断

如果函数有多个[重载](#重载)，LuaLS 还可以根据其他实参选出对应的回调签名。比如，下面两个事件的回调收到的数据不同。

```lua
---@overload fun(event: 'login', cb: fun(e: { id: integer }))
---@overload fun(event: 'chat', cb: fun(e: { text: string }))
local function on(...) end

on('login', function(e)
    local id = e.id     --> integer
end)

on('chat', function(e)
    local text = e.text --> string
end)
```

### 让回调参数跟随 `self` 的类型

用同一个[泛型](generic.md#泛型函数)标注 `self` 和回调参数，LuaLS 就能根据 `self` 的类型推断回调参数的类型。比如，父类和子类调用同一个方法时，回调参数的类型也跟着变。

```lua
---@class Parent
local Parent = {}

---@generic T
---@param self T
---@param callback fun(value: T)
function Parent:visit(callback) end

---@class Child: Parent
local Child = {}

Parent:visit(function(value) end) -- value: Parent
Child:visit(function(value) end)  -- value: Child
```

## 表参数

下面的表里原本只有名字。调用 `fill` 后，试着读取名字和编号。

```lua
---@param t table
local function fill(t) end

local data = { name = 'Alice' }
fill(data)

local name = data.name -- 'Alice'
local id   = data.id   -- any
```

默认情况下，LuaLS 会认为 `fill` 可能给表添加了字段，所以读取新字段 `id` 时得到的是 `any`。已有字段 `name` 的类型保持不变。给参数加上 `mutable` 也一样。

这条规则只适用于没有类型注解、始终指向同一张表的局部变量。如果指定了表类型或类名，LuaLS 就按声明检查字段。

| 参数标记 | 函数可以修改字段 | 调用后保留字段判空和数组长度判断 | 调用后允许读取新增的未知字段 |
| --- | --- | --- | --- |
| 默认 | 是 | 是 | 是 |
| `readonly` | 否 | 是 | 否 |
| `mutable` | 是 | 否 | 是 |

### 只读参数

给参数加上 `readonly`，表示函数只读取传入的表。

```lua
---@param (readonly) t table
local function inspect(t)
    print(t)
end

local data = { name = 'Alice' }
inspect(data)
local name = data.name -- 'Alice'
```

💡 **只读的是传进来的那张表**

```lua
---@param (readonly) t table
local function inspect(t)
    t = {}   -- 让参数指向一张新表
    t.id = 1 -- 可以修改新表
end
```

只读限制只管第一层字段，子表可以单独修改。

### 可能修改表的参数

如果函数可能清空字段或数组，给参数加上 `mutable`。调用后，LuaLS 会提醒你重新检查字段或数组长度。

```lua
---@param (mutable) box { item?: string }
local function clear(box)
    box.item = nil
end

---@param box { item?: string }
local function use(box)
    if not box.item then return end
    local before = box.item -- string
    clear(box)
    local after = box.item  -- string?
end
```

💡 **在函数类型里标记参数**

把标记写在参数名前面。

```lua
---@type fun((readonly) t: table)
local inspect

---@type fun((mutable) t: table)
local clear

---@type fun((deferred) callback: fun())
local register
```
