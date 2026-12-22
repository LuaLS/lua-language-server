# V4 标准库元编程盘点

2026-12-19 查看了 [23 个模板](../../meta/template)，并对照[六种运行时的既有实测](v4-stdlib-2026-12-16.md)。下文分别记录已接入的声明、测试和后续候选。

## 工具类型的参数约束

工具类型在声明头约束输入。模式分支由 `Lua.PatternMode` 限定，字节长度还接收 `rawlen` 使用的表。`Lua.Unpack` 的结束下标允许省略时传来的 `nil`。读取格式、选择参数与加载结果接收元组或数组。`Lua.NonEmptyArray` 不限制元素类型。`Lua.WithFallback` 还支持调试库为任意值设置元表，`Lua.NumberFromText` 需要对非字符串输入推断转换失败，`Lua.RawMember` 保留任意键，因此这些位置不增加限制。

## 已实现的字符串模式

[`Lua.PatternCaptures`](../../meta/template/tools-lua.lua#L138) 用一次有界扫描读出捕获。模板只分析模式结构，绝不把用户输入交给匹配器执行。字面量上限 4096 字节，捕获上限 32 个。

| 用法 | 静态结果 |
| --- | --- |
| `gmatch`、Lua 5.1 的 `gfind`、`gsub` 函数替换 | 按开括号的顺序给出捕获。位置为整数，文本为字符串。无捕获时给整个匹配 |
| `match` | 成功结果与失败时的空值分开。可证明起点有效、任意输入都能匹配时只保留成功结果 |
| `find` | 先给起止位置，再给显式捕获。纯文本搜索只给位置。判断首值后收窄同组返回值 |
| 模式未知、超过上限或结构不完整 | 迭代元素为字符串或整数，未知捕获为变长 `any`。动态查找保留前两个整数位置及失败分支 |

[`Lua.DigitString`](../../meta/template/tools-lua.lua#L135) 作为 `string` 的子类传递非空十进制数字串这一条信息。捕获组只含 `%d`、`%d+`、`[0-9]` 或 `[0-9]+` 时成立。没有显式捕获时，对整个匹配作同样判断。`gmatch` 的起始 `^` 作为匹配文本的一部分。带有其他内容的外层捕获不继承内部标记。普通 `tonumber` 只对确定为该类型的参数排除失败，不保证整数范围，指定进制时沿用原有检查。

一个实际边界是先匹配花括号，再在回调里重复匹配。回调拿到的是普通字符串，第二次匹配依然可能被判断为空。直接捕获内部文本就能保留类型，且省去一次匹配。

```lua
local text = 'Hello, {world}'
local result = text:gsub('{(.-)}', function(token)
    return token:upper()
end)
print(result)
```

这不要求改动项目。若以后希望跨调用保留第一次匹配的约束，需要单独评估字符串内容约束的表示和成本。

## 已按选项生成调试信息字段

[`debug.getinfo`](../../meta/template/debug.lua) 用 `Lua.DebugInfoFor` 筛选当前版本的字段。选项可以任意组合，重复字符只生效一次。动态字符串保留所有字段并标为可选。`name` 和 `activelines` 即使请求也可能缺失。

```lua
local info = debug.getinfo(2, 'Sl')
if info then
    print(info.short_src, info.currentline)
end
```

按[栈帧判空规则](../../openspec/specs/luacats-function-signatures/spec.md#requirement-调试信息查询按栈层级区分可空结果)，查询函数总是得到表。按层级查询时，仅省略线程且层级确定为 0 或 1 的结果无需判空。

| 运行时 | 默认选项 | 字段差异 |
| --- | --- | --- |
| [Lua 5.1](https://www.lua.org/source/5.1/ldblib.c.html#db_getinfo) | `flnSu` | `u` 只给出 `nups` |
| [LuaJIT](https://github.com/LuaJIT/LuaJIT/blob/v2.1/src/lib_debug.c) | `flnSu` | `u` 还提供 `nparams` 和 `isvararg` |
| [Lua 5.2](https://www.lua.org/source/5.2/ldblib.c.html#db_getinfo)、[5.3](https://www.lua.org/source/5.3/ldblib.c.html#db_getinfo) | `flnStu` | `u` 与 LuaJIT 相同，`t` 提供 `istailcall` |
| [Lua 5.4](../../3rd/bee.lua/3rd/lua54/ldblib.c) | `flnSrtu` | `r` 提供 `ftransfer` 和 `ntransfer` |
| [Lua 5.5](../../3rd/bee.lua/3rd/lua55/ldblib.c) | `flnSrtu` | `t` 还提供 `extraargs` |

[运行时回归](../../test/feature/stdlib.lua)核对选项补全、动态选项、默认值及版本切换。[编辑器测试](../../test/feature/diagnostic/deprecated-meta.lua)核对字段补全、跳转、判空和完整记录的赋值。

## 已共用二进制格式解析

[`luaPackFormat`](../../meta/template/tools-lua.lua#L260) 只解析格式，不打包用户数据。[打包诊断](../../meta/template/format.lua)按格式项检查转换和范围，解包别名按同一顺序构造返回元组。格式解析函数随字符串工具类型一起加载，即使禁用 `string` 库也可复用。单独关闭另一项的回归分别在[格式诊断](../../test/feature/meta-format.lua)和[标准库](../../test/feature/stdlib.lua)。

```lua
local data = string.pack('I2c4', 7, 'Lua!')
local id, name, pos = string.unpack('I2c4', data)
```

[格式规则](../../openspec/specs/luacats-function-signatures/spec.md#requirement-二进制打包检查遵循目标-lua-的转换规则)对照 [Lua 5.3](https://www.lua.org/source/5.3/lstrlib.c.html#getdetails)、[5.4](../../3rd/bee.lua/3rd/lua54/lstrlib.c) 和 [5.5](../../3rd/bee.lua/3rd/lua55/lstrlib.c)。字节序、填充和 `X` 所带的对齐项不占实参。打包接受可转换的输入和多余实参。整数范围仅在宽度确定且常见数值配置均不接受时报告。超出 4096 字节或 256 个值的格式按动态格式处理。`packsize` 的具体结果仍取决于平台。

## 已按目标版本检查格式化实参

[`$Format` 检查](../../meta/template/format.lua)按形参名找到格式串。`%%` 不需要实参。缺参标记格式项，不能转换时标记传入的表达式。格式串不唯一时不按其中一个候选推断。超过 4096 字节的格式串保留原来的缺参检查。

2026-12-20 用本机 Lua 调试扩展中的六个解释器执行同一组格式化调用，并用[生成模板回归](../../test/feature/meta-format.lua)核对静态诊断。

| 目标 | 用整数格式输出 1.5 | 用 `%s` 输出布尔值 | 用 `%q` 输出布尔值 | 用 `%q` 输出表 |
| --- | --- | --- | --- | --- |
| [Lua 5.1](https://www.lua.org/source/5.1/lstrlib.c.html#str_format) | 接受 | 拒绝 | 拒绝 | 拒绝 |
| [Lua 5.2](https://www.lua.org/source/5.2/lstrlib.c.html#str_format) | 接受 | 接受 | 拒绝 | 拒绝 |
| [Lua 5.3](https://www.lua.org/source/5.3/lstrlib.c.html#str_format) 至 [5.5](../../3rd/bee.lua/3rd/lua55/lstrlib.c) | 拒绝 | 接受 | 接受 | 拒绝 |
| [LuaJIT](https://github.com/LuaJIT/LuaJIT/blob/v2.1/src/lj_strfmt.c#L344) | 接受 | 接受 | 接受 | 接受 |

LuaJIT 接受二进制数字串。实测 Lua 5.1 还接受零字节前的数字和带载荷的 NaN。小数点依赖区域设置，字符串可能使用逗号。检查对可能通过转换的情况保持宽容，不实际执行用户提供的格式串或对象转换。

## 已按文件路径计算完整返回序列

[文件完整返回值查询](../../openspec/specs/luacats-named-type-merging/spec.md#scenario-文件加载器复用完整返回值查询)由服务端基于可见的语义快照提供，不执行文件。元编程取得返回类型序列，`dofile` 直接展开，[`loadfile`](../../meta/template/basic.lua) 在成功加载的函数被调用时展开。

```lua
local chunk, err = loadfile('settings.lua')
if chunk then
    local settings, version = chunk()
else
    print(err)
end
```

[现有首值查询](../../script/vm/annotation.lua)和 [`Lua.FileReturn`](../../meta/template/tools-lua.lua) 保持兼容。[加载器测试](../../test/feature/file-path.lua)验证两个加载器只改第二项也能更新，并核对自定义加载器、循环恢复、缺失路径、空元组、中间空值、尾调用和工作区隔离。

## 已实现的参数包切片

[`select`](../../meta/template/basic.lua) 保留计数重载。整数下标按每组参数的长度处理，支持从末尾倒数。Lua 5.1 和 LuaJIT 的全局 `unpack` 与 Lua 5.2 至 5.5 的 [`table.unpack`](../../meta/template/table.lua) 共用 [Lua.Unpack](../../meta/template/tools-lua.lua)。解包按表下标读取，缺失项补 `nil`。两种负下标的区别可对照 [Lua 5.1 源码](https://www.lua.org/source/5.1/lbaselib.c.html#luaB_unpack)。

[六版本回归](../../test/feature/stdlib.lua)覆盖空区间、尾部空值、数组、动态起点、超大范围和打包后修改。动态终点暂按已知元组长度估算，普通数组保持变长。用 `table.pack` 保存 `pcall` 结果后，解包到 `n` 仍能按成功标志收窄。

## 已按读取格式构造结果分支

[文件读取保留底层错误分支](../../openspec/specs/luacats-function-signatures/spec.md#requirement-文件读取保留格式结果和底层错误分支)。多格式读取的第三个返回值可能是系统错误码。下例同时检查首值和第三项，才能确认三个格式都读取成功。

```lua
local id, name, score = file:read('n', 'l', 'n')
if id ~= nil and score ~= nil then
    print(id, name, score)
end
```

[Lua.ReadResults](../../meta/template/tools-lua.lua#L464) 逐项构造成功前缀、首次失败和底层错误分支。迭代器不返回底层错误组合，直接调用可以结束，进入循环时排除结束分支。文件名迭代从 5.4 起保留第四个关闭值。[六版本用例](../../test/feature/stdlib-io.lua)还覆盖动态长度读取和默认格式。格式数量未知或超过 32 项时保留变长结果。

## 文本、进制转换与调试库

[`Lua.ByteLength`](../../meta/template/tools-lua.lua#L5) 只计算已知字符串的字节数，表的 `rawlen` 保留整数类型。[`Lua.StringBytes`](../../meta/template/tools-lua.lua#L328) 按字节下标处理负数、裁剪边界和空区间。[`Lua.Utf8Results`](../../meta/template/tools-lua.lua#L505) 先检查区间和编码，再提取码点。返回元组最多 256 项，UTF-8 区间最多 4096 字节。只求长度时允许超过 256 个码点。

[Lua 5.3 的解码器](https://www.lua.org/source/5.3/lutf8lib.c.html#utf8_decode)接受代理码点，拒绝超过 U+10FFFF 的值。[Lua 5.5 的解码器](../../3rd/bee.lua/3rd/lua55/lutf8lib.c)默认拒绝代理码点。宽松标志未知时，严格和宽松模式在同一位置失败才能确定错误位置。

[`Lua.NumberFromText`](../../meta/template/tools-lua.lua#L368) 保留直接传入的数字，接受带符号的十进制整数和显式 2 至 36 进制。只展开 64 字节以内、绝对值不超过 `0xffffff` 的文本。其他字符串保留可空结果，避免依赖宿主浮点格式和溢出行为。[`math.type`](../../meta/template/math.lua) 通过字面量重载区分整数、浮点数和非数字。见[六版本用例](../../test/feature/stdlib-text.lua)及[悬浮回归](../../test/feature/hover/stdlib.lua)。

[`debug.getlocal`](../../meta/template/debug.lua#L70) 按栈层级取名称和值，不存在时只返回 `nil`。从 Lua 5.2 起和 [LuaJIT](https://github.com/LuaJIT/LuaJIT/blob/v2.1/src/lib_debug.c#L153) 也接受函数，此时只返回可空名称。`debug.traceback` 保留非文本错误对象。[Lua 5.1](https://www.lua.org/source/5.1/ldblib.c.html#db_errorfb) 和 [LuaJIT](https://github.com/LuaJIT/LuaJIT/blob/v2.1/src/lib_debug.c#L364) 显式传 `nil` 时原样返回，省略消息时生成字符串。[Lua 5.2 起](https://www.lua.org/source/5.2/ldblib.c.html#db_traceback) 两种调用都生成字符串。见[带线程和不带线程的回归](../../test/feature/stdlib.lua)。

## 其余模板

| 范围 | 建议 |
| --- | --- |
| `package.lua`、`os.lua`、`math.lua` | `package.loadlib` 的特殊选项、`os.date`、`os.execute` 和数学库已有重载或泛型。保留依赖运行环境的宽类型 |
| `coroutine.lua` | `wrap` 已转发参数和返回包。`resume` 涉及协程状态和历次让出，单次调用实参不足以确定结果 |
| `bit.lua`、`bit32.lua`、`table.new.lua`、`table.clear.lua` | 返回类型较稳定，计算具体数值或模拟运行时副作用的收益较低 |
| `ffi.lua`、`jit.lua`、`jit.opt.lua`、`jit.profile.lua`、`jit.util.lua`、`string.buffer.lua` | 主要依赖 C 声明、运行环境或缓冲区状态。暂时保留当前声明，避免执行用户代码或猜测平台布局 |
| `builtin.lua`、`format.lua` | 已有面向源码的诊断。保留标签、源位置和诊断能力，与签名推断分开验证 |
