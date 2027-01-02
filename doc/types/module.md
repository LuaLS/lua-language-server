# LuaLS V4 第 6 篇　模块与加载

[类型系统](README.md) · [文档目录](../README.md) · [English](module.en.md)

## 注解速查

| 注解 | 用途 |
| --- | --- |
| [`@import`](#导入类型) | 在当前文件的注解里使用其他模块或库的类型 |
| [`@meta`](#模块声明) | 标记声明文件，指定模块名 |
| [`@version`](#给第三方库标明版本) | 指定哪些版本可以使用这个 API |
| [`@see`](#引用类型或成员) | 引用类型或成员 |
| [`@deprecated`](#标记已弃用的接口) | 标记已弃用的接口 |

| 加载函数用到的类型 | 用途 |
| --- | --- |
| [`Lua.ModName`](#补全模块名) | 补全模块名 |
| [`Lua.RequireName`](#检查模块名是否一致) | 补全模块名，并检查同一个模块是否用了不同的名字加载 |
| [`Lua.Module<T>`](#获取模块的返回类型) | 获取模块的返回类型 |
| [`Lua.FilePath`](#按文件路径加载) | 补全文件路径 |
| [`Lua.FileReturn<T>`](#按文件路径加载) | 获取文件返回的第一个值的类型 |
| [`Lua.FileReturns<T>`](#按文件路径加载) | 获取文件的所有返回值的类型 |

## 导入类型

默认情况下，用 `@class` 声明的类和用 `@alias` 声明的类型别名都是全局的，在项目里的其他文件中可以直接使用。

以下两种情况可以用 `@import` 单独导入类型。

- 类或类型别名标了 `local`，你想在其他文件里使用它。
- 项目只自动导入了部分[命名库](../configuration.md#命名库和类型来源)，你想在当前文件里使用其他库的类型。

比如，`ui.lua` 里声明了一个局部类 `State`。

```lua
-- ui.lua
---@class(local) State
---@field active boolean
```

在 `main.lua` 里导入 `State`，就可以用它标注变量。

```lua
-- main.lua
---@import 'ui' { State }

---@type State
local state
local active = state.active --> boolean
```

💡 写好模块名后，在 `{}` 里就能补全类型名。用 `as` 可以给导入的类型改名。

```lua
---@import 'ui' { State as UIState }

---@type UIState
local state
```

如果局部类型声明在[命名库](#从命名库导入)里，也可以用库名和相对于库根目录的文件路径导入。

```lua
-- 从 Base 库的 ui/geometry.lua 导入 State，并改名为 UIState
---@import Base 'ui/geometry.lua' { State as UIState }
```

`@import` 只在当前文件的注解里生效。要在运行时加载模块，可以用 `require`。

### 从命名库导入

在项目根目录的 `.luarc.json` 里，给库目录起个名字，就可以用这个名字导入库里的类型。

比如，下面的配置把 `./libs/base` 命名为 `Base`，把 `./libs/game` 命名为 `Game`。项目只自动导入 `Game` 的公开类型。

```json
{
  "workspace.library": {
    "Base": "./libs/base",
    "Game": "./libs/game"
  },
  "workspace.imports": ["Game"]
}
```

假设 `Base` 里声明了 `Point` 和 `Rect`，可以在需要它们的文件里任选一种方式导入。

**按名字导入**，就可以直接用类型名写注解。如果用 `as` 给类型改了名，就用新名字。

```lua
---@import Base { Point, Rect as Box }

---@type Point
local origin

---@type Box
local bounds
```

**给整个库起个别名**，在别名后输入 `.` 就能补全类型名。

```lua
---@import Base as geometry

---@type geometry.Point
--               ^ 补全 Point、Rect
local origin
```

**用 `*` 导入所有公开类型**，就可以直接使用它们原来的名字。

```lua
---@import Base as *

---@type Point
local origin

---@type Rect
local bounds
```

💡 如果项目里的每个文件都要用到 `Base`，可以把它也加到 [`workspace.imports`](../configuration.md#命名库和类型来源) 里。

## 模块声明

在文件开头用 `@meta` 标记声明文件。

| 写法 | LuaLS 如何查找模块 |
| --- | --- |
| `@meta` | 按文件路径查找 |
| `@meta app.clock` | 只使用指定的模块名 `app.clock` |
| `@meta _` | 文件只提供声明，不作为模块加载 |

假设宿主提供了一个名为 `app.clock` 的模块。把下面的声明保存在工作区或库目录下的 `vendor/clock.lua` 里。

```lua
---@meta app.clock

local clock = {}

---@return integer
function clock.now() end

return clock
```

在其他文件里就能补全模块名和成员。

```lua
local clock = require 'app.clock'
local timestamp = clock.now() --> integer
```

💡 即使项目里还有一个 `app/clock.lua`，LuaLS 查找 `app.clock` 时也会优先使用 `vendor/clock.lua` 里的声明。

## 给自己的加载函数加注解

LuaLS 通过注解为 `require` 补全模块名、推断返回类型。以 Lua 5.4 为例，下面是[内置的声明](../../meta/template/package.lua#L3)。

```lua
---@alias Lua.RequireName Lua.ModName

---@generic T: Lua.RequireName
---@param modname T
---@return Lua.Module<T>
---@return unknown? loaderdata
function require(modname) end
```

`Lua.RequireName` 是 `Lua.ModName` 的别名。模块名的补全、悬浮和跳转都在 [`Lua.ModName` 的声明](../../meta/template/tools-lua.lua#L119)里通过[元编程](metaprogramming.md#从内置声明查找示例)实现。

泛型 `T` 记录你传入的模块名，`Lua.Module<T>` 根据这个名字取得模块的返回类型。

比如，加载上面的 `app.clock` 模块时，LuaLS 会这样推断。

```lua
local clock = require 'app.clock'
-- T             --> 'app.clock'
-- Lua.Module<T> --> Lua.Module<'app.clock'>

local timestamp = clock.now() --> integer
```

你也可以给自己的加载函数加上类似的注解。

### 补全模块名

把参数标注为 `Lua.ModName`，就可以在字符串里补全模块名、查看模块说明或跳转到模块文件。

```lua
---@param name Lua.ModName
local function runTest(name) end

runTest('app.')
--           ^ 补全 app.clock
```

### 检查模块名是否一致

`Lua.ModName` 和 `Lua.RequireName` 都支持模块名补全、悬浮和跳转。如果你的加载函数也像 `require` 一样按模块名缓存结果，可以用 `Lua.RequireName` 让 LuaLS 额外检查模块名是否一致。

比如，下面两个名字都指向 `sample/init.lua`。由于缓存用的是不同的名字，这个文件可能会执行两次。

```lua
require 'sample'
require 'sample.init' -- different-requires：同一个文件用了两个不同的模块名
```

### 获取模块的返回类型

如果函数像 `require` 一样返回模块，用[泛型](generic.md#泛型函数)把模块名和返回类型关联起来。

```lua
---@generic T: Lua.ModName
---@param name T
---@return Lua.Module<T>
local function import(name) end

local clock = import('app.clock')
local timestamp = clock.now() --> integer
```

也可以直接用 `Lua.Module` 标注变量或字段。

```lua
---@type Lua.Module<'app.clock'>
local clock
local timestamp = clock.now() --> integer
```

直接标注变量时，LuaLS 从写注解的文件开始查找模块。通过加载函数获取模块时，LuaLS 从调用函数的文件开始查找。

💡 从 V3 迁移时，原来用 `runtime.special` 配置的加载函数可以直接在函数定义上加注解。原来的 `@module` 变量注解可以改用 `Lua.Module`。

如果入口文件用加载名拼接子模块名，LuaLS 会把本次加载名作为文件顶层 `...` 的第一项。

```lua
-- ui/init.lua
local prefix = (...) .. '.'
return { Button = require(prefix .. 'Button') }
```

加载 `ui` 时，调用方可以补全 `ui.Button` 导出的成员。如果同一个入口以 `app.ui` 加载，这次查找的就是 `app.ui.Button`。直接打开入口文件或按文件路径加载时，LuaLS 不会根据路径猜测模块名。

### 按文件路径加载

把参数标注为 `Lua.FilePath`，就可以补全文件路径、查看文件说明或打开对应的文件。

比如，`config/game.lua` 返回游戏的宽度和高度。

```lua
-- config/game.lua
return 1280, 720
```

用 `Lua.FileReturn` 取得第一个返回值的类型，用 `Lua.FileReturns` 取得所有返回值的类型。

```lua
Lua.FileReturn<'config/game.lua'>  --> 1280
Lua.FileReturns<'config/game.lua'> --> [1280, 720]
```

如果加载函数像 `dofile` 一样返回文件里的所有值，用 `...` [拆开元组](function.md#元组的组装和拆包)。

```lua
---@generic T: Lua.FilePath
---@param path T
---@return ...Lua.FileReturns<T>
local function run(path) end

local width, height = run('config/game.lua') --> 1280, 720
```

💡 LuaLS 按[文件搜索目录](../configuration.md#文件搜索目录)查找文件，从源码推断[文件的返回值](metaprogramming.md#读取文件的返回值)。

## 文档中的符号链接

在文档注释里用 `lua://` 链接到类、函数或字段。输入 `lua://` 后可以补全名字，也可以从链接跳转到定义。

```lua
---@class Player
local Player = {}
function Player:login() end

---参见[登录](lua://Player.login)
local function start() end
```

把鼠标悬停在 `start` 上，点击说明里的「登录」就能跳到 `login` 方法的定义。

## 引用类型或成员

也可以用 `@see` 引用上面的 `Player` 或它的成员。输入 `Player.` 后可以补全成员名，点击名称可以跳转到定义。

```lua
---@see Player
---@see Player.login
local function start() end
```

悬浮查看函数时，引用会依次列在说明下方。能唯一定位的名称可以点击跳转。找不到目标或有多个目标时，仍会显示名称。

## 标记已弃用的接口

用 `@deprecated` 标记已弃用的接口。在同一行写明替代方法，调用者就能在弃用提示里看到这段说明。

```lua
---@deprecated 请改用 Player.login。
function Player:signIn() end
```

如果希望调用者能在悬浮窗口里点击链接跳转，可以把替代方法写在文档注释里。

```lua
---请改用 [Player.login](lua://Player.login)。
---@deprecated
function Player:signIn() end
```

## 兼容多个 Lua 版本

不同版本的 Lua 可能把同一个函数放在不同的地方。比如，Lua 5.1 用 `unpack`，Lua 5.2 起用 `table.unpack`。

```lua
local unpack = table.unpack or unpack
```

也可以先检查函数是否存在，再调用它。

```lua
if table.create then
    return table.create(10)
end
```

## 给第三方库标明版本

用 `@version` 标明哪些版本的库提供了这个函数。

假设 `love` 库从 11.4 版开始提供 `renderFrame`。

```lua
---@meta

---@version love >=11.4
function renderFrame() end
```

在项目的 `.luarc.json` 里填写实际使用的库版本。

```json
{
  "runtime.libraryVersions": { "love": "11.4" }
}
```

💡 `runtime.version` 指定 Lua 版本，`runtime.libraryVersions` 指定第三方库的版本。LuaLS 会根据这些配置检查 API 是否可用，相关诊断是 `version-mismatch`。
