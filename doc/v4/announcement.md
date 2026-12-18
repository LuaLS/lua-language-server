# LuaLS 4.0.0 预览版，有哪些新功能？哪些地方不兼容了？

大家好，我是最萌小汐，LuaLS 的第二作者。

我又重写了一遍 LuaLS。

这次有几个我自己很想要的功能。先给大家看看。后面是从 3.19.4 升级时要注意的事。

[迁移手册](https://github.com/LuaLS/lua-language-server/blob/4.0.0/doc/v4/README.md) · [配置](https://github.com/LuaLS/lua-language-server/blob/4.0.0/doc/v4/configuration.md) · [类型系统](https://github.com/LuaLS/lua-language-server/blob/4.0.0/doc/v4/type-system.md) · [元编程](https://github.com/LuaLS/lua-language-server/blob/4.0.0/doc/v4/metaprogramming.md) · [English](https://github.com/LuaLS/lua-language-server/blob/4.0.0/doc/v4/announcement.en.md)

## 咒语

```text
请帮我配置 LuaLS V4 环境。如果项目已经在用 V3，请帮我迁移到 V4。请参考 https://github.com/LuaLS/lua-language-server/blob/4.0.0/doc/v4/README.md ，工作区为 [本机地址]。有问题请问我。
```

## 虚拟工作区

我有个项目，服务端和客户端放在一起。写客户端的时候，老是能补全出服务端的全局变量。

现在我在根目录放一份 `.luarc.json` 就行了。

```json
{
  "workspace.folders": ["./server", "./client"],
  "workspace.shared": ["./shared"]
}
```

还是只开一个窗口。两边各用各的全局变量、类型和 Lua 版本。`shared` 里的代码两边都能用。

这样配了以后，根目录下其他文件夹就不算项目了。漏了哪个，记得自己加上。

## 终于有一套完整的类型系统了

比如，我有个设置界面。只想静音，还得把音量也传一遍吗？

```lua
---@class Settings
---@field volume number
---@field muted boolean

---@type Partial<Settings>
local patch = { muted = true }
```

`Partial` 把每个字段都变成可选的。以后我给 `Settings` 加字段，也不用再改一份。

同一个字段，读写时还可以是两种类型。比如这个库允许我写入时间字符串，读出来却是毫秒数。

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

当然，换算时间还是得库自己来。`readonly` 的字段初始化后就不能再改了。

## 元编程

上面的 `Partial` 是用 Lua 写的。你也可以自己写。

比如我有个函数，传进去不同的配置名，想让它返回不同的类型。

```lua
local port = getOption('port')  -- integer
local name = getOption('name')  -- string
```

只有两个选项的话，写两个重载就好了。要是有几百个呢？

我可以在声明文件里写一段 Lua。为了方便看，这里还是只写两个。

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

Lua 看到的是一段注释。LuaLS 会把参数的类型传进去，让这段代码算出返回类型。键名不确定时，这个例子就返回 `any`。

我还拿它写了 `string.unpack`。这个函数连返回几个值都得看格式串。

```lua
local data = string.pack('I2c4', 1, 'Lua!')
local id, text, pos = string.unpack('I2c4', data)
-- id: integer, text: string, pos: integer
```

把 `c4` 去掉再试试。第二个返回值就变成了下次读取的位置。

想自己写的话，这里有[完整例子](https://github.com/LuaLS/lua-language-server/blob/4.0.0/doc/v4/metaprogramming.md)。这套 API 刚开始用，还可能改。

## 从 V3 升级，要改些什么？

### 先看看你还能不能启动

我把 `lua-language-server` 改名叫 `luals` 了。自己配过路径的记得改。Windows 用 `bin/luals.exe`，Linux 和 macOS 用 `bin/luals`。压缩包没改名。

以前用 `--configpath` 跑 Lua 脚本的，先把脚本返回的表存成 JSON。现在 `--config-path` 只读 JSON 和 JSONC。

### 配置放哪儿？

VS Code 的 `Lua.*` 设置现在管整个窗口。不同目录要用不同设置的话，请放到各自的 `.luarc.json` 或 `.luarc.jsonc` 里。

同一项先看客户端，再由启动配置覆盖。然后合并目录配置。所以项目里的 `.luarc.json` 可以盖过启动参数。普通目录配置从外往里合并。单独写的路径规则最后算，外层文件里的规则优先。

数组会继承、追加、去重。比如上层关了 `unused-local`，下层写成这样，还是关着的。

```json
{
  "diagnostics.disable": []
}
```

要让这个检查回来，写 `["- unused-local"]`。想整个清空，写 `["- ..."]`。减号后面有个空格。

Lua 版本只能按工作区设。不能单独给某个文件换版本。打开被忽略的文件时，我会单独分析它。它的全局变量和类型不会再跑进你的项目里。

还要检查一下 `workspace.library`。以前能用的 `${workspaceFolder}`、`${workspaceFolder:name}`、`${env:NAME}`、`$NAME` 和 `~`，现在服务端不会帮你展开。比如我的库在项目隔壁，直接填 `../sdk` 就行。用 `${addons}` 的话，要让客户端或启动配置提供根目录。现在不会猜 VS Code 的存储路径了。

### 哪些配置没了？

下面都省略了 `Lua.`。

| V3 | 现在怎么办 |
| --- | --- |
| `runtime.special` | 以前靠名字认函数。同名函数可能干完全不同的事，所以现在看声明。下面有例子 |
| `workspace.dofileRoots` | 目前不能给 `dofile` 单独配搜索目录。加进 `workspace.library` 能加载声明，但不会恢复按路径跳转和返回值推断 |
| `completion.requireFunction` | 自动导入现在写的是 `require`。用自己的加载函数时，得手动改一下 |
| `completion.maxSuggestCount` | 新的补全没沿用原来的数量上限。暂时不能自己设 |

我自己就用过 `runtime.special`。LuaLS 里有个 `test.require`。我只想让它补全测试文件名。它压根不返回模块。

```lua
---@param modname Lua.ModName
function test.require(modname) end
```

如果你的 `import` 真的会返回模块，就把参数和返回值连起来。

```lua
---@generic T: Lua.ModName
---@param name T
---@return Lua.Module<T>
function import(name) end
```

这样能推断返回值。自动导入写什么名字是另一回事。

以前给 `assert`、`rawset` 之类的函数取过别名的，也要改。可以参考[标准库的声明](https://github.com/LuaLS/lua-language-server/blob/4.0.0/meta/template/basic.lua)。比如 `@narrow` 能告诉 LuaLS，函数正常返回后，参数的类型变成了什么。

### 有些设置还能填，但效果变了

<details>
<summary>诊断、类型、第三方库和编辑器设置对照</summary>

| 旧设置 | 变化和替代办法 |
| --- | --- |
| `diagnostics.groupSeverity`、`diagnostics.groupFileStatus` | VS Code 设置页里没了。目录配置仍能读。新配置用 `diagnostics.severity`、`diagnostics.neededFileStatus`，可按 ID 或 `type-*` 设置 |
| `type.inferParamType` | 能稳定推断时就会推断。要指定参数类型，写 `@param` |
| `type.maxUnionVariants`、`type.inferTableSize` | 推断到什么程度由 LuaLS 自己决定，不用再调这两个数 |
| `type.checkTableShape` | 现在每个类自己决定要不要按字段检查。见下面的 `shape` |
| `workspace.checkThirdParty`、`workspace.userThirdParty` | 不再按关键词提示加载第三方库。包里也没有 `meta/3rd` 了。把 `${3rd}` 换成实际目录，写进 `workspace.library`。用 Addon 的可以配 [`${addons}`](https://github.com/LuaLS/lua-language-server/blob/4.0.0/doc/v4/configuration.md#addon) |
| `addonRepositoryPath` | 在客户端或启动配置里给出 Addon 根目录。项目里的 `.luarc.json` 不能指定它 |
| `runtime.meta` | 标准库的子目录名由 LuaLS 生成。要换根目录，用 `--meta-path` |
| `completion.showWord`、`completion.workspaceWord` | 现在只补全当前文件里的单词。前者设成 `Enable`，后者设成 `true`。`Fallback` 还没接上 |
| `docScriptPath` | 导出时不执行自定义脚本。可以在 `--doc` 之后自己跑 |

下面这些开关预览版还没接上。

- 悬浮的 `hover.enable`、`hover.viewString`、`hover.viewStringMax`、`hover.viewNumber`、`hover.previewFields`、`hover.enumsLimit`、`hover.expandAlias`。想关掉悬浮，可以先用编辑器的开关。
- 补全和提示的 `completion.displayContext`、`completion.autoRequire`、`completion.showParams`、`hint.arrayIndex`、`hint.semicolon`。
- `diagnostics.unusedLocalExclude` 还不能按变量名排除。想忽略整个目录，可以用[路径规则](https://github.com/LuaLS/lua-language-server/blob/4.0.0/doc/v4/configuration.md#诊断)关掉 `unused-local`。
- `spell.dict`、`nameStyle.config`。拼写、命名和代码风格检查还没接上。CI 里用到了就先保留原来的检查。

</details>

### 字段都一样，怎么还报错？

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

第一次调用，我知道你正在构造一个 `Player`。第二次传来的是个普通表。哪怕字段一样，它也不会自动变成 `Player`。

只关心字段？把上面的类声明换成这段。别同时写两份，同名类会合并。

```lua
---@class (shape) Player
---@field id integer
```

类的泛型参数也会参与检查。以前靠字段碰巧一样就能通过的地方，请看看类名、继承关系和泛型参数。

还有个容易漏的地方。函数类型返回多个值时，请用括号把返回值括起来。

```lua
---@alias ReadPair fun(): (string, integer)
```

重载也可能选到另一条。比如 `collectgarbage`，现在会先看传入的选项，再看参数个数。标准库签名也按 Lua 版本调整过了。遇到新警告，先看看 `runtime.version`。

### 标准库里的类型改名了

我把它们放到了 `Lua` 下面。比如 `stringlib` 变成了 `Lua.StringLib`。只改注解里的类型名。别把代码里的 `string` 和 `_G` 也改了。

<details>
<summary>展开标准库、LuaJIT 和 FFI 类型对照</summary>

| V3 注解名 | V4 注解名 |
| --- | --- |
| `_G` | `Lua.Global` |
| `stringlib` | `Lua.StringLib` |
| `tablelib` | `Lua.TableLib` |
| `mathlib` | `Lua.MathLib` |
| `coroutinelib` | `Lua.CoroutineLib` |
| `debuglib` | `Lua.DebugLib` |
| `iolib` | `Lua.IoLib` |
| `oslib` | `Lua.OsLib` |
| `packagelib` | `Lua.PackageLib` |
| `utf8lib` | `Lua.Utf8Lib` |
| `bit32lib` | `Lua.Bit32Lib` |
| `bitlib` | `Lua.BitLib` |
| `type` | `Lua.Type` |
| `metatable` | `Lua.Metatable` |
| `loadmode` | `Lua.LoadMode` |
| `debuginfo` | `Lua.DebugInfo` |
| `hookmask` | `Lua.HookMask` |
| `infowhat` | `Lua.InfoWhat` |
| `file*` | `Lua.File` |
| `filetype` | `Lua.FileType` |
| `openmode` | `Lua.OpenMode` |
| `popenmode` | `Lua.PopenMode` |
| `readmode` | `Lua.ReadMode` |
| `seekwhence` | `Lua.SeekWhence` |
| `vbuf` | `Lua.VBuf` |
| `osdate` | `Lua.OsDate` |
| `osdateparam` | `Lua.OsDateParam` |
| `localecategory` | `Lua.LocaleCategory` |
| `exitcode` | `Lua.ExitCode` |
| `jitlib` | `Lua.JitLib` |
| `jit.funcinfo.c` | `Lua.JitCFuncInfo` |
| `jit.funcinfo.lua` | `Lua.JitLuaFuncInfo` |
| `jit.snap` | `Lua.JitSnap` |
| `jit.traceinfo` | `Lua.JitTraceInfo` |
| `Proto` | `Lua.JitProto` |
| `Trace` | `Lua.JitTrace` |
| `string.buffer` | `Lua.StringBuffer` |
| `string.buffer.data` | `Lua.StringBufferData` |
| `string.buffer.serialization.opts` | `Lua.StringBufferOptions` |
| `ffilib` | `Lua.FfiLib` |
| `ffi.ct*` | `Lua.FfiType` |
| `ffi.ctype*` | `Lua.FfiCType` |
| `ffi.cdecl*` | `Lua.FfiCDecl` |
| `ffi.cdata*` | `Lua.FfiCData` |
| `ffi.cb*` | `Lua.FfiCallback` |
| `ffi.namespace*` | `Lua.FfiNamespace` |
| `ffi.VLA*` | `Lua.FfiVLA` |
| `ffi.VLS*` | `Lua.FfiVLS` |

基础类型由 LuaLS 直接提供。`string`、`integer`、`table` 这些照旧。`Partial`、`Pick` 这些工具类型直接用全局名。项目里自己声明过同名类型的，记得检查一下。

</details>

以前用 `@module` 给变量指定模块的，可能拿不到返回类型了。可以给加载函数加上面的注解，或直接标明导出类型。`@source` 指到外部文件的，跳转也可能停在 Lua 声明上。

具名 `@meta` 文件会优先匹配模块名。同名时跳到了声明文件，可以看看它写的模块名。普通模块按 `runtime.path` 的顺序查找。同一条路径模板里再比较距离。

### 诊断改名了

语法错误统一加了 `syntax-` 前缀，比如 `syntax-expected-end`。旧名不能用了。空着不写名字的抑制注解也不会关掉编译期错误。

我删了 `redundant-return`。以前关过它的，去掉对应的抑制就好。不然可能会看到 `unknown-diag-code`。`redundant-return-value` 还在，它改名了。

普通诊断的旧名在配置和注解里还能用。可以写 `type-*` 一次关掉一组。读检查报告的脚本要认新名。

<details>
<summary>展开全部 28 组诊断名</summary>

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

</details>

### 预览版还有哪些地方要当心？

- 现在只有英语和简体中文。V3 的日语、繁体中文、拉美西班牙语和巴西葡萄牙语还没搬过来。
- `spell-check`、`name-style-check`、`codestyle-check` 目前不会报。`files.exclude` 也别当作 LuaLS 的排除列表，请用 `workspace.ignoreDir`。
- [回调和重写方法](https://github.com/LuaLS/lua-language-server/blob/4.0.0/doc/v4/type-system.md#形参推断)可以少写一些注解了。光看其他参数分不清重载，或者没填泛型参数时，可能还是 `any`。旧的 `lua://` 符号链接也可能跳不过去。
- Addon 刚启用时能用，刷新配置后可能又没了。可以先把声明目录写进 `.luarc.json` 的 `workspace.library`。
- VS Code 导出文档现在走命令行。记得先保存文件。重载 FFI 的按钮还在，点了会失败。

<details>
<summary>自己写了脚本，或接了别的编辑器？</summary>

- `--version` 读安装目录下的 `VERSION`。自己打包时记得带上它。LSP 的 `serverInfo.name` 没改。
- 参数名统一用横线。`--checklevel`、`--check_format` 等旧写法还能用。`--check_worker` 和 `--thread_id`（包括横线写法 `--check-worker` 和 `--thread-id`） 没了。`--num-threads` 现在控制解析线程数。
- 以前设过 `LLS_*` 环境变量的，改成显式传参。`LLS_FORCE_ACCEPT_WORKSPACE` 和 `--force-accept-workspace` 不再控制工作区接收。

| V3 环境变量 | V4 启动参数 |
| --- | --- |
| `LLS_CHECK_LEVEL` | `--check-level` |
| `LLS_CHECK_PATH` | `--check` |
| `LLS_CONFIG_PATH` | `--config-path` |
| `LLS_DOC_OUT_PATH` | `--doc-out-path` |
| `LLS_DOC_PATH` | `--doc` |
| `LLS_LOCALE` | `--locale` |
| `LLS_LOG_LEVEL` | `--log-level` |
| `LLS_LOG_PATH` | `--log-path` |
| `LLS_META_PATH` | `--meta-path` |

- 试跑 `luals --check=. --check-format=json --check-out-path=check-v4.json`。退出码 `0` 是通过，`1` 是有诊断，`2` 是命令或报告出错。
- `--doc` 导出声明，写入 `doc.json` 和 `doc.md`。字段和链接请重新核对。`--doc-update` 仍能从文档里读项目路径。`--visualize` 还是输出 Graphviz DOT，节点和标签换了。
- 旧的 `lua.exportDocument` 和 `lua.reloadFFIMeta` 服务端命令都没了。编辑器请用 `--doc` 导出。`--socket` 还是 V3 的用法。试过 V4 预览版本地套接字的朋友，请改用 `--listen-local`。

</details>

## 最后说一下 Plugin

我暂时把 V3 的 Plugin 系统移除了。`runtime.plugin`、`runtime.pluginArgs` 不再生效。Addon 里的 `plugin.lua` 也不会运行。

`OnSetText`、`OnTransformAst` 和 `ResolveRequire` 等钩子都不能用了。原来的信任设置也不生效了。顺便说一下，`OnSetText` 改的是 LuaLS 看到的文档内容。磁盘上的源码一直没动。

以前要写插件的地方，可以先试试新的类型系统和元编程。还有做不到的，麻烦[开个 Issue](https://github.com/LuaLS/lua-language-server/issues/new)。贴一小段代码，告诉我你希望 LuaLS 给出什么结果。

对了，第一作者是 GPT 6.3 Astra。
