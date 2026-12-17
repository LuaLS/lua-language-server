# LuaLS 4.0.0 有哪些不兼容的改动？

[English](https://github.com/LuaLS/lua-language-server/blob/4.0.0/doc/v4/README.en.md) · [配置](https://github.com/LuaLS/lua-language-server/blob/4.0.0/doc/v4/configuration.md) · [类型系统](https://github.com/LuaLS/lua-language-server/blob/4.0.0/doc/v4/type-system.md)

大家好，我是最萌小汐，LuaLS 的第二作者。

我又把类型系统重写了一遍。从 3.19.4 升到 4.0.0，有些东西不能用了。先说说怎么改，再给大家看几个新功能。现在还是预览版。

## 咒语

```text
请帮我配置当前项目的 LuaLS V4，参考 https://github.com/LuaLS/lua-language-server/blob/4.0.0/doc/v4/README.md ，配好后试一下补全和跳转。有问题请问我。
```

```text
请帮我把当前项目从 LuaLS V3 迁到 V4，参考 https://github.com/LuaLS/lua-language-server/blob/4.0.0/doc/v4/README.md ，先备份配置，改完对比一下诊断。有问题请问我。
```

## 启动

我把 `lua-language-server` 改名叫 `luals` 了。Windows 用 `bin/luals.exe`，Linux 和 macOS 用 `bin/luals`。压缩包的名字没改。

以前用 `--configpath` 加载 Lua 脚本的，请先把返回的表存成 JSON。现在 `--config-path` 只读 JSON 和 JSONC。`--checklevel`、`--check_format` 这些旧写法还能用。

## 哪些配置没了？

下面都省略了 `Lua.`。

| V3 | V4 怎么办 |
| --- | --- |
| `runtime.special` | 我把函数的特殊行为从配置挪到了声明里。这样同名函数也可以有不同的行为，下面有例子 |
| `workspace.dofileRoots` | 目前没有给 `dofile` 单独指定搜索目录的功能。只想让 LuaLS 看到这些文件，可以加进 `workspace.library`，但不会恢复按路径跳转 |
| `completion.requireFunction` | 现在自动导入只写 `require`。项目用自己的加载函数时，得手动改一下 |
| `completion.maxSuggestCount` | 新的补全没有沿用 V3 的候选数上限，暂时没法自己设 |

### `runtime.special` 怎么改？

举个我自己用的例子。LuaLS 里有个 `test.require`，我想在参数里补全测试文件名，但这个函数压根不返回模块。所以我现在只给它的参数加了个注解。

```lua
---@param modname Lua.ModName
function test.require(modname) end
```

如果你写的 `import` 真的会返回模块，可以在声明文件里这样写。

```lua
---@generic T: Lua.ModName
---@param name T
---@return Lua.Module<T>
function import(name) end
```

这样写能推导返回类型。自动导入时用哪个函数名是另一回事。

## 还有些配置能填，但效果变了

VS Code 的 `Lua.*` 设置对整个窗口生效。各目录的差异写在 `.luarc.json` 或 `.luarc.jsonc` 里，优先级比启动参数高。

数组默认继承、追加、去重。比如上层禁用了 `unused-local`，我在子目录的 `.luarc.json` 里这样写，它还是禁用的。

```json
{
  "diagnostics.disable": []
}
```

清空用 `["- ..."]`，只去掉一项用 `["- unused-local"]`。注意减号后面的空格。

<details>
<summary>旧配置对照</summary>

| V3 | 现在怎么用 |
| --- | --- |
| `diagnostics.groupSeverity`、`diagnostics.groupFileStatus` | 这两项从 VS Code 设置里移除了，`.luarc.json` 还能读。现在用 `diagnostics.severity` 和 `diagnostics.neededFileStatus`，按诊断 ID 设置，也能写 `type-*` |
| `type.inferParamType` | 现在统一推断，不用再开了。想指定类型，直接写 `@param` |
| `type.maxUnionVariants`、`type.inferTableSize` | 推断到什么程度由 LuaLS 自己控制，不用再调这两个数了 |
| `type.checkTableShape` | 有的类只关心字段，有的得区分身份。现在可以给单个类加 `shape` |
| `workspace.checkThirdParty`、`workspace.userThirdParty` | 不再按关键词自动启用第三方库。用 `workspace.library` 指定声明目录。包里也没有 `meta/3rd` 了，把 `${3rd}` 换成实际目录，或按[这里](https://github.com/LuaLS/lua-language-server/blob/4.0.0/doc/v4/configuration.md#addon)配置 `${addons}` |
| `completion.showWord`、`completion.workspaceWord` | 单词补全目前只看当前文件。要用它，把前者设为 `Enable`，后者设为 `true`。`Fallback` 还没接上 |
| `runtime.meta` | 标准库目录由 LuaLS 生成，不能再自定义目录名 |
| `docScriptPath` | 内置导出器不执行旧脚本。用 `--doc` 导出后再自己处理 |

预览版里还有几组开关我没接上。

- `hover.enable`、`hover.viewString`、`hover.viewStringMax`、`hover.viewNumber`、`hover.previewFields`、`hover.enumsLimit`、`hover.expandAlias`。想关掉悬浮，可以先用编辑器自己的开关。
- `completion.displayContext`、`completion.autoRequire`、`completion.showParams`、`hint.arrayIndex`、`hint.semicolon`。暂时没有对应开关。
- `diagnostics.unusedLocalExclude`。只想忽略某个目录时，可以在[路径规则](https://github.com/LuaLS/lua-language-server/blob/4.0.0/doc/v4/configuration.md#诊断)里关掉 `unused-local`。按变量名排除还做不到。
- `spell.dict`、`nameStyle.config`。拼写、命名和代码风格检查还没接上，CI 里用到的话先保留原来的检查。

</details>

打开被忽略的文件时，我会单独分析它。它的全局变量不会再跑进项目里。

## 诊断

语法错误统一加了 `syntax-` 前缀，比如 `syntax-expected-end`。旧名不能再用。

我删了 `redundant-return`。以前抑制它的注解可能会报 `unknown-diag-code`。`redundant-return-value` 还在。

## 普通诊断 ID 对照

配置和抑制注解仍能用下表中的旧名，也能用 `type-*`。解析检查报告的脚本要用新名。

<details>
<summary>展开 28 个改名</summary>

| 旧 ID | 新 ID |
| --- | --- |
| `assign-type-mismatch` | `type-assign-mismatch` |
| `param-type-mismatch` | `type-param-mismatch` |
| `return-type-mismatch` | `type-return-mismatch` |
| `cast-type-mismatch` | `type-cast-mismatch` |
| `cast-local-type` | `type-cast-local` |
| `undefined-field` | `type-undefined-field` |
| `need-check-nil` | `type-need-check-nil` |
| `inject-field` | `type-inject-field` |
| `missing-fields` | `type-missing-fields` |
| `missing-return-value` | `type-missing-return-value` |
| `redundant-return-value` | `type-redundant-return-value` |
| `duplicate-doc-param` | `doc-duplicate-param` |
| `duplicate-doc-field` | `doc-duplicate-field` |
| `duplicate-doc-alias` | `doc-duplicate-alias` |
| `undefined-doc-name` | `doc-undefined-name` |
| `undefined-doc-class` | `doc-undefined-class` |
| `undefined-doc-param` | `doc-undefined-param` |
| `circle-doc-class` | `doc-circle-class` |
| `incomplete-signature-doc` | `doc-incomplete-signature` |
| `missing-global-doc` | `doc-missing-global` |
| `unknown-cast-variable` | `doc-unknown-cast-variable` |
| `unknown-operator` | `doc-unknown-operator` |
| `invalid-operator` | `doc-invalid-operator` |
| `invalid-format-tag` | `doc-invalid-format-tag` |
| `invalid-format` | `type-invalid-format` |
| `missing-local-export-doc` | `doc-missing-local-export` |
| `no-unknown` | `cannot-infer-type` |
| `code-after-break` | `unreachable-code` |

[兼容映射](https://github.com/LuaLS/lua-language-server/blob/4.0.0/script/config/compatibility.lua)

</details>

## 标准库

我把一些类型放到了 `Lua` 下面。只改注解里引用的标准库类型。

| 以前 | 现在 |
| --- | --- |
| `stringlib` | `Lua.StringLib` |
| `tablelib` | `Lua.TableLib` |
| `mathlib` | `Lua.MathLib` |
| `loadmode` | `Lua.LoadMode` |

## 普通表和类

```lua
---@class Player
---@field id integer

---@param p Player
local function showId(p)
    print(p.id)
end

showId { id = 1 }  -- OK

local t = { id = 1 }
showId(t)          -- type-param-mismatch
```

第一次调用时我知道你在构造 `Player`。第二次传进来的是个普通表，字段一样也不行。

只关心字段的话，把上面的类声明换成下面这段，两次就都能过了。注意要替换，写两份同名的类声明会合并。

```lua
---@class (shape) Player
---@field id integer
```

## 顺便看看新功能

### 一个窗口开两个项目

我有个项目，服务端和客户端放在一起。我想两边一起改，又不想写客户端的时候补全出服务端的全局变量。现在可以在根目录这样配。

```json
{
  "workspace.folders": ["./server", "./client"],
  "workspace.shared": ["./shared"]
}
```

两边各有自己的 `runtime.version`，都能用 `shared`。普通子目录和单个文件不能改 Lua 版本。

### 读写同一个字段，类型可以不一样

假设有个库，写进去的是时间字符串，读出来的是毫秒数。

```lua
---@class Timer
---@field (readonly) id integer
---@field (get) timeout integer
---@field (set) timeout string
local timer = { id = 1 }

timer.timeout = '2s'
local ms = timer.timeout  -- integer
timer.id = 2              -- type-assign-mismatch
```

转换要库自己做。LuaLS 只负责检查类型。

### 只改一个设置

```lua
---@class Settings
---@field volume number
---@field muted boolean

---@type Partial<Settings>
local patch = { muted = true }
```

我只想静音，不想把音量也传一遍。`Partial` 会把每个字段都变成可选的。

### 元编程

`Partial` 其实就是用 Lua 写的。再举个例子，假设我有个函数，读不同的配置项会返回不同的类型。

```lua
local port = getOption('port')  -- integer
local name = getOption('name')  -- string
```

可以新建一个 `options.lua` 声明文件，里面这样写。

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

Lua 看到的是一段注释。LuaLS 会把参数的类型传给这段代码，让它算出返回类型。这里只写了两个键，实际用的时候也可以从项目资源里读。

标准库也用到了这个功能。比如 从 Lua 5.3 开始就有的 `string.unpack`，连返回几个值都得看格式串。

```lua
local data = string.pack('I2c4', 1, 'Lua!')
local id, text, pos = string.unpack('I2c4', data)
-- id: integer, text: string, pos: integer
```

有兴趣可以看 [`Partial` 的实现](https://github.com/LuaLS/lua-language-server/blob/4.0.0/meta/template/tools.lua#L3)和 [`string.unpack` 的实现](https://github.com/LuaLS/lua-language-server/blob/4.0.0/meta/template/string.lua#L157)。

## 预览版里还有几个问题

- `spell-check`、`name-style-check`、`codestyle-check` 还没接上。
- 悬浮能看到函数签名，但可能看不到注释。部分新注解也还没有语义着色。
- Addon 刚启用能用，刷新配置后可能又没了。可以先把声明目录写进 `.luarc.json` 的 `workspace.library`。
- VS Code 里导出文档和重载 FFI 的命令暂时不能用。导出文档可以先用 `--doc`。

<details>
<summary>自己写了脚本调用 LuaLS？</summary>

- 用 `--version` 对一下安装目录下的 `VERSION`，免得还在跑旧程序。LSP 的 `serverInfo.name` 没改。
- `--doc` 生成 `doc.json` 和 `doc.md`。请核对字段和链接，把自定义处理放在导出之后。`--doc-update` 仍能从文档读取项目路径。
- `--check-worker` 和 `--thread-id` 没了。`--num-threads` 控制解析线程数。
- 试跑 `luals --check=. --check-format=json --check-out-path=check-v4.json`。退出码 `0` 表示通过，`1` 表示有诊断，`2` 表示命令或报告出错。

</details>

## Plugin

我暂时把 V3 的插件系统移除了。`runtime.plugin` 和 `runtime.pluginArgs` 不再生效，Addon 里的 `plugin.lua` 也不会执行。以前用插件改写文档内容或 AST 的钩子暂时都没了。

以前要写插件的地方，可以先试试新的类型系统和元编程。如果有做不到的，麻烦[开个 Issue](https://github.com/LuaLS/lua-language-server/issues/new)，给我看一下你想写的代码和希望 LuaLS 给出的结果。

对了，第一作者是 GPT 6.3 Astra。
