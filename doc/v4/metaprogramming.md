# LuaLS V4 元编程

[迁移手册](README.md) · [配置](configuration.md) · [类型系统](type-system.md) · [English](metaprogramming.en.md)

元编程允许声明文件用 Lua 计算类型。适合返回值依赖字符串内容、表字段或项目资源的 API。固定签名可直接使用类型注解。少数几种固定调用形式可以使用重载。

**兼容范围**　预览版及 V4 发布初期的元编程 API 仍可能调整。分发声明的库应记录验证过的 LuaLS 版本，并在升级后复查示例。

**从 4.0.0 预览版迁移**　别名上下文已从 `c` 改为 `lua`，旧名称不再注入。请更新求值、悬浮、跳转和补全分段中对上下文的引用。自己声明的局部变量不需要改名。

## 在声明文件里计算类型

假设项目用同一个函数读取配置。键名决定返回类型，端口号是整数，名称是字符串。

将下面的文件保存为 `options.lua`，放在项目能分析到的目录里，或把声明目录加到 `workspace.library`。

```lua
---@meta

--[[@@@ alias(transparent) Option<K>
local key = K:literal()
if key == 'port' then return lua.type 'integer' end
if key == 'name' then return lua.type 'string' end
return lua.type 'any'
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
3. LuaLS 执行长注释里的 Lua 代码。`K` 是类型节点（`Node`），它的 `literal` 方法取出字面量。匹配后返回整数类型，`transparent` 让悬浮直接展示计算结果。
4. 这里的最后一行决定了其他键的行为。若传入的键只能确定是字符串，或者键名没有匹配任何分支，本例返回 `any`。要检查拼错的键，可以另外给参数限制可选名称。

如果 `transparent` 别名算不出类型，悬浮和补全也会显示 `any`。这只影响显示。上例最后一行则明确返回了 `any` 类型。

普通 Lua 会跳过这段长注释。LuaLS 在受限的元编程环境中执行它。块内可以根据类型参数构造新类型，不能改写项目 AST。类型名 `Option` 来自声明，计算时不会向项目动态注册新名字。

## 直接使用类型参数

在上例的别名求值段（`@value`）中，`K`、`lua.args.K` 和 `lua.args[1]` 指向同一个 `Node`。编辑器可以补全参数名和节点方法。悬浮可查看类型，跳转定义会定位到别名头里的参数。

同名局部变量会遮蔽类型参数。参数名与 `lua`、`string` 等宿主名称冲突时，请通过 `lua.args` 按名称或位置取值。共享函数和其他分段看不到求值段里的局部参数。

## 自己写一个 Partial

前面用到的 `Partial` 也是这样实现的。为了和内置名称区分，这里把它叫作 `Patch`。将下面这段放在声明文件里。

```lua
--[[@@@ alias(transparent) Patch<T>
local fields = {}
for field in T:fields() do
    fields[#fields+1] = field:optional()
end
return lua.record(fields)
]]
```

节点的 `fields` 方法逐个返回字段（`Field`），字段的 `optional` 方法生成可选字段，`lua.record` 用这些字段构造一个新的表类型。在调用方定义要更新的类型。

```lua
---@class Settings
---@field volume number
---@field muted boolean

---@type Patch<Settings>
local change = { muted = true }
local volume = change.volume  -- number | nil
```

原来 `Settings` 的 `volume` 仍然必填。只有 `Patch<Settings>` 允许缺少它。给 `Settings` 添加一个新字段后，补丁类型也有了这个可选字段，不用再维护第二份列表。字段的 `required` 和 `readonly` 方法分别生成必填字段和只读字段，`matchesKey` 检查键是否匹配。完整实现见[工具类型](../../meta/template/tools.lua)。

## 读取字段与元组槽位

节点的 `get` 方法按键读取一个类型节点。键可以是字符串、整数，或表示这类键的节点。下面的元组有两个槽位，第二个显式存放了 `nil`。

```lua
local t = lua.tuple { lua.type 'integer', lua.value(nil) }
local count = t:len()           -- 2
local second = t:get(2)         -- Node (nil)
local value, reason = t:get(3)  -- nil, 'missing'

local item = lua.table { id = lua.type 'integer' }
local items = item:array()
local id = items:get(1):get('id')  -- integer
```

`len` 统计固定元组的所有槽位，长度不确定时返回 `nil`。显式的 `nil` 也有自己的类型节点。找不到键时，`get` 返回 `nil` 和 `'missing'`，无法确定时返回 `nil` 和 `'unknown'`。

`valueType` 可以在字面量未知时取得类型名。例如用整数变量指定读取字节数，即使不知道要读多少字节，也能判断成功结果是字符串。

`raw` 返回跳过字段回退的节点。对联合类型，它分别取出各分支的原表。因此只在后备表中存在的键会被视为缺失，原表上的 `false` 和可空字段的 `nil` 都会保留。

用 `F:parameters()` 取得函数的完整形参元组，包含冒号方法的隐式 `self`。节点没有函数签名时返回 `nil`。全局工具 `ParamsOf<F>` 使用这个方法。可选形参按下标读取时包含 `nil`，在函数签名中展开时保留可选标记。

```lua
--[[@@@ alias(transparent) CallbackArgs<F: function>
    return F:parameters()
]]
---@alias Handler fun(id: integer, label?: string)
---@alias Listener fun(source: string, ...CallbackArgs<Handler>)
```

用 `Node:slice(first, last)` 截取元组，两端都包含在内。省略末项时取到末尾。对元组联合，各分支分别截取。变参的长度未知，可以保留整个尾部或只取固定前缀。如果区间依赖未知的长度，方法返回 `nil`，全局工具 `Slice` 回退到 `any[]`。

```lua
--[[@@@ alias(transparent) MethodArgs<F: function>
    local args = F:parameters()
    return args and args:slice(2)
]]
```

节点还提供 `signature`（可传选项表）、`fallback`（接收基础类型）和 `array` 方法。上下文 `lua` 提供类型参数 `lua.args`、构造函数 `lua.type`、`lua.value`、`lua.table`、`lua.tuple`、`lua.record`、`lua.field`，以及模块和文件查询。旧的上下文函数仍然可用。`lua.member` 只接受字符串键，数字下标请用 `get`。

## 返回推测的类型成员

`Node:maybe()` 对当前节点的每个成员应用 [`~` 后缀](type-system.md#推测类型)，原节点保持不变。只想对转换失败产生的空值放宽检查时，可以只标记空值。

```lua
return lua.type('integer') | lua.value(nil):maybe()
```

结果为 `integer | nil~`。传参时仍会检查整数部分，判空分支也仍然可达。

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

[标准库声明](../../meta/template/string.lua#L166)里负责这件事的签名如下，省略了版本、文档和返回值使用要求的注解。

```lua
---@generic F: string
---@param fmt F
---@param s string
---@param pos? integer
---@return ...Lua.UnpackResults<F>
function string.unpack(fmt, s, pos) end
```

`Lua.UnpackResults<F>` 读取格式串，把每个结果的类型依次放进列表，再追加位置的整数类型。`lua.tuple` 将列表组成固定长度的元组。返回注解前的 `...` 按顺序展开元组，所以每个接收变量都能得到自己的类型。

[`select` 的声明](../../meta/template/basic.lua)把变参作为元组传给元编程。[`Lua.Unpack`](../../meta/template/tools-lua.lua) 按表键取出一段值。负下标在 `select` 里从末尾倒数，在 `unpack` 里直接作为表键。

```lua
local a, b = select(-2, 1, nil, 'end')       -- nil, 'end'
local x, y = table.unpack({ 1, 2 }, 0, 1)    -- nil, 1
```

如果格式串只能确定是 `string`，声明会返回元素为 `any` 的数组。数组的长度未知，只能在末尾展开。固定长度的元组还可以在展开后接其他返回值。

[打包检查](../../meta/template/format.lua)也使用同一个格式解析函数。`c4` 可以接收不足四字节的字符串，整数项也可以接收能转成整数的字符串。`type-invalid-format` 标记有问题的实参，缺参时标记对应的格式项。格式串无法确定、超过 4096 字节或需要超过 256 个值时，按动态格式处理。

## 检查格式化参数

如果日志函数按 `string.format` 的规则处理参数，可以用 `$Format` 指出格式串形参的名字。

```lua
---@tag $Format fmt
local function log(level, fmt, ...)
    print(level, string.format(fmt, ...))
end

log('info', 'id=%d', '42')
log('info', 'id=%d', false)
```

第一条调用可以把字符串转换为数字。第二条会在 `false` 上报告 `type-invalid-format`。缺少参数时，提示标在对应的格式项上。`%%` 不占参数。LuaLS 会按项目的 Lua 版本检查转换，格式串无法确定时跳过检查。

## 读取文件的返回值

自定义加载器可以用 `Lua.FileReturns<T>` 取得与 `dofile` 相同的返回值。

```lua
---@generic T: Lua.FilePath
---@param path T
---@return ...Lua.FileReturns<T>
local function run(path)
    return dofile(path)
end
```

`lua.fileReturns` 按调用方工作区的搜索顺序选取第一个匹配文件。它读取当前语义快照，不执行文件。两个值之间的 `nil` 也占一个位置。文件没有返回值时得到空元组。找不到文件时，别名保留数量未知的返回值。只需要首值时可用 `Lua.FileReturn<T>` 或 `lua.fileReturn`。

`loadfile` 成功时返回函数，调用这个函数才会得到文件的返回值。加载失败时，第二项是错误消息。

## 一次读取多个值

```lua
local id, name, score = file:read('n', 'l', 'n')
if id ~= nil and score ~= nil then
    print(id, name, score)
end
```

读取可能中途停止。底层 I/O 出错时会返回 `nil`、错误消息和整数错误码。只检查 `score` 可能把错误码当成分数。整文件读取也可能失败。Lua 5.1 和 5.2 需要使用 `*n` 和 `*l`。[Lua.ReadResults](../../meta/template/tools-lua.lua#L464) 最多追踪 32 个格式，超出上限或数量未知时回退到变长返回值。

## 从字面量计算结果

在 Lua 5.3 及以上版本，内置声明可以分别算出字节数和码点数。示例文件使用 UTF-8 编码。

```lua
local bytes = string.len('中')              -- 3
local a, b, c = string.byte('中', 1, -1)   -- 228, 184, 173
local count = utf8.len('中')               -- 1
local point = utf8.codepoint('中')         -- 20013
local value = tonumber('2b', 16)           -- 43
```

`string.byte` 和 `utf8.codepoint` 都使用字节下标。空区间没有返回值。超过 256 项时，结果退回变长整数序列。UTF-8 分析最多检查 4096 字节的区间。`utf8.len` 遇到非法编码时会返回 `nil` 和第一个错误的字节位置。

`tonumber` 可以计算简单的十进制整数，也可以指定 2 到 36 进制。文本最多 64 字节，绝对值最多 16,777,215。更大的数、浮点文本和动态字符串仍保留转换失败的可能。

## 模式串里的括号

```lua
local text = 'Lua 5'
for pos, word in text:gmatch('()(%w+)') do
    print(pos, word)
end
local first, last, name = text:find('(%w+)')
if first then
    print(last, name)
end
```

空括号捕获当前位置，普通括号捕获文本。上面的 `pos` 是整数，`word` 是字符串。如果模式里没有捕获，`gmatch` 每次迭代会给出完整匹配的字符串，`gsub` 也会把它传给替换函数。`find` 先返回起点和终点，再返回捕获。判断 `first` 成功后，`last` 是整数，`name` 是字符串。

`Lua.PatternCaptures` 把成功和失败写成两个元组的联合。`match` 也用这个办法。传给 `find` 的第四个参数为 `true` 时，括号只是普通字符，成功也只有两个位置。

`Lua.PatternCaptures` 的模式参数接受字符串或数字。第二个参数 `Lua.PatternMode` 可以补全 `'find'`、`'match'`、`'iterate'` 和 `'replace'`。后两个可选参数分别是纯文本查找开关和起始位置，默认为 `false` 和 `1`。

当一个捕获只含 `%d`、`%d+`、`[0-9]` 或 `[0-9]+` 时，成功结果是 `Lua.DigitString`。它继承 `string`，可以直接调用字符串方法。

```lua
local count, cap = text:match('^(%d+)#(%d+)$')
if count then
    local value = tonumber(cap)  -- number
end
```

判断 `count` 成功后，`cap` 也一定是非空数字串。普通转换得到 `number`。很长的数字串可能超出整数范围。改用 `%d*` 时捕获可以为空，转换结果仍包含 `nil`。

## 执行范围

- 项目源码和元编程分别分析。块内使用 Lua 5.5 和宿主提供的受限接口。项目的 `runtime.version` 只选择业务代码所用的 Lua 版本。
- 类型名称需要静态声明。可以从参数构造新的匿名记录、数组或元组。类型提交给引擎后不能再修改，要调整时构造新的类型。
- 可使用 `workspace:readServerText` 读取语言服务看到的文本，包括尚未保存的编辑。`workspace:readDiskBytes` 读取磁盘原始字节。读取失败时检查返回值。
- 在[虚拟工作区](configuration.md#服务端和客户端一起开发)中，相对路径从当前子项目根目录起算。读取范围可以覆盖编辑器打开的整个根目录。读取资源不会把目录里的 Lua 文件加入当前项目。外部库还可以读取其自身根目录内的资源。
- 语法或运行错误应定位到对应块检查。静态类型诊断本身不会阻止块运行。调试时先用具体字面量核对返回类型，再测试无法确定参数时的分支。
- `Lua.codeLens.metaprogram` 控制入口上方的性能统计。CPU 耗时只累计执行时间，真实时间还包括等待。查看统计不会执行代码。

## 从内置声明查找示例

[全局工具](../../meta/template/tools.lua)和[`Lua.` 前缀工具](../../meta/template/tools-lua.lua)都能直接用于项目注解。比如禁用 `debug` 后，仍能使用 `Lua.DebugInfoFor`，但不会引入 `debug.getinfo`。字段和返回值仍按项目的 Lua 版本计算。

| 目标 | 示例 |
| --- | --- |
| 遍历、筛选或修改字段 | [`Partial`、`Pick`、`Readonly`](../../meta/template/tools.lua) |
| 从模块名计算返回类型，提供跳转和悬浮 | [`Lua.Module`、`Lua.ModName`](../../meta/template/tools-lua.lua) |
| 按路径加载文件 | [`Lua.FilePath`、`Lua.FileReturns<T>`](../../meta/template/tools-lua.lua) 分别使用 `lua.findFiles`、`lua.completeFiles` 和 `lua.fileReturns` |
| 缺失字段从另一类型读取 | [`Lua.WithFallback`](../../meta/template/tools-lua.lua) |
| 从指定位置取出剩余参数 | [`Lua.Select`](../../meta/template/tools-lua.lua#L346) |
| 按格式串构造返回值 | [`Lua.UnpackResults`](../../meta/template/tools-lua.lua#L317) |
| 按模式串推断捕获和回调参数 | [`Lua.PatternCaptures`](../../meta/template/tools-lua.lua#L138) |
| 按 `debug.getinfo` 的选项筛选字段 | [`Lua.DebugInfoFor`](../../meta/template/tools-lua.lua#L425) |
| 按字节区间构造返回元组 | [`Lua.StringBytes`](../../meta/template/tools-lua.lua#L328), [`Lua.Utf8Results`](../../meta/template/tools-lua.lua#L505) |
| 按进制转换整数字面量 | [`Lua.NumberFromText`](../../meta/template/tools-lua.lua#L368) |
