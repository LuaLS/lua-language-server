# LuaLS V4 · 6. Modules and loaders

[Guide](../README.en.md) · [Type system](README.en.md) · [中文](module.md)

## Annotation reference

| Annotation | Purpose |
| --- | --- |
| [`@import`](#importing-types) | Use types from another module or library in this file's annotations |
| [`@meta`](#module-declarations) | Mark a declaration file and specify its module name |
| [`@version`](#specifying-third-party-library-versions) | Specify which versions provide an API |
| [`@see`](#referencing-types-and-members) | Reference a type or member |
| [`@deprecated`](#marking-an-api-as-deprecated) | Mark an API as deprecated |

| Type for loaders | Purpose |
| --- | --- |
| [`Lua.ModName`](#completing-module-names) | Complete module names |
| [`Lua.RequireName`](#checking-for-consistent-module-names) | Complete module names and check for different names referring to the same module |
| [`Lua.Module<T>`](#getting-the-return-type-of-a-module) | Get the return type of a module |
| [`Lua.FilePath`](#loading-by-file-path) | Complete file paths |
| [`Lua.FileReturn<T>`](#loading-by-file-path) | Get the type of the first value a file returns |
| [`Lua.FileReturns<T>`](#loading-by-file-path) | Get the types of all values a file returns |

## Importing types

Classes declared with `@class` and type aliases declared with `@alias` are global by default. You can use them in any file in the project.

Use `@import` in either of these cases.

- You want to use a class or alias marked `local` in another file.
- Your project automatically imports only some [named libraries](../configuration.en.md#named-libraries-and-type-visibility) and you need types from another library in this file.

For example, `ui.lua` declares a local class called `State`.

```lua
-- ui.lua
---@class(local) State
---@field active boolean
```

Import `State` in `main.lua` to use it in a variable annotation.

```lua
-- main.lua
---@import 'ui' { State }

---@type State
local state
local active = state.active --> boolean
```

💡 Once you enter the module name, LuaLS suggests type names inside `{}`. Use `as` to rename an imported type.

```lua
---@import 'ui' { State as UIState }

---@type UIState
local state
```

If a [named library](#importing-from-a-named-library) declares a local type, you can also import it by library name and file path relative to the library root.

```lua
-- Import State from ui/geometry.lua in Base and rename it UIState
---@import Base 'ui/geometry.lua' { State as UIState }
```

`@import` applies only to annotations in this file. Use `require` to load the module at runtime.

### Importing from a named library

Give a library directory a name in the project's root `.luarc.json`, then use that name to import its types.

Here, `./libs/base` is called `Base` and `./libs/game` is called `Game`. The project automatically imports only the public types from `Game`.

```json
{
  "workspace.library": {
    "Base": "./libs/base",
    "Game": "./libs/game"
  },
  "workspace.imports": ["Game"]
}
```

Suppose `Base` declares `Point` and `Rect`. You can import them in any of the following ways.

**Import types by name** to use them directly in annotations. If you rename a type with `as`, use its new name.

```lua
---@import Base { Point, Rect as Box }

---@type Point
local origin

---@type Box
local bounds
```

**Give the library an alias** and type `.` after it to see the available types.

```lua
---@import Base as geometry

---@type geometry.Point
--               ^ suggests Point and Rect
local origin
```

**Import all public types with `*`** to use their original names.

```lua
---@import Base as *

---@type Point
local origin

---@type Rect
local bounds
```

💡 If every file needs `Base`, add it to [`workspace.imports`](../configuration.en.md#named-libraries-and-type-visibility).

## Module declarations

Put `@meta` at the top of a declaration file.

| Syntax | How LuaLS finds the module |
| --- | --- |
| `@meta` | By file path |
| `@meta app.clock` | Only by the specified name `app.clock` |
| `@meta _` | The file provides declarations only and cannot be loaded as a module |

Suppose the host provides a module called `app.clock`. Save this declaration as `vendor/clock.lua` in your workspace or a library directory.

```lua
---@meta app.clock

local clock = {}

---@return integer
function clock.now() end

return clock
```

LuaLS now suggests the module name and its members in other files.

```lua
local clock = require 'app.clock'
local timestamp = clock.now() --> integer
```

💡 If the project also contains `app/clock.lua`, LuaLS gives the declaration in `vendor/clock.lua` priority when resolving `app.clock`.

## Annotating your own loader

LuaLS uses annotations to suggest module names and infer the return type of `require`. Here is the [built-in declaration](../../meta/template/package.lua#L3) for Lua 5.4.

```lua
---@alias Lua.RequireName Lua.ModName

---@generic T: Lua.RequireName
---@param modname T
---@return Lua.Module<T>
---@return unknown? loaderdata
function require(modname) end
```

`Lua.RequireName` is an alias for `Lua.ModName`. The [declaration of `Lua.ModName`](../../meta/template/tools-lua.lua#L119) uses [metaprogramming](metaprogramming.en.md#examples-in-built-in-declarations) to provide completion, hover information and navigation for module names.

The generic parameter `T` captures the module name you pass in. `Lua.Module<T>` looks up the return type by that name.

Here is how LuaLS infers the type when you load `app.clock`.

```lua
local clock = require 'app.clock'
-- T             --> 'app.clock'
-- Lua.Module<T> --> Lua.Module<'app.clock'>

local timestamp = clock.now() --> integer
```

You can use similar annotations on your own loader.

### Completing module names

Annotate the parameter with `Lua.ModName` to complete module names inside strings, read module documentation on hover or jump to the module file.

```lua
---@param name Lua.ModName
local function runTest(name) end

runTest('app.')
--           ^ suggests app.clock
```

### Checking for consistent module names

Both `Lua.ModName` and `Lua.RequireName` support completion, hover and navigation. If your loader caches results by module name like `require`, use `Lua.RequireName` to check for inconsistent names as well.

Both names below resolve to `sample/init.lua`. The cache uses different keys, so the file may run twice.

```lua
require 'sample'
require 'sample.init' -- different-requires: two module names refer to the same file
```

### Getting the return type of a module

If your loader returns the module like `require`, use a [generic parameter](generic.en.md#generic-functions) to connect the module name to the return type.

```lua
---@generic T: Lua.ModName
---@param name T
---@return Lua.Module<T>
local function import(name) end

local clock = import('app.clock')
local timestamp = clock.now() --> integer
```

You can also annotate a variable or field directly with `Lua.Module`.

```lua
---@type Lua.Module<'app.clock'>
local clock
local timestamp = clock.now() --> integer
```

For a variable annotation, LuaLS starts the search in the file containing the annotation. For a loader call, it starts in the file containing the call.

💡 When migrating from V3, annotate loaders previously configured with `runtime.special` directly on their definitions. Use `Lua.Module` in place of `@module` on variables.

When a module builds submodule names from its own name, LuaLS uses the name passed to the loader as the first value of the file’s top-level `...`.

```lua
-- ui/init.lua
local prefix = (...) .. '.'
return { Button = require(prefix .. 'Button') }
```

Loading `ui` gives the caller completion for members exported by `ui.Button`. Loading the same entry point as `app.ui` looks up `app.ui.Button` instead. When you open the file directly or load it by file path, LuaLS leaves the module name unknown.

### Loading by file path

Annotate the parameter with `Lua.FilePath` to complete paths, read file documentation on hover or open the file.

For example, `config/game.lua` returns the width and height of a game.

```lua
-- config/game.lua
return 1280, 720
```

Use `Lua.FileReturn` for the first return type and `Lua.FileReturns` for all return types.

```lua
Lua.FileReturn<'config/game.lua'>  --> 1280
Lua.FileReturns<'config/game.lua'> --> [1280, 720]
```

If your loader returns every value from the file like `dofile`, use `...` to [unpack the tuple](function.en.md#packing-and-unpacking-tuples).

```lua
---@generic T: Lua.FilePath
---@param path T
---@return ...Lua.FileReturns<T>
local function run(path) end

local width, height = run('config/game.lua') --> 1280, 720
```

💡 LuaLS looks in the [file search directories](../configuration.en.md#file-search-directories) and infers [the file's return values](metaprogramming.en.md#reading-file-return-values) from its source.

## Linking to symbols in documentation

Use `lua://` in a documentation comment to link to a class, function or field. LuaLS suggests names after `lua://` and lets you follow the link to the definition.

```lua
---@class Player
local Player = {}
function Player:login() end

---See [Log in](lua://Player.login)
local function start() end
```

Hover over `start` and click “Log in” to jump to the definition of `login`.

## Referencing types and members

You can also use `@see` to reference `Player` from the example above or one of its members. Type `Player.` for member suggestions or follow a name to its definition.

```lua
---@see Player
---@see Player.login
local function start() end
```

Hover over the function to see the references in order below its description. A name with a single known definition links to it. If the target is missing or ambiguous, the name still appears as text.

## Marking an API as deprecated

Mark an API with `@deprecated`. Add a message on the same line to tell callers what to use instead. LuaLS includes it in the deprecation diagnostic.

```lua
---@deprecated Use Player.login instead.
function Player:signIn() end
```

For a clickable link in the hover, put the replacement in a documentation comment.

```lua
---Use [Player.login](lua://Player.login) instead.
---@deprecated
function Player:signIn() end
```

## Supporting multiple Lua versions

The same function can live in different places across Lua versions. For example, Lua 5.1 uses `unpack` and Lua 5.2 onwards uses `table.unpack`.

```lua
local unpack = table.unpack or unpack
```

You can also check that a function exists before calling it.

```lua
if table.create then
    return table.create(10)
end
```

## Specifying third-party library versions

Use `@version` to specify which versions of a library provide a function.

Suppose the `love` library introduced `renderFrame` in version 11.4.

```lua
---@meta

---@version love >=11.4
function renderFrame() end
```

Set the version you use in the project's `.luarc.json`.

```json
{
  "runtime.libraryVersions": { "love": "11.4" }
}
```

💡 `runtime.version` sets the Lua version and `runtime.libraryVersions` sets third-party library versions. LuaLS uses both to check API availability and reports mismatches with `version-mismatch`.
