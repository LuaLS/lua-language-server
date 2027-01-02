# LuaLS V4 第 5 篇　类型收窄

[类型系统](README.md) · [类、字段与类型别名](class.md) · [函数](function.md) · [English](narrowing.en.md)

一个值可能有多种类型。LuaLS 会根据代码里的判断，排除不符合条件的类型，这个过程叫做**类型收窄**。

比如，`name` 可能是字符串，也可能是 `nil`。如果遇到 `nil` 就提前返回，后面的 `name` 就一定是字符串。

```lua
---@param name string?
local function greet(name)
    if name == nil then return end
    print('Hello, ' .. name) -- name: string
end
```

判空、用 `type` 判断类型或用 `assert` 做断言时，LuaLS 都会自动收窄类型。你也可以用注解告诉 LuaLS 自己写的函数检查了什么、修改了哪些字段。

## 注解速查

| 注解 | 用途 |
| --- | --- |
| [`@as`](#指定表达式的类型) | 指定当前表达式的类型 |
| [`@cast`](#修改变量或字段的类型) | 修改变量或字段的类型 |
| [`@narrow`](#收窄参数类型) | 指定函数正常返回后参数的类型 |
| [`@overload`](#用重载写类型守卫) | 根据返回值判断参数的类型 |
| [`@return`](#收窄同一次调用的其他返回值) | 根据一个返回值收窄其他返回值的类型 |
| [`@field (narrow)`](#收窄字段类型) | 尽可能将字段推断为子类 |
| [`@reads`](#根据返回值收窄字段类型) | 根据函数的返回值收窄字段类型 |
| [`@writes`](#声明函数向实参写入的字段) | 指明函数会写入哪些字段 |

## 指定表达式的类型

如果你知道某个表达式的类型，可以在它后面用 `@as` 指定。

```lua
---@param value string|number
local function example(value)
    local text = value --[[@as string]]
    print(text)  -- text: string
    print(value) -- value: string | number
end
```

## 修改变量或字段的类型

如果后面还要多次使用这个变量，可以用 `@cast` 修改它的类型。

```lua
---@param value string|number
local function example(value)
    ---@cast value string
    print(value) -- value: string
end
```

用 `+` 添加一种类型，用 `-` 移除一种类型。这里的 `?` 表示 `nil`。

```lua
---@param value string?
local function example(value)
    ---@cast value -?
    print(value) -- value: string

    ---@cast value +number
    print(value) -- value: string | number
end
```

也可以直接指定字段的类型。

```lua
---@param user { name: string? }
local function example(user)
    ---@cast user.name string
    print(user.name) -- user.name: string
end
```

## 收窄参数类型

用 `@narrow` 指定函数正常返回后参数的类型。

比如，`checkName` 只有在参数是字符串时才会正常返回。

```lua
---@param value any
---@narrow value string
local function checkName(value)
    assert(type(value) == 'string')
end

---@type string | number
local name
checkName(name)
-- name: string
```

省略类型时，`@narrow` 和 `assert` 一样，会排除 `nil` 和 `false`。

```lua
---@narrow value
local function check(value)
    assert(value)
end

---@type string?
local name
check(name)
-- name: string
```

## 用重载写类型守卫

有些函数通过返回值告诉你参数是什么类型。用[重载](function.md#重载)写出这种对应关系，LuaLS 就能根据返回值收窄参数的类型。

比如，只有英雄的 `isHero` 方法会返回 `true`。

```lua
---@class Unit
local Unit = {}

---@class Hero: Unit
---@field attack fun(self: Hero)
local Hero = {}

---@overload fun(self: Hero): true
---@overload fun(self: Unit): false
function Unit:isHero() return false end

function Hero:isHero() return true end

---@param unit Unit
local function act(unit)
    if unit:isHero() then
        unit:attack() -- unit: Hero，补全 attack
    else
        -- unit: Unit
    end
end
```

💡 判断一个值是否属于某个类时，也可以用工具类型 [`Is`](generic.md#判断一个值是否属于指定的类)。

## 收窄同一个重载中的其他参数

假设 `sum` 接受一个坐标表，或者两个数字。第一个参数是表时，第二个参数就没有传入。这个分支返回后，LuaLS 知道两个参数都是数字。

```lua
---@class Position
---@field x number
---@field y number

---@overload fun(pos: Position): number
---@param x number
---@param y number
---@return number
local function sum(x, y)
    if type(x) == 'table' then
        return x.x + x.y  -- y: nil
    end
    return x + y          -- y: number
end
```

有多个重载仍然匹配时，LuaLS 会保留它们在对应位置上的所有可能类型。给两个参数分别标注联合类型不会建立这种联系。改写其中一个参数后，原来的联系也会失效。

## 收窄同一次调用的其他返回值

用 `@return` 把一起返回的值写在同一个元组里，再用 `|` 分隔[不同的返回情况](function.md#多组返回值)。

比如，解析成功时返回 `true` 和一张表，失败时返回 `false` 和错误消息。这样，检查 `ok` 就能确定 `result` 的类型。

```lua
---@return ...[true, table] | ...[false, string]
local function parse(text) end

local ok, result = parse(text) -- result: table | string
if ok then
    -- result: table
else
    -- result: string
end
```

判断一个返回值的类型也可以收窄另一个返回值。例如，函数可能返回两个数字或一张表，判断第一个值是数字后，第二个值也是数字。

判断前，把鼠标悬停在 `ok` 或 `result` 上，可以看到这两个变量的类型怎样配对。重载函数中相互关联的参数也有同样的提示。

如果一个变量可能是几种不同的记录，补全会先列出公共字段。只有部分记录才有的字段仍然可以补全，补全详情和悬浮会标出它属于哪个分支。判断条件确定分支后，提示只显示该分支的字段。

## 收窄字段类型

给字段加上 `narrow` 后，LuaLS 在其他函数或文件里也会根据你赋过的值推断字段的类型。

比如，`pet1` 和 `pet2` 都声明为 `Animal`，只有 `pet2` 加了 `narrow`。我们把同一只狗赋给这两个字段。

```lua
---@class Animal
---@field name string

---@class Dog: Animal
---@field breed string

---@class Home
---@field pet1 Animal
---@field (narrow) pet2 Animal

---@type Home
local home = getHome()

---@param dog Dog
local function adopt(dog)
    home.pet1 = dog
    home.pet2 = dog
    -- 在这里，两个字段都是 Dog
end

local function show()
    -- 在另一个函数里读取这两个字段
    local a = home.pet1 --> Animal，补全 name
    local b = home.pet2 --> Dog，补全 name 和 breed
end
```

💡 如果还给 `home.pet2` 赋过一只猫，LuaLS 就会在 `show` 里把它推断为 `Cat | Dog`。

## 根据返回值收窄字段类型

用 `@reads` 标明函数的第一个返回值来自哪个字段，LuaLS 就能根据返回值收窄这个字段的类型。

比如，`getName` 返回 `player.name`，检查它的返回值就相当于检查 `player.name`。

```lua
---@reads player['name']
local function getName(player)
    return player.name
end

---@param player { name?: string }
local function show(player)
    local before = player.name --> string?
    if not getName(player) then return end
    local after = player.name  --> string
end
```

### 调用时指定字段名

如果字段名由调用者指定，可以用[泛型](generic.md#泛型函数)表示键的类型。

```lua
---@generic K
---@param key K
---@reads t[K]
local function lookup(t, key)
    return t[key]
end

---@param player { name?: string }
local function show(player)
    if not lookup(player, 'name') then return end
    local name = player.name --> string
end
```

## 声明函数向实参写入的字段

用 `@writes` 声明函数会给表写入哪些字段，以及每个字段的类型。

比如，`reset` 给传入的表写入两个坐标。

```lua
---@writes t: { x: number, y: number }
local function reset(t)
    t.x, t.y = 0, 0
end

local point = {}
reset(point)
local x = point.x --> number
local y = point.y --> number
```

### 写入一个字段

在方括号里写键的类型，冒号后面写值的类型。

```lua
---@writes t['name']: string
local function setName(t)
    t.name = 'Alice'
end

local player = {}
setName(player)
local name = player.name --> string
```

如果键和值都由调用者指定，可以用泛型保留传入的类型。

```lua
---@generic K, V
---@param key K
---@param value V
---@writes t[K]: V
local function put(t, key, value)
    t[key] = value
end

local player = {}
put(player, 'name', 'Alice')
local name = player.name --> 'Alice'
```

上面的写入也可以用表类型表示。

```lua
---@writes t: { [K]: V }
```

你还可以用类型别名或[元编程](metaprogramming.md)生成要写入的表类型。

### 自己写一个追加函数

在参数名后加上 `[]`，表示函数会向数组写入元素。冒号后面写元素的类型。

```lua
---@generic T
---@param value T
---@writes list[]: T
local function push(list, value)
    list[#list + 1] = value
end

local names = {}
push(names, 'Lua') -- names: string[]
```

如果元素由函数自己生成，也可以直接写元素类型。

```lua
---@writes list[]: number
local function fillRandomNumbers(list)
    list[1] = math.random()
end
```

用 `[]` 可以告诉 LuaLS 写入的元素是什么类型，但 LuaLS 并不知道写到了哪个位置。

💡 和[数组](README.md#数组)一样，想让 LuaLS 提醒你在取出元素后判空，可以在元素类型后加上 `?`。
