# LuaLS V4 第 1 篇　类型系统入门

[文档目录](../README.md) · [配置](../configuration.md) · [元编程](metaprogramming.md) · [English](README.en.md)

类型注解描述值、调用和返回结果之间的关系。LuaLS 用这些信息做补全、跳转和诊断。注解不会改变程序运行时的值。缺少信息时，部分推断结果会退回 `any`。

[推荐阅读顺序](#推荐阅读顺序) · [注解速查](#注解速查)

## 快速开始

用 `@param` 标注参数类型，用 `@return` 标注返回值类型。

```lua
---@param text string
---@return integer
local function byteCount(text)
    return #text
end

local size = byteCount('hello')
--    ^^^^
--    integer

byteCount(123)
--        ^^^
--        警告：这里需要 string，传入的是 integer（type-param-mismatch）
```

### 长注释里的注解

在 Lua 长注释开头写一个 `@` 和已知的 LuaCats 标签。每个长注释写一条注解。相邻注解可以放在同一行，也可以分行写。

```lua
--[[@generic T]] --[[@param x T]] --[[@return T]]
local function identity(x) return x end
```

同时声明多个局部变量时，把 `@type` 放在对应变量名后面。类型以 `]` 结尾时，可以用带等号的长括号，避免提前结束注释。

```lua
local width --[[@type integer]], name --[[@type string]]
local names --[=[@type string[]]=]
```

## 值和组合类型

### 内置基础类型

| 类型 | 含义 |
| --- | --- |
| `nil` | 只有一个值 `nil` |
| `boolean` | 布尔值，`true` 或 `false` |
| `number` | 数字，包括整数和浮点数 |
| `integer` | 整数 |
| `float` | 浮点数 |
| `string` | 字符串 |
| `table` | 表 |
| `function` | 函数 |
| `thread` | 协程，如 `coroutine.create` 返回的协程 |

有时你只关心一个值是否为 `nil`，或者它在条件判断中算真还是假。

| 类型 | 含义 |
| --- | --- |
| `any` | 任意值，包括 `nil` |
| `unknown` | 除 `nil` 以外的任意值，包括 `false` |
| `truly` | 条件为真的值，包括零和空字符串 |
| `falsy` | 条件为假的值，只有 `false` 和 `nil` |
| `never` | 空类型，没有任何值属于这个类型 |

为 C 库或 LuaJIT 写注解时，还可以用到以下类型。

| 类型 | 含义 |
| --- | --- |
| `userdata` | C 创建的对象，如文件句柄 |
| `lightuserdata` | 轻量用户数据，表示一个 C 指针 |
| `cdata` | LuaJIT 的 C 数据，包括长整数和虚数 |
| `imaginary` | LuaJIT 的虚数 |

### 问号 `?`

在类型后面加上 `?`，表示这个值也可以是 `nil`。比如 `string?` 就是 `string | nil` 的简写。

在参数名或字段名后面加上 `?`，表示调用时可以省略这个参数，或在建表时省略这个字段。

```lua
---@param user { name?: string }
---@param fallback? string
---@return string?
local function getName(user, fallback)
    return user.name or fallback
end

local name = getName({})
--    ^^^^
--    string?
```

### 猜测类型

悬浮提示里的 `~` 表示这个类型是 LuaLS 猜测出来的。

比如，看到你调用 `sub`，LuaLS 会猜测 `s` 是字符串，并为你补全其他字符串方法。

```lua
local function trim(s) -- s: string~
    return s:sub(2)    --> string~
end
```

猜测类型用于提供补全、悬浮和参数提示，不参与类型检查。

#### 问号和波浪号

`?` 表示值可能是 `nil`。`?~` 表示只有 `nil` 是猜测出来的。

比如，`tonumber` 把十六进制字符串转换成整数，转换失败时返回 `nil`。

```lua
---@param text string
local function readByte(text)
    local n = tonumber(text, 16) --> integer?~
    return string.char(n)        -- 如果是 integer?，LuaLS 会提醒你先判空
end
```

LuaLS 在检查赋值、传参和返回值时，只检查类型中已经确定的部分。

| 悬浮提示 | 已确定的部分 | 猜测的部分 |
| --- | --- | --- |
| `string?` | `string`、`nil` | 无 |
| `string?~` | `string` | `nil` |
| `(string?)~` | 无 | `string`、`nil` |
| `string~?` | `nil` | `string` |

💡 `string?~[]` 表示数组里的元素可能是 `nil`，`string[]?~` 表示数组本身可能是 `nil`。

### `any` 和 `unknown?` 有什么区别？

两者都能接受任意值，包括 `nil`。读取字段时，LuaLS 会提醒你先对 `unknown?` 判空。用 `any` 则会跳过这项检查。

```lua
---@param a any
---@param b unknown?
local function run(a, b)
    a.run()
    b.run()
--  ^
--  可能是 nil（type-need-check-nil）

    if b ~= nil then
        b.run()
--      ^
--      unknown
    end
end
```

### 字面量类型

`string` 表示任意字符串，`'read'` 只表示字符串 `'read'`。数字和布尔值也可以直接用作类型。

```lua
---@type 'read'
local mode = 'read'

---@type 200
local status = 200

---@type true
local enabled = true
```

### 联合类型

用 `|` 连接多个类型，表示其中任意一种都可以。比如，查找玩家时既可以传编号，也可以传名字。

```lua
---@param player integer | string
local function findPlayer(player) end

findPlayer(42)
findPlayer('Alice')
```

也可以直接列出可选的值，LuaLS 会在输入参数时提供补全。

```lua
---@param mode 'read' | 'write' | 'append'
local function open(mode) end

open('')
--    ^ 补全：read、write、append
```

关于 `|` 的更多用法，参见[参数补全](advanced.md#参数补全)。

用 [`@alias`](class.md#类型别名) 给类型起个名字，就可以在其他注解里复用它。

### 交叉类型

用 `&` 对两张表取交集，结果包含两边的所有字段。

```lua
---@alias Point { x: integer } & { y: integer }
--        ^^^^^
--        { x: integer, y: integer }
```

遇到同名字段时，LuaLS 会对这两个字段的类型取交集。

```lua
---@alias A { x: integer? } & { x: integer } -- { x: integer }
---@alias B { x: string }   & { x: integer } -- { x: never }
```

### 差集

```lua
---@alias Active ('ready' | 'busy' | 'closed') - 'closed'
--        ^^^^^^
--        'ready' | 'busy'
```

运算优先级从高到低依次为 `-`、`&`、`|`，可以用括号改变运算顺序。

### 表

用 `{}` 列出表里的字段和它们的类型。

```lua
---@alias Player { name: string, score: integer }
---@type Player
local player = { name = 'Alice', score = 42 }
```

方括号里可以写键的类型。比如，队伍有一个名字，还可以用整数下标查找队员。

```lua
---@alias Team { name: string, [integer]: Player }
---@type Team
local team = { name = 'Blue', [1] = player }
```

省略字段类型时，默认为 `unknown`。

```lua
---@alias Data { id, note?, [integer] }
--        ^^^^
--        { id: unknown, note?: unknown, [integer]: unknown }
```

💡 **指定字段的默认类型**

用 `[any]` 给其他字段指定默认类型。

```lua
---@type { timeout: integer, [any]: boolean }
local options = { timeout = 3, debug = true, retry = false }
--                ^^^^^^^      ^^^^^         ^^^^^
--                integer      boolean       boolean
```

💡 **禁止额外字段**

把默认类型设为 `never`，表就只接受列出的字段。

```lua
---@type { timeout: integer, [any]: never }
local options = { timeout = 3 } -- 只接受 timeout
```

也可以用索引限制字典的键和值。允许的键不必全部出现。

```lua
---@alias State 'ready' | 'running'
---@type { [State]: number, [any]: never }
local scores = { ready = 1 }
scores = { running = false } -- 值应为数字
scores = { other = 2 }       -- 不允许这个键
```

### 数组

在元素类型后面加上 `[]` 就是数组类型。

```lua
---@alias Players Player[] -- 每个元素都是 Player
```

空表可以用来初始化数组。数组可以有额外的具名字段。只有具名字段的非空表或只有字符串键的字典不能当作数组。要给一组元素加上类名和字段，可以让类继承数组。

```lua
---@class Team: Player[]
---@field name string
```

💡 **取出数组元素后判空**

想让 LuaLS 提醒你在访问元素的字段前判空，可以在元素类型后加上 `?`。

```lua
---@param players Player?[]
local function show(players)
    local player = players[1] -- Player?
    if player == nil then return end
    print(player.name)        -- player 是 Player
end
```

把 `?` 写在 `[]` 后面，表示数组本身可以是 `nil`。

```lua
---@alias OptionalPlayers Player[]? -- Player[] 或 nil
```

### 字典

字典用[泛型别名](generic.md#泛型) `table<K, V>` 表示，`K` 是键的类型，`V` 是值的类型。

```lua
---@alias Scores table<string, integer>
--        ^^^^^^
--        { [string]: integer }
```

### 元组

用方括号按顺序列出每个元素的类型。

```lua
---@alias Entry [string, integer] -- 第一个元素是字符串，第二个是整数
```

元组只接受声明过的位置。下面两种写法都会收到警告。如果还需要具名字段，可以用交集明确写出来。

```lua
---@type Entry
local extra = { 'item', 1, 2 }       -- 多了第三项
---@type Entry
local named = { 'item', 1, id = 2 }  -- 没有声明 id

---@type Entry & { id: integer }
local valid = { 'item', 1, id = 2 }
```

LuaLS 会检查元组的越界读写和追加操作。需要增减元素时，请使用数组。`Entry[2]` 取的是第二项的类型 `integer`。

```lua
---@type [integer, integer]
local point = { 10, 20 }
point[3] = 30            -- 越界
table.insert(point, 30)  -- 不能向固定长度的元组追加元素
```

写重载和泛型时，经常需要把多个类型组装成元组，或把元组拆成参数或返回值。详见[元组的组装和拆包](function.md#元组的组装和拆包)。

### 取字段

在方括号里写上字段名或下标，就能取出对应的类型。

```lua
---@alias Name Player['name']   --> string
---@alias Score Player['score'] --> integer
---@alias First Entry[1]        --> string
```

方括号里也可以写键的类型。匹配多个字段时，结果是这些字段类型的联合。

```lua
---@alias Value Player[string] --> string | integer
---@alias Key 'name' | 'score'
---@alias Selected Player[Key] --> string | integer
```

### 见证类型

用 `$` 获取一个变量的类型。

```lua
---@type string
local name

---@type $name
local other -- string
```

也可以直接复用函数的类型。

```lua
---@param x number
---@return string
local function convert(x) end

---@type $convert
local fn

local result = fn(1) --> string
```

### 函数

用 `fun` 表示函数类型，括号里写参数，冒号后面写返回值。

```lua
---@type fun(player: Player): string, integer
local getInfo

local name, score = getInfo(player) --> string, integer
```

更多写法见[函数](function.md)，包括多返回值、重载和回调。

## 推荐阅读顺序

1. [类型系统入门](#快速开始)　从第一个函数注解开始，了解基础类型和类型运算。
2. [类、字段与类型别名](class.md)　给表定义类，声明字段、方法和继承关系，用别名给类型起名字。
3. [函数](function.md)　给函数和回调写签名，了解[形参推断](function.md#形参推断)和重载。
4. [泛型和工具类型](generic.md)　让返回值类型随实参变化，或从已有类型派生新类型。
5. [类型收窄](narrowing.md)　用 `narrow` 保留字段的子类信息，用 `@narrow` 声明函数检查后的参数类型。
6. [模块与加载](module.md)　在文件间共享类型，为模块和自定义加载函数写声明。
7. [高级篇](advanced.md)　用类工厂声明类，自定义函数参数的补全选项。
8. [元编程](metaprogramming.md)　用 Lua 计算类型，例如[实现可选字段](metaprogramming.md#自己写一个-partial)和[计算多个返回值](metaprogramming.md#一个类型可以展开成多个返回值)。

## 注解速查

### 类型与类

| 注解 | 用途 | 相关用法 |
| --- | --- | --- |
| [`@type`](class.md#声明类) | 指定变量的类型 | [表](#表) · [数组](#数组) · [函数](function.md#函数类型) |
| [`@as`](narrowing.md#指定表达式的类型) | 指定当前表达式的类型 | 只影响这一次使用 |
| [`@cast`](narrowing.md#修改变量或字段的类型) | 修改变量或字段的类型 | 添加或移除联合类型的成员 |
| [`@alias`](class.md#类型别名) | 给类型起个名字 | [联合类型](#联合类型) · [交叉类型](#交叉类型) |
| [`@enum`](class.md#枚举) | 用表的值或键声明枚举 | `@enum(key)` 取键 |
| [`@class`](class.md#声明类) | 声明类 | [继承](class.md#继承) · [类属性](class.md#注解速查) |
| [`@operator`](class.md#运算符重载) | 声明运算符的参数和返回类型 | [运算符速查](class.md#运算符速查) |
| [`@field`](class.md#声明类) | 声明类的字段 | [可见性](class.md#可见性) · [只读](class.md#只读字段) · [读写类型](class.md#分别指定读写类型) |
| [`@public`](class.md#独立的可见性注解)、[`@private`](class.md#独立的可见性注解)、[`@protected`](class.md#独立的可见性注解)、[`@package`](class.md#独立的可见性注解) | 指定谁可以访问成员 | [访问范围](class.md#可见性) |
| [`@declareclass`](advanced.md#用函数声明类) | 用函数声明类 | [指定父类](advanced.md#创建类时指定父类) · [注入字段](advanced.md#给创建的类注入字段) |

### 函数注解

| 注解 | 用途 | 相关用法 |
| --- | --- | --- |
| [`@param`](function.md#参数和返回值) | 指定参数的类型 | [可选参数](function.md#可选参数) · [可变参数](function.md#可变参数) · [参数补全](advanced.md#参数补全) |
| [`@vararg`](function.md#可变参数) | 指定可变参数的类型 | 也可以用 `@param ...` |
| [`@return`](function.md#多个返回值) | 指定返回值的类型 | [变长返回值](function.md#变长返回值) · [多组返回值](function.md#多组返回值) · [泛型包](generic.md#泛型包) |
| [`@overload`](function.md#重载) | 给函数添加其他调用方式 | [类型守卫](narrowing.md#用重载写类型守卫) |
| [`@generic`](generic.md#泛型) | 声明类型参数 | [工具类型](generic.md#工具类型) |
| [`@nodiscard`](function.md#要求调用者使用返回值) | 要求调用者使用返回值 | [只标记部分重载](function.md#只要求使用读取结果) |
| [`@async`](function.md#让出协程) | 标明函数可能让出协程 | [回调](function.md#回调) |
| [`@narrow`](narrowing.md#收窄参数类型) | 指定函数正常返回后参数的类型 | [类型守卫](narrowing.md#用重载写类型守卫) |
| [`@reads`](narrowing.md#根据返回值收窄字段类型) | 根据返回值收窄字段类型 | [调用时指定字段名](narrowing.md#调用时指定字段名) |
| [`@writes`](narrowing.md#声明函数向实参写入的字段) | 指明函数会写入哪些字段 | [写入一个字段](narrowing.md#写入一个字段) · [追加数组元素](narrowing.md#自己写一个追加函数) |

### 模块、版本与诊断

| 注解 | 用途 |
| --- | --- |
| [`@import`](module.md#导入类型) | 从其他文件或库导入类型 |
| [`@meta`](module.md#模块声明) | 标记声明文件，指定模块名 |
| [`@version`](module.md#给第三方库标明版本) | 指定哪些版本可以使用这个 API |
| [`@see`](module.md#引用类型或成员) | 引用类型或成员 |
| [`@deprecated`](module.md#标记已弃用的接口) | 标记已弃用的接口 |
| [`@module`（V3）](module.md#给自己的加载函数加注解) | 查看如何改用 `Lua.Module` |
| [`@diagnostic`](../configuration.md#用注解控制诊断) | 在代码里关闭或恢复诊断 |

### 元编程

| 注解 | 用途 |
| --- | --- |
| [`@@@ alias`](metaprogramming.md#用-lua-计算类型) | 用 Lua 代码计算类型别名 |
| [`@value`](metaprogramming.md#用-lua-计算类型) | 用 Lua 代码计算别名的类型 |
| [`@completion`](metaprogramming.md#自定义补全悬浮和跳转) | 提供补全项 |
| [`@hover`](metaprogramming.md#自定义补全悬浮和跳转) | 提供悬浮说明 |
| [`@definition`](metaprogramming.md#自定义补全悬浮和跳转) | 指定跳转到定义的位置 |
| [`@tag`](metaprogramming.md#给函数加标签) | 给函数加标签，供诊断规则使用 |
| [`@@@diagnostic`](metaprogramming.md#自定义诊断) | 自定义诊断规则 |
