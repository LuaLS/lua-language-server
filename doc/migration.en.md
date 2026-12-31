# Migrating from LuaLS V3 to V4

[Guide](README.en.md) · [Configuration](configuration.en.md) · [CLI](cli.en.md) · [中文](migration.md)

## What changed in V4

These changes may affect projects upgrading from LuaLS 3.19.4 to the V4 preview.

| Feature | Change in V4 |
| --- | --- |
| Server name | The [executable](#switch-servers) changed from `lua-language-server` to `luals` |
| Lua version | LuaLS defaults to [Lua 5.5](#set-the-lua-version) |
| Library paths | [Relative paths](#check-library-paths) start in the directory containing the configuration file |
| Multiple `.luarc.json` files | [Subdirectories inherit parent settings](#how-subdirectories-inherit-settings) and append new array entries by default |
| [Third-party library detection](#third-party-library-detection) | Enable addons manually for libraries your project uses |
| [Plugins](#migrating-plugins) | V4 skips `plugin.lua`. Annotations and metaprogramming cover some plugin features |
| `type.checkTableShape` | Plain tables match classes by fields by default. Use [`type.strictClassCheck`](#classes-and-plain-tables) for stricter checks |
| `@module`, `runtime.special` | Annotate modules with [`Lua.Module`](#modules-and-navigation) and annotate [custom loaders](#migrating-special-functions) directly |
| Standard library types such as `file*` and `stringlib` | Names now start with `Lua.`, as in [`Lua.File` and `Lua.StringLib`](#standard-library-type-mapping) |
| Diagnostic IDs | Some [names changed](#diagnostic-id-mapping), including `param-type-mismatch` to `type-param-mismatch` |
| `LLS_*` environment variables in startup scripts | Use [command-line options](#environment-variable-mapping) |

[Configuration changes](#configuration-changes) · [Standard library types](#standard-library-type-mapping) · [Diagnostic IDs](#diagnostic-id-mapping) · [Preview limits](#preview-limits)

## Spells

To migrate with an AI assistant, send it this prompt. See the [AI migration guide](migration-ai.en.md) for the steps.

```text
Please migrate this project from LuaLS V3 to V4 using https://github.com/LuaLS/lua-language-server/blob/main/doc/migration-ai.en.md. Back up the configuration first and tell me which diagnostics changed afterwards. Ask me if you have questions.
```

## Startup and workspaces

### Switch servers

If your VS Code extension includes LuaLS, clear `Lua.misc.executablePath` to use the bundled server.

The V4 executable is called `luals`. For standalone installations, update the path in your editor or startup script.

| Platform | V3 | V4 |
| --- | --- | --- |
| Windows | `bin/lua-language-server.exe` | `bin/luals.exe` |
| Linux and macOS | `bin/lua-language-server` | `bin/luals` |

```sh
luals --version  # Show the version this command uses
luals status     # List editor windows that support session queries and their server versions
```

### Set the Lua version

V4 defaults to Lua 5.5. For Lua 5.4, set the version in `.luarc.json` at the project root.

```json
{
  "runtime.version": "Lua 5.4"
}
```

VS Code's `Lua.*` settings apply to the entire window. Put project-specific settings in each project's configuration file. If a server and client in one repository use different Lua versions, set them up as [separate projects](configuration.en.md#virtual-workspaces).

### Check library paths

Relative paths in `workspace.library` start in the directory containing the configuration file. In a configuration at the workspace root, you can write `./libs` for `${workspaceFolder}/libs`.

```json
{
  "workspace.library": ["./libs"]
}
```

See [Library paths](configuration.en.md#library-paths) for details on `${workspaceFolder:name}`, `${env:NAME}`, `$NAME` and `~`. See [addon configuration](configuration.en.md#addons) for `${addons}`.

💡 Use `workspace.shared` for source code developed across projects and `workspace.library` for third-party libraries and declarations. Both provide types and completions. CLI project checks also cover shared source code.

## Configuration changes

The tables use `.luarc.json` names. Add the `Lua.` prefix when searching VS Code settings.

### How subdirectories inherit settings

Subdirectories inherit parent settings by default. Arrays append entries and remove duplicates. If the parent disables `unused-local` and `unused-function`, re-enable `unused-local` in the subdirectory like this.

```jsonc
{
  "diagnostics.disable": ["- unused-local"] // Keep only unused-function
}
```

💡 An empty array `[]` keeps inherited entries. Clear the list with `["- ..."]`. See [Array inheritance](configuration.en.md#array-inheritance) and [Settings precedence](configuration.en.md#settings-precedence).

### Removed settings

| V3 setting | How to migrate |
| --- | --- |
| `runtime.special` | Annotate custom functions. See [Migrating special functions](#migrating-special-functions) |
| `completion.requireFunction` | Write the loader name directly and add [module name completion](types/module.en.md#completing-module-names) to its parameter |
| `completion.maxSuggestCount` | Remove this setting. V4 manages the number of suggestions automatically |

### Legacy settings still recognized

| V3 setting | How to migrate |
| --- | --- |
| `diagnostics.groupSeverity`, `diagnostics.groupFileStatus` | Use `diagnostics.severity` and `diagnostics.neededFileStatus` with [diagnostic names or wildcards](configuration.en.md#diagnostics) |
| `type.inferParamType` | LuaLS [infers parameter types](types/function.en.md#parameter-inference) automatically. Use `@param` to specify them |
| `type.maxUnionVariants`, `type.inferTableSize` | Remove this setting. V4 manages inference limits automatically |
| `type.checkTableShape` | See [Classes and plain tables](#classes-and-plain-tables). Enable `type.strictClassCheck` to check names and inheritance |
| `hover.enumsLimit` | Use `hover.maxTypes` |
| `runtime.plugin`, `runtime.pluginArgs` | See [Migrating plugins](#migrating-plugins) |
| `workspace.checkThirdParty`, `workspace.userThirdParty` | Enable addons with [`luals addon install`](#third-party-library-detection) or configure `workspace.library` directly |
| `addonRepositoryPath` | Set the [addon root](configuration.en.md#addons) in your editor or startup configuration |
| `runtime.meta` | Set the root for generated standard library declarations with `--meta-path`. LuaLS names the subdirectories automatically |
| `docScriptPath` | Process exported files with your own script after `--doc` finishes |

You can keep using `runtime.enableLuaJITExtensions` and `workspace.dofileRoots`. See [LuaJIT syntax extensions](configuration.en.md#luajit-syntax-extensions) and [File search directories](configuration.en.md#file-search-directories).

## Third-party library detection

V3 identified third-party libraries by file names or keywords in code. Depending on `workspace.checkThirdParty` it prompted you or loaded declarations automatically.

In V4, enable addons manually. For example, right-click a Lua file in VS Code, open the declaration package manager, search for `bee` and enable it for your project.

Alternatively, run this command in the project root.

```sh
luals addon install bee  # Enable the bee addon in this project
```

If you used `workspace.userThirdParty` for local addons, point `--from` at an individual package. Here `TeamSDK` contains `config.json` and `library/`.

```sh
luals addon install TeamSDK --from ../TeamSDK
```

💡 After [installing an addon](cli.en.md#manage-declaration-packages), commit the project configuration. Teammates and CI can run `luals addon install` to install missing packages.

If your project referenced V3's bundled `meta/3rd`, replace paths starting with `${3rd}` with the [actual declaration directory](#check-library-paths) or use [`${addons}`](configuration.en.md#addons).

## Migrating plugins

The V4 preview does not run V3's `plugin.lua`. Choose a replacement based on what your plugin does.

| Plugin feature | V4 approach |
| --- | --- |
| Types and completion for third-party APIs | Write declaration files with [`@meta`](types/module.en.md#module-declarations) |
| Custom module loaders | [Annotate the loader](#migrating-special-functions) |
| Compute types from arguments or customize completion, hover, navigation or diagnostics | [Metaprogramming](types/metaprogramming.en.md) |

V4 currently has no equivalent for rewriting source or syntax trees with `OnSetText` or `OnTransformAst`. Please [submit a minimal example](https://github.com/LuaLS/lua-language-server/issues/new) showing what the plugin did and how you want LuaLS to interpret the code.

## Types and declarations

### Classes and plain tables

By default, V4 matches existing plain tables to classes by their fields. Enable [strict checking](types/class.en.md#strict-checking-strictclasscheck) to require instances of a class or its subclasses.

```json
{
  "type.strictClassCheck": true
}
```

If you care only about fields, mark a class with [`shape`](types/class.en.md#matching-by-field-shape) to match it like a plain table.

```lua
---@class (shape) HasId
---@field id integer
```

### Modules and navigation

In V3, `@module` specified which module a variable came from. In V4, use [`Lua.Module`](types/module.en.md#getting-the-return-type-of-a-module) to get the module's return type directly.

```lua
-- V3
---@module 'app.clock'
local clock

-- V4
---@type Lua.Module<'app.clock'>
local clock
```

For modules with separate declarations, check the [module name in `@meta`](types/module.en.md#module-declarations). Named declarations take priority over source files found by path.

### Migrating special functions

If you used `runtime.special` to treat `import` like `require`, you can now [annotate the loader](types/module.en.md#annotating-your-own-loader) directly.

If `import` behaves exactly like `require`, use a [witness type](types/README.en.md#witness-types) to reuse its signature.

```lua
---@type $require
local import
```

You can also use a generic parameter to connect the module name to the return type.

```lua
---@generic T: Lua.ModName
---@param name T
---@return Lua.Module<T>
local function import(name) end

local clock = import('app.clock')  -- Module names appear as you type
```

For other special functions, see the [standard library declarations](../meta/template/basic.lua).

| Behavior | Example declaration |
| --- | --- |
| Narrow an argument after a normal return | `@narrow` on `assert` |
| Write a field using a key passed as an argument | `@writes` on `rawset` |
| Insert a list element | `@writes` on [`table.insert`](../meta/template/table.lua) |
| Read raw fields or provide fallback fields | `rawget`, `setmetatable` and [utility types](../meta/template/tools-lua.lua) |
| Pass arguments to a callback and preserve multiple results | Generic parameter packs and return signatures of `pcall` and `xpcall` |

### Standard library type mapping

V4 prefixes standard library type names with `Lua.`. For example, `file*` in annotations becomes `Lua.File`.

```lua
---@param file Lua.File
local function readHeader(file) end
```

💡 Update only annotations that reference standard library types. Keep runtime globals, module names and your project's own types as they are. Basic types such as `string`, `table` and `integer` keep their names too.

If you used an earlier V4 preview, replace the prefixes below and keep the rest of each name. The old spellings have no compatibility aliases.

| Preview prefix | Current prefix | Example |
| --- | --- | --- |
| `Lua.Ffi` | `Lua.FFI` | `Lua.FFICDecl` |
| `Lua.Jit` | `Lua.JIT` | `Lua.JITTraceInfo` |
| `Lua.Utf8` | `Lua.UTF8` | `Lua.UTF8Results` |
| `Lua.Io` | `Lua.IO` | `Lua.IOLib` |
| `Lua.Os` | `Lua.OS` | `Lua.OSDateParam` |
| `Lua.Gc` | `Lua.GC` | `Lua.GCOptions` |

For upgrades from V3, replace the full names below.

| V3 annotation | V4 annotation |
| --- | --- |
| `_G` | `Lua.Global` |
| `stringlib` | `Lua.StringLib` |
| `tablelib` | `Lua.TableLib` |
| `mathlib` | `Lua.MathLib` |
| `coroutinelib` | `Lua.CoroutineLib` |
| `debuglib` | `Lua.DebugLib` |
| `iolib` | `Lua.IOLib` |
| `oslib` | `Lua.OSLib` |
| `packagelib` | `Lua.PackageLib` |
| `utf8lib` | `Lua.UTF8Lib` |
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
| `osdate` | `Lua.OSDate` |
| `osdateparam` | `Lua.OSDateParam` |
| `localecategory` | `Lua.LocaleCategory` |
| `exitcode` | `Lua.ExitCode` |
| `jitlib` | `Lua.JITLib` |
| `jit.funcinfo.c` | `Lua.JITCFuncInfo` |
| `jit.funcinfo.lua` | `Lua.JITLuaFuncInfo` |
| `jit.snap` | `Lua.JITSnap` |
| `jit.traceinfo` | `Lua.JITTraceInfo` |
| `Proto` | `Lua.JITProto` |
| `Trace` | `Lua.JITTrace` |
| `string.buffer` | `Lua.StringBuffer` |
| `string.buffer.data` | `Lua.StringBufferData` |
| `string.buffer.serialization.opts` | `Lua.StringBufferOptions` |
| `ffilib` | `Lua.FFILib` |
| `ffi.ct*` | `Lua.FFIType` |
| `ffi.ctype*` | `Lua.FFICType` |
| `ffi.cdecl*` | `Lua.FFICDecl` |
| `ffi.cdata*` | `Lua.FFICData` |
| `ffi.cb*` | `Lua.FFICallback` |
| `ffi.namespace*` | `Lua.FFINamespace` |
| `ffi.VLA*` | `Lua.FFIVLA` |
| `ffi.VLS*` | `Lua.FFIVLS` |

V4 also provides utility types such as [`Partial`, `Required`, `Readonly`, `Pick` and `Omit`](../meta/template/tools.lua). If your project declares types with these names, compare the definitions.

## Diagnostics

V4 reports new diagnostic names. For example, `param-type-mismatch` becomes `type-param-mismatch`. If CI filters reports by name, update the filters using the [mapping](#diagnostic-id-mapping).

### Why new diagnostics appear

| Symptom | What to check first |
| --- | --- |
| Missing standard library types | Update old names using the [standard library type mapping](#standard-library-type-mapping) |
| Argument mismatch between classes with identical fields | Check inheritance and generic arguments. Use [`shape`](types/class.en.md#matching-by-field-shape) if only fields matter |
| A field can be read but writing triggers a diagnostic | Check [visibility](types/class.en.md#visibility), [read-only status](types/class.en.md#read-only-fields) and [write type](types/class.en.md#separate-read-and-write-types) |
| A call selects a different overload | Check the literals passed in and the [overload signatures](types/function.en.md#overloads) |
| An API is unavailable in the current version | Check `runtime.version` and [third-party library versions](types/module.en.md#specifying-third-party-library-versions) |

### Update diagnostic settings

Existing names for ordinary diagnostics still work in settings and `@diagnostic`. For new settings, use the names from the report. For example, to check argument types only in open files, use this configuration.

```json
{
  "diagnostics.neededFileStatus": {
    "type-param-mismatch": "Opened"
  }
}
```

- Syntax diagnostics start with `syntax-`. To suppress one, use its full new ID, such as `syntax-expected-end`.
- Remove `redundant-return` from settings and annotations. The separate check for extra return values, `redundant-return-value`, is now `type-redundant-return-value`.
- `code-after-break` merged into `unreachable-code`. Add their V3 counts together when comparing reports.

## Diagnostic ID mapping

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

See [Diagnostic settings](configuration.en.md#diagnostics) for more examples and the [server source](../script/config/compatibility.lua) for the complete mapping.

## CLI and integrations

### Update startup scripts

Replace `lua-language-server` with `luals`. If your startup configuration was a Lua script, save its returned table as JSON or JSONC and add `--config-path settings.json` to the editor's startup arguments. You can generate values that depend on environment variables before startup.

```sh
luals check . --check-out-path report.json     # Save the report
luals --doc=. --doc-out-path=docs-v4           # Export doc.json and doc.md
```

The V3 `--check` syntax still works. Replace `--configpath`, `--checklevel` and `--check_format` with `--config-path`, `--check-level` and `--check-format` respectively. Remove the internal options `--check_worker` and `--thread_id`. Use `--num-threads` for the parser thread count.

💡 Use the [`check` exit code](cli.en.md#check-a-folder-on-disk) in CI. `0` means success, `1` means diagnostics met the severity threshold and `2` means the command failed.

### Environment variable mapping

V4 replaces V3's `LLS_*` variables with startup arguments. Remove `LLS_FORCE_ACCEPT_WORKSPACE` and `--force-accept-workspace`.

| V3 variable | V4 startup argument |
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

### Editor and tool integrations

| V3 usage | V4 usage |
| --- | --- |
| Start the server over stdio | Keep launching `luals` through pipes. Running it in a terminal starts [interactive mode](cli.en.md#interactive-mode) |
| Connect with `--socket=<port>` | Keep the option and have the editor listen locally first. See [LSP connections](cli.en.md#lsp-connections) for alternatives |
| Export documentation with `lua.exportDocument` | Use [`--doc` and `--doc-update`](cli.en.md#documentation-syntax-trees-and-developer-tools) |
| Export a syntax tree with `--visualize` | Output remains Graphviz DOT. Update readers for the new nodes and labels |

## Preview limits

| Feature | Migration advice |
| --- | --- |
| Hover | `hover.expandAlias` is inactive. Expand aliases on demand and adjust [preview limits](configuration.en.md#hover-completion-and-hints) |
| Automatic imports | `completion.autoRequire` is inactive. Write `require` and use [module name completion](types/module.en.md#completing-module-names) |
| File exclusions | Set [scan exclusions](configuration.en.md#workspace) with `workspace.ignoreDir`. Copy relevant paths from `files.exclude` |
| Spelling, naming and style | Keep existing CI steps for `spell-check`, `name-style-check` and `codestyle-check`. V4 currently skips them |
| Reloading FFI declarations | The server does not yet support `lua.reloadFFIMeta` |
| Interface language | English and Simplified Chinese are available |
