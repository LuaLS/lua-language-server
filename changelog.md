# Changelog

## Unreleased

* `NEW` Enable `//` floor division on LuaJIT and older Lua runtimes with `"floor_division"` in `runtime.nonstandardSymbol`. The `"//"` entry still enables line comments and takes precedence. [#3504](https://github.com/LuaLS/lua-language-server/issues/3504)
* `NEW` Import modules by file or exported class name from the undefined-global quick fix. Enable `completion.autoRequire` for import suggestions and set `completion.requireFunction` to use a custom loader. [#861](https://github.com/LuaLS/lua-language-server/issues/861) [#3202](https://github.com/LuaLS/lua-language-server/issues/3202)
* `CHG` List shared fields first in union completions. Completion and hover identify branch-specific fields, and hover shows related return values and overload parameters. [#704](https://github.com/LuaLS/lua-language-server/issues/704)
* `FIX` Fixed-length tuples now reject extra elements and undeclared named fields in assignments, arguments and return values. [#2980](https://github.com/LuaLS/lua-language-server/issues/2980)
* `FIX` LuaLS now warns when you read or write a known out-of-range tuple index or append past the end of a fixed-length tuple. Use an array if the list needs to grow. [#1081](https://github.com/LuaLS/lua-language-server/issues/1081)
* `FIX` Calling `ipairs` on a string-keyed dictionary now raises a type warning. Use `pairs` to iterate its keys and values. [#1917](https://github.com/LuaLS/lua-language-server/issues/1917)
* `FIX` LuaLS now flags a single class instance, a record with only named fields or a string-keyed dictionary where an array is expected. Arrays can still have extra named fields. [#1721](https://github.com/LuaLS/lua-language-server/issues/1721) [#2827](https://github.com/LuaLS/lua-language-server/issues/2827) [#3101](https://github.com/LuaLS/lua-language-server/issues/3101)
* `FIX` Resolve submodules whose names are built from the first top-level `...` argument when loading a module through `require` or `Lua.Module`. [#3409](https://github.com/LuaLS/lua-language-server/issues/3409)
* `FIX` Keep the value assigned to a field on `self` when another file adds unrelated members to the same global table. [#3528](https://github.com/LuaLS/lua-language-server/issues/3528)
* `FIX` Checking one parameter of an overloaded function now narrows the others. Type guards such as `type` also narrow related return values and parameters from tuple unions. [#2342](https://github.com/LuaLS/lua-language-server/issues/2342)
* `FIX` Initializing a subclass declared with `@class` by calling a factory that returns its parent no longer triggers a false assignment warning. [#2468](https://github.com/LuaLS/lua-language-server/issues/2468) [#2978](https://github.com/LuaLS/lua-language-server/issues/2978)
* `FIX` LuaCats annotations in long comments now work on the same line or on consecutive lines. Place `@type` after each name to annotate multiple locals in one declaration. [#3350](https://github.com/LuaLS/lua-language-server/issues/3350)
* `FIX` Semantic highlighting now covers LuaCats array, optional and union operators, including those after backtick generics and inside long comments. [#3032](https://github.com/LuaLS/lua-language-server/issues/3032)
* `FIX` Reading a missing field with a string literal such as `player["health"]` now reports the same warning as `player.health`. [#1964](https://github.com/LuaLS/lua-language-server/issues/1964)

## 4.0.12 (Preview)
`2027-01-02`

### Highlights

* `NEW` Limit the length of inlay type hints with `hint.maxTypeLength`. Hover over a shortened hint to see the full type. [#2785](https://github.com/LuaLS/lua-language-server/issues/2785)
* `NEW` Hover over a string argument to read its description. You can also search those descriptions in the completion list. [#2436](https://github.com/LuaLS/lua-language-server/issues/2436)
* `NEW` Choose **Add function annotations** on a function header to insert parameter and return types. [#2517](https://github.com/LuaLS/lua-language-server/issues/2517)
* `NEW` Convert between `if/else` and `and/or` assignments to the same local when the first branch assigns a truthy literal. [#1498](https://github.com/LuaLS/lua-language-server/issues/1498)
* `NEW` Expand Selection now steps through string contents, whole strings, field accesses and functions. [#3455](https://github.com/LuaLS/lua-language-server/issues/3455)
* `NEW` Preview colors and switch between hex, RGB and RGBA formats in the editor. [#3493](https://github.com/LuaLS/lua-language-server/issues/3493)
* `NEW` Add a reason after `@nodiscard` to explain why callers should use the result. [#3173](https://github.com/LuaLS/lua-language-server/issues/3173)
* `NEW` Recognize LuaJIT line directives in generated files with `runtime.enableLuaJITExtensions` or the `line_directive` nonstandard symbol. [#3508](https://github.com/LuaLS/lua-language-server/issues/3508)
* `NEW` Export one namespace to JSON and Markdown with `--doc-filter`. `--doc-update` remembers the filter. [#2630](https://github.com/LuaLS/lua-language-server/issues/2630)
* `NEW` Use `doc.json` to find the declaring class of an inherited member, deprecated functions and custom function tags in declaration order. [#2416](https://github.com/LuaLS/lua-language-server/issues/2416) [#3314](https://github.com/LuaLS/lua-language-server/issues/3314)
* `NEW` Download native Windows ARM64 builds of the standalone server, including a full offline package. [#2902](https://github.com/LuaLS/lua-language-server/issues/2902) [#3337](https://github.com/LuaLS/lua-language-server/issues/3337) [#3417](https://github.com/LuaLS/lua-language-server/issues/3417)
* `CHG` The contributor guide now covers writing a regression test and choosing between LuaMake and the server test runner. [#3108](https://github.com/LuaLS/lua-language-server/issues/3108) [#2855](https://github.com/LuaLS/lua-language-server/issues/2855)

### Completion and editing

* `FIX` Reduce completion delays and peak memory use while typing in large files. [#2803](https://github.com/LuaLS/lua-language-server/issues/2803)
* `FIX` Complete chained methods across line breaks and intervening comments. [#2915](https://github.com/LuaLS/lua-language-server/issues/2915)
* `FIX` Complete dictionary keys from aliases, enums and global table initializers, including nested dictionaries and keys declared in another file. [#2791](https://github.com/LuaLS/lua-language-server/issues/2791) [#2589](https://github.com/LuaLS/lua-language-server/issues/2589) [#2332](https://github.com/LuaLS/lua-language-server/issues/2332) [#1577](https://github.com/LuaLS/lua-language-server/issues/1577)
* `FIX` Restore namespace completions for generated `@meta` declarations that omit intermediate tables or contain an unrelated conflicting branch. [#1948](https://github.com/LuaLS/lua-language-server/issues/1948) [#2306](https://github.com/LuaLS/lua-language-server/issues/2306)
* `FIX` Complete fields and find their declarations through class aliases, inferred table arguments and unions narrowed by a literal tag. [#2109](https://github.com/LuaLS/lua-language-server/issues/2109) [#911](https://github.com/LuaLS/lua-language-server/issues/911)
* `FIX` Keep completions available after a brace, comma or newline when Enter is disabled for suggestions. Keep callback snippets visible while typing `function`. [#1439](https://github.com/LuaLS/lua-language-server/issues/1439) [#857](https://github.com/LuaLS/lua-language-server/issues/857)
* `FIX` Restore last-element and append completions after `[#`, including the closing bracket in the suggestion. [#2404](https://github.com/LuaLS/lua-language-server/issues/2404)
* `FIX` Keep annotated flag suggestions and their descriptions when combining flags with `|`, `&`, or `~` in a call. [#1748](https://github.com/LuaLS/lua-language-server/issues/1748)
* `FIX` Use the existing loop indentation when completing `goto continue` and inserting its label. [#2041](https://github.com/LuaLS/lua-language-server/issues/2041)
* `FIX` Declare inferred generics when generating function annotations with `---`.
* `FIX` Respect the editor’s indentation settings on Enter and preserve indentation inside multiline table indexes. [#2689](https://github.com/LuaLS/lua-language-server/issues/2689) [#3460](https://github.com/LuaLS/lua-language-server/issues/3460)
* `FIX` Keep unchanged lines outside formatting edits so editors can preserve folds and virtual text. [#1049](https://github.com/LuaLS/lua-language-server/issues/1049) [#1471](https://github.com/LuaLS/lua-language-server/issues/1471)
* `FIX` Fold adjacent aliases separately and keep functions foldable when a comment follows the header. [#3518](https://github.com/LuaLS/lua-language-server/issues/3518) [#2552](https://github.com/LuaLS/lua-language-server/issues/2552)
* `FIX` Highlight function-valued keys in table constructors as methods at their declaration. [#3318](https://github.com/LuaLS/lua-language-server/issues/3318)
* `FIX` Avoid an internal error when an editor requests code actions without sending a diagnostics list. [#3413](https://github.com/LuaLS/lua-language-server/issues/3413)

### Hover, hints and navigation

* `FIX` Preserve parameter, return and field descriptions in hover and signature help, including paragraphs, Markdown lists and code examples. [#3083](https://github.com/LuaLS/lua-language-server/issues/3083) [#2333](https://github.com/LuaLS/lua-language-server/issues/2333) [#2389](https://github.com/LuaLS/lua-language-server/issues/2389)
* `FIX` Show `@see` references without duplicating class descriptions or striking through unresolved names. [#2570](https://github.com/LuaLS/lua-language-server/issues/2570) [#2889](https://github.com/LuaLS/lua-language-server/issues/2889)
* `FIX` Show documentation for numeric keys and constructor fields, including the element type of a nested generic array. [#1817](https://github.com/LuaLS/lua-language-server/issues/1817) [#3514](https://github.com/LuaLS/lua-language-server/issues/3514)
* `FIX` Show descriptions of named union members and aliases, and keep the broader type visible alongside literal choices. [#2885](https://github.com/LuaLS/lua-language-server/issues/2885) [#2284](https://github.com/LuaLS/lua-language-server/issues/2284) [#1627](https://github.com/LuaLS/lua-language-server/issues/1627)
* `FIX` Keep escaped line breaks and tabs on one line in hover types and table keys. [#2440](https://github.com/LuaLS/lua-language-server/issues/2440)
* `FIX` Show cross-file inlay hints on first open in clients that cannot refresh hints after indexing. [#3344](https://github.com/LuaLS/lua-language-server/issues/3344)
* `FIX` Find references and rename fields from constructor keys and methods across module boundaries. Keep different array entries separate. [#1281](https://github.com/LuaLS/lua-language-server/issues/1281) [#2962](https://github.com/LuaLS/lua-language-server/issues/2962)
* `FIX` Find the annotated field with Go to Declaration and avoid jumping to an unrelated assignment in another file with Go to Definition. [#3222](https://github.com/LuaLS/lua-language-server/issues/3222)
* `FIX` Renaming a field on a table with `__index` could change the fallback table’s key. Local aliases could also show a stale value after an assignment. [#2380](https://github.com/LuaLS/lua-language-server/issues/2380)

### Type inference and diagnostics

* `FIX` Warn when a call result or an explicitly nullable global is indexed or called without a nil check. [#2930](https://github.com/LuaLS/lua-language-server/issues/2930) [#2450](https://github.com/LuaLS/lua-language-server/issues/2450)
* `FIX` Check required named fields even alongside index signatures. Report assignments of `nil` to required, non-nullable fields. [#2315](https://github.com/LuaLS/lua-language-server/issues/2315) [#2283](https://github.com/LuaLS/lua-language-server/issues/2283) [#2279](https://github.com/LuaLS/lua-language-server/issues/2279)
* `FIX` Check extra keys and incompatible values in exact class constructors, unions of exact classes and records with a `[any]: never` fallback. [#3410](https://github.com/LuaLS/lua-language-server/issues/3410) [#2288](https://github.com/LuaLS/lua-language-server/issues/2288) [#3295](https://github.com/LuaLS/lua-language-server/issues/3295)
* `FIX` Report incompatible values passed to `table.insert` and other declared array writers, including calls with a position argument. [#2095](https://github.com/LuaLS/lua-language-server/issues/2095)
* `FIX` Track writes through stable aliases of global tables across files and check assignments through aliases of class tables. [#2313](https://github.com/LuaLS/lua-language-server/issues/2313) [#1781](https://github.com/LuaLS/lua-language-server/issues/1781)
* `FIX` Resolve fields of shared environments such as `Lua.Global` through bare names. Check writes to declared sandbox fields without flagging them as new globals. [#2714](https://github.com/LuaLS/lua-language-server/issues/2714) [#3198](https://github.com/LuaLS/lua-language-server/issues/3198)
* `FIX` Report deprecated global names across files and include replacement advice from `@deprecated`. [#3074](https://github.com/LuaLS/lua-language-server/issues/3074) [#2202](https://github.com/LuaLS/lua-language-server/issues/2202)
* `FIX` Preserve narrowing after consecutive nil checks and in short-circuit expressions whose first call result is always truthy. [#2233](https://github.com/LuaLS/lua-language-server/issues/2233) [#2189](https://github.com/LuaLS/lua-language-server/issues/2189)
* `FIX` Respect guards on fields of local class tables and avoid false nil warnings for locals that still hold a non-nil literal initializer. [#1664](https://github.com/LuaLS/lua-language-server/issues/1664) [#1457](https://github.com/LuaLS/lua-language-server/issues/1457)
* `FIX` Recognize callable tables in direct calls and callbacks such as `pcall`, even when the metatable is set separately. [#95](https://github.com/LuaLS/lua-language-server/issues/95) [#3274](https://github.com/LuaLS/lua-language-server/issues/3274) [#3272](https://github.com/LuaLS/lua-language-server/issues/3272)
* `FIX` Preserve table fields and call signatures when a generic `__index` returns its key, and infer the value of each missing field from that key. [#95](https://github.com/LuaLS/lua-language-server/issues/95)
* `FIX` Count the receiver once in colon calls through callable tables and named function fields, and check the remaining arguments in order. [#2576](https://github.com/LuaLS/lua-language-server/issues/2576) [#2434](https://github.com/LuaLS/lua-language-server/issues/2434)
* `FIX` Keep function signatures intact when several functions share a line or LuaCats comments appear inside a parameter list. [#3001](https://github.com/LuaLS/lua-language-server/issues/3001) [#2250](https://github.com/LuaLS/lua-language-server/issues/2250)
* `FIX` Infer callback parameters in mixed-type arrays and fields, and when another argument names a callback type alias. [#2355](https://github.com/LuaLS/lua-language-server/issues/2355) [#2250](https://github.com/LuaLS/lua-language-server/issues/2250)
* `FIX` Use the callback's declared receiver and parameters for methods defined on factory results, keeping inherited methods' more specific receivers. [#3120](https://github.com/LuaLS/lua-language-server/issues/3120)
* `FIX` Keep the variadic element type for every named parameter that receives it in a function implementation. [#2556](https://github.com/LuaLS/lua-language-server/issues/2556)
* `FIX` Check missing arguments and nil values consistently for `unknown` and other non-nullable built-in types, including their aliases. [#2637](https://github.com/LuaLS/lua-language-server/issues/2637)
* `FIX` Use the correct read or write type for class index signatures and avoid reporting read-only properties as undeclared fields. [#1930](https://github.com/LuaLS/lua-language-server/issues/1930)
* `FIX` Apply member visibility patterns to class fields defined by assignment, including fixed string keys. [#2754](https://github.com/LuaLS/lua-language-server/issues/2754)
* `FIX` Recognize inherited class tables inside arrays, records and dictionaries when checking assignments, arguments and returns. [#3345](https://github.com/LuaLS/lua-language-server/issues/3345)
* `FIX` Recognize generic base classes declared through a type parameter and keep each class’s type arguments in intersections. [#2645](https://github.com/LuaLS/lua-language-server/issues/2645) [#1272](https://github.com/LuaLS/lua-language-server/issues/1272)
* `FIX` Report functions that exceed the upvalue limit for the selected Lua version. [#2578](https://github.com/LuaLS/lua-language-server/issues/2578)
* `FIX` Avoid suggesting a negative loop step when a local starting value is known to be at or below 1. [#2973](https://github.com/LuaLS/lua-language-server/issues/2973) [#2818](https://github.com/LuaLS/lua-language-server/issues/2818)
* `FIX` Point to the stray comma before an assignment on the next line and keep that assignment intact. [#2564](https://github.com/LuaLS/lua-language-server/issues/2564)
* `FIX` Parse fractional and hexadecimal LuaCats literals without truncation and preserve their spelling in argument suggestions and hover choices. [#2990](https://github.com/LuaLS/lua-language-server/issues/2990) [#2929](https://github.com/LuaLS/lua-language-server/issues/2929)

### Workspace and file watching

* `FIX` Keep scans inside the intended project for virtual workspaces, filesystem roots and workspace URIs with repeated or trailing separators. [#3516](https://github.com/LuaLS/lua-language-server/issues/3516) [#2572](https://github.com/LuaLS/lua-language-server/issues/2572) [#2317](https://github.com/LuaLS/lua-language-server/issues/2317) [#3275](https://github.com/LuaLS/lua-language-server/issues/3275)
* `FIX` Handle spaces, non-ASCII characters and escaped paths in ignore patterns, module suggestions and rename edits. [#2152](https://github.com/LuaLS/lua-language-server/issues/2152) [#2593](https://github.com/LuaLS/lua-language-server/issues/2593)
* `FIX` Keep the exact value of concatenated constant strings so that modules loaded with a known prefix retain their members. [#3409](https://github.com/LuaLS/lua-language-server/issues/3409)
* `FIX` Keep saved files indexed after closing their tabs and refresh navigation after moves and case-only renames. [#3478](https://github.com/LuaLS/lua-language-server/issues/3478) [#2234](https://github.com/LuaLS/lua-language-server/issues/2234)
* `FIX` Avoid exhausting Linux file watches on ignored directories. Refresh files after reloads, folder moves and edits through symlinks. [#1709](https://github.com/LuaLS/lua-language-server/issues/1709) [#2003](https://github.com/LuaLS/lua-language-server/issues/2003)
* `FIX` Files under Windows directory junctions and directory symlinks could stay out of date after edits on disk. [#3181](https://github.com/LuaLS/lua-language-server/issues/3181)
* `FIX` Avoid a startup error when a client sends a string for a map setting such as `files.exclude`. [#2944](https://github.com/LuaLS/lua-language-server/issues/2944)
* `FIX` Avoid a spurious “Document changed during diagnosis” error when a CLI session checks a module immediately after a disk edit. [#2625](https://github.com/LuaLS/lua-language-server/issues/2625)

### Standard libraries, documentation and builds

* `FIX` Keep the individual return types of `unpack` and `table.unpack` for records with consecutive required numeric keys. [#2873](https://github.com/LuaLS/lua-language-server/issues/2873)
* `FIX` Correct the iterator parameters and three return values of `__pairs` and `__ipairs` in the standard library. [#2993](https://github.com/LuaLS/lua-language-server/issues/2993)
* `FIX` Accept integer stack levels in `setfenv` on Lua 5.1 and LuaJIT and show no return values for level zero. [#2503](https://github.com/LuaLS/lua-language-server/issues/2503)
* `FIX` Infer the signed 32-bit result of LuaJIT `bit.bor` for known integer arguments and report missing required arguments with non-nullable generic constraints. [#1520](https://github.com/LuaLS/lua-language-server/issues/1520)
* `FIX` Clarify how `rawset` bypasses `__newindex` and what `tonumber` returns when conversion fails. [#3483](https://github.com/LuaLS/lua-language-server/issues/3483)
* `FIX` Export class operators, method documentation and links, enum descriptions, member comments and source ranges. [#3026](https://github.com/LuaLS/lua-language-server/issues/3026) [#3194](https://github.com/LuaLS/lua-language-server/issues/3194) [#2530](https://github.com/LuaLS/lua-language-server/issues/2530)
* `FIX` Honor the CLI language when displaying test progress, results and invalid suite names. [#3139](https://github.com/LuaLS/lua-language-server/issues/3139)
* `FIX` Restore glibc 2.17 compatibility for the Linux x64 and ARM64 servers bundled with the VS Code extension.
* `FIX` Fall back to the host architecture when `uname -m` is unavailable and keep MSVC-only flags and runtime files out of MinGW builds. [#3240](https://github.com/LuaLS/lua-language-server/issues/3240)

## 4.0.11 (Preview)
`2027-01-01`

* `NEW` Add static Linux x64 and ARM64 packages for Alpine and other musl systems. The `-musl` builds cannot load external `.so` modules.
* `NEW` Check public and internal function signatures separately with `cats-missing-public-signature` and `cats-missing-internal-signature`. Both checks are off by default.
* `NEW` Show literal choices for parameters, return values, aliases and enums in hovers, including Markdown descriptions and preferred or combinable choices.
* `NEW` Restore Traditional Chinese, Japanese, Latin American Spanish and Brazilian Portuguese alongside English and Simplified Chinese for diagnostics, standard library docs, settings, CLI help and the VS Code package manager.

* `CHG` Automatically squash-merge validated translation follow-ups after the original contribution is merged.
* `CHG` Update EmmyLuaCodeStyle for Lua 5.5 global declarations, named varargs and `---@format disable-next-line`. If you used `qoute_type`, rename it to `quote_type`.

* `FIX` Restore glibc 2.17 compatibility for the standalone Linux x64 and ARM64 packages.
* `FIX` Format files that use enabled optional access (`?.`, `?[`, `?:`) or compound assignments. Skip formatting files with `//` line comments to avoid turning comment text into code.
* `FIX` Report missing return documentation inside branches and loops without repeating the same warning.
* `FIX` Preserve the subclass and its parent’s type arguments when passing a class table to a generic function.
* `FIX` Avoid false nil warnings after an optional parameter is given a default table declared with a compatible class.

## 4.0.10 (Preview)
`2027-01-01`

Happy New Year! 🎉

* `BREAKING` Capitalize FFI, JIT, UTF8, IO, OS and GC in standard library type names. Update annotations such as `Lua.FfiCDecl` to `Lua.FFICDecl`. Runtime module names are unchanged.
* `BREAKING` Replace `$Format` and `$Pack` with `Lua.Format` and `Lua.Pack` in `@tag` annotations and metaprogram queries. The old names no longer trigger built-in checks.

* `NEW` Document parameter defaults with `@param age integer = 18` or `fun(age: integer = 18)`. Hover, signature help and completion show the default. Your function still needs to supply it at runtime.
* `NEW` Copy grouped returns from hover into `@return` or a function type, including `...[number, number] | nil`. Use `...: [number, number] | nil` for a variable number of tuples or nil values.
* `NEW` Check calls to non-callable values (`type-not-callable`) and unsupported operations (`type-invalid-operator`). Declare custom operations with `@operator`.
* `NEW` Infer the results of `getmetatable` and `debug.getmetatable`, including protected metatables. Operators now recognize metamethods even without `__index`.
* `NEW` Get completion, signatures and Go to Definition from distinctive field names, chained method calls and registry keys when a type is unknown. A `~` marks a suggestion.
* `NEW` Infer parameters in overriding methods, callbacks passed through wrappers, and callbacks in tables and returned functions. Known arguments can help even when another argument is unresolved.
* `NEW` Keep key and element hints through aliases, generic calls, loops and sorting. This covers grouped lists, appends via `@writes`, partially known records, empty table fallbacks and keys taken from values typed as `any`.
* `NEW` Show likely numeric totals and concatenated strings in loops. Hover keeps the `~` marker through arithmetic and concatenation.
* `NEW` Explore metaprogramming APIs with field previews, completion details, signature help and Go to Definition. Check calls in custom alias bodies.
* `NEW` Set `ignoreDir` on a named `workspace.library` entry to exclude files from that library alone.
* `NEW` Restore `do ... end` snippets for standalone blocks and loops. A completed `for` or `while` header now suggests only `do`.

* `CHG` Run `luals` without arguments in a terminal for [interactive mode](https://github.com/LuaLS/lua-language-server/blob/4.0.10-preview/doc/cli.en.md#interactive-mode). Type `help` for commands and `exit` to quit. Editors using pipes still start LSP.
* `CHG` Limit workspace symbol searches to 200 results for an empty query and 1,000 otherwise. Exact names come first. Document outlines stay complete.
* `CHG` Include `CVS` in the default `workspace.ignoreDir` list.
* `CHG` Stop suggesting the V3 `@module` annotation. Use `@type Lua.Module<'name'>` on variables and fields.
* `CHG` Hover shows `T?~` and keeps the class preview when an inline callback relies on an earlier check or assignment to an optional field. Parameters marked `deferred` still require a fresh check.
* `CHG` Reduce first-hover latency in large files and speed up class completion by deferring unrelated function analysis and filtering names before building signatures.
* `CHG` Typing `(` no longer opens suggestions for calls that take no arguments. Manual completion remains available.
* `CHG` Raise the `slow-metaprogram` threshold from 50 ms to 500 ms per initialization or callback.
* `CHG` Browse the reorganized [English guide](https://github.com/LuaLS/lua-language-server/blob/4.0.10-preview/doc/README.en.md) and [中文手册](https://github.com/LuaLS/lua-language-server/blob/4.0.10-preview/doc/README.md), including the V3 migration guide, configuration examples and LuaCats reference.

* `FIX` Avoid impossible operand combinations when comparing a local variable with itself or comparing values returned together by one call.
* `FIX` Suggest local names at the end of loops and conditional branches, and include `for` variables in loop bodies.
* `FIX` Find nested table fields by dotted name and include LuaCats aliases and enums in symbol searches. Go to Definition no longer lists the same anonymous function twice.
* `FIX` Restore `${workspaceFolder}`, `${workspaceFolder:name}`, `${env:NAME}`, `$NAME` and `~` in `workspace.library`. Unresolved variables skip the affected library and log a warning.
* `FIX` Restore files re-included by `.gitignore`, treat braces and commas in Git patterns literally, and avoid restarting diagnostics when an ignored configuration file changes.
* `FIX` Restoring an open standard library file on startup could make globals such as `require` appear undefined throughout the project.
* `FIX` Check optional parameters for possible nil values inside functions and callbacks. Guard them or supply a fallback in the function body.
* `FIX` Report invalid combinations of grouped returns, count documented results correctly and preserve related return values narrowed before a later reassignment.
* `FIX` Avoid false nil and operator warnings after optional field checks, repeated index guards, conditional table creation and array length checks. A missing optional field no longer makes the whole record unreachable.
* `FIX` When earlier arguments identify an overload, highlight the incompatible field name and show the expected values.
* `FIX` Preserve async markers and signatures on named functions annotated with a function type alias. Apply `diagnostics.unusedLocalExclude` to local functions.
* `FIX` Preserve methods on global instances after field writes and literal types when iterating over captured lists.
* `FIX` Keep nullable members available in hover and signature help. Speculative hints now respect branch boundaries, preserve uncertainty through indexing and iteration, and skip invalid list indices.
* `FIX` Restore signatures for sandboxed functions and hover for metaprogram locals. Returning a built-in type from a metaprogram callback could cause a false type mismatch.
* `FIX` Correct semantic highlighting for annotation tags, `@meta` comments, custom alias bodies and standard library files outside the workspace.
* `FIX` Prevent a crash while editing an unfinished table ending in a bracketed key. A block comment after a variable named `continue` no longer causes a syntax error.
* `FIX` Treat undeclared LuaJIT FFI symbols as `any` because C libraries can also export variables. Correct the LuaJIT `table.clear` example.
* `FIX` Fix builds with newer GCC versions by updating EmmyLuaCodeStyle.
* `FIX` Make `?.:` independent of `?.` in `runtime.nonstandardSymbol`. Add `?.:` for optional method calls if you previously enabled them with `?.` alone. The LuaJIT extensions preset still enables both.

## 4.0.9 (Preview)
`2026-12-31`

* `NEW` Use **Lua: Manage Declaration Packages…** in VS Code to find packages by description, tag or API, inspect dependencies and updates, preview settings, and manage project options. Use `luals addon list --json` to query the same catalog and project state.
* `NEW` Install a project-managed copy from the install dropdown. Select a parent folder and preview the package subfolder before installing. The CLI still takes the exact destination in `--path`.
* `NEW` The built-in catalog now includes 44 packages. LuaLS 4.0.8 users can run `luals addon refresh` to discover the [22 additions](https://github.com/LuaLS/LLS-Addons/releases/tag/v4-addons-2), including Penlight, LuaFileSystem, Busted, LÖVE and FiveM.
* `NEW` Get completion, hover and go to definition for instance tables populated by callbacks or methods, even across files. Local aliases and loops retain inferred key and value types. LuaLS marks suggestions with `~`.
* `NEW` Get suggestions for untyped locals, loop variables, parameters and instance fields when their method calls and public field reads identify a single class. This also works for unresolved initializers and callbacks with broad parameter types.
* `NEW` Infer a method parameter and the fields it initializes from assignments to a required class field. Subclasses can reuse hints from field initializers.
* `NEW` Get completion and go to definition on a method result when several possible receiver types declare the same return class.
* `NEW` Get module completions, callback hints and navigation through custom loaders when the literal path and calls identify one module, including modules stored in global tables.
* `NEW` Infer the result of literal key lookups in factory tables and suggest record fields after a cache entry is initialized with defaults.
* `CHG` Speed up analysis of repeated array access, nested table constructors, long conditional chains and functions that build many local tables.
* `CHG` Speed up the first hover over members of large shared tables and modules with many nested tables.
* `CHG` Disabling the last explicit package removes the empty `workspace.addons` setting. Existing options and inherited exclusions are preserved.
* `CHG` Infer elements of local tables populated by integer loop indices in generic calls, callbacks and iteration.
* `FIX` Keep the literal value and all definition locations when several files assign the same constant to a global table field.
* `FIX` Keep inferred keys and values when iterating tables in files with many unrelated writes.
* `FIX` Keep a field narrowed after a truth check when an unrelated call in a loop has the same argument pattern as a function that writes to a table.
* `FIX` Avoid slow first hovers on instances with many methods outside the preview.
* `FIX` Keep running LuaLS versions from overwriting each other's generated standard library declarations.
* `FIX` Keep integer loop counters and array element types when iterating a list that can fall back to an empty table.
* `FIX` Keep known fields and their definitions when a method registers a partially inferred record or writes through a local alias of an instance table.
* `FIX` Preserve constructor signatures and instance types when a generic factory receives a class table directly.
* `FIX` Accept explicit casts between unions of literals and classes derived from a matching primitive type.
* `FIX` Avoid long diagnostic stalls and missing fields when several files initialize different subtables of the same global table.
* `FIX` Keep diagnostics consistent when inferred editor hints change or you hover over a value before checking a file.
* `FIX` Keep instance fields and nested callbacks visible after checking a workspace or hovering over another method.
* `FIX` Avoid diagnostic stalls on repeated local helper calls, large global tables and edits to methods on local tables.
* `FIX` Show and clear file diagnostics while LuaLS checks the workspace for conflicting module names.
* `FIX` Keep the declared signature when a compatible wrapper replaces a global table function such as `os.time`. Go to definition still shows both locations.
* `FIX` Accept date tables from `os.date` as inputs to `os.time`.
* `FIX` Keep class members when multiple files assign instances of the same public class to a global.
* `FIX` Keep exported functions available when a nested table is filled using dynamic keys.
* `FIX` Keep the types of other fields after testing a field whose value depends on the same branch.
* `FIX` Preserve fields and their definitions when a function returns a record selected from an array.
* `FIX` Recognize a nonempty array when reading its first element after a length check, including checks saved in a local boolean.
* `FIX` Hide package-only fields and methods from class and `self` hover previews in other files.
* `FIX` Preserve inferred fields and tuple elements when indexing or unpacking a table returned by a suggested method.
* `FIX` Respect parameter annotations immediately above inline callbacks. This can reveal type errors inside a callback that previously used a broader type.
* `FIX` Avoid false warnings after testing a speculative return value for truth, including unpacked results.
* `FIX` Avoid false warnings when assigning fields or reading extra return values from a speculative receiver.
* `FIX` Avoid false warnings about indexing `false` after an `and` expression with a speculative left operand.

## 4.0.8 (Preview)
`2026-12-29`

* `BREAKING` Keys in `@reads` now use types. Replace `@reads t[key]` with `@reads t[K]` and bind `K` using `@generic K` and `@param key K`. Quoted keys still work.
* `NEW` Use `@writes t[K]: V` as shorthand for `@writes t: { [K]: V }`. Record and array writes still work.
* `NEW` Manage API declarations with `luals addon`. Use `workspace.addons` and `workspace.addonOptions` to share project selections, local packages and feature settings. The initial catalog includes 22 packages.
* `CHG` Speed up workspace diagnostics for deeply nested type aliases, class factories, shared namespaces, and long functions with many branches.
* `CHG` Run workspace diagnostics in parallel when editing the LuaLS server itself.
* `FIX` Report incompatible arguments and return values for explicit `nil` types. Accept numbers covered by integer and float overloads and single return values covered by multiple overloads.
* `FIX` Preserve type narrowing when a callable table forwards an assertion through `@overload`.
* `FIX` Go to the correct method definition when its result is indexed or used in a longer chain.
* `FIX` Infer fields written by an overloaded function when the arguments identify a single signature with `@writes`.

## 4.0.7 (Preview)
`2026-12-29`

* `CHG` Speed up workspace diagnostics for projects with large shared tables and repeated field lookups.
* `FIX` Preserve type narrowing when a local boolean stores the result of a type comparison.
* `FIX` Avoid false argument errors when a class factory defines a dictionary of callbacks that take the instance as their first parameter.
* `FIX` Accept explicit casts from literals to classes derived from the corresponding primitive type.

## 4.0.6 (Preview)
`2026-12-29`

* `BREAKING` Migrate `@writes t key value` to `@writes t: { [K]: V }` and `@writes list [] value` to `@writes list[]: T`. Bind type parameters explicitly with `@generic` and `@param`, or specify concrete types.
* `BREAKING` Change `@reads t key` to `@reads t[key]` for a parameter or `@reads t['key']` for a fixed field. Omit `@return` to infer the field type, or keep it to specify the result explicitly.
* `NEW` A parameter such as `A & Input<A>` can infer `A` from the argument and check it against `Input<A>`. Bindings from other arguments take priority.
* `NEW` Use `@import` to bring types into one file. Name libraries in `.luarc.json` and set `workspace.imports` to choose which types a project sees automatically.
* `NEW` `type-not-indexable` warns when a field, method or subscript access can index a non-indexable value. Optional access skips only `nil` by default.
* `NEW` Set `runtime.optionalChainMode` to `falsy` for runtimes where optional chains also stop on `false` and preserve it.
* `NEW` Add `"in"` to `runtime.nonstandardSymbol` to unpack table fields by name in local declarations and assignments, with completion, navigation and type checking.
* `NEW` Use path patterns such as `[**/manifest.lua]` and set `runtime.environment` to a type name for completion and type checking in sandboxed files.
* `NEW` Automatically skip Lua and LuaJIT bytecode and other binary contents in files associated with Lua.
* `CHG` Standard library queries such as `io.input()` and `collectgarbage('count')` now warn when their results are discarded.
* `FIX` Tables with sparse numeric keys or boolean keys could lose their type in generic calls or keep an unrelated overload that hid argument errors.
* `FIX` Incompatible dictionary value types could go unnoticed in arguments, assignments and returns, including arrays of dictionaries.
* `FIX` Passing an overloaded call as the last argument could add `any` to the inferred result when a return type was an alias of `never`.
* `FIX` Generic functions could infer `any` from arrays of dictionaries and dictionaries of arrays.
* `FIX` Generic functions could lose key and value types when a class declared its index with `@field` or inherited a dictionary alongside another base class.
* `FIX` Nested functions could lose call signatures from a typed local `_ENV`.
* `FIX` `discard-returns` could warn on writes when only the read overload had `@nodiscard`.
* `FIX` Global aliases of callable tables could lose their call signatures in other files after a member was added.
* `FIX` Inlay hints and diagnostics could fail after a closure reassigned a local table alias.
* `FIX` Field completions were missing inside quoted keys, and numeric keys lacked field hovers and Go to Declaration.
* `FIX` Classes derived from arrays could lose field completions, element types and assignment checks.
* `FIX` Arrays initialized with values could show stale elements or `nil` after an append or a call such as `table.insert`.
* `FIX` Array writes that resolve to `never` could erase known element types and trigger read-only parameter warnings.

## 4.0.5 (Preview)
`2026-12-28`

* `NEW` Use `---|>` to preselect an argument and `---|+` to insert unused flags at the cursor. Try it with `debug.getinfo` and `debug.sethook`. [See examples](https://github.com/LuaLS/lua-language-server/blob/main/doc/type-system.en.md#preselecting-and-appending-argument-values).
* `NEW` Infer callback parameters inside table constructors from the expected field or array element type. Explicit parameter annotations take precedence.
* `NEW` Complete field names and jump to their declarations in nested table arguments, typed assignments and return values.
* `NEW` Infer generic class arguments separately for each call to a class table. Missing type information falls back to declared defaults or `any`.
* `FIX` Reduce diagnostic time and memory use for large local and global tables, nested writes and generated `@meta` files.
* `FIX` Speed up hover and completion for large classes and forwarded factory results. Checking calls with many overloads is also faster.
* `FIX` Complete quoted fields and jump to their declarations in table constructors. Member completion now inserts brackets when needed and hides inaccessible fields.
* `FIX` Find References and Rename now follow the same method across instances, including methods assigned as function literals. Rename stops on ambiguous calls. Excluding declarations also excludes writes.
* `FIX` Go to Definition and Go to Implementation could miss inherited or overloaded methods, select a shadowed method or list calls as definitions. Rename now preserves quotes around string keys.
* `FIX` Restore event choices and callback types when compatible `@meta` files extend the same function. Local aliases now respect addon overrides of built-in functions.
* `FIX` Restore signature help and argument checks for optional calls and callable tables. Remove duplicate overloads and select the matching signature as you type.
* `FIX` Show distinct overloads, generic constraints, callback types and parameter descriptions in signature help. Restore missing parameter types in hover and completion details.
* `FIX` Preserve argument choices, callback types, overloads and type checks through `pcall`, `xpcall`, `coroutine.wrap` and custom wrappers, including varargs and multiple returns.
* `FIX` Restore file and module path completion, navigation and duplicate-load warnings in forwarded calls. Attach async diagnostics and `await` hints to the correct calls.
* `FIX` Prefer specific callback and array types over a bare generic in unions. Restore callback and iterator types, accept valid subclasses and prevent stack overflows in calls with multiple callbacks.
* `FIX` Keep table keys and nested array element types in generic calls. Check array arguments and account for field updates and deletions when selecting overloads.
* `FIX` Keep generic arguments when passing subclasses, chaining methods that return `self` or calling methods as functions. Check receiver types and conflicting type arguments.
* `FIX` Keep valid parameters, return values and overloads when another type has the wrong number of generic arguments. The declaration still reports the error.
* `FIX` Prevent failures on recursive function aliases and generic bounds. Preserve array and tuple parameters in inline function types.
* `FIX` Restore fields, methods and event completions on nested and inherited classes, including classes with index signatures, missing bases or members declared in another file.
* `FIX` Preserve class members when factories, aliases or fallback tables initialize globals and subclasses. Respect explicitly declared field types after later writes.
* `FIX` Keep module fields, method signatures and definition links through aliases, `table` and `Lua.Module<T>` annotations, broad index signatures and unresolved sibling fields.
* `FIX` Restore field types and definitions for sparse numeric keys, index zero and boolean keys on tables and classes.
* `FIX` Keep methods and nested fields added before a return. Discard overwritten values and keep changes to separate factory results independent.
* `FIX` Fix false type errors after guards, fallback expressions and conditional assignments. Preserve boolean results for comparisons and negation while respecting calls that never return.
* `FIX` Lua 5.5 `global` declarations could appear as locals, lose annotations or ignore a custom `_ENV`. Wildcard declarations could trigger a redundant value warning.
* `FIX` Omitted field types in inline records now default to `unknown`. Use `number[]` for an array of numbers, since `{number}` declares a field named `number`.
* `FIX` Check `@type` on table fields and assignments to global subtables. Highlight the offending field when overloads or union members agree on the error.
* `FIX` Fix checks for generic parameter scope, undefined types in fields and base classes, and enums containing values such as `math.huge`.
* `FIX` Avoid false warnings on the first field of a deprecated class, a deprecated module's own exports, empty declaration stubs and native class tables in `@meta` files.
* `FIX` Parse LuaCats descriptions, Markdown links, alias attributes and union choices correctly. Preserve backtick completions containing spaces or parentheses. An `@name` tag no longer interrupts diagnostics.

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

Upgrading from V3? See the [migration guide](https://github.com/LuaLS/lua-language-server/blob/main/doc/README.en.md) or [中文迁移指南](https://github.com/LuaLS/lua-language-server/blob/main/doc/migration.md).

[Changelog for V3 and earlier](https://github.com/LuaLS/lua-language-server/blob/master/changelog.md)
