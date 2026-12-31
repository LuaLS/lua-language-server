# LuaLS V4 第 7 篇　高级篇

[类型系统](README.md) · [类、字段与类型别名](class.md) · [函数](function.md) · [泛型和工具类型](generic.md) · [English](advanced.en.md)

| 想做什么 | 相关写法 |
| --- | --- |
| [声明类](#用函数声明类) · [继承](#创建类时指定父类) · [注入字段](#给创建的类注入字段) · [单独指定父类](#用函数指定父类) | `@declareclass` |
| [复用构造函数的参数](#复用构造函数的参数) | [`ParamsOf`](generic.md#获取函数的参数类型)、[`Slice`](generic.md#截取元组) |
| [用原型提供默认值](#用原型提供默认值) | `__index` |
| [包装已有方法](#包装已有方法) | [`$`](README.md#见证类型) |
| [预选候选项](#预选候选项)或[追加字符](#追加字符) | `\|>`、`\|+` |
| [给候选项加说明](#给候选项加说明)或[插入代码](#插入代码) | `#`、反引号 |

## 类工厂

如果你的项目用函数创建类，可以用 `@declareclass` 告诉 LuaLS 这个函数创建了什么类。

### 用函数声明类

用[反引号](generic.md#用反引号指定类型名)从参数中取得类名，用 `@declareclass` 声明这个类。

```lua
---@generic T
---@param name `T`
---@declareclass T
---@return T
function Class(name) end

local Panel = Class 'Panel' -- 相当于用 @class 声明了 Panel
function Panel:show() end
```

这里的 `T` 就是 `Panel`。`@return T` 表示函数返回这个类的原型。

### 创建类时指定父类

在类名后面加上冒号和父类名，就可以在声明类的同时指定父类。

比如，用 `CreatePanel` 创建的类都继承自 `Panel`。

```lua
---@generic T
---@param name `T`
---@declareclass T: Panel
---@return T
function CreatePanel(name) end

local SettingsPanel = CreatePanel 'SettingsPanel'
SettingsPanel:show() -- 继承自 Panel
```

### 给创建的类注入字段

在 `@declareclass` 下面写上 `@field`，就可以给这个函数创建的每个类添加字段。

比如，给上面的 `CreatePanel` 加一行注解，让每个面板都有标题。

```lua
---@generic T
---@param name `T`
---@declareclass T: Panel
---@field title string
---@return T
function CreatePanel(name) end

local HelpPanel = CreatePanel 'HelpPanel'
local MapPanel = CreatePanel 'MapPanel'

HelpPanel['title'] --> string
MapPanel['title']  --> string
```

💡 如果只有 `HelpPanel` 需要额外的字段，可以单独用同名的 `@class` 补充。

```lua
---@class HelpPanel
---@field topic string
```

### 用函数指定父类

有些类库先创建类，再调用另一个函数指定父类。如果这个函数只负责指定父类，就可以省略 `@return`。

```lua
---@generic T, Parent
---@param child `T`
---@param parent `Parent`
---@declareclass T: Parent
function RegisterBase(child, parent) end

local ShopPanel = Class 'ShopPanel'
RegisterBase('ShopPanel', 'Panel')

ShopPanel:show() -- 继承自 Panel
```

💡 可以多次调用 `RegisterBase`，为同一个类指定多个父类。

### 复用构造函数的参数

如果类库允许你在指定父类时传入初始化回调，可以让回调沿用构造函数的参数。

比如，`ShopPanel` 的构造函数接收一个 `Panel`。

```lua
---@param parent Panel
function ShopPanel:__init(parent) end
```

用 [`ParamsOf`](generic.md#获取函数的参数类型) 取出构造函数的参数，再用 [`Slice`](generic.md#截取元组) 跳过第一个参数 `self`。

```lua
ParamsOf<ShopPanel['__init']>           --> [ShopPanel, Panel]
Slice<ParamsOf<ShopPanel['__init']>, 2> --> [Panel]
```

给 `RegisterBase` 加一个可选的 `init` 参数。回调的前两个参数是实例 `self` 和父类的构造函数 `super`，后面用 `...` [展开](function.md#元组的组装和拆包)刚才取出的参数。

```lua
---@generic T, Parent
---@param child `T`
---@param parent `Parent`
---@param init? fun(self: T, super: fun(...), ...Slice<ParamsOf<T['__init']>, 2>)
---@declareclass T: Parent
function RegisterBase(child, parent, init) end

RegisterBase('ShopPanel', 'Panel', function(self, super, parent)
    -- self: ShopPanel
    -- parent: Panel
    super(parent)
end)
```

展开后会保留构造函数的参数名、可选标记和变参。如果类库用 `Lua.Constructor` 获取构造函数的参数，请在 `__init` 里写全这些参数。

### 用原型提供默认值

如果实例通过 `__index` 访问原型，就可以把字段的默认值放在原型上。

比如，日志对象可以自己指定计时函数，默认使用 `os.clock`。

```lua
local Log = Class 'Log'
Log.clock = os.clock

---@param options { clock?: fun(): number }
function Log:init(options)
    self.clock = options.clock
    self.started = self.clock() --> number
end

local log = setmetatable({}, { __index = Log })
log:init({}) -- 使用 Log.clock

local clock = Log.clock     -- 原型上的默认值
local started = log.started -- 实例上的字段
```

省略 `clock` 时，`self.clock` 被赋值为 `nil`。下次读取时，Lua 就会通过 `__index` 找到 `Log.clock`。

💡 把默认值直接写在模块顶层，LuaLS 就能在实例的方法里识别这个默认值。

### 包装已有方法

包装已有方法时，LuaLS 可以从函数体推断新方法的返回类型。如果想让 LuaLS 检查新方法的参数和返回值是否与原方法一致，可以用 [`$`](README.md#见证类型) 引用原方法的类型。

比如，给 `Log.write` 输出的每条消息加上前缀，仍然返回写入是否成功。

```lua
---@param message string
---@return boolean
function Log.write(message) end

local old = Log.write

---@type $old
function Log.write(message)
    -- message: string
    return old('[app] ' .. message) --> boolean
end
```

## 参数补全

用 `|` 列出参数的候选项。你还可以指定默认选中哪一项、给候选项加说明，或在选中时插入一段代码。

### 预选候选项

用 `|>` 指定打开补全列表时默认选中的值。

```lua
---@param mode
---| "append"
---|> "write"
local function open(mode) end

open('')
--    ^ 默认选中 write

open('a')
--     ^ 补全 append
```

### 追加字符

用 `|+` 让用户在同一个字符串里组合多个选项。LuaLS 只提示字符串里还没有的字符。

```lua
---@param flags string
---|+ "n" # 名称
---|+ "S" # 来源
---|+ "l" # 行号
local function inspect(flags) end

inspect('Sl')
--        ^ 在 S 和 l 之间补全 n，得到 'Snl'
```

### 给候选项加说明

把说明写在候选项的上一行，或者用 `#` 写在候选项后面。

```lua
---@param mode
--- 读取已有文件
---| "r"
---| "w" # 写入新文件
local function open(mode) end

open('')
--    ^ r  读取已有文件
--      w  写入新文件
```

### 插入代码

用反引号把要插入的代码括起来。比如，给回调提供两种写法。

```lua
---@param callback function
---| `function(data) end` # 处理数据
---| `function(err) end`  # 处理错误
local function listen(callback) end

listen()
--     ^ 选择「处理数据」后，插入下面的回调

listen(function(data) end)
```
