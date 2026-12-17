# LuaLS 4.0.0 有哪些不兼容的改动？

[English](README.en.md) · [配置](configuration.md) · [类型系统](type-system.md)

大家好，我是 sumneko，LuaLS 的第二作者。

上次写[这篇东西](https://github.com/LuaLS/lua-language-server/issues/980)的时候，我还没想好这套注解该叫什么。现在名字倒是想好了，叫 LuaCATS。然后我又把类型系统重写了一遍。

下面说说从 3.19.4 升到 4.0.0 会碰到哪些问题。现在还是预览版，有些地方我还没做完，也一起列在了下面。

## 交给 AI 助手

如果你只是想把项目跑起来，可以先试试这两句咒语。用能读写项目文件的 AI 助手，在项目目录里选一句发给它就行。看的是本地源码的话，也可以把网址换成本机的 `doc/v4/README.md` 路径。

**第一次用 LuaLS**

```text
请帮我为当前工作区配置 LuaLS V4，参考 https://github.com/LuaLS/lua-language-server/blob/4.0.0/doc/v4/README.md 和里面的配置指南。先确认编辑器、Lua 版本和依赖目录，保留已有设置。配好后试一下能不能启动、补全和跳转。有问题请问我。
```

**已经在用 V3**

```text
请帮我把当前工作区从 LuaLS V3 迁移到 V4，参考 https://github.com/LuaLS/lua-language-server/blob/4.0.0/doc/v4/README.md 。先列出哪些改动影响了我的项目，再更新启动路径、配置和诊断过滤器。只改标准库的旧类型名，保留项目自己的同名声明。遇到旧插件或者没法等价迁移的地方请问我。最后比较一下迁移前后的诊断，告诉我怎么回退。
```

## 我把可执行文件改名了

以前叫 `lua-language-server`，现在叫 `luals`。嗯，少打了不少字。

如果是你自己启动的，Windows 下把路径改成 `bin/luals.exe`，Linux 和 macOS 下改成 `bin/luals`。记得看看 CI 和容器里的启动脚本。建议解压到空目录，否则旧程序还在，升级完可能一切正常，连版本号都没变。

压缩包名依然以 `lua-language-server-` 开头，LSP 里的 `serverInfo.name` 也没改。

## 为什么我填了空数组，原来的设置还在？

假设我在项目根目录关掉了 `unused-local`，又在子目录的 `.luarc.json` 里写了这个。

```json
{
  "diagnostics.disable": []
}
```

结果 `unused-local` 还是关着的。V4 的数组默认继承上层，再把你写的项加进去，重复的只留一份。所以这里的意思是，继承，然后什么也不加。

想把上层的列表清空，写 `["- ..."]`。只想把 `unused-local` 从禁用列表里拿掉，写 `["- unused-local"]`。减号后面有个空格。更多例子见[数组继承](configuration.md#数组继承)。

## 我想一起写服务端和客户端

我自己有个项目，打开根目录，里面有 `server`、`client`，还有一大堆资源。我想在同一个窗口里改两边的代码，又不想让客户端补全出服务端的全局变量。

现在可以在根目录的 `.luarc.json` 里这样写。

```json
{
  "workspace.folders": ["./server", "./client"],
  "workspace.shared": ["./shared"]
}
```

两边各算一个项目，`shared` 里的代码两边都能用。如果没有公共代码，删掉第二项就行。

- VS Code 里的 `Lua.*` 设置按窗口读取。以前给某个文件夹单独配的选项，请移到该目录的 `.luarc.json` 或 `.luarc.jsonc`。
- `runtime.version` 跟着项目走。可以在两个项目根分别设置，也可以在最外层用 `[./server]` 指定服务端版本。普通子目录和单个文件不能另选版本。见[完整例子](configuration.md#服务端和客户端一起开发)。
- 以前打开一个被忽略的文件，它的全局变量可能就跑进项目里了，关掉文件又没了。现在我把这种文件单独分析。确实需要一起看的话，调整忽略规则，或者把目录加到 `workspace.shared` 或 `workspace.library` 里。

## 字段都一样，为什么还报类型不匹配？

```lua
---@class Player
---@field id integer

---@param p Player
local function showId(p)
    print(p.id)
end

showId { id = 1 }

local t = { id = 1 }
showId(t)
```

第二次调用会报 `type-param-mismatch`。第一次我知道你正在构造一个 `Player`，第二次我只知道你拿了个有 `id` 的普通表过来。订单也有 `id`，总不能给订单扣体力吧。

当然，`showId` 只想打印一下编号。那就用只要求 `id` 字段的普通表类型，或者给专门描述这组字段的类加上 `shape`。如果确实要一个玩家，给构造点或工厂的返回值标上 `Player` 就好，子类也能传。见[类和普通表](type-system.md#类和普通表)。

`type.checkTableShape` 不再决定这件事。`type.inferParamType`、`type.maxUnionVariants` 和 `type.inferTableSize` 也不再影响推断，重要的接口建议直接写注解。

## 找不到 `stringlib` 了

我把标准库用的辅助类型放到了 `Lua` 下面。

| 以前 | 现在 |
| --- | --- |
| `stringlib` | `Lua.StringLib` |
| `tablelib` | `Lua.TableLib` |
| `mathlib` | `Lua.MathLib` |
| `loadmode` | `Lua.LoadMode` |

只改注解里引用的标准库类型就好。代码里的 `string`、`table`、`math` 照用，自己定义的同名类型也别跟着改。

## 第三方库和插件怎么办？

我没再把 `meta/3rd` 打进包里，`${3rd}` 那些路径需要改一下。最简单的办法是把装好的声明目录直接填进 `workspace.library`。如果编辑器提供了 Addon 的根目录，也可以用 `${addons}`。服务端不会猜 VS Code 把它装到了哪里，也不会看到某个关键词就自动启用一个库。见 [Addon 配置](configuration.md#addon)。

`runtime.plugin` 和 `runtime.pluginArgs` 还能读，但我没有把 V3 的插件系统搬过来。Addon 里的 `plugin.lua` 也不会执行。

- 只是给库补几个 API 的话，写声明文件就行。
- 要根据传参推导类型，可以看看[用元编程实现的工具类型](type-system.md#泛型和工具类型)。
- 如果插件会在分析前改写文档内容，或者直接改 AST，目前没有通用的替代办法。可以自己做预处理，或者先留在 V3。这里说的是编辑器交给 LuaLS 的那份文档，这种转换本身不会改写磁盘上的源文件。

## 写了脚本调用 LuaLS 的话

| 以前怎么用 | 现在怎么改 |
| --- | --- |
| `--configpath` 指向一个返回配置表的 Lua 脚本 | 把配置导出成 JSON 或 JSONC，传给 `--config-path`，推荐用绝对路径。V4 不执行配置脚本 |
| 用启动参数强制覆盖所有设置 | 启动配置逐项覆盖客户端设置，之后还会应用目录配置和路径规则。项目要决定的选项放进根 `.luarc.json`，再看看[配置顺序](configuration.md#配置顺序) |
| `--doc` 配合 `docScriptPath` 自定义导出 | 先在新目录试一次内置的 `doc.json` 和 `doc.md`，核对字段和链接。自定义处理放到导出之后。`--doc-update` 仍能从文档读取项目路径 |
| 自己传 `--check-worker` 和 `--thread-id` 分片检查 | 这两个内部入口没了，直接跑 `luals --check=<目录>`。`--num-threads` 控制解析线程数。退出码 `0` 表示通过，`1` 表示有诊断，`2` 表示命令或报告出错 |

我把复合选项统一写成了横线。`--checklevel`、`--check_format`、`--doc_update` 这些老写法还能用，不用挨个替换。

## 诊断也改名了

如果你只是在配置或抑制注解里关了几条诊断，下面那张长表大可以跳过。我给这些旧名字做了兼容，旧的诊断组设置也还能读。想一次关掉一组，可以用 `type-*` 这样的模式。

如果你写了脚本解析诊断结果，或者编辑器按 ID 过滤诊断，就得改一下了。语法错误统一加了 `syntax-` 前缀，比如 `expected-end` 变成了 `syntax-expected-end`。**语法错误的旧名没有兼容**，抑制时也要写新名字。

还有一对名字很像，容易看错。我删掉了 `redundant-return`，以前专门抑制它的注解现在可能会报 `unknown-diag-code`。`redundant-return-value` 还在，只是改名叫 `type-redundant-return-value`。

## 普通诊断 ID 对照

这张表和[代码里的兼容映射](../../script/config/compatibility.lua)一致。

| 旧 ID | 当前 ID |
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

## 还有哪些没做完？

这几个是预览版目前的情况。有些配置你填了，LuaLS 也认得，但改了还没效果。先留一份原配置，免得以后想用又得重写。

| 功能 | 暂时不能依赖的开关 |
| --- | --- |
| 悬浮 | `hover.enable`、`hover.viewString`、`hover.viewStringMax`、`hover.viewNumber`、`hover.previewFields`、`hover.enumsLimit`、`hover.expandAlias` |
| 补全和行内提示 | `completion.displayContext`、`completion.autoRequire`、`completion.showParams`、`hint.arrayIndex`、`hint.semicolon` |
| 诊断 | `diagnostics.unusedLocalExclude`、`spell.dict`、`nameStyle.config` |
| 第三方库和文档 | `workspace.checkThirdParty`、`workspace.userThirdParty`、`runtime.meta`、`docScriptPath` |

`spell-check`、`name-style-check` 和 `codestyle-check` 还没接上。CI 里如果用到了，先保留原来的检查。突然少了一堆拼写错误，可能只是我还没检查。

VS Code 里还能看到“重载 FFI”命令，V4 服务端暂时处理不了，点了会报错。

## 最后，我会这样试一下

1. 看编辑器日志，找到实际启动的程序，拿它跑一次 `--version`。跟安装根目录的 `VERSION` 对一下。看到 `<Unknown>` 的话，看看是不是漏了这个文件。
2. 在项目里跑 `luals --check=. --check-format=json --check-out-path=check-v4.json`，跟升级前的报告对一下 ID、报错位置和检查过的文件。
3. 从项目跳到一个外部库的声明，再打开一个被忽略的文件，看看两边的全局变量有没有串门。
4. 同时写服务端和客户端的话，两边各试一次 Lua 版本、标准库提示和模块跳转。

对了，第一作者是 GPT 6.3 Astra。
