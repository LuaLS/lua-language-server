# LuaLS V4 类型系统

[迁移手册](README.md) · [配置](configuration.md) · [元编程](metaprogramming.md) · [English](type-system.en.md)

类型注解描述值、调用和返回结果之间的关系。LuaLS 用这些信息做补全、跳转和诊断。注解不会改变程序运行时的值。缺少信息时，部分推断结果会退回 `any`。

## 值和组合类型

### 联合类型与交叉类型

假设一份参赛名单里，有的记录只有姓名，有的只有分数。登记时有其中一项就能收下，打印成绩单时则要同时知道姓名和分数。可以先用 `@alias` 给这两种要求起名字，再用 `@type` 标明变量接受什么样的值。

```lua
---@alias Named { name: string }
---@alias Scored { score: integer }

---@type Named | Scored
local entry = { name = 'Ada' }

---@type Named & Scored
local result = { name = 'Ada', score = 10 }

print(entry, result.score)
```

**联合类型（union）** 用 `|` 连接，表示满足其中至少一种。上面的 `entry` 只有姓名也能通过检查。换成只有整数分数的记录也可以。两项都有同样符合要求。

**交叉类型（intersection）** 用 `&` 连接，表示同一个值要同时满足两种要求。上面的 `result` 有姓名和整数分数，所以可以直接读取分数。试着删掉它的 `score` 字段，LuaLS 会报告 `type-assign-mismatch`，因为这张表不再满足成绩单的要求。

| 记录包含的字段 | 登记名单（联合） | 打印成绩单（交叉） |
| --- | --- | --- |
| 只有字符串姓名 | 可以 | 缺少分数 |
| 只有整数分数 | 可以 | 缺少姓名 |
| 两项都有且类型正确 | 可以 | 可以 |
| 两项都没有 | 不可以 | 不可以 |

注解只用来描述要求，运行时不会自动给表添加字段。要从一条联合类型的记录里读取分数，还需要先确认这条记录确实有分数。

### 参数候选的预选和追加

在联合类型的续行中，用 `>` 标出希望优先选择的候选。补全函数实参时，匹配输入前缀的标记项排在前面。如果有多个，LuaLS 按声明顺序预选第一个。

```lua
---@alias Mode
---| "append"
---|> "write"
---@param mode Mode
local function open(mode) end
```

在空参数处补全会预选 `write`。如果已在引号里输入 `a`，只会提示 `append`。预选不会改变省略参数时的运行结果。

需要像 `debug.getinfo` 那样组合标志时，用 `+` 标出可以追加的字符串。

```lua
---@param flags string
---|+ "n" # 名称
---|+ "S" # 来源
---|+ "l" # 行号
local function inspect(flags) end
```

如果已有 `Sl`，只会提示 `n`。在两个字符之间接受补全会得到 `Snl`。LuaLS 会检查光标两侧的内容，保留原来的字符。这里的 `string` 允许传入组合后的字符串。两个标记只影响参数补全，不会扩展声明的类型，也不检查标志是否重复。

### 给候选添加说明

可以在参数行写参数说明，再把每个候选的说明写在上一行或候选后面。说明与类型语法容易混淆时，用 `#` 分隔。

```lua
---@param mode @访问方式
--- 读取已有文件
---|> "r"
---| "w" 写入新文件
local function open(mode) end
```

补全时可以分别看到两个模式的说明。这里的参数只接受这两个字符串。如果还要接受其他字符串，在参数名和说明之间写上 `string`。

用成对的反引号包住一行代码，可以把包含空格和括号的回调作为候选。接受补全时，LuaLS 会直接插入代码。反引号只提供插入文本。要让参数接受回调，需要像下面这样声明 `function`，也可以写出具体的函数签名。

```lua
---@param callback function
---| `function(data) end` # 处理数据
---| `function(err) end` # 处理错误
local function listen(callback) end
```

### 组合类型与运算顺序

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

### 类和记录的交集

```lua
---@class Player
---@field name string
---@field score integer?

---@alias RankedPlayer Player & { score: integer }
```

`RankedPlayer` 保留 `Player` 的成员和方法，还要求 `score` 是整数。其他 `Player` 的分数仍可为空。两侧都有的字段要同时满足两个类型。如果没有共同的值，字段类型为 `never`。

如果能看到函数实现，下面的写法通常就够了。

```lua
---@param player Player
---@return Player?
local function ranked(player)
    if player.score == nil then return nil end
    return player
end

local p = ranked(player)
if p then
    print(p.score + 1)
end
```

所有返回对象的路径都检查了 `score`，因此确认 `p` 存在后，读取 `p.score` 就能得到整数。改写这个字段或把对象传给可修改它的参数后，需要重新检查。只有声明、没有实现时，可以在返回类型里写 `RankedPlayer?`。

## 推测类型

`~` 表示这个类型成员来自推测。LuaLS 会用它提供补全、悬浮和参数提示。赋值、传参和返回值检查只依据来源中已确定的成员。

```lua
local function trim(s)
    return s:sub(2)
end
```

缺少注解和明确的调用信息时，LuaLS 可以从方法名推测 `s` 是 `string~`。只凭这个线索得到的返回值也是 `string~`。实现了同名方法的其他对象仍可以传给 `trim`。要按字符串检查，请给 `s` 添加 `string` 注解。

一个方法名也能帮助 LuaLS 推测用户类。

```lua
local function inspect(obj)
    return obj:getAbility(1)
end
```

如果只有 `Unit` 提供公开方法 `getAbility`，悬浮会显示 `obj: Unit~`，补全也会列出 `Unit` 的其他方法。如果 `Player` 也提供这个方法，LuaLS 就不猜了。此时若 `obj` 还调用了只有 `Unit` 提供的 `getOwner`，LuaLS 就能再次推测出 `Unit~`。

LuaLS 从方法定义或赋值查找候选类。超过 32 个写入点的名字和只有 `@field` 声明的方法可以用来确认候选，无法单独找出候选。

后缀从左往右读。紧挨着的 `?~` 算一个后缀，只增加一个推测的空值，保留原类型的约束。

| 写法 | 检查规则 |
|---|---|
| `string?` | 字符串和空值都要检查 |
| `string?~` | 等同于 `string \| nil~`，只有空值是推测 |
| `(string?)~` | 字符串和空值都是推测 |
| `string~?` | 字符串是推测，空值需要检查 |

早期预览版把 `T?~` 解读为 `(T?)~`。要保留原来的含义，请补上括号。`T?~[]` 表示数组的元素可能为空，`T[]?~` 表示数组本身可能为空。

```lua
---@param text string
local function readByte(text)
    local n = tonumber(text, 16) -- integer?~
    if n == nil then return end
    return string.char(n)        -- n 是整数
end
```

动态字符串转换仍可能失败。省略判空时，LuaLS 允许将上面的 `n` 传给要求整数的函数。若要求字符串，整数部分仍会触发类型不匹配。显式声明或写入的 `nil` 与 `nil~` 合并后保留 `nil`。

闭包先注册，捕获的局部变量随后才赋值。如果无法确定回调何时执行，LuaLS 在假定赋值已完成的读点显示 `T?~`。能确定调用过早时仍要判空。两个函数都赋值后才相互调用，不会仅因互相引用而多出 `nil~`。

未声明的实例字段用可空值初始化时，其他方法读取它也会看到 `T?~`。写入所在的方法仍要判空。想让所有方法都检查空值，可以显式声明可空字段。

## 类和普通表

类默认用表表示。显式继承 `table` 和省略基础类型使用相同的构造与赋值规则。如果 C 库返回的是 `userdata`，请在类声明上写明，子类会继承这一信息。

```lua
---@class MockFile
---@class Handle: userdata
---@class File: Handle

---@param f MockFile | File
local function read(f)
    if type(f) == 'table' then
        return f -- MockFile
    end
    return f -- File
end
```

类型判断保留具体类名。给表添加 `__call` 后可以调用它，运行时类型仍是 `table`。标准库的 `Lua.File`、LuaJIT 的 `Lua.FfiNamespace` 和 `Lua.StringBuffer` 都已声明为 `userdata`。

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

默认情况下，已有普通表和 `shape` 实例可以按字段赋给以表为实例的类，也可以传给对应的参数。缺少必填字段或字段类型不匹配时会报警。通过检查后，原变量的类型保持不变。

```lua
---@param player Player
local function join(player) end

local data = { id = 1 }
join(data)         -- 默认通过，严格模式下报警
join({ id = 1 })   -- 直接构造，两种模式都通过
```

在 `.luarc.json` 中将 `type.strictClassCheck` 设为 `true`，已有值就需要具备目标类或子类的身份。直接构造、首次分步登记和工厂最外层返回值仍可按字段检查。目标是 `shape` 时始终检查字段。普通表不能构造 `userdata` 实例。此设置不改变类型收窄。

如果只知道一个值是 `table`，它可能是任意表类的实例。LuaLS 允许把它赋给普通类或传给要求类实例的函数。显式声明的 `table` 和从 `any` 经类型判断得到的表都适用。需要检查是否传错类时，请声明具体类型。已知结构的记录、数组、元组和字典仍按各自的类型检查。

可以先填充局部表，再把它登记到有类约束的位置。

```lua
---@type Player[]
local players = {}
local data = {}
data.id = 1
players[1] = data
```

在同一函数里，如果局部变量直接用表构造式初始化，且没有被重新赋值，第一次赋给具体类时可以暂缺字段。LuaLS 会检查已经写入的字段。显式声明的记录和 `shape` 按声明字段检查。登记后 `data` 仍保留原来的类型，再次登记和传参仍要求类身份。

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

在创建类或登记继承关系的函数上写 `@declareclass`。下面只展示签名，函数体由类库实现。

```lua
---@class Class.Base
---@field(protected, package) __getter table

---@generic T
---@param name `T`
---@declareclass T: Class.Base
---@return T
function Class(name) end

---@generic T, Parent
---@param child `T`
---@param parent `Parent`
---@param init? fun(self: T, super: fun(...), ...Slice<ParamsOf<T['__init']>, 2>)
---@declareclass T: Parent
function RegisterBase(child, parent, init) end

local Extends = RegisterBase
local Panel = Class 'Panel'
function Panel:show() end

local ShopPanel = Class 'ShopPanel'
Extends('ShopPanel', 'Panel', function(self, super, parent)
    super(parent, nil)
end)

---@param parent Panel
function ShopPanel:__init(parent)
    self.selected = false
end

ShopPanel:show()
```

形参类型上的反引号让 LuaLS 从字符串字面量读取类型名。第一次调用为 `ShopPanel` 声明类，随后 `Extends` 为它补上父类 `Panel`，从而可以找到 `show`。多次调用可以添加多个父类。需要补充字段时仍可写同名 `@class`。

LuaLS 会检查局部变量的初始化调用和独立调用语句。函数转赋值或改名后仍按实际签名识别。分析时不运行项目代码，也不登记动态计算的类名。返回类原型时写 `@return T`，只登记继承关系的函数无需返回值。

旧写法 `@declareclass name: Class.Base` 使用形参名，仍按首个返回值是原型处理。它提供的父类只在没有显式父类时生效。

如果工厂通过 `Lua.Constructor` 从 `__init` 取得构造签名，请在 `__init` 写全构造参数。即使只有继承回调使用某个参数，也要把它列出来。回调传给父类的参数可以不同。

`ParamsOf<F>` 把函数类型的形参提取为元组。在形参列表中展开这个元组，会保留形参名、可选标记和变参。上例中，回调的 `parent` 从后面定义的 `__init` 得到 `Panel` 类型。冒号方法的第一项是隐式的 `self`。回调已经声明了自己的 `self`，所以用 `Slice` 从第二项开始取。

`Slice<T, Start, End>` 截取元组的一段，包含起止两项。下标从 1 开始，负数从末尾倒数，省略 `End` 就取到末尾。

```lua
---@alias Args [string, integer, boolean, number]
---@alias Tail Slice<Args, 2>       -- [integer, boolean, number]
---@alias Middle Slice<Args, 2, -2> -- [integer, boolean]
```

类工厂返回的原型还能为实例字段提供默认值。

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

调用后，LuaLS 可以在后续路径上将传入的局部变量收窄为 `string`。不写目标类型时，`@narrow` 表示该参数为真值。注解需要与实际实现一致。不能正常返回的函数可以用 `never` 描述，示例见[基础库](../meta/template/basic.lua)。

不带目标类型的断言也可以检查一级字段或字面量下标。下面两种访问方式指向同一字段。

```lua
---@param root { info: string? }
local function size(root)
    assert(root.info)
    return #root['info']
end
```

断言字段为真会排除 `nil` 和 `false`。只断言字段不等于 `nil` 时，仍允许 `false`。改写字段或重新赋值给 `root` 后，原断言失效。

### 只要求使用读取结果

函数上的 `@nodiscard` 对该声明的所有重载生效。如果不传参数时读取设置，传入字符串时修改设置，可以在同一个 `@meta` 文件中分开声明，只标记读取。

```lua
---@meta

---@nodiscard
---@return string
function setting() end

---@param value string
---@return boolean
function setting(value) end
```

如果需要用 `@overload`，可以用见证类型引用带标记的局部函数。可调用类表也可以这样声明重载。

```lua
---@nodiscard
---@return string
local function readSetting() end

---@overload $readSetting
---@param value string
---@return boolean
function setting(value) end
```

这两种写法都会在丢弃读取结果时报告 `discard-returns`，允许忽略写入返回的成功状态。若多个重载同样匹配，只有它们都要求使用返回值时才会报告。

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

如果条件成立时的类型与显式注解确定没有交集，分支内会显示 `never`。例如，参数声明只接收字符串，实现却检查它是否为表。如果函数两种输入都接受，请在签名中写明。已有联合类型中符合条件的具体成员会保留。

重载需要覆盖输入类型。直接判断真假时，每条签名都应返回 `true` 或 `false` 字面量。额外保留宽泛的 `@return boolean` 会让两个分支都无法确定来源。`@narrow` 在正常返回后生效，即便返回值是 `false`。

也可以先把单参数函数的返回值存到局部变量，再与字面量比较。悬浮在条件里的 `tp` 上可以看到 `obj` 会收窄为什么类型。在分支里悬浮 `obj` 可以看到判断来自哪一行。

```lua
local tp = type(obj)
if tp == 'function' then
    local info = debug.getinfo(obj, 'S')
    print(info.what)
end
```

自定义函数也可以通过字面量重载提供这种关系。结果和实参都要保持原来的绑定。再次赋值或把结果转存到另一个变量后，LuaLS 不再从新值反推原实参。

### 只读参数和可写参数

函数可能给传入的局部表补充字段。只要局部表没有类型注解、没有被重新赋值，即使它已有一些字段，调用后也允许在同一函数中读取新字段，类型显示为 `any`。已有字段、显式声明的记录和类仍按原类型检查。

| 形参标记 | 保留字段判空和数组长度判断 | 允许新增未知字段 | 允许函数内部写入 |
|---|---|---|---|
| 无标记 | 是 | 是 | 是 |
| `(readonly)` | 是 | 否 | 否 |
| `(mutable)` | 否 | 是 | 是 |

如果函数可能清空字段或数组，给对应形参加上 `(mutable)`。省略时可能漏报空值。已知具体写入哪个字段时，可以用 `@writes` 精确描述。

```lua
---@param (mutable) box { item?: string }
local function clear(box)
    box.item = nil
end

---@param box { item?: string }
local function use(box)
    if not box.item then return end
    clear(box)
    -- 再次读取 box.item 前需要重新判空。
end
```

如果函数只读取这个参数，可以标记 `(readonly)`，让调用方保留缺失字段检查。

```lua
---@param (readonly) t table
local function inspect(t)
    print(t)
end

local t = {}
inspect(t)
print(t.id) -- 警告，id 未定义
```

函数类型也可以写成 `fun((readonly) t: table)`。在函数体内，直接修改这张表的字段，或把它传给用 `(mutable)` 或 `@writes` 标记写入的函数，都会触发 `type-assign-mismatch`。LuaLS 也能识别来源明确的局部别名。

```lua
---@param (readonly) t table
local function inspect(t)
    t.id = 1           -- 警告
    table.insert(t, 2) -- 警告
    t = {}             -- 可以让参数指向另一张表
    t.id = 3           -- 修改的是新表
end
```

只读约束只管这张表的第一层字段。它不限制子表，也不保证函数没有其他副作用。LuaLS 不会因为把参数传给写入行为未知的函数就报警。

默认悬浮和参数提示都隐藏 `(readonly)`、`(mutable)` 和 `(deferred)`。展开悬浮即可查看。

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

V3 的 `@return` 也可以把省略号放在最后一个类型后面。下面两种写法都表示先返回一个整数，再返回零个或多个字符串。

```lua
---@return integer, string ...   # V3
local function readOld() return 0 end

---@return integer, ...: string  # V4
local function read() return 0 end
```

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

`request.mode` 的类型是 `'read'`，`request.count` 的类型是 `1`。不符合约束的实参会标出 `cats-type-argument-mismatch`。声明里的默认值若已能确定不符合约束，警告会标在默认值上。

缺少必填类型实参或实参过多时，`cats-type-argument-count` 会在类型名上标出允许的数量和实际数量。普通表可以写 `table`。指定索引类型时要同时写键和值，例如 `table<string, integer>`。需要单独关闭此检查时，将诊断名加入 `diagnostics.disable`。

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
| `Is<T, C>` | 描述对类的判断，让两个分支分别保留匹配和不匹配的成员 |
| `Partial<T>`、`Required<T>` | 将字段统一变为可选或必填 |
| `Readonly<T>` | 将字段变为只读 |
| `Pick<T, K>`、`Omit<T, K>` | 按键选择或排除字段 |
| `Lua.WithFallback<T, F>` | 读取时先用原表的非空值，字段缺失或为 `nil` 时再查后备类型 |

这些工具类型由[随包声明](../meta/template/tools.lua)提供。例如 `Partial` 通过元编程遍历类型参数的字段，将每个字段设为可选，再组合成新的记录类型。计算结果供类型检查和编辑器查询使用，不需要在业务 Lua 中加载这些函数。

数组可以为空。要描述取首项的函数，可以把整个数组绑定到类型参数 `A`，将返回值写成 `A[1]`。对局部数组或固定字段检查长度后，LuaLS 就知道首项存在。没有这项证明时，返回值带有 `nil~`，数组的元素类型保持不变。

```lua
---@generic A: any[]
---@param (readonly) list A
---@return A[1]
local function peek(list)
    return list[1]
end

---@param queue string[]
local function take(queue)
    if #queue == 0 then return end
    local front = peek(queue)
    local first = table.remove(queue, 1)
    local nextItem = table.remove(queue, 1)
end
```

`front` 和 `first` 都是 `string`。第一次移除可能取走最后一个元素，所以 `nextItem` 是 `string?~`，直接读取首项也带推测空值。重新检查长度就能去掉它。普通调用和只读调用保留已有的长度判断。只知道长度大于零时，无法保证第 2 项存在。对于允许空洞的 `T?[]`，第 1 项也可能是 `nil`。

### 判断一个值是否属于指定的类

如果函数只检查一种类型，可以把目标类直接写进 `Is<T, C>`。目标也可以是几个类的联合。下面假设已有的 `isActor` 只对英雄和宠物返回真。

```lua
---@generic T
---@param value T
---@return Is<T, Hero | Pet>
function isActor(value) end

---@param value Hero | Pet | Item
local function update(value)
    if isActor(value) then
        -- value 是 Hero | Pet
    else
        -- value 是 Item
    end
end
```

要访问英雄独有的字段，还需要用 `Is<T, Hero>` 再判断一次。方法也能这样写，把泛型参数标在 `self` 上即可。声明要符合实际行为，尤其是返回假时必须能排除所有目标类。

### 按类名或标签判断类型

用 `Is<T, C>` 描述判断对象是否属于某个类的函数。假设 `Hero` 和 `Pet` 都继承 `Unit`，下面给已有的判断函数补上声明。反引号把类名字符串解析为类型。

```lua
---@generic T, C = any
---@param obj T
---@param name `C`
---@return Is<T, C>
function isInstanceOf(obj, name) end

---@param unit Hero | Pet
local function update(unit)
    if isInstanceOf(unit, 'Hero') then
        unit:attack() -- Hero
    else
        unit:follow() -- Pet
    end
end
```

传入固定类名时，LuaLS 在成功分支保留属于目标类的成员，在失败分支排除这些成员。若输入只有基类 `Unit`，判断成功时可以得到 `Hero`，失败时仍是 `Unit`。类名未知时，显式默认值 `any` 让函数仍能返回布尔值。动态字符串不会收窄对象。

方法也可以接受自定义标签。用泛型索引把标签映射到类，接收者就是被判断的对象。

```lua
---@alias ByKind { hero: Hero, pet: Pet }

---@generic T: Unit, K: 'hero' | 'pet'
---@param self T
---@param kind K
---@return Is<T, ByKind[K]>
function Unit:is(kind) end
```

直接传入字符串字面量即可。若判断还要求角色存活等额外条件，失败时仍可能是英雄。这类函数不适合用 `Is`，可以用只保证成功分支的布尔重载。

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

V3 的 `runtime.special` 还能指定断言、读写表字段、设置元表和保护调用等行为。V4 通过实际调用的函数声明表达这些关系。先核对自定义函数的真实行为，再参考[基础库声明](../meta/template/basic.lua)。

| 行为 | 参考声明 |
| --- | --- |
| 正常返回后收窄某个参数 | `assert` 的 `@narrow` |
| 按参数指定的键写入字段 | `rawset` 的 `@writes` |
| 向列表插入元素 | [`table.insert`](../meta/template/table.lua) 的 `@writes` |
| 读取原始字段或提供后备字段 | `rawget`、`setmetatable` 以及[工具类型](../meta/template/tools-lua.lua) |
| 把参数传入回调并保留多个结果 | `pcall`、`xpcall` 的泛型参数包和返回签名 |

### 声明函数向实参写入的字段

用 `@writes` 声明函数正常返回时向实参写入的字段。写多个字段时直接给出记录类型。写一个键时，可以在表形参名后加方括号，括号里写键的类型，冒号后写值的类型。未涉及的字段保留原类型。

```lua
---@writes t: { x: number, y: number }
local function reset(t)
    t.x, t.y = 0, 0
end

---@generic K, V
---@param key K
---@param value V
---@writes t[K]: V
local function put(t, key, value)
    t[key] = value
end
```

第一个函数写入两个字段。第二个函数的 `@writes t[K]: V` 等价于 `@writes t: { [K]: V }`，只写入一个键。如果键可能是 `x` 或 `y`，分别读取这两个字段时要保留各自的旧值。原本不存在的字段仍可能为 `nil`。记录里的可选字段也保留未写入时的值。写入记录可以由类型别名或元编程计算。

**从早期预览版迁移**　将 `@writes t key value` 改为上面的显式泛型写法。固定字段可以写成 `@writes t['name']: string`。数组追加仍用 `@writes list[]: T`。

### 从追加的元素推断数组

从未注解的局部空表开始，直接追加元素或调用 `table.insert`，LuaLS 都能推断数组的元素类型。

```lua
local rows = {}
rows[#rows + 1] = { id = 1 }
table.insert(rows, { id = 2 })
local id = rows[1].id  -- integer
```

在声明处悬浮可以预览构造完成的数组。其他位置只考虑运行到这里之前可能发生的写入。混用具名字段、任意下标或给变量重新赋值时，LuaLS 保留普通表的推断。需要指定元素类型时，直接给变量写 `@type`。

用 `@writes list[]: T` 指定元素类型，泛型按选中的重载绑定。从 `@writes list [] value` 迁移时，需要显式声明值的类型参数。该注解不指定插入位置，也不保证数组非空。

```lua
---@generic T
---@param value T
---@writes list[]: T
local function push(list, value)
    list[#list + 1] = value
end

local names = {}
push(names, 'Lua')  -- names: string[]
```

函数自己生成元素时，可以直接写元素类型。

```lua
---@writes list[]: number
local function fillRandomNumbers(list)
    list[1] = math.random()
end
```

如果元素类型在本次调用中求值为 `never`，LuaLS 会忽略这次元素写入，保留目标数组已有的类型。下面的声明排除了来源中不存在的元素。若函数在来源为空时仍会清除目标元素，应保留 `nil`。

```lua
---@generic Src: any[]
---@param (readonly) src Src
---@writes dest[]: Src[integer] - nil
local function append(dest, src)
    for i = 1, #src do
        dest[#dest + 1] = src[i]
    end
end

local items = { 1 }
append(items, {})
local first = items[1] -- 1
```

### 用函数检查字段

用 `@reads` 说明函数的首个返回值来自哪个字段。和 `@writes` 一样，表用形参名指定，方括号里写键的类型。泛型 `K` 可以从实参推断，字符串字面量指定固定键。省略 `@return` 时，LuaLS 按普通字段读取推断一个返回值。显式声明 `@return` 时，所有返回值都以声明为准。

```lua
---@generic K
---@param key K
---@reads t[K]
local function lookup(t, key)
    return t[key]
end

---@reads t['name']
local function getName(t)
    return t.name
end

---@param t { name?: string }
local function show(t)
    local name = getName(t)  -- string | nil
    if not lookup(t, 'name') then return end
    print(t.name:upper())
end
```

**从早期预览版迁移**　把 `@reads t key` 或 `@reads t[key]` 改成上面的 `@reads t[K]`，用 `@generic K` 和 `@param key K` 绑定键类型。方括号里的名称按类型解析，即使存在同名形参也一样。固定键 `@reads t['key']` 无需修改。联合键可以推断出多个可能的返回类型，只有键唯一确定时才能收窄对应字段。

标准库的 `rawget` 用 `@reads table[K]` 标明读取来源，并用 `@return Lua.RawMember<T, K>` 跳过元表的后备字段。检查结果非空后，LuaLS 可以排除同一字段的 `nil`。原始读取返回 `nil` 时，普通字段仍可能从 `__index` 取到值。

## 导入类型

`@import` 只在当前文件的注解中引入类型名，不执行模块，也不创建 Lua 变量。先写来源，编辑器就能补全该来源中的类型。

假设[命名库](configuration.md#命名库和类型来源) Base 的 `ui/geometry.lua` 声明了文件局部类型。

```lua
---@class(local) State
---@field active boolean
```

在另一个文件中指定库名和相对于库根的路径，再按名导入。路径指向确切文件，不会改找其他目录下的同名文件。

```lua
---@import Base 'ui/geometry.lua' { State as UIState }
---@type UIState
local state
```

也可以用带引号的模块名选定文件。只写库名时，可以按名选取公开类型，或给整个库取一个命名空间别名，在点号后补全。

```lua
---@import 'base.geometry' { State }
---@import Base { Point, Rect as Box }
---@import Base as geometry
---@type geometry.Point
local origin
```

要在当前文件中直接使用来源中的所有公开类型名，可以使用星号。

```lua
---@import Base as *
```

带 `(local)` 的类或别名只允许从指定的模块或文件按名导入，无需额外的导出标记。按整库查找、命名空间和星号都不会引入局部名称。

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

在声明文件中，可以直接把变量或字段标成模块首返回值的类型。下面的写法可以替换 V3 的 `@module` 变量注解。

```lua
---@type Lua.Module<'sample'>
local lib
```

直接写在类型注解中时，LuaLS 从注解所在文件查找模块。通过加载函数的返回类型引用模块时，LuaLS 从调用该函数的文件查找模块。注解不会在运行时加载模块。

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

## 兼容多个 Lua 版本

直接使用当前 Lua 版本不提供的标准库函数时，`version-mismatch` 会列出可用版本。以前用 `undefined-global` 或 `type-undefined-field` 调整这类警告的项目，请改用 `version-mismatch`。

可以先选择当前版本提供的函数，或在确认函数存在后调用。下面两种写法都不会触发标准库版本警告。

```lua
local unpack = table.unpack or unpack
if table.create then
    return table.create(10)
end
```

先调用函数再用 `or` 处理返回值，仍会检查调用处的版本。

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
