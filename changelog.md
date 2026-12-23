# Changelog

## Unreleased

* `NEW` Use `Is<T, C>` to narrow an object in both branches of a type test by class name or tag.
* `NEW` Repeated function declarations in one `@meta` file now work as overloads for globals and table fields.
* `NEW` In Lua 5.3–5.5, `ipairs` infers elements from userdata classes with an integer index.
* `CHG` Iterating over a fixed list of literals now keeps up to 32 distinct values as a union.
* `CHG` An `or` expression now keeps the integer- or string-based class of its left side when the fallback is a matching literal or literal constant.
* `CHG` String literals and `<const>` locals initialized with them can now be used for string-based classes.
* `CHG` Plain tables and shapes can now match a class by field. Enable `Lua.type.strictClassCheck` to require class identity for existing values.
* `CHG` A plain `userdata` value can now be used where a class derived from `userdata` is expected.
* `FIX` Fixed documentation links that could fail to resolve while a metaprogram was waiting for data.
* `FIX` Updating one module field in another file no longer hides the types of other fields.
* `FIX` Writing to an unrelated table no longer turns known fields and method results into `any`.
* `FIX` Anonymous functions assigned to fields now infer parameter types from the field declaration.
* `FIX` Fixed false `nil` warnings after assigning a non-nil result to a captured variable.
* `FIX` Fixed false type errors when using an integer literal as an `or` fallback for an integer-based class.
* `FIX` Class methods now keep their signatures when a factory is ambiguous, both in the defining file and through `require`.
* `FIX` Conditional field assignments no longer hide other fields in imported modules.
* `FIX` Deleting array elements no longer breaks element type inference for lists built by appending values.
* `FIX` Restored V3 support for trailing `...` in `@return` annotations.
* `FIX` Fixed missing return values in nested `fun` types. Wrap the function type in parentheses if the next type belongs to the outer list.
* `FIX` Fixed type narrowing for local copies of annotated fields.
* `FIX` Fixed false warnings for table arguments, proxy fields, inherited methods and output arrays.
* `FIX` Fixed missing method completions for function aliases and missing instance fields in hovers.
* `FIX` Fixed missing standard libraries in multi-root workspaces and a stack overflow during diagnostics.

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
