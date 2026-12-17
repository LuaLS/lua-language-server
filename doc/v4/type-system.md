# LuaLS V4 类型系统入门

[4.0.0 迁移表](README.md) · [配置指南](configuration.md)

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
