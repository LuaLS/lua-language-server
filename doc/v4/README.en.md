# Breaking changes in LuaLS 4.0.0

[中文](https://github.com/LuaLS/lua-language-server/blob/4.0.0/doc/v4/README.md) · [Config (Chinese)](https://github.com/LuaLS/lua-language-server/blob/4.0.0/doc/v4/configuration.md) · [Types (Chinese)](https://github.com/LuaLS/lua-language-server/blob/4.0.0/doc/v4/type-system.md)

Hi, I'm sumneko, the second author of LuaLS.

I rewrote the type system again. Here is what may break if you update from 3.19.4. V4 is still in preview.

## Spells

```text
Please set up LuaLS V4 for this project. Follow https://github.com/LuaLS/lua-language-server/blob/4.0.0/doc/v4/README.en.md and test completion and Go to Definition. Ask me if needed.
```

```text
Please help me move this project from V3 to V4. Follow https://github.com/LuaLS/lua-language-server/blob/4.0.0/doc/v4/README.en.md and back up my settings first. Compare the diagnostics. Ask me if needed.
```

## Start LuaLS

I renamed `lua-language-server` to `luals`. Use `bin/luals.exe` on Windows and `bin/luals` on Linux and macOS. The archive names stay the same.

If you used `--configpath` with a Lua script, save the result as JSON first. `--config-path` only reads JSON or JSONC now. Old flags like `--checklevel` and `--check_format` still work.

## Settings I removed

I left out the `Lua.` prefix.

| V3 | What to do in V4 |
| --- | --- |
| `runtime.special` | I used to check the function name. Now I use its type. See below |
| `workspace.dofileRoots` | You can't set search paths for `dofile` now. `workspace.library` lets LuaLS see the files but won't fix Go to Definition for those paths |
| `completion.requireFunction` | Auto import always writes `require`. Change the name by hand for now |
| `completion.maxSuggestCount` | The new completion code doesn't use the old limit. There is no setting for it yet |

### How I replaced `runtime.special`

LuaLS has a function called `test.require`. I want to complete test file names, but the function doesn't return a module. So I only need this.

```lua
---@param modname Lua.ModName
function test.require(modname) end
```

If your `import` returns the module, you can use this in a declaration file.

```lua
---@generic T: Lua.ModName
---@param name T
---@return Lua.Module<T>
function import(name) end
```

This gives you the return type. It won't change what auto import writes.

## Other settings

VS Code settings apply to the whole window. Use `.luarc.json` or `.luarc.jsonc` for each folder. These can override command line settings.

Arrays keep items from the parent folder and add new ones once. If I turn off `unused-local` in the parent folder, this won't turn it back on.

```json
{
  "diagnostics.disable": []
}
```

Use `["- ..."]` to clear the list or `["- unused-local"]` to remove one item. Note the space.

<details>
<summary>More V3 settings</summary>

| V3 | V4 |
| --- | --- |
| `diagnostics.groupSeverity`, `diagnostics.groupFileStatus` | I removed these from VS Code settings. They still work in `.luarc.json`. Use `diagnostics.severity` and `diagnostics.neededFileStatus` with IDs or patterns like `type-*` |
| `type.inferParamType` | Inference is always on. Use `@param` to set a type |
| `type.maxUnionVariants`, `type.inferTableSize` | LuaLS sets its own limits now |
| `type.checkTableShape` | Use `shape` on each class where you only need the fields |
| `workspace.checkThirdParty`, `workspace.userThirdParty` | I removed auto detection and `meta/3rd`. Add libraries to `workspace.library`. Replace `${3rd}` with a real path or [set up `${addons}`](https://github.com/LuaLS/lua-language-server/blob/4.0.0/doc/v4/configuration.md#addon) |
| `completion.showWord`, `completion.workspaceWord` | Set them to `Enable` and `true` to get words from the current file. `Fallback` doesn't work yet |
| `runtime.meta` | LuaLS picks the folder name for the standard library |
| `docScriptPath` | Use `--doc` and run your script on the output |

I haven't added support for these yet.

- `hover.enable`, `hover.viewString`, `hover.viewStringMax`, `hover.viewNumber`, `hover.previewFields`, `hover.enumsLimit`, `hover.expandAlias`. You can turn off hover in your editor.
- `completion.displayContext`, `completion.autoRequire`, `completion.showParams`, `hint.arrayIndex`, `hint.semicolon`. No other settings for these yet.
- `diagnostics.unusedLocalExclude`. You can turn off `unused-local` [by path](https://github.com/LuaLS/lua-language-server/blob/4.0.0/doc/v4/configuration.md#诊断), but you can't skip names.
- `spell.dict`, `nameStyle.config`. Keep your old checks in CI for now.

</details>

Opening an ignored file no longer adds its globals to your project.

## Diagnostics

I added `syntax-` to syntax errors, e.g. `syntax-expected-end`. Old names won't work.

I removed `redundant-return`. If you disabled it in a comment, you may now get `unknown-diag-code`. I kept `redundant-return-value`.

The old names below still work in settings and comments. You can also use `type-*`. Use the new names when reading reports.

<details>
<summary>Show all 28 names</summary>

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

[Source](https://github.com/LuaLS/lua-language-server/blob/4.0.0/script/config/compatibility.lua)

</details>

## Standard library

I renamed some types. Only change references to these library types in annotations.

| Old | New |
| --- | --- |
| `stringlib` | `Lua.StringLib` |
| `tablelib` | `Lua.TableLib` |
| `mathlib` | `Lua.MathLib` |
| `loadmode` | `Lua.LoadMode` |

## Tables and classes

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

In the first call I know you are making a `Player`. In the second call `t` is just a table.

If you only need the fields, replace the class above with this one. Both calls will work. If you keep both classes, LuaLS will merge them.

```lua
---@class (shape) Player
---@field id integer
```

## A few new things

### Two projects in one window

I work on the server and the client together. I don't want server globals to show up when I write client code.

```json
{
  "workspace.folders": ["./server", "./client"],
  "workspace.shared": ["./shared"]
}
```

Each project can set its own `runtime.version`. Both can use `shared`. You can't set the version per file or per subfolder.

### Read and write types

Say a library takes a string and gives me the time in milliseconds.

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

The library does the conversion. LuaLS just checks the types.

### Change one setting

```lua
---@class Settings
---@field volume number
---@field muted boolean

---@type Partial<Settings>
local patch = { muted = true }
```

I just want to mute the sound. `Partial` makes every field optional.

### Metaprogramming

I wrote `Partial` in Lua. You can do this too. Say I have a function that returns a different type for each key.

```lua
local port = getOption('port')  -- integer
local name = getOption('name')  -- string
```

Here is my `options.lua` file.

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

Lua sees a comment. LuaLS runs the code in it to get the return type. Here I used two keys. You can also read data from your project.

I use this for `string.unpack` too. In Lua 5.3 and later, even the number of return values depends on the format string.

```lua
local data = string.pack('I2c4', 1, 'Lua!')
local id, text, pos = string.unpack('I2c4', data)
-- id: integer, text: string, pos: integer
```

Here is the code for [`Partial`](https://github.com/LuaLS/lua-language-server/blob/4.0.0/meta/template/tools.lua#L3) and [`string.unpack`](https://github.com/LuaLS/lua-language-server/blob/4.0.0/meta/template/string.lua#L157).

## A few more things in this preview

- `spell-check`, `name-style-check` and `codestyle-check` don't work yet.
- Hover may show the function but miss its docs. Some new annotations have no semantic colors yet.
- Addons may stop working when settings reload. For now, put the library path in `workspace.library` in `.luarc.json`.
- Export docs and reload FFI don't work in VS Code yet. Use `--doc` to export docs.

<details>
<summary>If you run LuaLS from a script</summary>

- Check `--version` against the `VERSION` file. The archive names still start with `lua-language-server-`. LSP `serverInfo.name` stays the same.
- `--doc` writes `doc.json` and `doc.md`. Check the fields and links. Run your own script after export. `--doc-update` can still read the project path from the docs.
- I removed `--check-worker` and `--thread-id`. `--num-threads` sets the number of parser threads.
- Try `luals --check=. --check-format=json --check-out-path=check-v4.json`. Exit codes are `0` for no issues, `1` for diagnostics and `2` for a command or report error.

</details>

## Plugins

I removed V3 plugins for now. `runtime.plugin` and `runtime.pluginArgs` have no effect. LuaLS won't run `plugin.lua` in Addons either. The hooks to change the document or AST are gone too.

Please try the new type system and metaprogramming first. If you still can't do what you need, [open an issue](https://github.com/LuaLS/lua-language-server/issues/new). Show me your code and what you want LuaLS to do.

By the way, the first author is GPT 6.3 Astra.
