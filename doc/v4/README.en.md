# Breaking changes in LuaLS 4.0.0

[中文](README.md) · [Configuration (Chinese)](configuration.md) · [Type system (Chinese)](type-system.md)

Hi, I'm sumneko, the second author of LuaLS.

When I wrote [the 3.x post](https://github.com/LuaLS/lua-language-server/issues/980), I was still trying to figure out what to call these annotations. Well, they have a name now. LuaCATS. And I've rewritten the type system again.

Here's what might break if you're coming from 3.19.4. This is still a preview, so I've also included a few things I haven't got around to yet.

## Let your AI assistant do it

If you just want to get back to writing Lua, try one of these two spells. Open your project in an AI assistant that can edit files and paste the one you need. If you're working from a local checkout, you can replace the URL with the path to `doc/v4/README.en.md`.

**I'm new to LuaLS**

```text
Please set up LuaLS V4 for this workspace using https://github.com/LuaLS/lua-language-server/blob/4.0.0/doc/v4/README.en.md and the configuration guide it links to. Check my editor, Lua version and dependency paths first. Keep my existing settings. Make sure the server starts, then try completion and Go to Definition. Ask me if anything is unclear.
```

**I'm already using V3**

```text
Please migrate this workspace from LuaLS V3 to V4 using https://github.com/LuaLS/lua-language-server/blob/4.0.0/doc/v4/README.en.md as a guide. Tell me which changes apply to my project first. Update launch paths, settings and diagnostic filters. Only rename types that come from the standard library. Leave my own types with the same names alone. Ask me about old plugins or anything without a direct equivalent. Compare diagnostics before and after, and tell me how to roll back.
```

## I renamed the executable

`lua-language-server` is now `luals`. That's a lot less typing.

If you start the server yourself, use `bin/luals.exe` on Windows and `bin/luals` on Linux and macOS. Check your CI scripts and containers too. I'd unpack it into an empty directory. Otherwise the old executable might still be there and everything will look exactly the same after the upgrade. Including the version number.

The archives still start with `lua-language-server-`, and I haven't changed `serverInfo.name` in LSP.

## I gave it an empty array. Why are my old settings still there?

Say I disabled `unused-local` at the root of my project. Then I put this in a subdirectory's `.luarc.json`.

```json
{
  "diagnostics.disable": []
}
```

`unused-local` is still disabled. By default V4 takes the parent list, appends your entries and drops duplicates. Here I've told it to inherit the list and add precisely nothing.

Use `["- ..."]` to start over with an empty list, or `["- unused-local"]` to take just that one item off the list. Mind the space after the minus sign. Here are [a few more examples](configuration.md#数组继承).

## I want to work on the server and the client together

One of my projects has a `server` directory, a `client` directory and a whole bunch of assets. I want to edit both sides in the same window. I'd also quite like to keep server globals out of my client completions.

Here's what I can put in the top-level `.luarc.json` now.

```json
{
  "workspace.folders": ["./server", "./client"],
  "workspace.shared": ["./shared"]
}
```

Each side gets its own workspace. Both can use the code in `shared`. If you don't share any code, leave out the second line.

- VS Code's `Lua.*` settings apply to the whole window. Move any folder-specific settings to `.luarc.json` or `.luarc.jsonc` in that folder.
- Each workspace gets one `runtime.version`. You can set it at each project root or use `[./server]` at the top level to pick the server's version. Individual files and ordinary subdirectories can't switch Lua versions. See [the full example](configuration.md#服务端和客户端一起开发).
- Opening an ignored file used to let its globals sneak into your project. Close the file and they'd disappear again. I now analyze that file on its own. If you do want it in the project, adjust the ignore rules or add the directory to `workspace.shared` or `workspace.library`.

## The fields match. Why am I getting a type error?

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

The second call gets a `type-param-mismatch`. In the first call I know you're constructing a `Player`. In the second, all I know is that you've handed me a table with an `id`. An order has an `id` too. I'd rather not deduct hit points from an order.

Of course, `showId` just wants to print a number. Give its parameter a table type that only requires `id`, or mark a class describing those fields with `shape`. If you really do need a player, annotate the table where you create it or give your factory a `Player` return type. Subclasses work too. See [classes and tables](type-system.md#类和普通表).

`type.checkTableShape` no longer controls this. `type.inferParamType`, `type.maxUnionVariants` and `type.inferTableSize` no longer affect inference either. I'd write out the types for important APIs.

## Where did `stringlib` go?

I moved the standard library's helper types under `Lua`.

| Old name | New name |
| --- | --- |
| `stringlib` | `Lua.StringLib` |
| `tablelib` | `Lua.TableLib` |
| `mathlib` | `Lua.MathLib` |
| `loadmode` | `Lua.LoadMode` |

Only change references to those standard library types in your annotations. Keep using `string`, `table` and `math` in your code. If you happen to have your own type called `stringlib`, leave that one alone too.

## What about third-party libraries and plugins?

I no longer ship `meta/3rd`, so you'll need to update any `${3rd}` paths. The easiest way is to put the directory containing the declarations in `workspace.library`. You can also use `${addons}` if your editor supplies the Addon root. The server won't guess where VS Code put it or enable a library because it spotted a keyword. See [Addon setup](configuration.md#addon).

V4 still reads `runtime.plugin` and `runtime.pluginArgs`, but I haven't ported the V3 plugin system. That includes `plugin.lua` files in Addons.

- If you just need a few more APIs, a declaration file will do.
- If the return type depends on the arguments, take a look at [how the utility types use metaprogramming](type-system.md#泛型和工具类型).
- If your plugin rewrites the document before analysis or edits the AST, I don't have a drop-in replacement for you yet. You can preprocess it yourself or stay on V3 for now. The document here is the copy LuaLS gets from the editor. That transformation leaves the source file on disk alone.

## If you call LuaLS from a script

| What you used to do | What to do now |
| --- | --- |
| Pass a Lua script returning a settings table to `--configpath` | Export the settings as JSON or JSONC and use `--config-path`, preferably with an absolute path. V4 doesn't execute configuration scripts |
| Override everything from the command line | Startup settings override individual client settings. Directory settings and path rules still apply afterwards. Put project settings in the root `.luarc.json` and check [the order](configuration.md#配置顺序) |
| Use `docScriptPath` with `--doc` | Try the built-in `doc.json` and `doc.md` output in a fresh directory. Check the fields and links, then run your custom steps after export. `--doc-update` can still read the project path from the docs |
| Split checks yourself with `--check-worker` and `--thread-id` | I've removed those internal entry points. Run `luals --check=<directory>` directly. `--num-threads` sets the parser thread count. Exit code `0` means clean, `1` means diagnostics, and `2` means a command or report error |

I use hyphens in option names now. Old spellings like `--checklevel`, `--check_format` and `--doc_update` still work. No need to hunt them all down.

## I renamed some diagnostics too

If you just disabled a couple of diagnostics in your settings or annotations, feel free to skip the long table below. I kept the old names in that table working as inputs. Old diagnostic group settings still work too. You can use patterns like `type-*` to disable a whole family.

If you parse reports or filter diagnostics by ID in your editor, update those filters. Syntax errors now start with `syntax-`. For example, `expected-end` became `syntax-expected-end`. **Old syntax error IDs have no aliases.** Use the new names in suppressions too.

Two names are particularly easy to mix up. I removed `redundant-return`, so an annotation suppressing it may now give you `unknown-diag-code`. I kept `redundant-return-value` and renamed it to `type-redundant-return-value`.

## Diagnostic ID changes

Here's [the mapping in the source](../../script/config/compatibility.lua).

| Old ID | Current ID |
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

## What haven't I finished yet?

In this preview LuaLS recognizes the settings below, but changing them has no effect yet. I'd keep a copy of your settings so you don't have to type them all in again later.

| Feature | Settings |
| --- | --- |
| Hover | `hover.enable`, `hover.viewString`, `hover.viewStringMax`, `hover.viewNumber`, `hover.previewFields`, `hover.enumsLimit`, `hover.expandAlias` |
| Completion and inlay hints | `completion.displayContext`, `completion.autoRequire`, `completion.showParams`, `hint.arrayIndex`, `hint.semicolon` |
| Diagnostics | `diagnostics.unusedLocalExclude`, `spell.dict`, `nameStyle.config` |
| Third-party libraries and docs | `workspace.checkThirdParty`, `workspace.userThirdParty`, `runtime.meta`, `docScriptPath` |

`spell-check`, `name-style-check` and `codestyle-check` aren't hooked up yet. If your CI relies on them, keep running your existing checks. If all your typos suddenly disappeared, I may just have stopped looking for them.

You'll still see the Reload FFI command in VS Code. The V4 server can't handle it yet, so running it will give you an error.

## Here's how I'd check the upgrade

1. Look in your editor log for the executable it actually started. Run that one with `--version` and compare the result with `VERSION` in the installation root. If you see `<Unknown>`, check whether that file is missing.
2. Run `luals --check=. --check-format=json --check-out-path=check-v4.json` in your project. Compare diagnostic IDs, locations and the files checked with your previous report.
3. Jump to a declaration in an external library. Open an ignored file and check where its globals show up.
4. If you work on both the server and the client, check the Lua version, standard library hints and module navigation on each side.

Oh, and the first author is GPT 6.3 Astra.
