# LuaLS V4 类型系统

[迁移手册](README.md) · [配置](configuration.md) · [元编程](metaprogramming.md) · [English](type-system.en.md)

类型注解描述值、调用和返回结果之间的关系。LuaLS 用这些信息做补全、跳转和诊断。注解不会改变程序运行时的值。缺少信息时，部分推断结果会退回 `any`。

## 值和组合类型

```lua
---@alias State 'ready' | 'busy' | 'closed'
---@alias ActiveState State - 'closed'
---@alias Request { id: integer, note?: string }
---@alias Job Request & { state: ActiveState }
```

- `|` 表示联合。`State` 接受列出的三个字符串字面量。
- `-` 从左侧类型中排除右侧类型。`ActiveState` 排除了 `'closed'`。
- `&` 要求同时满足两侧类型。`Job` 要求 `id` 和 `state`，`note` 可以缺省。
- 运算优先级从高到低为 `-`、`&`、`|`。混用时可添加括号明确分组。

```lua
---@param job Job
---@return string
local function label(job)
    if job.note == nil then
        return job.state
    end
    return job.note:upper()
end
```

`note` 是可选字段。第一个分支提前返回后，剩余路径中的 `note` 可以按字符串使用。`T?` 表示类型也允许 `nil`。集合中，`T[]` 表示元素类型为 `T` 的数组，`table<K, V>` 描述键和值，`[string, integer]` 按位置描述两个元素。

## 类和普通表

假设项目里同时有玩家和订单。它们都有整数 `id`。显示编号的函数可以接受二者，扣除玩家体力的函数只能接受玩家。

```lua
---@class Player
---@field id integer
local player = { id = 1 }

---@class Order
---@field id integer
local order = { id = 2 }

---@class (shape) HasId
---@field id integer

---@param item HasId
local function showId(item)
    print(item.id)
end

showId(player)
showId(order)
```

`HasId` 标了 `shape`，调用时按目标要求的字段检查。普通表类型也按字段检查。如果把形参改成 `Player`，已有的 `Order` 实例即使字段完全一样，也不能作为 `Player` 传入。满足要求的 `Player` 子类可以传入。

**先看目标类型，再看值从哪里来。** 在声明或注解给出的上下文中直接构造表时，可以按目标类初始化。先把值放进普通表变量再传给函数，不能单凭字段齐全获得普通类的身份。需要保留身份时，给构造点或工厂返回值写出类型。

工厂可以返回普通表或 `shape` 实例。LuaLS 会用返回注解检查能确定的字段，包括固定数字下标。

```lua
---@param id integer
---@return Player
local function createPlayer(id)
    local data = { id = id }
    return data
end
```

调用者得到 `Player`。函数里的 `data` 仍是普通表。若返回另一个无继承关系的普通类 `Order`，即使字段相同也会报警。

### 未声明的实例字段

`find` 可能返回 `nil`。在 `load` 中给 `self` 的字段赋值后，读取这个字段仍需判空。其他方法默认按初始化成功推断，所以 `show` 中的 `title` 是 `string`。

```lua
---@class Panel
local Panel = {}

---@param find fun(): string?
function Panel:load(find)
    self.title = find()
    if self.title then
        print(self.title:upper())
    end
end

function Panel:show()
    print(self.title:upper())
end
```

这个假定只影响从赋值推断出的实例字段。函数的返回类型保持不变。若 `find` 找不到标题，`show` 仍有可能出错。LuaLS 在赋值处给出 `type-assumed-initialized` 提示。要让所有方法都检查空值，可以在 `Panel` 的类声明下加上这一行。

```lua
---@field title? string
```

如果类工厂用 `@declareclass` 标出了原型，实例字段还可以有默认值。下面的 `Class` 是这样的工厂。

```lua
local Log = Class 'Log'
Log.clock = os.clock

---@param options { clock?: fun(): number }
function Log:init(options)
    self.clock = options.clock
    self.started = self.clock()
end
```

没传 `clock` 时，给实例写入 `nil` 会删除这个键。读取时就会用到 `Log.clock`。LuaLS 要求原型的默认值来自唯一一次无条件的顶层赋值，且能确定它非空。显式声明为可选的字段仍需判空。

同一个类的原型和实例在赋值、传参和返回时使用同一个类型。查成员时仍有区别。上例中 `Log.clock` 可以直接读取，`started` 只在实例上可见。如果 `setmetatable` 使用的元表把 `__index` 指向 `Log`，LuaLS 会把返回值推断为 `Log` 实例。

### 包装已有方法

在模块顶层保存旧方法，再覆盖同一个原型字段。

```lua
local old = Log.write
function Log.write(message)
    return old('[app] ' .. message)
end
```

`old` 保留原函数的签名。LuaLS 从 `return` 推断包装函数的返回值。要让包装函数也沿用原来的参数类型、泛型和重载，可以在函数定义前加上 `---@type $old`。

## 字段的读写方向

下面是一份库声明。假设库允许写入时间字符串，读取时统一返回整数毫秒数。

```lua
---@class Timer
---@field (readonly) id integer
---@field (get) timeout integer
---@field (set) timeout string
local timer = { id = 1 }

timer.timeout = '2s'
local duration = timer.timeout
return duration
```

`id` 可以在构造时初始化，之后给它赋值会收到类型诊断。读取 `timeout` 得到 `integer`，写入时要求 `string`。注解描述库的行为，运行时的转换仍由库实现。这里只看静态类型，直接执行示例中的普通 Lua 表不会做单位换算。

`shape` 控制两个值能否按字段匹配。`exact` 控制类从哪些定义获得成员。精确类依赖显式声明和类表上的冒号方法。声明可见性时可以使用 `public`、`protected`、`private` 或 `package`。可见性与是否允许写入分别检查。

### 读取写入的子类

同一函数里，给普通字段写入子类后，只要 LuaLS 能确定该赋值仍然有效，再读取时就能看到子类。需要在另一个函数或文件里保留这种信息时，给字段加上 `(narrow)`。

```lua
---@class Animal
---@class Dog: Animal
---@field breed string

---@class Home
---@field (narrow) pet Animal
---@type Home
local home = getHome()

---@param dog Dog
local function adopt(dog)
    home.pet = dog
end

local function breed()
    return home.pet.breed
end
```

这里 `breed` 可以补全 `Dog` 的字段。其他 `Home` 实例仍按各自的写入推断。多个已知子类会合成联合类型。接收者重绑、来源不明或候选过多时，LuaLS 会回到声明类型。写入仍按 `Animal` 检查。可选字段仍要判空。带 `get` 或 `set` 的属性按读取声明处理。

## 函数与控制流

函数类型中的括号用于标明返回列表。在下例中，回调返回两个值。第一个是字符串，第二个是整数。

```lua
---@alias ReadPair fun(): (string, integer)

---@param read ReadPair
local function nextPair(read)
    local name, count = read()
    return name, count
end
```

签名也可以说明函数正常返回后成立的条件。下面的函数仅在参数为字符串时正常返回。

```lua
---@param value any
---@narrow value string
local function checkName(value)
    assert(type(value) == 'string')
end
```

调用后，LuaLS 可以在后续路径上将传入的局部变量收窄为 `string`。不写目标类型时，`@narrow` 表示该参数为真值。注解需要与实际实现一致。不能正常返回的函数可以用 `never` 描述，示例见[基础库](../../meta/template/basic.lua)。

### 用重载写类型守卫

如果一个方法返回 `true` 就能证明接收者属于某个子类，可以在基类方法上用字面量重载描述这个条件。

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
        unit:attack()
    end
end
```

在 `if` 内，`unit` 的类型收窄为 `Hero`。第二条重载允许任何 `Unit` 返回 `false`，所以失败时仍保留原类型。直接判断单参数函数或将调用结果与字面量比较时，也能使用这种关系。

重载需要覆盖输入类型。直接判断真假时，每条签名都应返回 `true` 或 `false` 字面量。额外保留宽泛的 `@return boolean` 会让两个分支都无法确定来源。`@narrow` 在正常返回后生效，即便返回值是 `false`。

### 延迟执行的回调

直接传入匿名函数时，LuaLS 默认允许回调沿用调用前的非空判断或赋值。这适用于局部表和默认环境中全局表的一级固定字段。每个字段单独判断。若函数会保存回调，可能稍后才执行，请给相应的形参加上 `(deferred)`。未标记的注册函数可能漏报。

```lua
local queue = {}

---@param (deferred) callback fun()
local function register(callback)
    queue[#queue + 1] = callback
end

---@param button { click?: fun() }
local function connect(button)
    if button.click then
        register(function()
            if button.click then button.click() end
        end)
    end
end
```

外层检查只说明注册时有 `click`。执行回调时，这个字段可能已经被清空，所以示例在回调里重新检查。函数类型也可以写成 `fun((deferred) callback: fun())`。

`async[f]` 表示传入的 `f` 能否让出会影响本次调用。`(deferred)` 表示回调可能推迟执行。两者可以一起使用。

### 参数包和返回值

```lua
---@alias PassThrough fun<T, ...R>(first: T, ...R): (T, ...R)

---@type PassThrough
local pass = function(...) return ... end
local one, two = pass(1, 'abc')  -- 1, 'abc'
```

`T` 表示一个类型，`...R` 在泛型列表中声明一串类型。在形参里捕获这串类型后，返回列表按原顺序展开。只有一个可变长度数组时，只能在末尾展开。固定长度元组可在中间展开。实际用例见 [`string.unpack`](metaprogramming.md#一个类型可以展开成多个返回值)。

返回值里的冒号决定如何处理后面的类型。

```lua
---@alias Pair fun(): ...[1, 2]
---@alias Ones fun(): ...: 1
---@alias Pairs fun(): ...: [1, 2]
```

`Pair` 固定返回两个值，先是 `1`，再是 `2`。`Ones` 返回零个或多个 `1`。`Pairs` 返回零个或多个元组，每个元组占一个位置。

```lua
local sign, digits = text:match('^([+-]?)(%d+)$')
if not sign then error('bad input') end
print(digits)
```

悬浮时，`...[string, Lua.DigitString] | nil` 表示匹配成功返回两个值，失败只返回一个 `nil`。有多组结果时，每个多值分支都有自己的 `...`，单值分支直接写类型。匹配失败的分支调用了永不返回的函数。执行到 `print` 时，两个捕获值都已确定存在。

## 泛型和工具类型

如果返回值与实参有关，用泛型写出这层关系。下面两次调用分别保留数字和字符串类型。

```lua
---@generic T
---@param value T
---@return T
local function identity(value)
    return value
end

return identity(42), identity('hello')
```

类和别名的尾部类型参数有默认值时可以省略。例如下面的 `Pair<string>` 等价于 `Pair<string, string>`。

```lua
---@alias Pair<A, B = A> { first: A, second: B }
---@type Pair<string>
local names
```

普通别名和元编程别名都可以约束类型参数。约束检查实参，求值时仍保留字面量。下面的 `Mode` 可以补全两个选项。

```lua
---@alias Request<Mode: 'read' | 'write', N: integer = 1> { mode: Mode, count: N }
---@type Request<'read'>
local request
```

`request.mode` 的类型是 `'read'`，`request.count` 的类型是 `1`。不符合约束的实参会标出 `doc-type-argument-mismatch`。声明里的默认值若已能确定不符合约束，警告会标在默认值上。

缺少必填类型实参或实参过多时，`doc-type-argument-count` 会在类型名上标出允许的数量和实际数量。普通表可以写 `table`。指定索引类型时要同时写键和值，例如 `table<string, integer>`。需要单独关闭此检查时，将诊断名加入 `diagnostics.disable`。

类的泛型实参也参与相容性判断。只需要更新几个字段时，可以从原类型派生出更新参数的类型，省去重复维护字段清单。

```lua
---@class Settings
---@field volume number
---@field muted boolean

---@type Partial<Settings>
local patch = { muted = true }
return patch
```

| 工具类型 | 用途 |
| --- | --- |
| `Partial<T>`、`Required<T>` | 将字段统一变为可选或必填 |
| `Readonly<T>` | 将字段变为只读 |
| `Pick<T, K>`、`Omit<T, K>` | 按键选择或排除字段 |
| `Lua.NonEmptyArray<T>` | 要求传入的数组已知非空 |
| `Lua.WithFallback<T, F>` | 读取时先用原表的非空值，字段缺失或为 `nil` 时再查后备类型 |

这些工具类型由[随包声明](../../meta/template/tools.lua)提供。例如 `Partial` 通过元编程遍历类型参数的字段，将每个字段设为可选，再组合成新的记录类型。计算结果供类型检查和编辑器查询使用，不需要在业务 Lua 中加载这些函数。

`T[]` 可以为空。对局部数组或固定字段中的数组检查长度后，可以在重载中用 `Lua.NonEmptyArray<T>` 匹配已知非空的数组。标准库用它描述 `table.remove` 取队首的情况。

```lua
---@param queue string[]
local function take(queue)
    if #queue == 0 then return end
    local first = table.remove(queue, 1)
    local nextItem = table.remove(queue, 1)
end
```

`first` 是 `string`。第一次调用可能取走最后一个元素，所以 `nextItem` 是 `string?`。检查长度与取值之间的其他调用也可能改变队列。只知道长度大于零时，无法保证第 2 项存在。对于允许空洞的 `T?[]`，第 1 项也可能是 `nil`。

### 形参推断

形参上写出的类型优先，包括 `any`。缺少注解时，LuaLS 可以从局部函数的唯一直接调用或唯一回调使用处推断形参。能够证明参数被原样返回时，不同调用可以分别保留各自的结果类型。

如果局部缓存只在一处被读取，LuaLS 还可以从索引键推断回调形参。这里的 `key` 是 `integer`，因为缓存只用 `id` 查询。

```lua
local cache = setmetatable({}, {
    __index = function(_, key)
        return tostring(key)
    end,
})

---@param id integer
local function lookup(id)
    return cache[id]
end
```

标准库签名用同一个泛型表示回调形参和返回字典的键。自定义工厂也可以这样声明。再加一处读取后，LuaLS 会撤回这次推断。

直接传入匿名函数时，LuaLS 也会读取接收方声明的回调签名。下面的事件名选中了第一条重载，所以补全会列出 `id`，它的类型是 `integer`。

```lua
---@overload fun(event: 'login', cb: fun(e: { id: integer }))
---@overload fun(event: 'chat', cb: fun(e: { text: string }))
local function on(...) end

on('login', function(e) print(e.id) end)
```

若其他实参无法确定重载，LuaLS 不会根据回调函数体猜测。子类重写方法时，未标注的形参可以沿用基类 `@field` 或字段 `@type` 声明的签名。

如果多个重载在同一位置接受不同类型，实现内部的形参会取这些类型的联合。调用处仍要匹配一条完整的重载，返回值也由匹配的重载决定。

子类可以用 `@field` 给父类的函数补充重载。同一优先级的文件也可以分别给同一个类补充重载。普通字段仍按原来的顺序覆盖。

```lua
---@class BaseBus
---@field listen fun(self: BaseBus, name: string, callback: fun(data: string))
---@class Bus: BaseBus
---@field listen fun(self: Bus, name: 'ready', callback: fun(data: integer))
---@type Bus
local bus

bus:listen('ready', function(data) print(data) end) -- integer
bus:listen('other', function(data) print(data) end) -- string
```

这里的 `ready` 选中子类签名。如果传入一个明确要求字符串的回调，LuaLS 会在回调处报错。其他事件仍使用父类签名。

方法可以用 `@param self T` 让泛型 `T` 跟随调用者。下面的 `value` 和 `result` 都是 `Child`。换成父类调用，两者就是 `Parent`。用冒号调用时，签名提示只列出 `callback`。

```lua
---@class Parent
local Parent
---@generic T
---@param self T
---@param callback fun(value: T)
---@return T
function Parent:visit(callback) end

---@class Child: Parent
local Child
local result = Child:visit(function(value) end)
```

### 迁移特殊函数

V3 的 `runtime.special` 还能指定断言、读写表字段、设置元表和保护调用等行为。V4 通过实际调用的函数声明表达这些关系。先核对自定义函数的真实行为，再参考[基础库声明](../../meta/template/basic.lua)。

| 行为 | 参考声明 |
| --- | --- |
| 正常返回后收窄某个参数 | `assert` 的 `@narrow` |
| 按参数指定的键写入字段 | `rawset` 的 `@writes` |
| 读取原始字段或提供后备字段 | `rawget`、`setmetatable` 以及[工具类型](../../meta/template/tools-lua.lua) |
| 把参数传入回调并保留多个结果 | `pcall`、`xpcall` 的泛型参数包和返回签名 |

### 用函数检查字段

`@reads t key` 表示首个返回值来自参数 `t` 上由参数 `key` 指定的字段。`@return` 仍然描述返回类型。

```lua
---@reads t key
---@param t table
---@param key string
---@return any
local function lookup(t, key)
    return rawget(t, key)
end

---@param t { name?: string }
local function show(t)
    if not lookup(t, 'name') then return end
    print(t.name:upper())
end
```

键没有对应形参时，LuaLS 把它当作固定字段名。检查结果非空后，LuaLS 可以排除同一字段的 `nil`。原始读取返回 `nil` 时，普通字段仍可能从 `__index` 取到值。

## 模块声明

为不在磁盘搜索路径内的模块提供声明时，可在声明文件顶部写出公开模块名。例如，将以下内容保存为 `vendor/clock.lua`。

```lua
---@meta app.clock
local clock = {}

---@return integer
function clock.now() end

return clock
```

在使用方按公开名称导入。

```lua
local clock = require 'app.clock'
local timestamp = clock.now()  -- integer
```

具名文件只使用 `app.clock` 作为模块名。即使有路径匹配的 `app/clock.lua`，声明也优先。只有 `@meta` 时按路径查找。使用 `@meta _` 时该文件不作为模块候选。声明目录必须在工作区或库路径内。

## 给自己的加载函数加注解

V3 里可以用 `runtime.special` 告诉 LuaLS 哪个名字相当于 `require`。V4 根据调用点找到的函数声明来推断。如果你只需要在字符串参数中补全模块名、查看说明或跳到模块，给参数标上 `Lua.ModName` 即可。

```lua
---@param name Lua.ModName
function runTest(name) end
```

如果加载函数还会返回模块，在声明文件里把参数和返回值关联起来。

```lua
---@generic T: Lua.ModName
---@param name T
---@return Lua.Module<T>
function import(name) end
```

假设 `sample.lua` 只返回一个表。

```lua
return { price = 42 }
```

在调用方，`T` 对应模块名 `'sample'`，`Lua.Module<T>` 取该模块的返回类型。它是透明别名。如果找不到模块或无法确定返回类型，悬浮和补全会显示 `any`。

```lua
local lib = import('sample')
local price = lib.price  -- 42
```

`runTest` 和 `import` 是两个声明示例。项目里已经有实现时，把注解写在实现上方就够了。项目里没有这些函数时，仅添加声明不会给运行时增加加载能力。

### 按文件路径加载

`Lua.FilePath` 为文件名提供补全、悬浮和跳转。`loadfile` 只需要这个注解，它返回编译后的函数或错误信息。要像 `dofile` 那样取得文件的首返回值，再用 `Lua.FileReturn<T>` 关联路径和结果。

```lua
---@generic T: Lua.FilePath
---@param path T
---@return Lua.FileReturn<T>
local function readConfig(path)
    return dofile(path)
end

local config = readConfig('config/game.lua')
```

若[搜索顺序](configuration.md#文件搜索目录)中的首个匹配文件返回一个表，`config` 可以补全这个表的字段。LuaLS 从源码推断类型，不执行目标脚本。

### 文档中的符号链接

在文档注释中输入 `lua://` 后可以补全符号名。在目标名称上按 F12 可跳转。若定义唯一，悬浮说明会将方括号里的文字链接到定义所在行。

```lua
---@class Player
local Player = {}
function Player:login() end

---参见[登录](lua://Player.login)
local function start() end
```

## 在声明文件里计算类型

需要从字面量、字段或项目资源计算结果时，参见[元编程](metaprogramming.md)。其中包括按键选择返回类型、[实现可选字段](metaprogramming.md#自己写一个-partial)和[计算多个返回值](metaprogramming.md#一个类型可以展开成多个返回值)。

## 给第三方库标明版本

在库的声明文件里为 API 指定版本条件。

```lua
---@meta

---@version love >=11.4
function renderFrame() end
```

在使用该库的项目根目录配置已安装的版本。

```json
{
  "runtime.libraryVersions": { "love": "11.3" }
}
```

此时调用 `renderFrame` 会出现 `version-mismatch`，改成 `11.4` 后满足条件。没有配置 `love` 的版本时，不根据这条条件猜测版本。`runtime.version` 选择 Lua 语言和标准库版本，第三方库使用各自的名称。

## 升级时怎样处理新诊断

- 接口关心字段时，用表类型或 `shape`。若接口关心对象身份，检查继承链、工厂返回类型和泛型实参。
- 读写报错时，分别看字段的读取类型、写入类型与可见性。可选字段要先处理缺值路径。
- 遇到版本提示，先核对当前项目和依赖版本。诊断 ID 的改名与停用情况见[迁移表](README.md#普通诊断-id-对照)。
