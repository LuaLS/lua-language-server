# LuaLS V4 类型系统入门

[4.0.0 迁移表](README.md) · [配置指南](configuration.md) · [元编程](#在声明文件里计算类型) · [多个返回值](#一个类型可以展开成多个返回值)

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
| `Lua.WithFallback<T, F>` | 读取时先用原表的非空值，字段缺失或为 `nil` 时再查后备类型 |

这些工具类型由[随包声明](../../meta/template/tools.lua)提供。例如 `Partial` 通过元编程遍历类型参数的字段，将每个字段设为可选，再组合成新的记录类型。计算结果供类型检查和编辑器查询使用，不需要在业务 Lua 中加载这些函数。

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

在调用方，`T` 对应模块名 `'sample'`，`Lua.Module<T>` 取该模块的返回类型。

```lua
local lib = import('sample')
local price = lib.price  -- 42
```

`runTest` 和 `import` 是两个声明示例。项目里已经有实现时，把注解写在实现上方就够了。项目里没有这些函数时，仅添加声明不会给运行时增加加载能力。

## 在声明文件里计算类型

有时参数是同一种类型，返回值却取决于传进去的具体内容。例如项目从配置表中读一个值，端口号是整数，名称是字符串。键很少时可以写重载。键多或类型需要计算时，可以把规则写在元编程块里。

将下面的文件保存为 `options.lua`，放在项目能分析到的目录里，或把声明目录加到 `workspace.library`。

```lua
---@meta

--[[@@@ alias(transparent) Option<K>
local key = c.literal(c.args.K)
if key == 'port' then return c.type 'integer' end
if key == 'name' then return c.type 'string' end
return c.type 'any'
]]

---@generic K
---@param key K
---@return Option<K>
function getOption(key) end
```

在另一个文件里使用项目提供的函数。

```lua
local port = getOption('port')  -- integer
local name = getOption('name')  -- string
```

以读取端口为例。

1. `@meta` 表示这是声明文件。函数末尾的空函数体只用来描述 API。业务程序不用加载这个文件。
2. 调用时，泛型参数 `K` 保留了字符串字面量 `'port'` 的类型，返回注解要求计算 `Option<K>`。
3. LuaLS 执行长注释里的 Lua 代码。`c.args.K` 是类型，`c.literal` 从中取出字面量。匹配后返回整数类型，`transparent` 让悬浮直接展示计算结果。
4. 这里的最后一行决定了其他键的行为。若传入的键只能确定是字符串，或者键名没有匹配任何分支，本例返回 `any`。要检查拼错的键，可以另外给参数限制可选名称。

普通 Lua 会跳过这段长注释。LuaLS 在受限的元编程环境中执行它。块内可以根据类型参数构造新类型，不能改写项目 AST。类型名 `Option` 来自声明，计算时不会向项目动态注册新名字。

## 自己写一个 Partial

前面用到的 `Partial` 也是这样实现的。为了和内置名称区分，这里把它叫作 `Patch`。将下面这段放在声明文件里。

```lua
--[[@@@ alias(transparent) Patch<T>
local fields = {}
for field in c.fields(c.args.T) do
    fields[#fields+1] = c.optional(field)
end
return c.record(fields)
]]
```

`c.fields` 遍历传进来的类型，`c.optional` 生成可选字段，`c.record` 用这些字段构造一个新的表类型。继续使用前面声明的 `Settings`。

```lua
---@type Patch<Settings>
local change = { muted = true }
local volume = change.volume  -- number | nil
```

原来 `Settings` 的 `volume` 仍然必填。只有 `Patch<Settings>` 允许缺少它。给 `Settings` 添加一个新字段后，补丁类型也有了这个可选字段，不用再维护第二份列表。把 `c.optional` 改成 `c.readonly` 就能得到只读字段，完整实现见[工具类型](../../meta/template/tools.lua)。

## 一个类型可以展开成多个返回值

从 Lua 5.3 开始，`string.unpack` 会根据格式串返回若干个值，最后再返回下一次读取的位置。

```lua
local data = string.pack('I2c4', 1, 'Lua!')
local id, text, pos = string.unpack('I2c4', data)
-- id: integer, text: string, pos: integer
```

这里的 `I2` 读出一个整数，`c4` 读出四字节字符串。把格式串改成只有 `I2`，第二个返回值就变成了位置。可以在同一个文件里试一下。

```lua
local first, nextPos = string.unpack('I2', data)
-- first: integer, nextPos: integer
```

[标准库声明](../../meta/template/string.lua#L157)里负责这件事的签名如下，省略了版本和文档注解。

```lua
---@generic F: string
---@param fmt F
---@param s string
---@param pos? integer
---@return ...Lua.UnpackResults<F>
function string.unpack(fmt, s, pos) end
```

`Lua.UnpackResults<F>` 读取格式串，把每个结果的类型依次放进列表，再追加位置的整数类型。`c.tuple` 将列表组成固定长度的元组。返回注解前的 `...` 按顺序展开元组，所以每个接收变量都能得到自己的类型。

如果格式串只能确定是 `string`，声明会返回元素为 `any` 的数组。数组的长度未知，只能在末尾展开。固定长度的元组还可以在展开后接其他返回值。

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
