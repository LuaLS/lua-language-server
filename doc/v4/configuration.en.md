# LuaLS V4 configuration

[Migration guide](README.en.md) · [Type system](type-system.en.md) · [Metaprogramming](metaprogramming.en.md) · [中文](configuration.md)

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

**Conflicting syntax**　Enabling conflicting syntax extensions together results in undefined behavior. This also applies when one comes from the LuaJIT switch and the other from `runtime.nonstandardSymbol`. If you need only one, leave the switch off and enable it by name.

## Order of settings

1. Apply ordinary folder settings from parent to child. A new scalar replaces the old one. Maps merge by key. A `null` map value cancels an inherited entry. Lists follow the rules below.
2. Apply matching path rules. **A rule in an outer file wins over a rule in a child file.** Within one file, apply broad directories, narrow directories and then exact file paths. JSON key order has no effect.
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

`codeLens.enable` and `hint.enable` are on by default. Two more settings control inlay hints.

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

`doc-missing-local-export`, `doc-missing-global` and `doc-incomplete-signature` are off by default. Older projects that set `luadoc` to `Any` in `diagnostics.groupFileStatus` enable all three. To turn off individual checks, set them to `None!` in `diagnostics.neededFileStatus` at the same level. The `!` overrides the old group setting.

Use `diagnostics.severity` and `diagnostics.neededFileStatus` for individual checks. `diagnostics.disable` and suppression comments accept `*`. Suppressions without names leave compile errors visible. To suppress a syntax error, specify its current `syntax-` ID. See the [diagnostic ID map](README.en.md#diagnostic-id-map).

Only syntax problems that prevent Lua from compiling the file are marked as `Error`. Syntax errors in annotations are marked as `Warning`. Their IDs still start with `syntax-`.

Within a single layer, an exact ID takes priority over a pattern. To suppress one check for a single line, put the annotation on the line above it.

```lua
---@diagnostic disable-next-line: unused-local
local placeholder = 1
```

## Addons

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

`runtime.libraryVersions` only controls version checks. It does not install libraries or enable Addons. The server does not scan keywords for packages. Apply any extra settings from the Addon in the editor or the project config.

In the preview, a client config refresh may undo a temporary Addon selection. Put the declaration path in the project config to keep it. A V3 `plugin.lua` will not run. See [plugins and libraries](README.en.md#plugins-and-libraries).

## Generate settings and schemas

Run `luals --build-config` in an empty directory. The default output is `tmp/config/`. Use `luarc.schema.json` or `luarc.zh-cn.schema.json` to validate folder settings. See the [tool guide](../../tools/README.md) before updating an extension manifest. The schema still accepts some inactive settings. See the [migration guide](README.en.md#settings).

Settings and folder config suggestions only show available options. The schema still accepts `type.checkTableShape`, `runtime.meta`, `runtime.plugin`, `runtime.pluginArgs`, `workspace.checkThirdParty`, `workspace.userThirdParty` and `docScriptPath` as deprecated keys. It also accepts `completion.autoRequire`, `spell.dict` and `nameStyle.config`. These three have no effect in this preview.
