# Changelog

## Unreleased

## 4.0.4 (Preview)
`2026-12-26`

* `BREAKING` LuaCats diagnostics now use `cats-`. Update V4 preview settings, suppression comments and CI filters from `doc-` to `cats-`, including `doc-*` to `cats-*`. V3 IDs still work in settings and suppressions.
* `NEW` Infer type guards from simple local functions, even when they perform extra checks.
* `NEW` When two locals are assigned together, testing one can narrow the other.
* `NEW` Infer table entries written before a local function is called with the same key.
* `NEW` Preserve field checks on returned objects and combine classes with records using `&`.
* `NEW` Track stalled workspace diagnostics in a rotating `.watch` file next to the workspace log.
* `NEW` Show cancellable progress for slow completions, hovers, signature help, navigation and single-file diagnostics.
* `CHG` Semantic highlighting distinguishes function values, methods, classes, globals and LuaCats annotations. Enable `Lua.semantic.keyword` to highlight control flow, operators, literals and escapes.
* `CHG` Parameter names now appear only for literal arguments by default. Set `Lua.hint.paramName` to `All` to restore the previous behavior.
* `CHG` Workspace diagnostics check the active Lua file and other open files first.
* `CHG` Allow other code to add keys to unannotated tables stored in instance fields.
* `CHG` The [guides](https://github.com/LuaLS/lua-language-server/blob/main/doc/README.en.md) moved to `doc/`. Remove `v4/` from bookmarks to the guides on `main`.
* `FIX` Prevent startup hangs on Windows when several editor windows open at once or temporary socket paths are already in use.
* `FIX` Keep LuaLS running when another window is using the log file.
* `FIX` Restore semantic highlighting inside metaprogramming blocks.
* `FIX` Include fields and methods added after table creation when completing a local alias or a factory result. Hide internal signature fields from call result completions.
* `FIX` Resolve methods defined later on global and module tables, including calls inside nested functions and modules that read their own constants.
* `FIX` Preserve class members and method signatures when sharing tables across files, exporting local classes as globals or using them as field defaults.
* `FIX` Infer `self` from the method receiver, prefer more specific base classes in multiple inheritance and keep a global table distinct from the class of its last field.
* `FIX` Avoid false nil warnings in closures and inline callbacks, after unrelated table writes or when a condition flag is reassigned.
* `FIX` Recognize nested field defaults and fields added to tables returned by `setmetatable` or a generic alias.
* `FIX` Preserve table element types when testing a key for truthiness or populating a table from another method with variable keys.
* `FIX` Keep converted types after reassignment and preserve known generic types when another argument cannot be resolved.
* `FIX` Display numeric record keys in brackets.

## 4.0.3 (Preview)
`2026-12-24`

* `BREAKING` Folder settings now inherit only from other folders. If your `.luarc.json` used list or map entries from the editor or `--config-path`, add those entries to the project config.
* `BREAKING` Removed `Lua.NonEmptyArray<T>` and `@alias(nonempty)`. Use `T[]` for parameters. To return the first item, use `@generic A: any[]`, `@param list A` and `@return A[1]`.
* `BREAKING` `T?~` now means `T | nil~`. Only `nil` is a guess. Use `(T?)~` to mark both members as guesses.
* `NEW` `Is<T, C>` now works with a single argument or a method receiver. `C` can be a union of classes.
* `NEW` Use `@declareclass T: Parent` to add a base class in a separate call.
* `NEW` `ParamsOf<F>` gets a function's parameters, including `self`. `Slice<T, Start, End>` selects a range. Both keep names, optional markers and varargs.
* `NEW` LuaLS can narrow a local from a saved nil check and infer different return types for truthy and falsy arguments.
* `NEW` Mark a parameter with `(mutable)` if a call can invalidate field or array length checks.
* `CHG` Ordinary calls now keep checks on globals, fields and array lengths. An unchecked `table.remove(list, 1)` can return `nil~`.
* `CHG` Hovers show `T?~` when LuaLS assumes a captured local or an instance field is already initialized.
* `CHG` Undeclared globals now have type `any`. LuaLS still reports `undefined-global`.
* `CHG` Faster workspace diagnostics for projects that extend global tables across many files.
* `FIX` Fixed false warnings and missing types in arrays, callbacks, classes, shared tables and standard library calls. Fixed type navigation on assignments and the location of slow metaprogram warnings.

## 4.0.2 (Preview)
`2026-12-23`

* `NEW` Use `Is<T, C>` to narrow an object by class name or tag in both branches of a type test.
* `NEW` Repeated function declarations in one `@meta` file now work as overloads for globals and table fields.
* `NEW` In Lua 5.3–5.5, `ipairs` can infer element types from userdata classes with an integer index.
* `CHG` Loops over fixed lists keep up to 32 distinct literal values as a union.
* `CHG` Plain tables and shapes can match a class by field. Enable `Lua.type.strictClassCheck` to require class identity for existing values.
* `CHG` String literals and `<const>` strings can match string-based classes. A matching literal after `or` keeps the class of the left side.
* `CHG` A plain `userdata` value can be used where a class derived from `userdata` is expected.
* `FIX` Restored V3 support for trailing `...` in `@return` and multiple return types in nested `fun` types. Wrap the function type in parentheses if the next type belongs to the outer list.
* `FIX` Fixed missing types in modules, callbacks, completions and hovers, and several false warnings.
* `FIX` Fixed missing standard libraries in multi-root workspaces, broken documentation links and a stack overflow during diagnostics.

## 4.0.1 (Preview)
`2026-12-22`

### Maybe types

A `~` after a type means LuaLS is making a guess.

```lua
local function parseHex(s)
    local digits = s:sub(2)        -- s: string~
    local n = tonumber(digits, 16) -- n: integer | nil~
    return n
end
```

You get string completions and parameter hints for `s`. A table with its own `sub` method still works. LuaLS can also guess a class from a unique method name.

For `n`, only `nil` is a guess. You can use `n` as an integer without a warning. Other type checks still apply. Conversion can still fail at runtime.

[Using `~` in your own annotations](https://github.com/LuaLS/lua-language-server/blob/main/doc/type-system.en.md#inferred-hints)

### Other changes

* `BREAKING` In metaprogramming aliases, replace `c` with `lua`. You can use `T` directly instead of `lua.args.T`.
* `CHANGED` Lua 5.5 is now the default. Set `Lua.runtime.version` if you use another version.
* `CHANGED` CodeLens and inlay hints are on by default. Turn on `Lua.language.completeAnnotation` to continue doc comments on Enter.
* `CHANGED` Warnings now cover unopened files. Standard library version warnings now use `version-mismatch`.
* `CHANGED` Type guards treat classes as tables by default. For native handles, inherit from `userdata`.
* `NEW` LuaLS infers array types from appends. Checking a saved result can narrow the original argument.
* `NEW` Mark table parameters `(readonly)` to catch writes. Expand the hover to see `(readonly)` and `(deferred)`.
* `FIX` Fixed false warnings and bugs in hover, completion, navigation and workspace diagnostics.

## 4.0.0 (Preview)
`2026-12-21`

LuaLS has been rewritten.

* `NEW` Keep your server and client in one folder. Give each its own globals, types and Lua version.
* `NEW` The new type system tracks field types after nil checks and infers parameter types for more callbacks.
* `NEW` Use [metaprogramming](https://github.com/LuaLS/lua-language-server/blob/main/doc/metaprogramming.en.md) to tell LuaLS how your APIs work.
* `BREAKING` The server is now called `luals`. Some settings and diagnostics have new names. V3 plugins are not supported in this preview.

Upgrading from V3? See the [migration guide](https://github.com/LuaLS/lua-language-server/blob/main/doc/README.en.md) or [中文迁移指南](https://github.com/LuaLS/lua-language-server/blob/main/doc/README.md).

[Changelog for V3 and earlier](https://github.com/LuaLS/lua-language-server/blob/master/changelog.md)
