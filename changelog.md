# Changelog

## Unreleased

* `BREAKING` Folder settings now inherit only from other folder settings. If your `.luarc.json` relied on list or map entries from the editor or `--config-path`, add those entries to the project config.
* `BREAKING` Removed `Lua.NonEmptyArray<T>` and `@alias(nonempty)`. Use `T[]` for parameters. To return the first item, use `@generic A: any[]`, `@param list A` and `@return A[1]`. Callers no longer have to prove the array is nonempty.
* `BREAKING` `T?~` now means `T | nil~`. Use `(T?)~` to mark both members as guesses.
* `NEW` Use `Is<T, C>` with a single argument or method receiver. `C` can also be a union of classes.
* `NEW` LuaLS now narrows local variables when you save a nil check in a local flag.
* `NEW` Use `@declareclass T: Parent` to declare classes and add base classes through separate calls.
* `NEW` Reuse a function's parameters with `ParamsOf<F>`, including implicit `self`. Use `Slice<T, Start, End>` to keep a range of parameters. Both preserve names, optional markers and varargs.
* `NEW` LuaLS now keeps nil checks on globals across ordinary calls.
* `NEW` LuaLS can infer different return types when an argument is known to be truthy or falsy.
* `NEW` Mark a parameter with `(mutable)` when a call can invalidate field or array length checks.
* `CHG` Hovers now show `T?~` when LuaLS assumes a captured local or an instance field is already initialized.
* `CHG` Keep array length checks across ordinary calls. An unchecked `table.remove(list, 1)` now uses `nil~` for a possible empty list.
* `CHG` Faster workspace diagnostics for projects that extend the same global tables across many files.
* `CHG` Undeclared globals now have type `any`. LuaLS still reports `undefined-global` unless the name is allowed or the warning is disabled.
* `FIX` Keep inferred array items across closures that append items or reset the array to an empty table.
* `FIX` Fixed false warnings and optional fields in hover when passing a table filled in different branches.
* `FIX` Skip type and call warnings in unreachable code.
* `FIX` Keep success and failure results separate in standard library calls such as `assert(load(...))` and `io.open`.
* `FIX` Fixed missing members on forward-declared classes and type names such as `Skill.100332` in annotations.
* `FIX` Fixed Go to Type Definition on assignments and misplaced slow metaprogram diagnostics.
* `FIX` Fixed missing return types when an indexed type used a union alias as its key.
* `FIX` Fixed false warnings when reading fields added through a shared container or a callback's context table.
* `FIX` Fixed missing types for nested functions when other files overwrote a sibling field.
* `FIX` Fixed missing class fields when reading a global table member from another file.
* `FIX` Fixed the type of `self` in methods defined on a table of callbacks.
* `FIX` Fixed false nil warnings when reading array elements filled in a loop or a conditional.
* `FIX` Fixed a duplicate reference left behind when cleaning up a group of objects.
* `FIX` Fixed false nil warnings when a method reads a cache populated by an earlier call.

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
