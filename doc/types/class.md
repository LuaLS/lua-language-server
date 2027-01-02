# LuaLS V4 第 2 篇　类、字段与类型别名

[类型系统](README.md) · [文档目录](../README.md) · [English](class.en.md)

[注解速查](#注解速查) · [声明类](#声明类) · [方法](#方法) · [继承](#继承) · [类和普通表](#类和普通表) · [字段](#字段) · [类型别名](#类型别名) · [运算符重载](#运算符重载) · [枚举](#枚举) · [高级篇 · 类工厂](advanced.md#类工厂)

## 注解速查

| 注解 | 用途 |
| --- | --- |
| [`@class`](#声明类) | 声明类 |
| [`@field`](#声明类) | 声明字段 |
| [`@type`](#声明类) | 指定变量的类型 |
| [`@alias`](#类型别名) | 给类型起个名字 |
| [`@enum`](#枚举) | 用表的值或键声明枚举 |
| [`@operator`](#运算符重载) | 声明运算符的参数和返回类型 |

| `@class` 属性 | 用途 |
| --- | --- |
| [`local`](module.md#导入类型) | 让类名只在当前文件内可见 |
| [`shape`](#按字段匹配shape) | 让类像普通表一样按字段匹配 |
| [`exact`](#限定类的成员exact) | 限定类的成员 |

| `@field` 属性 | 用途 |
| --- | --- |
| [`public`](#可见性) | 任何地方都可以访问 |
| [`private`](#可见性) | 只有当前类可以访问 |
| [`protected`](#可见性) | 当前类和子类可以访问 |
| [`package`](#可见性) | 声明所在的文件内可以访问 |
| [`readonly`](#只读字段) | 只在构造时赋值 |
| [`get`](#分别指定读写类型) | 指定读取字段时的类型 |
| [`set`](#分别指定读写类型) | 指定写入字段时的类型 |
| [`narrow`](narrowing.md#收窄字段类型) | 尽可能将此字段推断为子类 |

| `@alias` 属性 | 用途 |
| --- | --- |
| [`local`](module.md#导入类型) | 让别名只在当前文件内可见 |
| [`transparent`](#透明别名transparent) | 在悬浮提示中自动展开别名 |
| [`partial`](#分多次声明别名partial) | 允许分多次声明同一个别名 |

## 声明类

用 `@class` 声明类，用 `@field` 声明字段，用 `@type` 指定变量的类型。

```lua
---@class Player
---@field id integer
---@field name string
---@field score? integer

---@type Player
local player = { id = 1, name = 'Alice' }

local name = player.name   -- string
local score = player.score -- integer?
```

💡 **给已有的类补充字段**

同一个类可以分多次声明，LuaLS 会合并同名类的成员。比如，排行榜模块可以给 `Player` 补一个排名字段。

```lua
---@class Player
---@field rank? integer
```

## 方法

把 `@class` 写在表的定义上方。用冒号定义方法时，LuaLS 会推断出 `self` 的类型。

```lua
---@class Counter
local Counter = { value = 0 }

---@param n integer
function Counter:add(n)
    self.value = self.value + n
--  ^^^^
--  Counter
end
```

LuaLS 可以从表里的初值和方法定义中推断出 `value` 和 `add`，这两个成员都可以直接参与补全。

### 独立的可见性注解

在方法定义上方单独写一行[可见性](#可见性)注解，就能指定谁可以调用这个方法。多个注解可以分行写。

```lua
---@private
function Counter:reset() end -- 只有 Counter 可以调用

---@private
---@package
function Counter:save() end  -- Counter 和本文件中的代码都可以调用
```

## 继承

在类名后面写上冒号和父类名。LuaLS 会为子类补全父类的字段和方法，也允许把子类实例传给接受父类的函数。

⚠️ 注解只告诉 LuaLS 哪个类继承了哪个类。运行时的继承逻辑需要你自己实现。

```lua
---@class VipPlayer: Player
---@field level integer

---@param player VipPlayer
local function show(player)
    print(player.name)  -- string，继承自 Player
    print(player.level) -- integer
end
```

有多个父类时，用逗号隔开。

```lua
---@class Button: Widget, Clickable
```

## 类和普通表

### 按字段匹配（shape）

加上 `shape` 后，这个类就和普通表一样，按字段匹配。

```lua
---@class (shape) HasId
---@field id integer
```

### 严格检查（strictClassCheck）

默认情况下，普通表的字段符合要求，就可以当作类实例传给函数。开启严格检查后，LuaLS 还会检查传入的变量是否属于这个类或它的子类。

比如，下面两张表的字段完全一样，只有第二张表声明了类型。

```lua
---@param player Player
local function join(player) end

local data = { id = 1, name = 'Alice' }

---@type Player
local player = { id = 1, name = 'Alice' }

join(data)                       -- 仅默认模式允许
join(player)                     -- 两种模式都允许
join({ id = 1, name = 'Alice' }) -- 直接创建实例，两种模式都允许
```

💡 LuaLS 把 `table` 视为宽泛类型。无论是 LuaLS 推断出变量的类型为 `table`，还是你手动标注为 `table`，两种模式下都可以把它传给 `join`。

在 `.luarc.json` 中开启严格检查，赋值和传参时都会生效。

```json
{
    "type.strictClassCheck": true
}
```

### 分步构造

创建实例时，可以分几次填好字段。LuaLS 只检查已经填好的部分。

比如，先填编号，再补上名字，最后把玩家放进列表。

```lua
---@type Player[]
local players = {}

local data = { id = 1 }
data.name = 'Alice'

players[1] = data -- 就算开启了严格检查，也可以这样写
players[2] = data -- 但是第二次放进去时就会给出警告
```

在同一个函数里，只要 `data` 一直指向最初创建的表，LuaLS 就把第一次放入列表看作创建玩家的最后一步。但 `data` 本身仍是普通表，第二次就按普通表检查。

💡 如果还要把 `data` 传给其他要求 `Player` 的函数，可以在创建时就标明它的类型。

```lua
---@type Player
local data = { id = 1 }
data.name = 'Alice'

players[1] = data
join(data) -- 就算开启了严格检查，也可以这样写
```

### 用函数创建实例

用 `@return` 告诉 LuaLS，调用这个函数会得到哪个类的实例。

比如，`createPlayer` 可以直接返回一张普通表。

```lua
---@param id integer
---@param name string
---@return Player
local function createPlayer(id, name)
    return { id = id, name = name }
end

local player = createPlayer(1, 'Alice') -- Player
```

即使开启严格检查，直接返回的普通表和 `shape` 实例也可以按字段匹配。LuaLS 会检查字段名和数字下标对应的值。

### 指定基础类型

类的基础类型默认是 `table`。如果 C 库用 `userdata` 表示实例，可以在类名后面写明。

比如，下面的 `File` 从父类继承了基础类型。用 `type` 判断一下，就能区分它和用表实现的 `MockFile`。

```lua
---@class MockFile
---@class Handle: userdata
---@class File: Handle

---@param file MockFile | File
local function read(file)
    if type(file) == 'table' then
        return file -- MockFile
    end
    return file     -- File
end
```

标准库的 `Lua.File`、LuaJIT 的 `Lua.FFINamespace` 和 `Lua.StringBuffer` 都是 `userdata`。

## 字段

想在其他函数里也能补全子类的成员，见[用 `narrow` 收窄字段类型](narrowing.md#收窄字段类型)。

### 限定类的成员（exact）

默认情况下，LuaLS 能从赋值推断出类的字段。加上 `exact` 后，字段要用 `@field` 声明。

比如，下面两个类都在方法里给 `enabled` 赋值。把鼠标分别放在 `x` 和 `y` 上，就能看到区别。

```lua
---@class Switch
local Switch = {}

function Switch:enable()
    self.enabled = true
end

---@class (exact) ExactSwitch
local ExactSwitch = {}

function ExactSwitch:enable()
    self.enabled = true
end

---@type Switch
local a
---@type ExactSwitch
local b

a:enable() -- function Switch:enable()
b:enable() -- function ExactSwitch:enable()

local x = a.enabled
--    ^ local x: true

local y = b.enabled
--    ^ local y: any
```

### 可见性

在字段名前加上可见性标记，就能指定谁可以访问这个字段。要指定谁可以调用方法，见[独立的可见性注解](#独立的可见性注解)。

```lua
---@class Account
---@field private balance integer              -- 只有 Account 可以访问
---@field (protected, package) owner string    -- Account、子类和本文件都可以访问
```

多个标记写在同一对括号里，满足其中一项就可以访问。

| 标记 | 谁可以访问 |
| --- | --- |
| `public` | 任何地方 |
| `private` | 当前类 |
| `protected` | 当前类及其子类 |
| `package` | 声明所在的文件 |

### 只读字段

如果一个字段只在创建对象时赋值，可以把它标为 `readonly`。

```lua
---@class Item
---@field (readonly) id integer

---@type Item
local item = { id = 1 } -- 创建时指定编号
```

### 分别指定读写类型

同一个字段可以用 `set` 指定写入的类型，用 `get` 指定读出的类型。

比如，计时器允许你写入时间字符串，读出来的是毫秒数。

```lua
---@class Timer
---@field (set) timeout string
---@field (get) timeout integer

---@param timer Timer
local function start(timer)
    timer.timeout = '2s'     -- 写入 string
    local ms = timer.timeout -- 读出 integer
end
```

⚠️ 单位转换由计时器自己实现。

索引字段也可以分别声明读写类型。比如，读取一个键得到子节点，写入时传入整数。

```lua
---@class Tree
---@field (get) [string] Tree
---@field (set) [string] integer

---@param tree Tree
---@param key string
local function visit(tree, key)
    tree[key] = 1
    local child = tree[key] -- child 的类型是 Tree
end
```

### 未声明的实例字段

在方法里给 `self` 的字段赋值，LuaLS 就能推断出这个字段的类型。

比如，加载窗口标题时，`find` 可能返回 `nil`。在其他方法里，LuaLS 默认假定标题已经加载成功。

```lua
---@class Window
local Window = {}

---@param find fun(): string?
function Window:load(find)
    self.title = find()
    local title = self.title -- string?
end

function Window:show()
    local title = self.title -- string
end
```

LuaLS 会在赋值处用 `type-assumed-initialized` 提示这个假设。

💡 **让所有方法都检查空值**

如果窗口可以没有标题，把它声明为可选字段。这样在 `show` 里读到的也是 `string?`。

```lua
---@class Window
---@field title? string
```

### 类和表的交集

类和表取交集时，字段的处理方式和[两张表取交集](README.md#交叉类型)一样。结果也会保留类的方法。

比如，`Player` 的 `score` 是可选字段，到了 `RankedPlayer` 里就成了必填字段。

```lua
---@alias RankedPlayer Player & { score: integer }

---@param player Player
---@param ranked RankedPlayer
local function compare(player, ranked)
    local a = player.score -- integer?
    local b = ranked.score -- integer
end
```

## 运算符重载

用 `@operator` 告诉 LuaLS，类的实例参与运算时会得到什么类型。比如，两个向量相加得到向量，向量乘以数字也得到向量。

```lua
---@class Vector
---@operator add(Vector): Vector
---@operator mul(number): Vector
---@operator unm: Vector

---@param a Vector
---@param b Vector
local function example(a, b)
    local sum = a + b      --> Vector
    local scaled = a * 2   --> Vector
    local opposite = -a    --> Vector
end
```

写在 `@class` 下面时，可以省略第一个操作数的类型，LuaLS 会用当前类补上。也可以写全两个操作数，比如让数字放在向量左边。

```lua
---@operator mul(number, Vector): Vector
```

⚠️ 运算本身需要你用 `__add`、`__mul`、`__unm` 等元方法实现。

### 运算符速查

| 运算 | 名称 | 运算 | 名称 |
| --- | --- | --- | --- |
| `a + b` | `add` | `a - b` | `sub` |
| `a * b` | `mul` | `a / b` | `div` |
| `a // b` | `idiv` | `a % b` | `mod` |
| `a ^ b` | `pow` | `-a` | `unm` |
| `a .. b` | `concat` | `#a` | `len` |
| `a & b` | `band` | `a \| b` | `bor` |
| `a ~ b` | `bxor` | `~a` | `bnot` |
| `a << b` | `shl` | `a >> b` | `shr` |
| `a ~>> b` | `sar` | `a(...)` | `call` |
| `a < b` | `lt` | `a <= b` | `le` |
| `a == b` | `eq` | `a ~= b` | `eq` |

💡 `a > b` 和 `a >= b` 会交换两个操作数，分别按 `b < a` 和 `b <= a` 处理。`~>>` 需要开启[扩展语法](../configuration.md#luajit-扩展语法)。

## 类型别名

用 `@alias` 给类型起个名字，以后就可以直接用这个名字写注解。

```lua
---@alias Mode 'read' | 'write' | 'append'

---@type Mode
local defaultMode = 'read'

---@param mode Mode
local function open(mode) end

open(defaultMode)
```

### 透明别名（transparent）

给别名加上 `transparent` 后，鼠标悬停在变量上时，LuaLS 会自动展开这个别名。

```lua
---@alias UserId integer
---@alias(transparent) PlayerId integer

---@type UserId
local userId   -- 悬浮提示：local userId: UserId

---@type PlayerId
local playerId -- 悬浮提示：local playerId: integer
```

### 分多次声明别名（partial）

用 `partial` 分多次声明同一个别名，LuaLS 会把这些类型合并成联合类型。

```lua
---@alias(partial) Direction 'up' | 'down'
---@alias(partial) Direction 'left' | 'right'

Direction --> 'up' | 'down' | 'left' | 'right'
```

## 枚举

用 `@enum` 把表里的值组成一个联合类型。

```lua
---@enum Direction
local Direction = {
    Left = 1,
    Right = 2,
}

-- Direction 相当于 1 | 2
---@param dir Direction
local function move(dir) end

move(Direction.Left)
```

如果想用表里的键作为类型，给 `@enum` 加上 `key`。

```lua
---@enum(key) DirectionName
local directions = {
    Left = 1,
    Right = 2,
}

-- DirectionName 相当于 'Left' | 'Right'
---@param dir DirectionName
local function move(dir) end

move('Left')
```
