# LuaLS V4 setup and migration guide

[中文](README.md) · [Settings and virtual workspaces](configuration.en.md) · [Type system](type-system.en.md) · [Metaprogramming](metaprogramming.en.md) · [CLI](cli.en.md)

This guide covers the 4.0.0 preview. It compares V4 with 3.19.4. For a new project, start with [a folder config](configuration.en.md#first-steps). For an existing project, follow the steps below.

## Spells

```text
Please set up LuaLS V4 for this project. Follow https://github.com/LuaLS/lua-language-server/blob/main/doc/README.en.md and test completion and Go to Definition. Ask me if needed.
```

```text
Please help me move this project from V3 to V4. Follow https://github.com/LuaLS/lua-language-server/blob/main/doc/README.en.md and back up my settings first. Compare the diagnostics. Ask me if needed.
```

## Upgrade steps

1. Save your editor settings, startup scripts, folder configs and declarations. Keep a copy of [3.19.4](https://github.com/LuaLS/lua-language-server/releases/tag/3.19.4) and a report from that version in case you need to roll back.
2. Unpack V4 in a separate directory. Update the server path. Run `luals --version`. If your editor ships a server, check for a path override such as `Lua.misc.executablePath`.
3. Check the project roots, Lua version and library paths. Update the [settings](#settings). Replace environment variables with [command line options](#command-line-and-integrations).
4. At a real call site, check module names in completion, hover text and Go to Definition. Confirm the target file and Lua version before editing [type declarations](#types-and-declarations).
5. Save the files. Run both checks on the same folder at the same severity level. Map [old diagnostic names](#diagnostic-id-map) before comparing files, locations and messages. Check the [preview limits](#preview-limits) for checks that no longer run.

## Startup and workspaces

| Item | V4 behavior |
| --- | --- |
| Executable | `lua-language-server` is now `luals`. Use `bin/luals.exe` on Windows or `bin/luals` on Linux and macOS. Archive names and the LSP `serverInfo.name` stay the same |
| Startup config | `--config-path` reads JSON or JSONC. If you used a Lua script, save its result as JSON. You can generate the file before startup for values that depend on the environment |
| VS Code | `Lua.*` settings apply to the whole window. Use `.luarc.json` or `.luarc.jsonc` for folder settings. The first wins if you have both in one folder |
| Order | Merge folder settings, then apply path rules. For path rules, the outer config file wins. Missing settings come from the startup config, then the client, then built-in defaults. Lists and maps merge only across folder configs |
| Lists | Lists inherit, append and drop duplicates. `[]` keeps inherited items. `["- ..."]` clears the list. `["- unused-local"]` removes one item. See [list rules](configuration.en.md#lists) |
| Virtual workspaces | With a nonempty `workspace.folders` list, only the listed projects and their mounts are included. Set `runtime.version` per workspace. Use `workspace.shared` for shared source and `workspace.library` for libraries |
| Ignored files | Opening an ignored file gives it its own scope. Its globals and types stay out of the project. To use it in the project, change the ignore rules or add the directory explicitly |

**Library paths** — The server no longer expands `${workspaceFolder}`, `${workspaceFolder:name}`, `${env:NAME}`, `$NAME` or `~` in `workspace.library`. Use [a relative path or a resolved absolute path](configuration.en.md#library-paths). `${addons}` needs a root or a client storage path. The server no longer guesses the local VS Code storage path.

## Settings

The tables omit `Lua.`. Some old settings still pass schema validation even though their behavior changed.

If you use `runtime.enableLuaJITExtensions` with `runtime.version` set to `LuaJIT`, keep both settings. See [LuaJIT syntax extensions](configuration.en.md#luajit-syntax-extensions) for individual options.

Keep `workspace.dofileRoots`. LuaLS searches the [listed directories](configuration.en.md#file-search-directories) in order, then the project root. [Symbol links](type-system.en.md#symbol-links-in-comments) in doc comments support completion, hover links and F12.

### Removed keys

| V3 key | Migration |
| --- | --- |
| `runtime.special` | The declaration defines what a call does. Use [`Lua.ModName` and `Lua.Module<T>`](type-system.en.md#custom-loaders) for module names and return types |
| `completion.requireFunction` | Auto import writes `require`. Edit the call if you use a custom loader |
| `completion.maxSuggestCount` | The new completion code has no setting for the old limit |

### Old settings that still load

| V3 key | V4 behavior |
| --- | --- |
| `diagnostics.groupSeverity`, `diagnostics.groupFileStatus` | Folder configs still accept groups. VS Code no longer lists them. Use `diagnostics.severity` and `diagnostics.neededFileStatus` with IDs or patterns |
| `type.inferParamType` | LuaLS infers parameter types where possible. Explicit `@param` types take priority |
| `type.maxUnionVariants`, `type.inferTableSize` | The engine sets its own limits and ignores the old values |
| `type.checkTableShape` | Plain tables match classes by field by default. Enable `type.strictClassCheck` to require class identity |
| `runtime.plugin`, `runtime.pluginArgs` | V3 plugins no longer run. See [plugins and libraries](#plugins-and-libraries) |
| `workspace.checkThirdParty`, `workspace.userThirdParty` | Keyword detection has stopped. Add the paths to `workspace.library` |
| `addonRepositoryPath` | Only the client or startup config can set the Addon root. See [Addons](configuration.en.md#addons) |
| `runtime.meta` | LuaLS names the generated library folders. `--meta-path` sets the root |
| `docScriptPath` | Export no longer runs a custom script. Run it on the output of `--doc` |
| `completion.showWord`, `completion.workspaceWord` | `Fallback` (default) and `Enable` suggest words only when there are no semantic matches. `Disable` turns word suggestions off. Set `workspaceWord` to `false` to use only the current file |

## Types and declarations

- **Classes and tables**. Plain tables and shapes can match a table-based class by field. Enable `type.strictClassCheck` to require class identity for existing values. Two ordinary classes still need an inheritance link and compatible type arguments. Use [`shape`](type-system.en.md#classes-and-tables) for a protocol. Edit the original declaration. Classes with the same name merge.
- **Function types**. In a list such as `@type`, put multiple results in parentheses. In the example below, `count` is an `integer`. Without the parentheses, the second type can apply to another variable.
- **Overloads and versions**. A literal argument can select a different overload even when two calls have the same number of arguments. Standard library signatures depend on the Lua version. Check `runtime.version`, then the option and arguments. For other libraries use [`runtime.libraryVersions`](type-system.en.md#library-versions).

```lua
---@type fun(): (string, integer)
local readPair = function() return 'name', 1 end
local name, count = readPair()
print(name, count)
```

### Modules and navigation

A named `@meta` declaration takes priority over a path with the same module name. The file only uses its declared name. Other files follow the order of templates in `runtime.path`. Distance breaks ties within a template. See [module declarations](type-system.en.md#module-declarations).

Replace a V3 `@module` annotation on a variable with [`Lua.Module<T>`](type-system.en.md#custom-loaders), or link the module name to the result in the loader signature. A jump with `@source` may stop at the Lua declaration instead of opening the external source.

### Standard library types

Update only the type names that refer to old library declarations. Leave global variables, module names and types that belong to your project unchanged. The table identifies the matching declarations. Some fields, base classes and accepted arguments have also changed.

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

Basic types such as `string`, `table` and `integer` keep their names. Strings still use methods from `Lua.StringLib`. LuaLS loads `Partial`, `Required`, `Readonly`, `Pick` and `Omit` separately. Check for name clashes with your own types. See the [library templates](../meta/template), [global tools](../meta/template/tools.lua) and [tools with the `Lua.` prefix](../meta/template/tools-lua.lua).

## Diagnostics

Syntax errors now have a `syntax-` prefix, for example `syntax-expected-end`. Old syntax IDs have no aliases. A suppression with no names leaves compile errors visible. Use the current ID to suppress a specific error.

Remove `redundant-return` from settings and comments to avoid `unknown-diag-code`. The check for extra return **values** still exists. Its name changed from `redundant-return-value` to `type-redundant-return-value`.

### Investigate stalled workspace diagnostics

Find `Log path` in the LuaLS output. Before restarting, save the main log, the adjacent `<log name>.watch` file, and their `.1` backups if present. Search for `NO PROGRESS` in the watch log. Compare the time, thread ID, file, and `stage` with the latest `LuaLS Status` in the main log. The file waiting for results may differ from the file a worker is checking. Review local paths before sharing logs.

By default, each workspace instance keeps up to two 8 MiB main logs and two 2 MiB watch logs. Specifying a log file or setting the log level to `warn` or higher disables the watchdog.

## Diagnostic ID map

Old IDs in this table still work in settings and suppression comments. Use the new IDs in new configs, LSP clients and report tools. Combine counts for `code-after-break` and `unreachable-code`. See [diagnostic settings](configuration.en.md#diagnostics).

**Upgrading from a V4 preview**. LuaCats diagnostics now use `cats-`. Update built-in IDs such as `doc-undefined-name` to `cats-undefined-name` and change `doc-*` to `cats-*` in settings, suppression comments and CI filters. V3 names listed below, including `doc-field-no-class`, still work as input. Leave custom diagnostic IDs unchanged.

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
| `duplicate-doc-param` | `cats-duplicate-param` |
| `duplicate-doc-field` | `cats-duplicate-field` |
| `duplicate-doc-alias` | `cats-duplicate-alias` |
| `undefined-doc-name` | `cats-undefined-name` |
| `undefined-doc-class` | `cats-undefined-class` |
| `undefined-doc-param` | `cats-undefined-param` |
| `doc-field-no-class` | `cats-field-no-class` |
| `circle-doc-class` | `cats-circle-class` |
| `incomplete-signature-doc` | `cats-incomplete-signature` |
| `missing-global-doc` | `cats-missing-global` |
| `unknown-cast-variable` | `cats-unknown-cast-variable` |
| `unknown-operator` | `cats-unknown-operator` |
| `invalid-format` | `type-invalid-format` |
| `missing-local-export-doc` | `cats-missing-local-export` |
| `no-unknown` | `cannot-infer-type` |
| `code-after-break` | `unreachable-code` |

[Server compatibility map](../script/config/compatibility.lua)

## Plugins and libraries

V4 no longer runs V3 plugins or an Addon's `plugin.lua`. The old trust settings have no effect. The V3 document hook changed the text seen by LuaLS. Files on disk stayed unchanged. Hooks such as `OnSetText`, `OnTransformAst` and `ResolveRequire` are unavailable.

- Describe third-party APIs in `@meta` files. Add the folder to `workspace.library`. Packages no longer ship `meta/3rd`. Replace `${3rd}` with a real path or [set up `${addons}`](configuration.en.md#addons).
- Use [metaprogramming](metaprogramming.en.md) to compute types from arguments or customize navigation. Its restricted environment cannot replace the document or rewrite the AST.
- If these tools cannot express a behavior you need, [open an issue](https://github.com/LuaLS/lua-language-server/issues/new) with a short example. Show what the plugin did and the result you expect.

## Command line and integrations

Run these commands from the project root. Replace `luals` with the full path if it is outside your search path.

```sh
luals --version
luals --check=. --check-level=Warning --check-format=json --check-out-path=check-v4.json
luals --doc=. --doc-out-path=docs-v4
```

- `--check` checks project files and shared source. JSON groups results by file URI and uses UTF-16 positions. Exit code `0` means no diagnostics at the selected level or above. `1` means at least one diagnostic. `2` means an argument, project or report error.
- Use hyphens for options. Old forms such as `--configpath`, `--checklevel` and `--check_format` still work. `--check_worker` and `--thread_id` (including the forms `--check-worker` and `--thread-id`) are gone. `--num-threads` sets the number of parser threads.
- `--doc` exports saved declarations to `doc.json` and `doc.md`. Check the fields and links your tools use. `--doc-update` can read the project path from `doc.json`. `--visualize` writes Graphviz DOT with new nodes and labels.
- The server no longer accepts `lua.exportDocument` or `lua.reloadFFIMeta`. The V4 extension calls the CLI for export. LSP uses stdio by default. As in V3, `--socket=<port>` connects to the editor over TCP on localhost. If you used a local socket in an early V4 preview, switch to [`--listen-local=<id>`](cli.en.md#lsp-connections).
- Include `VERSION` in the install root when building a package. Check `--version` against the LSP `serverInfo.version`.

V4 no longer reads V3's `LLS_*` environment variables. Pass the options below. `LLS_FORCE_ACCEPT_WORKSPACE` and `--force-accept-workspace` no longer control which workspaces the server accepts. There is no replacement switch.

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

## Preview limits

| Area | Effect and workaround |
| --- | --- |
| Hover | `hover.expandAlias` is accepted but ignored. See [hover settings](configuration.en.md#hover-completion-and-hints) for alias expansion and preview limits |
| Completion | `completion.autoRequire` has no effect yet |
| Exclusions | To skip project files use `workspace.ignoreDir`. Avoid relying on `files.exclude` |
| Other checks | `spell-check`, `name-style-check` and `codestyle-check` do not run yet. `spell.dict` and `nameStyle.config` will not restore them. Keep your previous CI checks if you depend on them |
| Inference | [Callbacks and overrides](type-system.en.md#parameter-inference) can use declared signatures. Ambiguous overloads and missing type arguments may still give `any`. Add explicit types when needed |
| Extension | Refreshing settings can undo a temporary extension selection. Persist it with [`luals addon install`](cli.en.md#manage-declaration-packages) or list the library folder in the project config. The FFI reload command remains in the UI but the server cannot run it |
| Languages | English and Simplified Chinese are available. Japanese, Traditional Chinese, Latin American Spanish and Brazilian Portuguese are pending |
