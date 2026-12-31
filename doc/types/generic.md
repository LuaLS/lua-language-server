# LuaLS V4 第 4 篇　泛型和工具类型

[类型系统](README.md) · [文档目录](../README.md) · [English](generic.en.md)

## 泛型

### 泛型函数

用 `@generic` 声明类型参数。比如，下面的函数传入什么类型，就返回什么类型。

```lua
---@generic T
---@param value T
---@return T
local function identity(value) return value end

identity(42)      --> 42
identity('hello') --> 'hello'
```

写函数类型时，把类型参数放在 `fun` 后面。

```lua
fun<T>(value: T): T
```

### 用反引号指定类型名

在参数注解里用反引号把 `T` 括起来，LuaLS 就会把传入的字符串当作类型名。

比如，已经声明了 `Player` 类，下面两个函数接收相同的字符串，返回类型却不同。

```lua
---@generic T
---@param name `T`
---@return T
local function create(name) end

identity('Player') --> 'Player'
create('Player')   --> Player
```

### 泛型类

在类名后面声明类型参数，就可以用它指定字段的类型。

```lua
---@class Slot<T>
---@field value T
local Slot = {}

Slot<string>['value']  --> string
Slot<integer>['value'] --> integer
```

在方法里也可以直接用类的类型参数。比如，`toArray` 把当前的值放进数组里返回。

```lua
---@return T[]
function Slot:toArray() end

---@type Slot<string>
local slot
local values = slot:toArray() --> string[]
```

### 泛型别名

给别名加上类型参数，就可以用同一个别名表示不同的类型。

```lua
---@alias Box<T> { value: T }

Box<string>  --> { value: string }
Box<integer> --> { value: integer }
```

💡 内置的 [`table`](../../meta/template/tools.lua#L4) 就是用泛型别名实现的。

```lua
---@alias table<K, V> { [K]: V }

table<string, integer> --> { [string]: integer }
```

### 默认类型

类和别名都可以给类型参数指定默认值。比如，省略 `B` 时，默认使用 `A` 的类型。

```lua
---@alias Pair<A, B = A> { first: A, second: B }

Pair<string>          --> { first: string, second: string }
Pair<string, integer> --> { first: string, second: integer }
```

### 类型约束

用 `:` 限制类型参数的取值范围。比如，填写 `M` 时，LuaLS 会补全 `'read'` 和 `'write'`。

```lua
---@alias Request<M: 'read' | 'write'> { mode: M }

Request<'read'>  --> { mode: 'read' }
Request<'write'> --> { mode: 'write' }
```

## 泛型包

### 用泛型接收参数包

用 `...R` 接收任意个参数，LuaLS 会把它们的类型按顺序组装成元组 `R`。

```lua
---@type fun<...R>(...R): R
local function pack(...) end

---@type fun<...R>(...R): ...R
local function pass(...) end

local pair = pack(1, 'abc') --> [1, 'abc']
local a, b = pass(1, 'abc') --> 1, 'abc'
```

### 泛型包和普通泛型的区别

声明泛型包时，约束作用于每一项。声明普通泛型时，约束作用于整个类型。

```lua
fun<...R: number>(...R)   -- 接收任意个数字
fun<R: number[]>(...R)    -- 接收任意个数字
fun<...R: number[]>(...R) -- 接收任意个数字数组
```

💡 用泛型接收变参时，如果不写约束，声明成 `...R` 或 `R` 的效果一样。推荐写成 `...R`，一眼就能看出它代表一组类型。

## 工具类型

用[内置的工具类型](../../meta/template/tools.lua)修改字段的可选性，或挑出需要的字段。

```lua
---@alias Point { x: number, y: number }

Partial<Point>           --> { x?: number, y?: number }
Required<Partial<Point>> --> { x: number, y: number }
Pick<Point, 'x'>         --> { x: number }
Omit<Point, 'x'>         --> { y: number }
Readonly<Point>          -- x 和 y 都是只读字段
```

用 `Lua.WithFallback` 指定备用的表。读取字段时，如果原表里这个字段的值是 `nil`，就从备用表里取。

```lua
---@alias Options Lua.WithFallback<{ x: 1 }, { x: 2, y: 3 }>

Options['x'] --> 1
Options['y'] --> 3
```

### 获取函数的参数类型

用 `ParamsOf` 把函数的参数类型按顺序组成一个[元组](README.md#元组)。

```lua
ParamsOf<fun(name: string, score: integer)> --> [string, integer]
```

### 截取元组

用 `Slice` 截取元组中的一段。下标从 1 开始，结果包含起点和终点。省略终点时，一直取到末尾。

```lua
---@alias Values [string, integer, boolean, number]

Slice<Values, 2>     --> [integer, boolean, number]
Slice<Values, 2, 3>  --> [integer, boolean]
Slice<Values, 2, -2> --> [integer, boolean]，-2 表示倒数第二项
```

💡 把 `ParamsOf` 和 `Slice` 一起用，可以[复用构造函数的参数](advanced.md#复用构造函数的参数)。

### 判断一个值是否属于指定的类

用 `Is<T, C>` 判断 `T` 是否属于类 `C`。它的[定义](../../meta/template/tools.lua#L7)如下。

```lua
---@alias(transparent) Is<T, C> { [C]: true, [T - C]: false }[T]
```

比如，`T` 是 `Hero` 或 `Pet`，要判断它是不是 `Hero`，先用[差集](README.md#差集)算出剩下的类型，再用类型作为键取出判断结果。

```lua
-- T = Hero | Pet，C = Hero
(Hero | Pet) - Hero --> Pet

Is<T, Hero> --> { [Hero]: true, [Pet]: false }[T]

{ [Hero]: true, [Pet]: false }[Hero] --> true
{ [Hero]: true, [Pet]: false }[Pet]  --> false
```

把 `Is<T, Hero>` 用作函数的返回类型，LuaLS 就能根据判断结果收窄参数的类型。

```lua
---@generic T
---@param value T
---@return Is<T, Hero>
local function isHero(value) end

---@type Hero | Pet
local unit
if isHero(unit) then
    -- unit: Hero
else
    -- unit: Pet
end
```

### 按类名或标签判断类型

用[反引号](#用反引号指定类型名)把传入的类名转换为类型，再用 `Is` 判断对象是否属于这个类。

```lua
---@generic T, C = any
---@param obj T
---@param name `C`
---@return Is<T, C>
local function isInstanceOf(obj, name) end

---@type Hero | Pet
local unit
if isInstanceOf(unit, 'Hero') then
    -- unit: Hero
end
```

如果用自定义标签，可以先用一张表把标签和类对应起来。

```lua
---@alias ByKind { hero: Hero, pet: Pet }

ByKind['hero'] --> Hero
ByKind['pet']  --> Pet
```

把标签对应的类传给 `Is`，就可以按标签判断类型。

```lua
Is<T, ByKind['hero']> --> Is<T, Hero>
Is<T, ByKind['pet']>  --> Is<T, Pet>
```

如果 `Hero` 和 `Pet` 都继承了 `Unit`，就可以给 `Unit` 加一个按标签判断类型的方法。

```lua
---@generic T: Unit, K: 'hero' | 'pet'
---@param self T
---@param kind K
---@return Is<T, ByKind[K]>
function Unit:is(kind) end

---@type Hero | Pet
local unit
if unit:is('hero') then
    -- unit: Hero
end
```
