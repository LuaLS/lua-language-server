# LuaLS V4 configuration

[Migration guide](README.en.md) · [Type system](type-system.en.md) · [Metaprogramming](metaprogramming.en.md) · [中文](configuration.md) · [Settings reference](#settings-reference)

## First steps

Create `.luarc.json` at the project root opened in your editor. Use `.luarc.jsonc` if you need comments. If both files exist in one folder, `.luarc.json` takes priority. This project uses Lua 5.4, loads an API library and skips warnings about unused locals only in the generated folder.

```json
{
  "runtime.version": "Lua 5.4",
  "workspace.library": ["./vendor/api"],
  "[./generated]": {
    "diagnostics.disable": ["unused-local"]
  }
}
```

In VS Code, use full names such as `Lua.runtime.version`. These settings apply to the whole window. Folder configs can omit `Lua.`. Commit the settings required by the project. Keep personal preferences in the editor.

## Virtual workspaces

A virtual workspace lets the editor open one root and LuaLS analyze several independent projects. Suppose the root contains `server`, `client`, `shared` and `assets`. The first two need separate globals, standard libraries and types. Both use the same shared code.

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

- Set `workspace.folders` only in the outermost root config. Once the list is nonempty, there is no extra project for `assets`. A parent project automatically excludes a nested project listed separately.
- Each project evaluates `shared` using its own Lua version. Use `workspace.library` for dependencies and API declarations.
- Here `server` uses Lua 5.5 and `client` inherits Lua 5.4. A regular subfolder or file rule cannot change the Lua version. `server/.luarc.json` can customize that project's settings.
- List libraries and shared roots in the ordinary settings of the outer root or a project root. Each relative path starts at the directory of the config that supplied it. Inherited items keep their original base.

### Choosing a directory setting

| Setting | Use | Behavior |
| --- | --- | --- |
| `workspace.folders` | Independent projects in one repository | Each project has its own globals, types and runtime settings |
| `workspace.shared` | Source under active development in several projects | Each project analyzes it with its own settings. CLI checks include these files |
| `workspace.library` | Dependencies, SDKs and declaration files | They provide definitions and types. CLI checks exclude them from project source |
| `workspace.dofileRoots` | Scripts loaded by file name | Search in list order, then try the current project root |

An external library inherits the settings of the project that mounted it. It can use folder configs for settings allowed at that level. LuaLS stops at the library root when looking up configs on disk. A library cannot change the project's list of mounts. Opening an ignored file gives it a separate scope. Adjust the ignore rules if other files need its declarations.

**Verify the split** — Define a server-only global. Check that completion in `client` leaves it out. Jump to the same definition in `shared` from each project. If it uses a standard library function, check the Lua version in each project.

### File search directories

Set `workspace.dofileRoots` in the project or workspace root config. Each relative directory starts at the config file that lists it. External directories are loaded as libraries.

```json
{
  "workspace.dofileRoots": ["./scripts", "../sdk"]
}
```

For `config/game.lua`, LuaLS tries `scripts/config/game.lua`, `../sdk/config/game.lua`, then `config/game.lua` in the current project. In a split workspace the last step uses only the caller's project. Completion keeps the first match. Hover and Go to Definition list matches in order.

This setting applies to `dofile`, `loadfile` and [custom file loaders](type-system.en.md#loading-by-file-path). It leaves the Lua process's working directory unchanged. Module lookup for `require` still uses `runtime.path`.

### Library paths

A relative path starts in the directory of the config file that supplies it. If `project` and `sdk` share the same parent, put this in `project/.luarc.json`.

```json
{
  "workspace.library": ["../sdk"]
}
```

The server no longer expands `${workspaceFolder}`, `${workspaceFolder:name}`, `${env:NAME}`, `$NAME` or `~` in library paths. For machine-specific paths, let the launcher or editor pass a resolved absolute path. `${addons}` is a special prefix. See [Addons](#addons) for root lookup. The server no longer guesses the Addon folder from the local VS Code installation.

## Lua version and built-ins

Set the Lua version at the project root. The default is Lua 5.5. You can control built-in declarations for a whole library or one function.

```json
{
  "runtime.version": "Lua 5.4",
  "runtime.builtin": {
    "debug": "disable",
    "os.execute": "disable",
    "os.exit": "deprecated"
  }
}
```

Here the built-ins no longer provide `debug` or `os.execute`. `os.exit` keeps its signature and docs. With deprecation diagnostics enabled, its uses get a warning. The project can still provide declarations with these names. Utility types load separately. These settings affect analysis only. They cannot restrict what the Lua runtime can do.

### LuaJIT syntax extensions

Some LuaJIT forks add syntax. If your runtime supports these extensions, put this in the project’s `.luarc.json`. The switch is off by default. It only takes effect with `LuaJIT`. It changes how LuaLS reads your code.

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

For just a few features, leave the switch off and use `"runtime.nonstandardSymbol": ["??", "number_underscore"]`. This also works with other Lua versions. The switch enables all groups below and keeps your explicit list.

- Safe access and calls use `?.` (including `?.:`), `?.[` and `?.(`.
- `??` falls back only on nil. Use `ternary` for conditional expressions. The logical aliases are `!`, `!=`, `&&` and `||`.
- `~>>` is an arithmetic right shift. Compound assignments include `+=`, `-=`, `*=`, `/=`, `//=`, `%=`, `^=`, `&=`, `|=`, `<<=`, `>>=`, `~>>=`, `..=` and `~=`. In an expression, `~=` still means “not equal”.
- `const`, `continue`, `->` and `number_underscore` enable constant declarations, loop control, short functions and digit separators.

The forms `?[`, `?(` and `?:` need their own entries. The switch does not enable extra comment styles or backtick strings.

### Optional chain short-circuiting

`runtime.optionalChainMode` defaults to `"nil"`. For runtimes such as FiveM that also stop on `false`, use the following settings.

```json
{
  "runtime.nonstandardSymbol": ["?.", "?[", "?:", "?("],
  "runtime.optionalChainMode": "falsy"
}
```

Enable the syntax separately. If you already have a list of extensions, add the symbols you need to that list. When a chain stops, it skips the remaining operations and returns the value that stopped it. Parentheses end the chain. The `??` operator still uses its right operand only when the left operand is `nil`.

**Conflicting syntax**　Enabling conflicting syntax extensions together results in undefined behavior. This also applies when one comes from the LuaJIT switch and the other from `runtime.nonstandardSymbol`. If you need only one, leave the switch off and enable it by name.

### Unpacking table fields by name

Add `"in"` to `runtime.nonstandardSymbol` to enable FiveM-style unpacking. This extension is off by default, including when LuaJIT extensions are enabled. Ordinary `for` loops work without it.

```lua
local name, score in player
name, score in getPlayer()
```

The first line declares two locals and reads the matching fields from `player`. The second updates those variables, calling `getPlayer` once and using only its first return value. The source can be a name, field, call or parenthesized expression. Use parentheses around a table constructor.

Once the source is present, completion on the left suggests fields you have not selected yet. Go to Definition on an unpacked name opens the source field. Later uses of a local lead to the local declaration. To use a different name, write an explicit field assignment. Renaming only the unpacked local would change the key it reads, so the editor declines that rename.

## Initial environment for a file

Some hosts give specific scripts their own environment table. Declare its type in your project or a library visible to those files.

```lua
---@class Sandbox
---@field publish fun(name: string)
```

In the project's `.luarc.json`, select the environment by path. This example matches `manifest.lua` at the root and in subdirectories, with one exception that uses the shared global environment.

```json
{
  "[**/manifest.lua]": { "runtime.environment": "Sandbox" },
  "[tools/manifest.lua]": { "runtime.environment": "" }
}
```

In matching files, LuaLS suggests `publish` and checks its arguments. Bare names resolve to fields of the initial `_ENV` without falling back to shared globals. Local declarations and reassignments of `_ENV` still take effect. The setting only affects analysis. The host supplies the runtime environment.

Patterns are relative to the configuration directory. Within a path segment, `*` matches any number of characters and `?` matches one. Use `**/` for zero or more directories.

## Order of settings

1. Apply ordinary folder settings from parent to child. A new scalar replaces the old one. Maps merge by key. A `null` map value cancels an inherited entry. Lists follow the rules below.
2. Apply matching path rules. **A rule in an outer file wins over a rule in a child file.** Within one file, apply wildcard rules, broad directories, narrow directories and then exact file paths. JSON key order has no effect.
3. For each setting missing from both steps, LuaLS checks the JSON or JSONC file passed to `--config-path`, then the client, then the built-in defaults. The first source that provides the setting supplies its entire value.

Suppose your editor sets both `runtime.path` and `runtime.version`. Your project sets only `"runtime.path": ["script/?.lua"]`. LuaLS searches only `script/?.lua` and still uses the editor's Lua version. The same rule applies to maps. If the project sets `diagnostics.severity`, LuaLS skips the editor's entire severity map.

For example, `[./server]` in the root config can override a regular entry in `server/.luarc.json`. For a single file use `[./server/legacy.lua]`. Only use settings allowed at file level, such as `diagnostics.enable`.

## Lists

Lists inherit only from earlier folder settings and matching path rules. `...` cannot pull in entries from the editor or `--config-path`. Put shared entries in a common parent folder's config.

Suppose the parent folder sets `diagnostics.disable` to `["unused-local", "unused-function"]`.

| Child list | Disabled after merging |
| --- | --- |
| `[]` | `unused-local`, `unused-function` |
| `["unused-label"]` | `unused-local`, `unused-function`, `unused-label` |
| `["- unused-local"]` | `unused-function` |
| `["unused-label", "..."]` | `unused-label`, `unused-local`, `unused-function` |
| `["- ...", "unused-label"]` | `unused-label` only |
| `["- ..."]` | None |

`...` places inherited items at that position. `- ...` drops them. A space after `+` or `-` marks an add or remove operation. `+ ...` adds a literal `...`. Duplicate entries keep their first position.

## Hover, completion and hints

- `hover.enable` turns hover on or off. `hover.viewString` previews decoded escape sequences. `hover.viewStringMax` limits the preview in UTF-8 bytes. `hover.viewNumber` controls number previews.
- `hover.previewFields` shows up to 20 fields by default. Set it to `0` to hide the field preview or `-1` to show all fields.
- `hover.maxTypes` (formerly `hover.enumsLimit`, still accepted) shows up to 10 non-`nil` union members by default. Any `nil` member stays visible. Set it to `-1` to show all members.

Hover shows how many fields or types remain. Clients that support detail levels can expand and collapse the preview in steps. Transparent aliases expand automatically. Ordinary aliases keep their names. Expanding the hover adds the underlying type below the original line. LuaLS still accepts `hover.expandAlias` but ignores it.

`completion.showParams` controls parameter names in suggestion labels. Overloads with the same label and insertion text share one suggestion. If only the event name differs, you can still pick the event when typing the argument. Hiding parameters merges plain suggestions with the same name. `completion.callSnippet` can still offer snippets with different insertion text. `completion.displayContext` adds up to the given number of lines of function source to the documentation. The default is `0` (off). LuaLS skips source previews for meta files. `completion.autoRequire` has no effect yet.

`completion.showWord` defaults to `Fallback`. In code, LuaLS suggests words that match the typed prefix only when no semantic suggestions are available. `Enable` works like `Fallback`. `Disable` turns word suggestions off. `completion.workspaceWord` defaults to `true` and includes other files in the same scope. Set it to `false` to use only the current file.

`language.completeAnnotation` is off by default. Turn it on to repeat the current Lua annotation or doc comment prefix when you press Enter in VS Code. This setting does not affect annotation suggestions.

`codeLens.enable` and `hint.enable` are on by default. You can adjust individual inlay hints.

- `hint.paramName` defaults to `Literal`. It shows parameter names before numbers, strings, booleans, `nil`, and table literals. `All` also labels other arguments, except variables that match the parameter name. `Disable` hides parameter names.
- `hint.arrayIndex` defaults to `Auto`. It shows indices for four or more list items or when the table also has explicit keys. `Enable` includes short lists. `Disable` hides indices. Explicit keys do not count toward the index.
- `hint.semicolon` defaults to `SameLine`. It shows missing semicolons between statements on the same line. `All` includes the ends of lines and blocks. `Disable` hides these hints.

## Diagnostics

`diagnostics.unusedLocalExclude` skips `unused-local` for variable names matching a glob such as `_*`.

```json
{
  "diagnostics.severity": {
    "type-param-mismatch": "Warning"
  },
  "[./vendor]": {
    "diagnostics.disable": ["unused-*"]
  }
}
```

Built-in warnings enabled by default also cover unopened workspace files. To check only open files, set the rule to `Opened` in `diagnostics.neededFileStatus`. Use `None` to turn it off. Changing the severity alone does not change which files are checked.

Use `cats-*` to match LuaCats diagnostics. The V3 group `luadoc` keeps its original membership.

`cats-missing-local-export`, `cats-missing-global` and `cats-incomplete-signature` are off by default. Older projects that set `luadoc` to `Any` in `diagnostics.groupFileStatus` enable all three. To turn off individual checks, set them to `None!` in `diagnostics.neededFileStatus` at the same level. The `!` overrides the old group setting.

Use `diagnostics.severity` and `diagnostics.neededFileStatus` for individual checks. `diagnostics.disable` and suppression comments accept `*`. Suppressions without names leave compile errors visible. To suppress a syntax error, specify its current `syntax-` ID. See the [diagnostic ID map](README.en.md#diagnostic-id-map).

Only syntax problems that prevent Lua from compiling the file are marked as `Error`. Syntax errors in annotations are marked as `Warning`. Their IDs still start with `syntax-`.

Within a single layer, an exact ID takes priority over a pattern. To suppress one check for a single line, put the annotation on the line above it.

```lua
---@diagnostic disable-next-line: unused-local
local placeholder = 1
```

## Named libraries and type visibility

Existing `workspace.library` path arrays still work. To choose types by library, name the directories in the project's `.luarc.json` or `.luarc.jsonc`. In VS Code Settings, both `Lua.workspace.library` and `Lua.workspace.imports` take arrays of strings.

```json
{
  "workspace.library": {
    "Base": "./libs/base",
    "Game": { "path": "./libs/game", "imports": ["Base"] }
  },
  "workspace.imports": ["Game"]
}
```

- The project sees public type names from Game through `workspace.imports`. Game sees public type names from Base through its own `imports` list.
- If a Game function returns a Base object, the project still gets member completion on that object. To use Base type names in annotations, add Base to the project list or [import the types](type-system.en.md#importing-types) in individual files.
- Each list is independent. Omit it or use `["*"]` to keep the existing visibility across roots. Use `[]` to keep only the current root and enabled built-in types. The short path form for Base omits its list.

The project sets each library's direct sources. Libraries can refer to each other. Imports do not propagate through dependencies, and a library's own configuration cannot change the project's dependencies. These settings control type names. The mount settings still determine which files load.

## Addons

Use [`luals addon`](cli.en.md#manage-declaration-packages) to commit the names and options your project uses. This example shares the local installation of `bee` and references a team-maintained TeamSDK package with a `globals` option.

```json
{
  "workspace.addons": ["bee", "TeamSDK"],
  "workspace.addonOptions": {
    "TeamSDK": { "path": "../TeamSDK", "features": { "globals": true } }
  }
}
```

`workspace.addons` lists explicit selections. Direct dependencies load automatically and can have their own options. A `workspace.addonOptions` entry alone does not enable a package. Paths are relative to the config declaring them and point to the package root containing `config.json`. LuaLS leaves user-maintained directories intact during updates and removal.

Explicit project settings take precedence over package settings. An invalid hand-edited option produces a warning and falls back to its own default. Resetting an inherited option in a subproject writes `null` to restore the package default. Existing manual library paths work independently.

If you already have the declarations, add their directory directly. This works with CI and editors that have no Addon manager.

```json
{
  "workspace.library": ["./vendor/love2d/library"],
  "runtime.libraryVersions": { "love": "11.4" }
}
```

When an editor manages the installation, keep the local root on the machine and commit the relative name.

```json
{
  "workspace.library": ["${addons}/love2d/library"]
}
```

LuaLS looks for the `${addons}` root in this order.

1. `initializationOptions.addonsPath` from the client.
2. `Lua.addonRepositoryPath` from the startup config or the client. A project's `.luarc.json` cannot set this root.
3. The `addonManager/addons` directory under `initializationOptions.storagePath` from the client.

If none is set, LuaLS skips the path. Put the placeholder at the start of the path. The rest cannot contain parent directory segments. If the directory was missing on first load, reload the project after installation. Jump to a declaration to check the resolved path.

`runtime.libraryVersions` only controls version checks. It does not install libraries or enable Addons. The server does not scan keywords for packages. Packages enabled through `workspace.addons` supply their analysis settings. If you only mount a directory manually, apply the corresponding settings yourself.

In the preview, a client config refresh may undo a temporary Addon selection. Put the declaration path in the project config to keep it. A V3 `plugin.lua` will not run. See [plugins and libraries](README.en.md#plugins-and-libraries).

## Generate settings and schemas

Run `luals --build-config` in an empty directory. The default output is `tmp/config/`. Use `luarc.schema.json` or `luarc.zh-cn.schema.json` to validate folder settings. See the [tool guide](../tools/README.md) before updating an extension manifest. The schema still accepts some inactive settings. See the [migration guide](README.en.md#settings).

Settings and folder config suggestions only show available options. The schema still accepts `type.checkTableShape`, `runtime.meta`, `runtime.plugin`, `runtime.pluginArgs`, `workspace.checkThirdParty`, `workspace.userThirdParty` and `docScriptPath` as deprecated keys. It also accepts `completion.autoRequire`, `spell.dict` and `nameStyle.config`. These three have no effect in this preview.

## Settings reference

[Runtime](#runtime) · [Workspace](#workspace) · [Diagnostics and type checking](#diagnostics-and-type-checking) · [Completion and signatures](#completion-and-signatures) · [Hover and inlay hints](#hover-and-inlay-hints) · [Member visibility and formatting](#member-visibility-and-formatting) · [Editor and extension](#editor-and-extension) · [Legacy and inactive settings](#legacy-and-inactive-settings)

The tables list all settings in the [directory configuration schema](#generate-settings-and-schemas) using the short keys for `.luarc.json`. VS Code exposes a subset of these settings with the `Lua.` prefix, as in `Lua.hint.paramName`. Check [setting precedence](#order-of-settings) if a project overrides a default. `[]` is an empty array, `{}` an empty object and `""` an empty string. Enum values are case-sensitive.

### Runtime

`runtime.version`, `runtime.builtin` and `runtime.libraryVersions` apply to the workspace. Ordinary subfolders and individual files cannot override them.

| Key | Type or choices | Default | Purpose |
| --- | --- | --- | --- |
| `runtime.builtin` | object | All `default` | Set a library or function to `default`, `enable`, `disable` or `deprecated`. |
| `runtime.enableLuaJITExtensions` | boolean | `false` | Enable extensions when `runtime.version` is `LuaJIT`. You can also enable them individually with `runtime.nonstandardSymbol`. Avoid combining conflicting extensions. |
| `runtime.fileEncoding` | `utf8` / `ansi` / `utf16le` / `utf16be` | `utf8` | Encoding used to read Lua files from disk. |
| `runtime.libraryVersions` | object | `{}` | Versions of libraries used by this workspace. Map each library name to a dotted version string such as `11.4`. Omitted libraries are not checked. |
| `runtime.environment` | string | `""` | Type name of the initial `_ENV`. Leave empty for the shared global environment. |
| `runtime.optionalChainMode` | string | `"nil"` | Stop on `nil` only (`"nil"`) or on both `nil` and `false` (`"falsy"`). |
| `runtime.nonstandardSymbol` | array | `[]` | Enable the listed syntax extensions. Avoid combining conflicting extensions. |
| `runtime.path` | array | `["?.lua", "?/init.lua"]` | Search module paths in order. Each `?` stands for the module path. |
| `runtime.pathStrict` | boolean | `false` | Only search at the paths specified by `runtime.path`. Disable this to also search subdirectories. |
| `runtime.unicodeName` | boolean | `false` | Allow Unicode characters in identifiers. |
| `runtime.version` | `Lua 5.1` / `Lua 5.2` / `Lua 5.3` / `Lua 5.4` / `Lua 5.5` / `LuaJIT` | `Lua 5.5` | Lua version for the project workspace. |

### Workspace

Set `workspace.shared`, `workspace.library` and `workspace.dofileRoots` directly in the outermost root or project root config. Relative paths start at the folder containing that config.

| Key | Type or choices | Default | Purpose |
| --- | --- | --- | --- |
| `workspace.addons` | string array | `[]` | [Declaration packages](#addons) explicitly enabled by this project. |
| `workspace.addonOptions` | object | `{}` | Per-package directory `path` and project options `features`. |
| `workspace.dofileRoots` | array | `[]` | Search these directories for `dofile` and `loadfile` in order, then the project root. |
| `workspace.folders` | array | `[]` | Only in the outermost root config. A nonempty list creates workspaces only for the listed relative directories. |
| `workspace.ignoreDir` | array | `[".vscode"]` | Files and directories to skip when scanning. Uses `.gitignore` patterns. |
| `workspace.ignoreSubmodules` | boolean | `true` | Skip Git submodules when scanning. |
| `workspace.imports` | string array | `["*"]` | [Named libraries](#named-libraries-and-type-visibility) whose public type names the project imports automatically. |
| `workspace.library` | array or object | `[]` | External dependency directories. Relative paths start at the declaring configuration. The object form names libraries and sets their sources. |
| `workspace.maxPreload` | integer | `5000` | Maximum number of files to preload. |
| `workspace.preloadFileSize` | integer | `500` | Maximum size of a file to preload, in KB. |
| `workspace.shared` | array | `[]` | Source directories shared by multiple projects. Each project analyzes them in its own context. |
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
| `diagnostics.unusedLocalExclude` | array | `[]` | Local names to exclude from unused variable checks. |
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
| `completion.callSnippet` | `Disable` / `Both` / `Replace` | `Disable` | Completion forms for function calls. |
| `completion.displayContext` | integer | `0` | Lines of function source in completion details. Set to `0` to hide the preview. |
| `completion.enable` | boolean | `true` | Enable code completion. |
| `completion.keywordSnippet` | `Disable` / `Both` / `Replace` | `Replace` | Completion forms for Lua keywords. |
| `completion.postfix` | string | `@` | Trigger character for postfix completion. |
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
| `hint.paramName` | `All` / `Literal` / `Disable` | `Literal` | Show parameter names at call sites. `Literal` labels only literal arguments. |
| `hint.paramType` | boolean | `true` | Show inferred parameter types. |
| `hint.semicolon` | `All` / `SameLine` / `Disable` | `SameLine` | Show virtual semicolons between statements. |
| `hint.setType` | boolean | `false` | Show inferred types at local variable declarations. |
| `hover.enable` | boolean | `true` | Show information on hover. |
| `hover.maxTypes` | integer | `10` | Maximum union members shown, excluding `nil`. Use `-1` for all. |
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
| `format.defaultConfig` | object | `{}` | Default formatting options. |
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
| `semantic.enable` | boolean | `true` | Enable semantic highlighting. |
| `semantic.keyword` | boolean | `false` | Highlight keywords using semantic tokens. |
| `semantic.variable` | boolean | `true` | Highlight variables by their semantic role. |
| `window.progressBar` | boolean | `true` | Show progress for language server tasks. |
| `window.statusBar` | boolean | `true` | Show the language server in the status bar. |

### Legacy and inactive settings

V4 still reads the diagnostic group settings and `hover.enumsLimit`. The other keys remain in the schema for compatibility. Defaults come from the schema. A dash means there is no declared default. A value of `true` does not enable a feature marked as unavailable.

| Key | Type or choices | Default | Purpose |
| --- | --- | --- | --- |
| `completion.autoRequire` | boolean | `true` | (Not yet restored) Automatic imports are unavailable. Type `require` to complete module paths. |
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
| `workspace.checkThirdParty` | string or boolean | — | (Deprecated) V4 no longer detects third-party libraries automatically. Add library paths to `workspace.library`. |
| `workspace.userThirdParty` | array | `[]` | (Deprecated) V4 no longer scans third-party configuration directories. Add library paths to `workspace.library`. |
