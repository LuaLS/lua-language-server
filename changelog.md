# Changelog

## Unreleased

* `NEW` Infer type guards through simple local functions, even when they add extra checks with `and`.
* `NEW` Infer table entries written before a local function is called with the same key.
* `NEW` When two locals are assigned together, checking one can narrow the other.
* `NEW` Keep field checks when a function returns an object. You can also combine a class with a record using `&`.
* `CHG` Allow other code to add keys to unannotated tables stored in instance fields.
* `FIX` Keep LuaLS running when another window is using the log file.
* `FIX` Prevent LuaLS from hanging when multiple editor windows start at once on Windows.
* `FIX` Complete members of a call result without exposing internal signature fields.
* `FIX` Keep class members when a local class provides the default for a shared field.
* `FIX` Keep method signatures when another file adds fields to a shared table.
* `FIX` Resolve methods defined later on global tables when used inside functions.
* `FIX` Show numeric record keys in brackets.
* `FIX` Avoid undefined field warnings when setting defaults such as `a.b.c = a.b.c or {}`.
* `FIX` Resolve module methods defined later when called from nested functions.
* `FIX` Respect nil checks in inline callbacks when all assignments keep the variable non-nil.
* `FIX` Respect field nil checks when a closure assigns to an outer variable.
* `FIX` Infer `self` from the receiver where a method is defined.
* `FIX` Keep nil checks valid after writing to an unrelated table.
* `FIX` Prefer fields from more specific base classes in multiple inheritance.
* `FIX` Keep methods defined later when a module reads its own constants.
* `FIX` Stop confusing a global table with the class of its last field.
* `FIX` Keep methods when a local class table is assigned to a global.
* `FIX` Recognize fields added after `setmetatable` or a generic alias returns an inferred table.
* `FIX` Keep table value types after a truthiness check on the key.
* `FIX` Avoid false nil warnings when another method fills a table using variable keys.
* `FIX` Avoid false nil warnings when a condition flag is reassigned after a nil check.
* `FIX` Keep the converted type when a value is assigned back to a parameter or local.
* `FIX` Keep known generic types when another argument cannot be resolved.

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

[Using `~` in your own annotations](https://github.com/LuaLS/lua-language-server/blob/main/doc/v4/type-system.en.md#inferred-hints)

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
* `NEW` Use [metaprogramming](https://github.com/LuaLS/lua-language-server/blob/4.0.0/doc/v4/metaprogramming.en.md) to tell LuaLS how your APIs work.
* `BREAKING` The server is now called `luals`. Some settings and diagnostics have new names. V3 plugins are not supported in this preview.

Upgrading from V3? See the [migration guide](https://github.com/LuaLS/lua-language-server/blob/4.0.0/doc/v4/README.en.md) or [中文迁移指南](https://github.com/LuaLS/lua-language-server/blob/4.0.0/doc/v4/README.md).

[Changelog for V3 and earlier](https://github.com/LuaLS/lua-language-server/blob/master/changelog.md)
