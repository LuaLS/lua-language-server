# LuaLS V4 configuration guide

[Guide](README.en.md) · [Migration](migration.en.md) · [Settings reference](#settings-reference) · [中文](configuration.md)

## First steps

Create `.luarc.json` in the project root. If your project uses Lua 5.4, this one setting is enough.

```json
{
  "runtime.version": "Lua 5.4"
}
```

To include comments, name the file `.luarc.jsonc`. The examples with comments below use this format.

You can also put a configuration file in a subdirectory. It inherits settings from its parent, so you only need to specify what changes. See [Settings precedence](#settings-precedence).

💡 Commit project settings alongside the code. Keep personal preferences such as inlay hints on your machine.

- In VS Code settings, prefix names with `Lua.`, as in `Lua.hint.paramName`.
- In other editors, add `--config-path <local-config-file>` to the LuaLS startup arguments to supply your own JSON or JSONC file.

| Task | See |
| --- | --- |
| Choose a Lua version and customize the standard library | [Lua version and built-ins](#lua-version-and-built-ins) · [Syntax extensions](#luajit-syntax-extensions) · [Initial environment for a file](#initial-environment-for-a-file) |
| Help LuaLS find your code | [Module lookup](#module-lookup) · [File search directories](#file-search-directories) · [Library paths](#library-paths) |
| Work on multiple projects in one repository | [Virtual workspaces](#virtual-workspaces) |
| Use third-party libraries | [Named libraries and type visibility](#named-libraries-and-type-visibility) · [Addons](#addons) |
| Configure specific directories or files | [Path rules](#path-rules) · [Settings precedence](#settings-precedence) · [Array inheritance](#array-inheritance) |
| Adjust editor feedback | [Diagnostics](#diagnostics) · [Hover, completion and hints](#hover-completion-and-hints) |

## Lua version and built-ins

LuaLS analyzes code as Lua 5.5 by default. Choose the version with `runtime.version` and customize the standard library declarations with `runtime.builtin`.

For example, a game engine exposes only part of the standard library and marks `os.exit` as deprecated.

```jsonc
{
  "runtime.version": "Lua 5.4",
  "runtime.builtin": {
    "debug": "disable",      // Remove all built-in declarations for debug
    "os.execute": "disable", // Remove just the declaration for os.execute
    "os.exit": "deprecated"  // Keep the signature and flag calls as deprecated
  }
}
```

⚠️ These settings affect how LuaLS analyzes code. Your application determines which functions are available at runtime.

### LuaJIT syntax extensions

If your LuaJIT build supports these extensions, you can enable all the syntax below with one setting.

```json
{
  "runtime.version": "LuaJIT",
  "runtime.enableLuaJITExtensions": true
}
```

```lua
const limit = 1_000
local getLimit = obj -> obj?.limit ?? limit
```

| Syntax | Setting values |
| --- | --- |
| Constants, continue statements, short functions and digit separators | `const`, `continue`, `->`, `number_underscore` |
| Line directives in generated code (the hash must be in column one) | `line_directive` |
| Optional chaining | `?.`, `?.:`, `?.[`, `?.(` |
| Nil coalescing and ternary expressions | `??`, `ternary` |
| Logical operators and inequality | `!`, `!=`, `&&`, `\|\|` |
| Arithmetic right shift | `~>>` |
| Compound assignment | `+=`, `-=`, `*=`, `/=`, `//=`, `%=`, `^=`, `&=`, `\|=`, `<<=`, `>>=`, `~>>=`, `..=`, `~=` |

Line directives identify the source of generated code. Diagnostics and navigation still point to the file and line you see in the editor. The built-in formatter currently skips files containing these directives.

```lua
# 123 "input.file"
local value = 1
```

To enable individual extensions, list them in `runtime.nonstandardSymbol`. This setting works with any Lua version.

```json
{
  "runtime.nonstandardSymbol": ["??", "number_underscore"]
}
```

```lua
local limit = config.limit ?? 1_000  -- Use 1000 when config.limit is nil
```

💡 In `runtime.nonstandardSymbol`, `?.` enables field access and `?.:` enables method calls. To use both, list both symbols. The LuaJIT extensions setting enables both automatically.

### Floor division

Lua 5.3 and later support `//` by default. If your LuaJIT build or older Lua runtime also supports floor division, enable `floor_division` explicitly. The `runtime.enableLuaJITExtensions` setting does not enable it.

```json
{
  "runtime.nonstandardSymbol": ["floor_division"]
}
```

```lua
local n = -7 // 2  -- -4
```

The `"//"` setting enables line comments. If both settings are active, line comments take precedence and `n` in the example becomes `-7`.

### When optional chains stop

Enable the desired operators with `runtime.nonstandardSymbol`, then use `runtime.optionalChainMode` to choose when a chain stops.

```jsonc
{
  "runtime.nonstandardSymbol": ["?.", "?[", "?:", "?("],
  "runtime.optionalChainMode": "falsy" // Stop on nil or false
}
```

```lua
local player = false
local name = player?.name  --> false
```

💡 The default mode, `nil`, stops only on `nil`. Both modes preserve the value that stopped the chain. `??` uses the right operand only when the left operand is `nil`.

### Unpacking tables by field name

Add `"in"` to `runtime.nonstandardSymbol` to read fields that match the variable names.

```lua
local name, score in player  -- Equivalent to local name, score = player.name, player.score
name, score in getPlayer()   -- Call getPlayer once and update both variables from its result
```

💡 Enter the table on the right first. As you type variable names on the left, LuaLS suggests the remaining fields.

## Initial environment for a file

If your program gives some scripts their own environment table, use `runtime.environment` to tell LuaLS where those scripts get their globals.

For example, every `manifest.lua` can call `publish` directly. First declare the environment type in your project.

```lua
---@class Sandbox
---@field publish fun(name: string)
```

Then use a [path rule](#path-rules) to select the files that use it.

```jsonc
{
  "[**/manifest.lua]": { "runtime.environment": "Sandbox" },
  "[tools/manifest.lua]": { "runtime.environment": "" } // This file uses the project's global environment
}
```

```lua
-- game/manifest.lua
publish('game')  -- Type pub to see publish
```

⚠️ Your program supplies the environment table at runtime.

## Module lookup

LuaLS resolves modules loaded by `require` in the order listed in `runtime.path`. The defaults are `?.lua` and `?/init.lua`, where `?` stands for the module path.

For example, a project keeps all modules in `src`.

```json
{
  "runtime.path": ["src/?.lua", "src/?/init.lua"],
  "runtime.pathStrict": true
}
```

```lua
require('game.player')  -- Try src/game/player.lua first, then src/game/player/init.lua
```

💡 With `runtime.pathStrict` off by default, LuaLS also searches subdirectories. Enable it to search only the configured paths.

### File search directories

Use `workspace.dofileRoots` to specify search directories for `dofile`, `loadfile` and [custom loaders](types/module.en.md#loading-by-file-path).

```json
{
  "workspace.dofileRoots": ["./scripts", "../sdk"]
}
```

```lua
dofile('config/game.lua')
-- 1. scripts/config/game.lua
-- 2. ../sdk/config/game.lua
-- 3. config/game.lua (current project root)
```

Completion shows only the first match for each file name. Hover and navigation list all matches in search order. LuaLS loads search directories outside the project as libraries.

### Library paths

Add a directory containing third-party libraries or declaration files to `workspace.library` to get their types and completions.

For example, if `project` and `sdk` are siblings, put this in `project/.luarc.json`.

```json
{
  "workspace.library": ["../sdk"]
}
```

💡 Relative paths start in the directory containing the configuration file. Subprojects that inherit the setting still refer to the same `sdk` directory.

If team members install the SDK in different locations, each person can set an environment variable locally and share the same project configuration.

```json
{
  "workspace.library": ["${env:GAME_SDK}/lua", "${workspaceFolder}/shared"]
}
```

Both path arrays and the `path` of a named library accept these forms.

| Syntax | Resolves to |
| --- | --- |
| `${env:GAME_SDK}/lua` | The `GAME_SDK` environment variable of the language server process |
| `$GAME_SDK/lua` | Shorthand for an environment variable at the start of a path |
| `~/sdk` | The `sdk` directory in the current user's home directory |
| `${workspaceFolder}/shared` | The `shared` directory in the workspace root opened in the editor |
| `${workspaceFolder:Team SDK}/lua` | The `lua` directory in the workspace folder named `Team SDK`. Multi-root workspaces support custom folder names from the editor |

Suppose you open `game` and use `workspace.folders` to define `client` and `server`. In `client/.luarc.json`, `./lib` refers to `game/client/lib` and `${workspaceFolder}/lib` refers to `game/lib`.

If a variable is missing or empty, or a workspace name matches zero or multiple folders, LuaLS skips that entry, logs a warning and loads the remaining libraries.

## Virtual workspaces

Use `workspace.folders` to split one workspace into independent projects, each with its own globals, types and Lua version.

For example, the server uses Lua 5.5 and the client uses Lua 5.4. Both use code in `shared`.

```text
game/
├── .luarc.json
├── server/
├── client/
└── shared/
```

Put this in the outermost configuration file, `game/.luarc.json`.

```json
{
  "workspace.folders": ["./server", "./client"],
  "workspace.shared": ["./shared"],
  "runtime.version": "Lua 5.4",
  "[./server]": {
    "runtime.version": "Lua 5.5"
  }
}
```

Globals defined in `server` are available only on the server. Both projects get completions for functions in `shared`. LuaLS analyzes the shared code separately for Lua 5.5 and Lua 5.4.

### Choosing a directory setting

| Setting | Contents | How LuaLS handles it |
| --- | --- | --- |
| `workspace.folders` | Independent projects | Creates projects only for listed directories and analyzes nested projects separately |
| `workspace.shared` | Shared source code | Analyzes it with each project and includes it in CLI checks |
| `workspace.library` | SDKs, third-party libraries and declarations | Provides types and definitions. CLI checks treat it as an external library |
| `workspace.dofileRoots` | Scripts loaded by file path | Searches in order, with the current project root last |

💡 Set `workspace.folders` in the outermost configuration file. Set the other three there for all projects or in an individual project's root configuration.

## Named libraries and type visibility

Name your libraries to choose which public types the project imports automatically with `workspace.imports`. Use [`@import`](types/module.en.md#importing-from-a-named-library) for individual files.

For example, the project uses `Game`, which in turn uses `Base`.

```jsonc
{
  "workspace.library": {
    "Base": "./libs/base",
    "Game": {
      "path": "./libs/game",
      "imports": ["Base"] // Game can use type names from Base in annotations
    }
  },
  "workspace.imports": ["Game"] // The project can use type names from Game in annotations
}
```

When a `Game` function returns an object from `Base`, you still get suggestions for its fields and methods. To use `Base` type names directly in project annotations, add `Base` to `workspace.imports` too.

| Imports | Names available directly |
| --- | --- |
| Omitted or `["*"]` | Local and built-in types plus public types from all visible libraries |
| `["Game"]` | Local and built-in types plus public types from `Game` |
| `[]` | Local and built-in types |

💡 Add `"ignoreDir": ["/test"]` next to a library's `path` to ignore only `test` at the library root. Use `"test"` to ignore directories with that name at any depth in the library.

Ignore patterns match file names directly. Write spaces and non-ASCII characters as they appear on disk. To ignore a directory named `[example]`, escape the brackets with `"workspace.ignoreDir": ["\\[example\\]/"]` in JSON or `\[example\]/` in `.gitignore`.

## Addons

An addon bundles declarations with analysis settings. Install one with [`luals addon`](cli.en.md#manage-declaration-packages) and add its name to `workspace.addons` to enable it.

```json
{
  "workspace.addons": ["bee"]
}
```

### Specifying addon locations and options

For example, a team keeps `TeamSDK` next to its project and wants to enable the package's `globals` option.

```jsonc
{
  "workspace.addons": ["TeamSDK"],
  "workspace.addonOptions": {
    "TeamSDK": {
      "path": "../TeamSDK", // Directory containing config.json
      "features": { "globals": true }
    }
  }
}
```

LuaLS automatically loads direct dependencies. Project settings take precedence over addon settings.

### Using declaration files directly

If you already have declarations, configure the library path directly. Set `runtime.libraryVersions` so LuaLS can check API availability for the versions you use.

```json
{
  "workspace.library": ["./vendor/love2d/library"],
  "runtime.libraryVersions": { "love": "11.4" }
}
```

If your editor manages addons, use `${addons}` in place of the local installation directory.

```json
{
  "workspace.library": ["${addons}/love2d/library"]
}
```

LuaLS uses the first available directory for `${addons}` in this order.

1. `initializationOptions.addonsPath` from the client.
2. `Lua.addonRepositoryPath` from the startup configuration or client settings.
3. `addonManager/addons` under the client's `initializationOptions.storagePath`.

## Path rules

Put a directory or file name in square brackets to apply settings to that path only. Paths are relative to the configuration file.

For example, disable unused local variable checks just in `generated`, where generated code contains many unused locals.

```json
{
  "[./generated]": {
    "diagnostics.disable": ["unused-local"]
  }
}
```

| Path rule | Matches |
| --- | --- |
| `[./generated]` | The `generated` directory and its subdirectories |
| `[./generated/data.lua]` | This file only |
| `[*.lua]` | Lua files in the current directory |
| `[test?.lua]` | Files such as `test1.lua` and `testA.lua` in the current directory |
| `[**/manifest.lua]` | `manifest.lua` in the current directory or any subdirectory |

💡 `runtime.version` applies to a whole project. To use different Lua versions in two directories, make them [separate projects](#virtual-workspaces).

## Settings precedence

Suppose `.luarc.json` in the project root enables diagnostics and `generated/.luarc.json` disables them. Files in `generated` use the latter setting. If the root also defines a path rule for `[./generated]`, that rule takes precedence.

| Priority (highest first) | Source |
| --- | --- |
| 1 | Matching path rules, outer configuration files first |
| 2 | Directory settings, closest configuration file first |
| 3 | JSON or JSONC file passed with `--config-path` |
| 4 | Editor settings |
| 5 | LuaLS defaults |

Within a file, exact file names take priority over directories, subdirectories over parents and wildcard rules come last. If both configuration files exist in one directory, LuaLS prefers `.luarc.json`.

Across directories, objects merge by key. Use `null` to remove an inherited key. See the next section for arrays.

💡 Startup and editor settings supply defaults for whole settings. For example, a project can supply its own `runtime.path` list and still use the editor's `runtime.version` if it leaves that setting out.

## Array inheritance

By default, a subdirectory appends entries to its parent's array. Suppose the parent disables two diagnostics.

```json
{
  "diagnostics.disable": ["unused-local", "unused-function"]
}
```

| `diagnostics.disable` in the subdirectory | Diagnostics disabled |
| --- | --- |
| `[]` | `unused-local`, `unused-function` |
| `["unused-label"]` | `unused-local`, `unused-function`, `unused-label` |
| `["- unused-local"]` | `unused-function` |
| `["unused-label", "..."]` | `unused-label`, `unused-local`, `unused-function` |
| `["- ...", "unused-label"]` | Only `unused-label` |
| `["- ..."]` | Empty list |

Use `...` to position inherited entries and `- ...` to clear them. To remove a single entry, include a space after `-`. For duplicates, the first occurrence wins.

## Diagnostics

### Severity and scope

Set the severity with `diagnostics.severity` and choose which files to check with `diagnostics.neededFileStatus`.

```jsonc
{
  "diagnostics.severity": {
    "type-param-mismatch": "Warning" // Warn on argument type mismatches
  },
  "diagnostics.neededFileStatus": {
    "unused-local": "Opened" // Check for unused locals only in open files
  }
}
```

Choose `Any` for all files, `Opened` for open files or `None` to disable the check.

### Checking function documentation

To require parameter and return annotations only for public APIs, enable this check in `.luarc.json`.

```json
{
  "diagnostics.neededFileStatus": {
    "cats-missing-public-signature": "Any"
  }
}
```

| Diagnostic | Scope |
| --- | --- |
| `cats-missing-public-signature` | Global functions, methods on global tables, and functions exposed directly or as immediate fields of a module’s first return value |
| `cats-missing-internal-signature` | Unexported local functions, named functions on internal tables, and members marked `@private`, `@protected` or `@package` |

Both checks are off by default. You can enable them independently. Even if a function has a description, these checks flag missing `@param` and `@return` annotations. You can omit parameter annotations for `self` and `_`. A short description is enough for a function with no other parameters and no return values. These checks skip anonymous callbacks passed directly to other functions.

Use `cats-incomplete-signature` to check only signatures that already have parameter or return annotations. Use `cats-missing-local-export` to check that exported functions have some documentation. Each missing item is reported once.

### Suppressing specific diagnostics

```jsonc
{
  "diagnostics.unusedLocalExclude": ["_*"], // Ignore unused locals and local functions starting with an underscore
  "[./vendor]": {
    "diagnostics.disable": ["unused-*"] // Disable all unused- checks in vendor
  }
}
```

💡 Use `*` to match multiple diagnostics. For example, `cats-*` matches LuaCats annotation diagnostics. At the same level an exact name takes precedence over a wildcard. See [Diagnostic ID mapping](migration.en.md#diagnostic-id-mapping) for older names.

### Controlling diagnostics with annotations

Use `@diagnostic` to turn off a check in your code. For example, ignore unused locals on the next line only.

```lua
---@diagnostic disable-next-line: unused-local
local placeholder = 1
```

You can also put the annotation at the end of a line or use `disable` and `enable` around a block.

```lua
local a = 1 ---@diagnostic disable-line: unused-local

---@diagnostic disable: unused-local
local b = 2
local c = 3
---@diagnostic enable: unused-local
```

Both `disable` and `enable` take effect on the next line. Separate multiple diagnostic IDs with commas.

## Hover, completion and hints

### How much to show on hover

To preview more table fields and expand every member of a union, use these settings.

```jsonc
{
  "hover.previewFields": 30, // Show up to 30 fields
  "hover.maxTypes": -1       // Show all types
}
```

The defaults are 20 fields and 10 union members. `nil` always appears and does not count towards the limit. Set either limit to `-1` to show everything.

### Completion list

```jsonc
{
  "completion.showParams": false,  // Omit arguments after function names
  "completion.displayContext": 3, // Show three lines of source in completion details
  "completion.workspaceWord": false // Suggest words from the current file only
}
```

💡 LuaLS offers word completions by default when it has no suitable suggestions. To turn them off, set `completion.showWord` to `Disable`.

### Import modules

Use the quick fix on an undefined global to import a module by its file name or the name of the class it returns. If several modules match, choose the path you want.

To import directly from completion, enable `completion.autoRequire`. Only suggestions marked with a module path add an import. For example, a project using `import` can set

```json
{
  "completion.autoRequire": true,
  "completion.requireFunction": "import"
}
```

If `src/myclass.lua` returns a local table annotated as `MyClass`, accepting the `MyClass` suggestion for `src.myclass` inserts

```lua
local MyClass = import("src.myclass")
```

LuaLS follows the quotes and parentheses of existing imports. The loader setting controls the inserted code. To infer the return type of a custom loader, [annotate its signature](types/module.en.md#completing-module-names).

### Inlay hints

Use `hint.enable` for all inlay hints or adjust individual hints.

| Hint | Default | Other options |
| --- | --- | --- |
| `hint.maxTypeLength` | `-1` shows the full type | For example, `32` limits the whole type hint to 32 Unicode characters, ending with an ellipsis if truncated. Hover for the full type. Values from 0 to 2 hide type hints. |
| `hint.paramName` | `Literal` shows parameter names before literals | `All` includes variables and expressions, skipping variables named after the parameter |
| `hint.arrayIndex` | `Auto` shows indices for at least four implicit elements or a mix of implicit and explicit keys | `Enable` also shows indices for short arrays |
| `hint.semicolon` | `SameLine` suggests semicolons between statements on one line | `All` also suggests them at line and block ends |

Set any of these to `Disable` to turn it off individually. See [Hover and inlay hints](#hover-and-inlay-hints) for more options.

💡 In VS Code, enable `Lua.language.completeAnnotation` to insert the comment prefix automatically when you start a new line in an annotation or documentation comment.

## Generate settings and schemas

Run this command in an empty directory to write settings and schemas to `tmp/config/`.

```sh
luals --build-config
```

Validate directory settings with `luarc.schema.json` or the Simplified Chinese version, `luarc.zh-cn.schema.json`. See the [tool guide](../tools/README.md) for updating the extension manifest and [Configuration changes](migration.en.md#configuration-changes) for migrating older settings.

## Settings reference

[Runtime](#runtime) · [Workspace](#workspace) · [Diagnostics and type checking](#diagnostics-and-type-checking) · [Completion and signatures](#completion-and-signatures) · [Hover and inlay hints](#hover-and-inlay-hints) · [Member visibility and formatting](#member-visibility-and-formatting) · [Editor and extension](#editor-and-extension) · [Legacy and inactive settings](#legacy-and-inactive-settings)

The tables list all settings in the [directory configuration schema](#generate-settings-and-schemas) using the short keys for `.luarc.json`. VS Code exposes a subset of these settings with the `Lua.` prefix, as in `Lua.hint.paramName`. Check [setting precedence](#settings-precedence) if a project overrides a default. `[]` is an empty array, `{}` an empty object and `""` an empty string. Enum values are case-sensitive.

💡 Settings marked **Root only** apply at the workspace root or at the root of a [subproject listed in `workspace.folders`](#virtual-workspaces). Ordinary subdirectories inherit them.

### Runtime

`runtime.version`, `runtime.builtin` and `runtime.libraryVersions` apply to the workspace. Ordinary subfolders and individual files cannot override them.

| Key | Type or choices | Default | Purpose |
| --- | --- | --- | --- |
| `runtime.builtin` | object | All `default` | **Root only** Set a library or function to `default`, `enable`, `disable` or `deprecated`. |
| `runtime.enableLuaJITExtensions` | boolean | `false` | Enable extensions when `runtime.version` is `LuaJIT`. You can also enable them individually with `runtime.nonstandardSymbol`. Avoid combining conflicting extensions. |
| `runtime.fileEncoding` | `utf8` / `ansi` / `utf16le` / `utf16be` | `utf8` | Encoding used to read Lua files from disk. |
| `runtime.libraryVersions` | object | `{}` | **Root only** Versions of libraries used by this workspace. Map each library name to a dotted version string such as `11.4`. Omitted libraries are not checked. |
| `runtime.environment` | string | `""` | Type name of the initial `_ENV`. Leave empty for the shared global environment. |
| `runtime.optionalChainMode` | string | `"nil"` | Stop on `nil` only (`"nil"`) or on both `nil` and `false` (`"falsy"`). |
| `runtime.nonstandardSymbol` | array | `[]` | Enable the listed syntax extensions. Avoid combining conflicting extensions. |
| `runtime.path` | array | `["?.lua", "?/init.lua"]` | Search module paths in order. Each `?` stands for the module path. |
| `runtime.pathStrict` | boolean | `false` | Only search at the paths specified by `runtime.path`. Disable this to also search subdirectories. |
| `runtime.unicodeName` | boolean | `false` | Allow Unicode characters in identifiers. |
| `runtime.version` | `Lua 5.1` / `Lua 5.2` / `Lua 5.3` / `Lua 5.4` / `Lua 5.5` / `LuaJIT` | `Lua 5.5` | **Root only** Lua version for the project workspace. |

### Workspace

Put **Root only** settings directly in the configuration file, outside path rules. Relative paths start in the directory containing that file.

| Key | Type or choices | Default | Purpose |
| --- | --- | --- | --- |
| `workspace.addons` | string array | `[]` | **Root only** [Declaration packages](#addons) explicitly enabled by this project. |
| `workspace.addonOptions` | object | `{}` | **Root only** Per-package directory `path` and project options `features`. |
| `workspace.dofileRoots` | array | `[]` | **Root only** Search these directories for `dofile` and `loadfile` in order, then the project root. |
| `workspace.folders` | array | `[]` | **Workspace root only** A nonempty list creates workspaces only for the listed relative directories. |
| `workspace.ignoreDir` | array | `[".vscode", "CVS"]` | Files and directories to skip when scanning. Uses `.gitignore` patterns. The scanner always skips `.git`, `.svn`, `.hg` and `.DS_Store`. |
| `workspace.ignoreSubmodules` | boolean | `true` | Skip Git submodules when scanning. |
| `workspace.imports` | string array | `["*"]` | **Root only** [Named libraries](#named-libraries-and-type-visibility) whose public type names the project imports automatically. |
| `workspace.library` | array or object | `[]` | **Root only** External dependency directories. Relative paths start at the declaring configuration. The object form names libraries and sets their sources. |
| `workspace.maxPreload` | integer | `5000` | Maximum number of files to preload. |
| `workspace.preloadFileSize` | integer | `500` | Maximum size of a file to preload, in KB. |
| `workspace.shared` | array | `[]` | **Root only** Source directories shared by multiple projects. Each project analyzes them in its own context. |
| `workspace.useGitIgnore` | boolean | `true` | Respect `.gitignore` when scanning the workspace. |

### Diagnostics and type checking

| Key | Type or choices | Default | Purpose |
| --- | --- | --- | --- |
| `diagnostics.disable` | array | `[]` | Diagnostic codes to disable. |
| `diagnostics.enable` | boolean | `true` | Enable diagnostics. |
| `diagnostics.enableScheme` | array | `["file"]` | URI schemes eligible for diagnostics. |
| `diagnostics.globals` | array | `[]` | Names of global variables defined by the runtime. |
| `diagnostics.globalsRegex` | array | `[]` | Lua patterns that match names of defined global variables. |
| `diagnostics.ignoredFiles` | `Enable` / `Opened` / `Disable` | `Opened` | When to check ignored files. |
| `diagnostics.libraryFiles` | `Enable` / `Opened` / `Disable` | `Opened` | When to check library files. |
| `diagnostics.neededFileStatus` | object | `{}` | Set `Any`, `Opened` or `None` per diagnostic ID or glob. |
| `diagnostics.severity` | object | `{}` | Set `Error`, `Warning`, `Information` or `Hint` per diagnostic ID or glob. |
| `diagnostics.unusedLocalExclude` | array | `[]` | Names to exclude from unused local variable and function checks. |
| `diagnostics.workspaceDelay` | integer | `3000` | Delay in milliseconds before workspace diagnostics. A negative value disables automatic workspace diagnostics. |
| `diagnostics.workspaceEvent` | `OnChange` / `OnSave` / `None` | `OnSave` | When to start workspace diagnostics. |
| `diagnostics.workspaceRate` | integer | `100` | Adjust the wait between files as a percentage of full diagnostic speed. |
| `type.castNumberToInteger` | boolean | `true` | Allow a number to be assigned to an integer. |
| `type.strictClassCheck` | boolean | `false` | Require the target class or a subclass, with exceptions for construction and factory returns. |
| `type.weakNilCheck` | boolean | `false` | Relax checks for possibly nil values. |
| `type.weakUnionCheck` | boolean | `false` | Relax compatibility checks for union types. |

### Completion and signatures

For both snippet settings, `Disable` offers plain text, `Both` offers plain text and a snippet, and `Replace` offers only the snippet.

| Key | Type or choices | Default | Purpose |
| --- | --- | --- | --- |
| `completion.autoRequire` | boolean | `false` | Offer module imports in completion. Accepting a marked item inserts a local import. |
| `completion.callSnippet` | `Disable` / `Both` / `Replace` | `Disable` | Completion forms for function calls. |
| `completion.displayContext` | integer | `0` | Lines of function source in completion details. Set to `0` to hide the preview. |
| `completion.enable` | boolean | `true` | Enable code completion. |
| `completion.keywordSnippet` | `Disable` / `Both` / `Replace` | `Replace` | Completion forms for Lua keywords. |
| `completion.postfix` | string | `@` | Trigger character for postfix completion. |
| `completion.requireFunction` | string | `require` | Function used to import modules in quick fixes and completion. |
| `completion.requireSeparator` | string | `.` | Separator between path segments in module names. |
| `completion.showParams` | boolean | `true` | Show parameter names in function completions. |
| `completion.showWord` | `Enable` / `Fallback` / `Disable` | `Fallback` | Suggest words when there are no semantic candidates. `Enable` currently works like `Fallback`. |
| `completion.workspaceWord` | boolean | `true` | Include words from other workspace files in suggestions. |
| `signatureHelp.enable` | boolean | `true` | Show function signatures while entering arguments. |

### Hover and inlay hints

| Key | Type or choices | Default | Purpose |
| --- | --- | --- | --- |
| `hint.arrayIndex` | `Enable` / `Auto` / `Disable` | `Auto` | Show implicit array indices in table constructors. |
| `hint.await` | boolean | `true` | Mark calls to asynchronous functions. |
| `hint.awaitPropagate` | boolean | `false` | Propagate asynchronous call hints to callers. |
| `hint.enable` | boolean | `true` | Show inlay hints. |
| `hint.maxTypeLength` | integer | `-1` | Limit the length of local variable and parameter type hints, including the colon and space. |
| `hint.paramName` | `All` / `Literal` / `Disable` | `Literal` | Show parameter names at call sites. `Literal` labels only literal arguments. |
| `hint.paramType` | boolean | `true` | Show inferred parameter types. |
| `hint.semicolon` | `All` / `SameLine` / `Disable` | `SameLine` | Show virtual semicolons between statements. |
| `hint.setType` | boolean | `false` | Show inferred types at local variable declarations. |
| `hover.enable` | boolean | `true` | Show information on hover. |
| `hover.maxTypes` | integer | `10` | Initial limit for each union or list of literal choices, excluding `nil`. Expand the hover to see more. Use `-1` to show all or `0` to hide choice lists. |
| `hover.previewFields` | integer | `20` | Maximum number of fields to preview on hover. Set to `0` to disable previews or `-1` to show all fields. |
| `hover.viewNumber` | boolean | `true` | Show the decimal equivalent of numbers written in hexadecimal, scientific notation, or similar formats on hover. |
| `hover.viewString` | boolean | `true` | Preview strings with escape sequences decoded on hover. |
| `hover.viewStringMax` | integer | `1000` | Maximum length of a string preview in UTF-8 bytes. |

### Member visibility and formatting

| Key | Type or choices | Default | Purpose |
| --- | --- | --- | --- |
| `doc.packageName` | array | `[]` | Field name patterns for members visible within a file. |
| `doc.privateName` | array | `[]` | Field name patterns for private members. |
| `doc.protectedName` | array | `[]` | Field name patterns for protected members. |
| `doc.regengine` | `glob` / `lua` | `glob` | Pattern syntax for matching field names. |
| `format.defaultConfig` | object | `{}` | Default formatting options. Document, range and on-type formatting use the indentation style and width sent by the editor when available. |
| `format.enable` | boolean | `true` | Enable code formatting. |
| `typeFormat.config` | object | See below | Control insertion of `end` and table separators and formatting of the current line. See below. |

`typeFormat.config` sets `auto_complete_end`, `auto_complete_table_sep` and `format_line` to the string `"true"` by default.

### Editor and extension

| Key | Type or choices | Default | Purpose |
| --- | --- | --- | --- |
| `addonManager.enable` | boolean | `true` | Enable the addon manager. |
| `addonManager.repositoryBranch` | string | `""` | Git branch used by the addon manager. |
| `addonManager.repositoryPath` | string | `""` | Repository used by the addon manager. |
| `addonRepositoryPath` | string | `""` | Path to the addon repository. |
| `codeLens.enable` | boolean | `true` | Enable CodeLens. |
| `codeLens.metaprogram` | boolean | `true` | Show metaprogram execution counts, CPU time and wall time in CodeLens. |
| `language.completeAnnotation` | boolean | `false` | Continue the current Lua annotation or documentation comment prefix when you press Enter. |
| `language.fixIndent` | boolean | `true` | Adjust indentation while typing. |
| `misc.executablePath` | string | `""` | Path to the language server executable. |
| `misc.parameters` | array | `[]` | Command-line arguments passed to the language server by the client. |
| `semantic.annotation` | boolean | `true` | Highlight annotations. |
| `semantic.enable` | boolean | `true` | Enable semantic highlighting. 💡 If highlighting is missing in VS Code, try setting `editor.semanticHighlighting.enabled` to `true`. |
| `semantic.keyword` | boolean | `false` | Highlight keywords using semantic tokens. |
| `semantic.variable` | boolean | `true` | Highlight variables by their semantic role. |
| `window.progressBar` | boolean | `true` | Show progress for language server tasks. |
| `window.statusBar` | boolean | `true` | Show the language server in the status bar. |

### Legacy and inactive settings

V4 still reads the diagnostic group settings and `hover.enumsLimit`. The other keys remain in the schema for compatibility. Defaults come from the schema. A dash means there is no declared default. A value of `true` does not enable a feature marked as unavailable.

| Key | Type or choices | Default | Purpose |
| --- | --- | --- | --- |
| `diagnostics.groupFileStatus` | object | `{}` | Group scopes still work. Prefer `diagnostics.neededFileStatus` for new projects. |
| `diagnostics.groupSeverity` | object | `{}` | Group severities still work. Prefer `diagnostics.severity` for new projects. |
| `docScriptPath` | string | `""` | (Deprecated) V4 no longer runs documentation scripts. Use `--doc` to export `doc.json` for post-processing. |
| `hover.enumsLimit` | integer | `10` | (Deprecated) Still accepted as an alias for `hover.maxTypes`. Use `hover.maxTypes` in new configurations. |
| `hover.expandAlias` | boolean | `true` | (Deprecated) Expand aliases on demand in hovers. This switch has no effect. |
| `nameStyle.config` | object | `{}` | (Not yet restored) Naming checks are unavailable. LuaLS ignores these rules. |
| `runtime.meta` | string | `${version} ${language} ${encoding}` | (Deprecated) V4 names the generated library folders automatically. Set the root directory with `--meta-path`. |
| `runtime.plugin` | string or array | — | (Deprecated) V4 no longer loads plugins. |
| `runtime.pluginArgs` | array or object | — | (Deprecated) V4 ignores plugin arguments because it no longer loads plugins. |
| `spell.dict` | array | `[]` | (Not yet restored) Spell checking is unavailable. LuaLS ignores this word list. |
| `type.checkTableShape` | boolean | `false` | (Deprecated) Use a record or a class marked `shape` to match fields. |
| `type.inferParamType` | boolean | `false` | (Deprecated) V4 infers parameter types automatically. This switch has no effect. |
| `type.inferTableSize` | integer | `10` | (Deprecated) V4 manages the table inference budget automatically and ignores this setting. |
| `type.maxUnionVariants` | integer | `0` | (Deprecated) V4 manages the union inference budget automatically and ignores this setting. |
| `workspace.checkThirdParty` | string or boolean | — | (Deprecated) Use [`luals addon install <name> --from <directory>`](cli.en.md#manage-declaration-packages) for local addons. For declarations alone, add the directory to `workspace.library`. |
| `workspace.userThirdParty` | array | `[]` | (Deprecated) Use [`luals addon install <name> --from <directory>`](cli.en.md#manage-declaration-packages) for local addons. Point to the package root containing `config.json` and `library/`. |
