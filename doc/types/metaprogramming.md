# LuaLS V4 第 8 篇　元编程

[类型系统](README.md) · [泛型和工具类型](generic.md) · [文档目录](../README.md) · [配置](../configuration.md) · [English](metaprogramming.en.md)

你可以用 Lua 代码计算类型，也可以自己编写补全、悬浮和跳转的逻辑。

比如，`splitWords` 按空白字符把字符串拆成单词。你可以让 LuaLS 在编辑时就算出返回的数组里有几个单词，每个单词是什么。

```lua
local words = splitWords('hello Lua') --> ['hello', 'Lua']
local first = words[1]               --> 'hello'
local last  = words[2]               --> 'Lua'
```

| 想做什么 | 相关写法 |
| --- | --- |
| [计算类型别名](#用-lua-计算类型) | `@@@ alias`、`@value` |
| [获取类型参数](#直接使用类型参数) | `lua.args`、`literal` |
| [修改字段](#自己写一个-partial) | `fields`、`optional`、`lua.record` |
| [读取字段和元组](#读取字段和元组) | `get`、`len`、`slice` |
| [标记猜测类型](#返回猜测的类型成员) | `maybe` |
| [根据参数计算多个返回值](#一个类型可以展开成多个返回值) | `lua.tuple` |
| [自定义补全、悬浮和跳转](#自定义补全悬浮和跳转) | `@completion`、`@hover`、`@definition` |
| [给函数加标签](#给函数加标签)、[自定义诊断](#自定义诊断) | `@tag`、`@@@diagnostic` |
| [借用内置标签](#借用内置标签) | `Lua.Format`、`Lua.Pack` |

## 用 Lua 计算类型

元编程代码可以直接写在普通 Lua 文件里，也可以放在[声明文件](module.md#模块声明)里。

在元编程里，LuaLS 用 `Node` 对象表示类型。比如，下面的 `S` 就是一个 `Node`，可以调用它的 `literal` 方法取出字符串字面量。

用 `@@@ alias` 定义一个[泛型别名](generic.md#泛型别名)。LuaLS 会执行 `@value` 下面的代码，用它的返回值确定别名的类型。下面的例子把每个单词的字面量类型组成一个[元组](README.md#元组)。

```lua
--[[@@@ alias(transparent) Words<S: string>
@value
    -- 以 Words<'hello Lua'> 为例
    local text = S:literal()  -- 从字面量类型中取出字符串 'hello Lua'
    if not text then         -- 无法取出字符串字面量？
        return lua.type('string'):array()  -- 返回 string[]
    end

    local words = {}  -- 按顺序保存每个单词的类型
    for word in text:gmatch('%S+') do  -- 依次取出 'hello' 和 'Lua'
        words[#words + 1] = lua.value(word)  -- 把单词包装成Node
    end
    return lua.tuple(words)  -- 组成元组类型 ['hello', 'Lua']
]]
```

💡 如果别名里只有 `@value` 这一段，就可以省略 `@value`。

```lua
Words<'hello Lua'>  --> ['hello', 'Lua']
Words<'a  b  c'>    --> ['a', 'b', 'c']
Words<string>       --> string[]
```

接下来，用 `Words` 标注 `splitWords` 的返回类型。下面省略了函数实现。

```lua
---@generic S: string
---@param text S
---@return Words<S>
function splitWords(text) end
```

💡 [`transparent`](class.md#透明别名transparent) 让悬浮提示直接显示计算结果。长注释里的代码由 LuaLS 执行，项目运行时仍然调用你自己的 `splitWords`。

## 直接使用类型参数

在 `@value` 里，你可以直接用参数名访问类型参数，也可以从 `lua.args` 里取。

```lua
-- 计算 Words<'hello Lua'> 时
S:literal()           --> 'hello Lua'
lua.args.S:literal()  --> 'hello Lua'
lua.args[1]:literal() --> 'hello Lua'
```

### 类型和字面量

用 `lua.type` 按名字获取类型，用 `lua.value` 获取一个具体值的[字面量类型](README.md#字面量类型)。

```lua
lua.type('string')  --> string
lua.value('string') --> 'string'
lua.value(42)       --> 42
```

反过来，用 `literal` 取出具体的值，用 `valueType` 查看值的类型。

```lua
local word = lua.value('Lua')
word:literal()   --> 'Lua'
word:valueType() --> 'string'
```

💡 在编辑器里输入 `lua.` 或 `S:` 可以补全可用的字段和方法，也可以跳转到对应的声明。

## 自己写一个 Partial

[工具类型](generic.md#工具类型)里的 `Partial` 会把所有字段变成可选字段。我们也来写一个，叫作 `Patch`。

```lua
Patch<{ x: number, y: number }> --> { x?: number, y?: number }
```

用 `fields` 遍历字段，用 `optional` 把每个字段改成可选，最后用 `lua.record` 把它们组成新的表类型。

```lua
--[[@@@ alias(transparent) Patch<T: table>
    local fields = {}
    for field in T:fields() do
        fields[#fields + 1] = field:optional()
    end
    return lua.record(fields)
]]
```

💡 把 `optional` 换成 `required` 就能得到必填字段，换成 `readonly` 就能得到只读字段。还可以用 `matchesKey` 挑出需要的字段，见 [`Pick`](../../meta/template/tools.lua#L50) 的实现。

## 读取字段和元组

### 取字段

用 `lua.table` 创建表类型，再用 `get` 取出字段的类型。

```lua
local player = lua.table {
    name = lua.type 'string',
    score = lua.type 'integer',
}

player:get('name')  --> string
player:get('score') --> integer
```

用 `array` 可以得到对应的数组类型。

```lua
local players = player:array()
players:get(1):get('name') --> string
```

💡 如果用 `fallback` 指定了备用表，想只查原表的字段，可以先调用 `raw`。

### 取元组中的元素

用 `lua.tuple` 创建元组，用 `len` 获取长度，用 `get` 读取指定位置的类型。

```lua
local pair = lua.tuple { lua.type 'integer', lua.value(nil) }

pair:len()  --> 2
pair:get(1) --> integer
pair:get(2) --> 表示 nil 的类型节点
pair:get(3) --> nil, 'missing'
```

数字键从 1 开始、连续且每项都必填并确定非空的记录，也能用 `len` 取长度、用 `slice` 截取元组。稀疏记录和可选键无法确定长度。

### 取函数的参数

用 `parameters` 取得函数的参数元组，再用 `slice` 截取其中一段。泛型篇的 [`ParamsOf` 和 `Slice`](generic.md#获取函数的参数类型) 就是这样实现的。

比如，冒号方法的第一个参数是 `self`，从第二项开始取就能跳过它。

```lua
--[[@@@ alias(transparent) MethodArgs<F: function>
    local args = F:parameters()
    return args?:slice(2)
]]
```

```lua
MethodArgs<fun(self: Player, score: integer)> --> [integer]
```

💡 元编程环境支持可选链语法。这里用 `?:` 调用方法，如果 `args` 是 `nil`，就直接返回 `nil`。

## 返回猜测的类型成员

用 `maybe` 给类型加上 [`~`](README.md#猜测类型)。比如，想表示转换的结果是整数，但也有可能失败，可以只给 `nil` 加上 `~`。

```lua
local result = lua.type('integer') | lua.value(nil):maybe()
--    ^^^^^^
--    integer | nil~
```

## 一个类型可以展开成多个返回值

用 `lua.tuple` 把返回类型组成元组，再用 `...` [拆包](function.md#元组的组装和拆包)。

比如，Lua 5.3 起提供的 `string.unpack` 会按格式串读出多个值，最后再返回下一次读取的位置。

```lua
local data = string.pack('I2c4', 1, 'Lua!')
local id, pos = string.unpack('I2', data)         --> integer, integer
local id, text, pos = string.unpack('I2c4', data) --> integer, string, integer
```

`I2` 读出一个整数，`c4` 读出一个四字节字符串。[`Lua.UnpackResults`](../../meta/template/tools-lua.lua#L332) 把这些类型按顺序放进元组，最后加上表示位置的 `integer`。

```lua
Lua.UnpackResults<'I2'>   --> [integer, integer]
Lua.UnpackResults<'I2c4'> --> [integer, string, integer]
```

下面是简化后的 [`string.unpack`](../../meta/template/string.lua#L172) 声明。

```lua
---@generic F: string
---@param fmt F
---@param s string
---@param pos? integer
---@return ...Lua.UnpackResults<F>
function string.unpack(fmt, s, pos) end
```

## 自定义补全、悬浮和跳转

给类型别名加上 `@completion`，就能指定编辑器显示哪些候选项。

比如，要在调用 `getOption` 时补全配置项名称，可以先定义 `OptionName`。

```lua
--[[@@@ alias OptionName string
@completion
    return {
        { label = 'port' },
        { label = 'name' },
    }
]]
```

再用 `OptionName` 标注 `getOption` 的参数。

```lua
---@param key OptionName
function getOption(key) end
```

```lua
getOption('')
--         ^ 补全 port 和 name
```

同一个别名里还可以用 `@hover` 提供悬浮说明，用 `@definition` 指定跳转到定义时的目标位置。

比如，下面的别名用模块名查找定义。`lua.text` 是当前字符串的内容。

```lua
--[[@@@ alias ModuleName string
@hover
    return { label = '模块', description = lua.text }
@definition
    return lua.findModules(lua.text):map(lua.definition)
]]
```

💡 写[加载函数](module.md#给自己的加载函数加注解)时可以直接用内置的 [`Lua.ModName`](../../meta/template/tools-lua.lua#L119)。它还会根据已输入的内容 `lua.prefix` 补全模块名。

## 给函数加标签

用 `@tag` 给函数加上标签。写诊断规则时，可以用 `functionsWithTag` 找到带有这个标签的函数，用 `callsWithTag` 找到调用这些函数的地方。

### 自定义诊断

比如，我们希望调用 `setVolume` 时，LuaLS 能检查音量是否在 0 到 100 之间。

```lua
---@tag MyLib.Range volume 0 100
local function setVolume(volume) end
```

`MyLib.Range` 是标签名。跳过标签名后的分隔空白，LuaLS 会把这一行剩下的内容原样保存在 `tag.text` 里。上例中，`tag.text` 的值是 `volume 0 100`。

用 `@@@diagnostic` 定义一条诊断规则。`out-of-range` 是诊断名，`status = 'Any'` 表示对所有文件启用这条规则。

```lua
--[[@@@diagnostic out-of-range { status = 'Any' }
    for call, tag in callsWithTag('MyLib.Range') do
        -- 从标签后面的 'volume 0 100' 取出参数名和上下限
        local name, min, max = tag.text:match('^(%S+)%s+(%d+)%s+(%d+)$')
        if name then
            local arg = call:arg(name)       -- 找到传给 volume 的实参
            local value = arg?:viewLiteral() -- 取出实参的字面量值
            if type(value) == 'number' and (value < tonumber(min) or value > tonumber(max)) then
                push(arg:range(), '取值范围是 ' .. min .. ' 到 ' .. max)
            end
        end
    end
]]
```

```lua
setVolume(120)
--        ^^^ 取值范围是 0 到 100
```

### 借用内置标签

LuaLS 的内置标签统一使用 `Lua.` 前缀。给自己的函数加上相同的标签，就可以借用对应的检查规则。自定义标签建议使用自己的库名作为前缀，例如 `MyLib.Range`。

| 标签 | 标准库函数 | 检查内容 |
| --- | --- | --- |
| `Lua.Format` | `string.format` | 检查格式串和对应的参数，比如 `%d` 对应整数 |
| `Lua.Pack` | `string.pack` | 检查二进制打包格式和对应的参数，比如 `B` 对应 0 到 255 的整数 |

比如，你的日志函数用 `string.format` 格式化消息，就可以用 `Lua.Format` 指定哪个参数是格式串。

```lua
---@tag Lua.Format fmt
local function log(level, fmt, ...) end

log('info', 'id=%d', 42)    -- %d 对应整数
log('info', 'id=%d', false) -- 在 false 处提示 type-invalid-format
```

## 读取文件的返回值

用 `lua.fileReturn` 取得文件的第一个返回值类型，用 `lua.fileReturns` 取得所有返回值组成的元组。

```lua
-- config/game.lua
return 1280, 720
```

```lua
lua.fileReturn('config/game.lua')  --> 1280
lua.fileReturns('config/game.lua') --> [1280, 720]
```

LuaLS 直接读取源码来推断类型。给自己的加载函数写注解时，见[按文件路径加载](module.md#按文件路径加载)。

## 标准库里的元编程

### 一次读取多个值

[`Lua.ReadResults`](../../meta/template/tools-lua.lua#L480) 会根据传给 `file:read` 的格式推断每个返回值的类型。

```lua
local id, name, score = file:read('n', 'l', 'n')
if id ~= nil and score ~= nil then
    -- id: number，name: string，score: number
end
```

💡 读取出错时，`file:read` 会返回 `nil`、错误消息和错误码。这里同时检查 `id` 和 `score`，可以避免把错误码当成分数。

### 从字面量计算结果

如果传入的是字面量，LuaLS 还可以算出具体的返回值。比如，下面的文件使用 UTF-8 编码，字符「中」占三个字节。

```lua
string.len('中')         --> 3
string.byte('中', 1, -1) --> 228, 184, 173
utf8.len('中')           --> 1
utf8.codepoint('中')     --> 20013
tonumber('2b', 16)       --> 43
```

### 模式串里的括号

[`Lua.PatternCaptures`](../../meta/template/tools-lua.lua#L152) 根据模式串里的括号推断捕获结果的类型。空括号捕获位置，普通括号捕获文本。

```lua
local text = 'Lua 5'
for pos, word in text:gmatch('()(%w+)') do
    -- pos: integer，word: string
end

local first, last, word = text:find('(%w+)')
if first then
    -- first: integer，last: integer，word: string
end
```

如果捕获的内容一定是数字串，LuaLS 会把它标为 `Lua.DigitString`。比如，`%d+` 匹配一个或多个数字。

```lua
local text = '3#10'
local count, cap = text:match('^(%d+)#(%d+)$')
if count then
    -- cap: Lua.DigitString
    local value = tonumber(cap) --> number
end
```

## 执行范围

💡 元编程 API 在预览版和 V4 发布初期仍可能调整。发布声明库时，建议注明验证过的 LuaLS 版本。

LuaLS 使用 Lua 5.5 执行元编程代码，与你的项目配置无关。

元编程代码在受限环境中运行。

- 可以使用 `pairs`、`type` 等基础函数，以及 `string`、`table`、`math` 和 `utf8` 库中的部分函数。
- 不能直接访问项目运行时的全局变量，也不能用 `require` 加载模块。
- 环境中没有 `io`、`os` 和 `debug` 库。可以用 `workspace` 读取项目文件，但不能写入文件或执行系统命令。

可用的类型、方法和参数见[元编程 API 声明](../../meta/metaprogram.lua)。

### 读取项目文件

| 方法 | 读取的内容 |
| --- | --- |
| `workspace:readServerText` | 编辑器里的文本，包含尚未保存的修改 |
| `workspace:readDiskBytes` | 磁盘上的原始字节 |

在[虚拟工作区](../configuration.md#服务端和客户端一起开发)里，相对路径从当前子项目的根目录算起。元编程代码可以读取整个工作区里的资源，外部库还可以读取自身目录里的资源。

### 查看执行耗时

打开 `Lua.codeLens.metaprogram` 后，可以在元编程代码上方看到执行次数、CPU 耗时和实际耗时。实际耗时包含等待时间。

## 从内置声明查找示例

点击类型名可以查看实现。

| 想做什么 | 内置声明 |
| --- | --- |
| 遍历、筛选或修改字段 | [`Partial`](../../meta/template/tools.lua#L23)、[`Pick`](../../meta/template/tools.lua#L50)、[`Readonly`](../../meta/template/tools.lua#L41) |
| 取函数参数、截取元组 | [`ParamsOf`](../../meta/template/tools.lua#L10)、[`Slice`](../../meta/template/tools.lua#L15) |
| 给表指定备用字段 | [`Lua.WithFallback`](../../meta/template/tools-lua.lua#L49) |
| 补全模块名、跳转到模块、取得返回类型 | [`Lua.ModName`](../../meta/template/tools-lua.lua#L119)、[`Lua.Module`](../../meta/template/tools-lua.lua#L64) |
| 补全文件路径、取得文件返回值 | [`Lua.FilePath`](../../meta/template/tools-lua.lua#L90)、[`Lua.FileReturns`](../../meta/template/tools-lua.lua#L74) |
| 从指定位置取出剩余参数 | [`Lua.Select`](../../meta/template/tools-lua.lua#L363) |
| 按下标取出表中的一段值 | [`Lua.Unpack`](../../meta/template/tools-lua.lua#L11) |
| 按格式串构造返回值 | [`Lua.UnpackResults`](../../meta/template/tools-lua.lua#L332) |
| 按模式串推断捕获结果和回调参数 | [`Lua.PatternCaptures`](../../meta/template/tools-lua.lua#L152) |
| 按 `debug.getinfo` 的选项筛选字段 | [`Lua.DebugInfoFor`](../../meta/template/tools-lua.lua#L440) |
| 按字节区间构造返回元组 | [`Lua.StringBytes`](../../meta/template/tools-lua.lua#L344)、[`Lua.UTF8Results`](../../meta/template/tools-lua.lua#L522) |
| 按进制转换整数字面量 | [`Lua.NumberFromText`](../../meta/template/tools-lua.lua#L380) |
