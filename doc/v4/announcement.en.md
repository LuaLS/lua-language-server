# LuaLS 4.0.0 preview. What's new and what breaks?

Hi, I'm sumneko, the second author of LuaLS.

I rewrote LuaLS again.

Let me show you a few things I wanted for my own projects. Then I'll go over what may break if you update from 3.19.4.

[Migration guide](https://github.com/LuaLS/lua-language-server/blob/4.0.0/doc/v4/README.en.md) · [Settings](https://github.com/LuaLS/lua-language-server/blob/4.0.0/doc/v4/configuration.en.md) · [Types](https://github.com/LuaLS/lua-language-server/blob/4.0.0/doc/v4/type-system.en.md) · [Metaprogramming](https://github.com/LuaLS/lua-language-server/blob/4.0.0/doc/v4/metaprogramming.en.md) · [中文](https://github.com/LuaLS/lua-language-server/blob/4.0.0/doc/v4/announcement.md)

## A spell

```text
Please set up LuaLS V4 for my project. If it uses V3, help me move it to V4. Follow https://github.com/LuaLS/lua-language-server/blob/4.0.0/doc/v4/README.en.md. My workspace is [local path]. Ask me if you need help.
```

## Virtual workspaces

I keep my server and client in one folder. When I work on the client, I keep seeing globals from the server.

Now I just put this in `.luarc.json` at the root.

```json
{
  "workspace.folders": ["./server", "./client"],
  "workspace.shared": ["./shared"]
}
```

One window. Two projects. Each has its own globals, types and Lua version. Both can use the code in `shared`.

Other folders at the root are left out. If I miss one, I have to add it myself.

## A full type system

Say I want to mute the sound. Do I have to send the volume too?

```lua
---@class Settings
---@field volume number
---@field muted boolean

---@type Partial<Settings>
local patch = { muted = true }
```

`Partial` makes each field optional. When I add a field to `Settings`, I only have to do it once.

You can also use two types for one field. Here I set a time with a string. The library gives me the time in milliseconds.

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

The library still has to do the math. And I can only set a `readonly` field when I make the object.

## Metaprogramming

I wrote `Partial` in Lua. You can write your own types too.

Say I have a function like this.

```lua
local port = getOption('port')  -- integer
local name = getOption('name')  -- string
```

For two keys, I'd just write two overloads. What if I have a few hundred?

I can write some Lua in a declaration file. I'll use just two keys here to keep it short.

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

Lua sees a comment. LuaLS passes the type of the key to the code inside. The code works out the return type. If it can't tell which key I used, it gives me `any`.

I used this for `string.unpack` too. Even the number of results depends on the format string.

```lua
local data = string.pack('I2c4', 1, 'Lua!')
local id, text, pos = string.unpack('I2c4', data)
-- id: integer, text: string, pos: integer
```

Try taking out `c4`. Now the second result is the next position.

Here are [some examples you can try](https://github.com/LuaLS/lua-language-server/blob/4.0.0/doc/v4/metaprogramming.en.md). The API is new and may change.

## Moving from V3

### Can you still start LuaLS?

I renamed `lua-language-server` to `luals`. If you set the path yourself, please change it. Use `bin/luals.exe` on Windows and `bin/luals` on Linux and macOS. The archive names stay the same.

Did you pass a Lua script to `--configpath`? Save the table it returns as JSON first. `--config-path` only reads JSON and JSONC now.

### Where do my settings go?

In VS Code, `Lua.*` settings apply to the whole window. For each folder, use `.luarc.json` or `.luarc.jsonc`.

The command line config overrides the editor. Then LuaLS merges the folder settings. So your `.luarc.json` can override the command line. Normal settings go from parent to child. Path rules come last. For those, the outer file wins.

Lists keep the old items and add new ones once. Say I turned off `unused-local` in the parent folder. This won't turn it back on.

```json
{
  "diagnostics.disable": []
}
```

Use `["- unused-local"]` to take it off the list. Use `["- ..."]` to clear the list. Mind the space after the minus sign.

You can set the Lua version per workspace. You can't change it for just one file. If you open an ignored file, I check it on its own. Its globals and types won't show up in your project.

Check `workspace.library` too. The server no longer expands `${workspaceFolder}`, `${workspaceFolder:name}`, `${env:NAME}`, `$NAME` or `~` there. If my SDK is next to my project, I just use `../sdk`. For `${addons}`, give LuaLS a root through the client or startup config. It won't guess the VS Code storage path.

### Which settings are gone?

I left out the `Lua.` prefix.

| V3 | What to do now |
| --- | --- |
| `runtime.special` | Two functions with the same name can do different things. I now look at the declaration. See below |
| `workspace.dofileRoots` | You can't set search paths for `dofile` now. `workspace.library` loads declarations. It won't bring back path jumps or return types for `dofile` |
| `completion.requireFunction` | Auto import writes `require`. Change the name by hand if you use your own loader |
| `completion.maxSuggestCount` | The new code doesn't use the old limit. You can't set one yet |

I used `runtime.special` myself. LuaLS has a function called `test.require`. I want to complete test file names. It doesn't even return a module.

```lua
---@param modname Lua.ModName
function test.require(modname) end
```

If your `import` does return a module, you can link the name to the result.

```lua
---@generic T: Lua.ModName
---@param name T
---@return Lua.Module<T>
function import(name) end
```

This gives you the return type. It won't change what auto import writes.

If you used the setting for functions like `assert` or `rawset`, check the [library declarations](https://github.com/LuaLS/lua-language-server/blob/4.0.0/meta/template/basic.lua). For example, `@narrow` tells LuaLS what it can assume about a value after the call returns.

### Some settings still load but work differently

<details>
<summary>Types, checks, libraries and editor settings</summary>

| Old setting | What changed |
| --- | --- |
| `diagnostics.groupSeverity`, `diagnostics.groupFileStatus` | Gone from the VS Code settings page. They still work in folder configs. Use `diagnostics.severity` and `diagnostics.neededFileStatus` with an ID or a pattern like `type-*` |
| `type.inferParamType` | LuaLS now infers types when it can. Use `@param` to give a type yourself |
| `type.maxUnionVariants`, `type.inferTableSize` | LuaLS now sets its own limits |
| `type.checkTableShape` | Choose per class with `shape`. See below |
| `workspace.checkThirdParty`, `workspace.userThirdParty` | I stopped looking for keywords to find libraries. I also took `meta/3rd` out of the package. Replace `${3rd}` with a real path in `workspace.library` or [set up `${addons}`](https://github.com/LuaLS/lua-language-server/blob/4.0.0/doc/v4/configuration.en.md#addons) |
| `addonRepositoryPath` | Set the Addon root in the client or startup config. You can't set it in `.luarc.json` |
| `runtime.meta` | LuaLS names the folder for each set of library files. Use `--meta-path` to change the root |
| `completion.showWord`, `completion.workspaceWord` | Set these to `Enable` and `true` to get words from the current file only. `Fallback` doesn't work yet |
| `docScriptPath` | Run your own script on the output of `--doc` |

I haven't hooked up these settings yet.

- Hover settings. `hover.enable`, `hover.viewString`, `hover.viewStringMax`, `hover.viewNumber`, `hover.previewFields`, `hover.enumsLimit`, `hover.expandAlias`. You can turn off hover in your editor.
- Completion and hints. `completion.displayContext`, `completion.autoRequire`, `completion.showParams`, `hint.arrayIndex`, `hint.semicolon`.
- `diagnostics.unusedLocalExclude` can't skip names yet. You can turn off `unused-local` [by path](https://github.com/LuaLS/lua-language-server/blob/4.0.0/doc/v4/configuration.en.md#diagnostics).
- `spell.dict` and `nameStyle.config`. Keep your old spelling, naming and code style checks in CI for now.

</details>

### The fields match. Why is this wrong?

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

In the first call I know you're making a `Player`. In the second call `t` is just a table. Having the same fields doesn't make it a `Player`.

Only care about the fields? Replace the class above with this one. Don't keep both. LuaLS will merge them.

```lua
---@class (shape) Player
---@field id integer
```

I check the type arguments of a class too. If you get a new warning, check the class name, its base classes and its type arguments.

One more thing. Put parentheses around multiple results in function types.

```lua
---@alias ReadPair fun(): (string, integer)
```

You may get a different overload now. For `collectgarbage`, I look at the option you pass before I count the arguments. I also updated the library types for each Lua version. Check `runtime.version` first.

### Library types have new names

I moved them under `Lua`. For example, `stringlib` is now `Lua.StringLib`. Only change the type names in your annotations. Leave `string` and `_G` alone in your code.

<details>
<summary>Standard library, LuaJIT and FFI names</summary>

| V3 annotation | V4 annotation |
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

Basic types like `string`, `integer` and `table` are built in. Helpers like `Partial` and `Pick` are global. Check for names you already use.

</details>

If you used `@module` on a variable, you may lose its type. Try the loader example above or give the variable an explicit type. A jump with `@source` may stop at the Lua declaration.

A named `@meta` file wins over a file with the same module name. If a jump lands in a declaration file, check its name. For other files, LuaLS checks `runtime.path` in order. It uses distance to break ties within one pattern.

### Diagnostic names changed

Syntax errors now start with `syntax-`, like `syntax-expected-end`. The old names won't work. A comment that turns off all checks won't hide compile errors.

I removed `redundant-return`. If you turned it off in a comment, remove that name. You may get `unknown-diag-code` otherwise. I kept `redundant-return-value` and gave it a new name.

The old names below still work in settings and comments. You can use `type-*` to turn off a whole set of checks. Use the new names in scripts that read reports.

<details>
<summary>All 28 name changes</summary>

| Old ID | New ID |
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

### A few more things in this preview

- I have English and Simplified Chinese so far. Japanese, Traditional Chinese, Latin American Spanish and Brazilian Portuguese aren't ready yet.
- `spell-check`, `name-style-check` and `codestyle-check` don't run yet. Use `workspace.ignoreDir` to skip files in LuaLS. Don't rely on `files.exclude`.
- [Callbacks and overrides](https://github.com/LuaLS/lua-language-server/blob/4.0.0/doc/v4/type-system.en.md#parameter-inference) need fewer types now. If LuaLS can't pick an overload, you may still get `any`. This can also happen if you leave out type arguments. Old `lua://` links may fail too.
- Addons may stop working when settings reload. For now, put the library path in `workspace.library` in `.luarc.json`.
- VS Code now uses the CLI to export docs. Save your files first. The button to reload FFI is still there, but it will fail.

<details>
<summary>Do you run LuaLS from a script or another editor?</summary>

- `--version` reads `VERSION`. Include that file if you make your own package. The LSP `serverInfo.name` stays the same.
- Options now use hyphens. Old forms like `--checklevel` and `--check_format` still work. I removed `--check_worker` and `--thread_id` (including the forms `--check-worker` and `--thread-id`). `--num-threads` sets the number of parser threads.
- Replace `LLS_*` variables with command line options. `LLS_FORCE_ACCEPT_WORKSPACE` and `--force-accept-workspace` no longer control which folders LuaLS accepts.

| V3 variable | V4 option |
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

- Try `luals --check=. --check-format=json --check-out-path=check-v4.json`. Exit codes are `0` for no issues, `1` for diagnostics and `2` for a command or report error.
- `--doc` writes declarations to `doc.json` and `doc.md`. Check the fields and links. `--doc-update` can still read the project path from the docs. `--visualize` still writes Graphviz DOT. The nodes and labels changed.
- The server commands `lua.exportDocument` and `lua.reloadFFIMeta` are gone. Use `--doc` for export. `--socket` works like it did in V3. If you used a local socket in the V4 preview, use `--listen-local` now.

</details>

## One last thing about plugins

I removed V3 plugins for now. `runtime.plugin` and `runtime.pluginArgs` have no effect. LuaLS won't run `plugin.lua` in Addons either.

Hooks like `OnSetText`, `OnTransformAst` and `ResolveRequire` are gone. The old trust settings have no effect. `OnSetText` only changed what LuaLS saw. Your files on disk stayed the same.

Please try the new type system and metaprogramming. If you still can't do what you need, [open an issue](https://github.com/LuaLS/lua-language-server/issues/new). Show me a bit of code and what you want LuaLS to do.

By the way, the first author is GPT 6.3 Astra.
