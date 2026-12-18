# LuaLS V4 元编程

[迁移手册](README.md) · [配置](configuration.md) · [类型系统](type-system.md) · [English](metaprogramming.en.md)

元编程允许声明文件用 Lua 计算类型。适合返回值依赖字符串内容、表字段或项目资源的 API。固定签名可直接使用类型注解。少数几种固定调用形式可以使用重载。

**兼容范围**　预览版及 V4 发布初期的元编程 API 仍可能调整。分发声明的库应记录验证过的 LuaLS 版本，并在升级后复查示例。

## 在声明文件里计算类型

假设项目用同一个函数读取配置。键名决定返回类型，端口号是整数，名称是字符串。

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

`c.fields` 遍历传进来的类型，`c.optional` 生成可选字段，`c.record` 用这些字段构造一个新的表类型。在调用方定义要更新的类型。

```lua
---@class Settings
---@field volume number
---@field muted boolean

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

[标准库声明](../../meta/template/string.lua#L157)里负责这件事的签名如下，省略了版本、文档和返回值使用要求的注解。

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

## 执行范围

- 项目源码和元编程分别分析。块内使用 Lua 5.5 和宿主提供的受限接口。项目的 `runtime.version` 只选择业务代码所用的 Lua 版本。
- 类型名称需要静态声明。可以从参数构造新的匿名记录、数组或元组。类型提交给引擎后不能再修改，要调整时构造新的类型。
- 可使用 `workspace:readServerText` 读取语言服务看到的文本，包括尚未保存的编辑。`workspace:readDiskBytes` 读取磁盘原始字节。读取失败时检查返回值。
- 在[虚拟工作区](configuration.md#服务端和客户端一起开发)中，相对路径从当前子项目根目录起算。读取范围可以覆盖编辑器打开的整个根目录。读取资源不会把目录里的 Lua 文件加入当前项目。外部库还可以读取其自身根目录内的资源。
- 语法或运行错误应定位到对应块检查。静态类型诊断本身不会阻止块运行。调试时先用具体字面量核对返回类型，再测试无法确定参数时的分支。

## 从内置声明查找示例

| 目标 | 示例 |
| --- | --- |
| 遍历、筛选或修改字段 | [`Partial`、`Pick`、`Readonly`](../../meta/template/tools.lua) |
| 从模块名计算返回类型，提供跳转和悬浮 | [`Lua.Module`、`Lua.ModName`](../../meta/template/tools.lua) |
| 按路径加载文件 | [`Lua.FilePath`、`Lua.FileReturn<T>`](../../meta/template/tools.lua) 分别使用 `c.findFiles`、`c.completeFiles` 和 `c.fileReturn` |
| 缺失字段从另一类型读取 | [`Lua.WithFallback`](../../meta/template/tools.lua) |
| 按格式串构造返回值 | [`Lua.UnpackResults`](../../meta/template/string.lua#L157) |
