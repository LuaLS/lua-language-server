# LuaLS V4 metaprogramming

[Migration guide](README.en.md) · [Settings](configuration.en.md) · [Type system](type-system.en.md) · [中文](metaprogramming.md)

A declaration file can use Lua to compute a type. This helps when the result depends on a string, a set of fields or a project file. Use a plain signature for a fixed result. A few fixed cases may only need overloads.

**Compatibility** — Metaprogramming APIs may change during the preview and early V4 releases. When shipping declarations, record the LuaLS version you tested and check the examples again after an update.

**Upgrading from the 4.0.0 preview** — The alias context is now called `lua`. LuaLS no longer provides `c`. Update references in value, hover, definition and completion sections. You can keep your own local names.

## Results based on a key

Suppose a project reads an integer port and a string name through the same function. Save this as `options.lua` in a project directory or a folder listed in `workspace.library`.

```lua
---@meta

--[[@@@ alias(transparent) Option<K>
local key = K:literal()
if key == 'port' then return lua.type 'integer' end
if key == 'name' then return lua.type 'string' end
return lua.type 'any'
]]

---@generic K
---@param key K
---@return Option<K>
function getOption(key) end
```

Use the project's function in another file.

```lua
local port = getOption('port')  -- integer
local name = getOption('name')  -- string
```

1. `@meta` marks a declaration file. The empty function body describes the API. The application does not need to load this file.
2. When the caller passes `'port'`, `K` keeps the string literal type. The return annotation asks for `Option<K>`.
3. LuaLS runs the code in the long comment. `K` is a type node (`Node`). Its `literal` method extracts the literal value. The matching branch returns the integer type. `transparent` shows the result directly in hover.
4. If LuaLS only knows the key is a string, or no key matches, the last line returns `any`. To catch misspelled keys, restrict the parameter to the allowed names.

If LuaLS cannot evaluate a `transparent` alias, hover and completion also show `any`. This only affects the display. The last line above explicitly returns the `any` type.

Lua skips the long comment. LuaLS runs it in a restricted environment. A block can use its type arguments to build new types. It cannot rewrite the project's AST. The declaration supplies the name `Option`. Evaluation cannot register new type names on demand.

## Using type parameters

In the alias body (`@value`), `K`, `lua.args.K` and `lua.args[1]` refer to the same `Node` in this example. Completion lists the parameters and their methods. Hover shows the type. Go to Definition takes you to the parameter in the alias header.

A local variable can shadow a type parameter. If a name is already in use by the host, such as `lua` or `string`, use `lua.args` to look up the argument by name or position. Shared functions and other sections do not inherit these locals.

## Implementing Partial

The built-in `Partial` uses the same mechanism. To avoid a name clash, call this version `Patch`. Put the block in a declaration file.

```lua
--[[@@@ alias(transparent) Patch<T>
local fields = {}
for field in T:fields() do
    fields[#fields+1] = field:optional()
end
return lua.record(fields)
]]
```

The `fields` method yields each field (`Field`) of the input node. The `optional` method creates an optional copy of the field. `lua.record` builds a record from the new list. In the calling file, define the type to update.

```lua
---@class Settings
---@field volume number
---@field muted boolean

---@type Patch<Settings>
local change = { muted = true }
local volume = change.volume  -- number | nil
```

`Settings` still requires `volume`. `Patch<Settings>` allows it to be missing. Add another field to `Settings` and it also appears as an optional field in the patch. Use `required` or `readonly` to create a required or read-only field. Use `matchesKey` to check whether a key matches the field. See the [utility types](../../meta/template/tools.lua).

## Reading fields and tuple slots

The `get` method looks up one type node by key. The key can be a string, an integer or a node representing either. This tuple has two slots, with an explicit `nil` in the second.

```lua
local t = lua.tuple { lua.type 'integer', lua.value(nil) }
local count = t:len()           -- 2
local second = t:get(2)         -- Node (nil)
local value, reason = t:get(3)  -- nil, 'missing'

local item = lua.table { id = lua.type 'integer' }
local items = item:array()
local id = items:get(1):get('id')  -- integer
```

`len` counts all slots in a fixed tuple and returns `nil` when the length is unknown. An explicit `nil` has its own type node. For a missing key, `get` returns `nil` and `'missing'`. If LuaLS cannot determine the result, it returns `nil` and `'unknown'`.

`valueType` returns the type name even when the exact value is unknown. For example, a byte count can have type `integer` without a known value.

`raw` returns a node without field fallbacks. For a union, it takes the original table from each branch. A key found only in a fallback table is missing from the original. Fields keep their `false` values and any possible `nil`.

Use `F:parameters()` to get the full parameter tuple, including the implicit `self` of a colon method. It returns `nil` if the node has no function signature. The global helper `ParamsOf<F>` uses this method. An optional parameter includes `nil` when read by index and keeps its optional marker when spread into a function signature.

```lua
--[[@@@ alias(transparent) CallbackArgs<F: function>
    return F:parameters()
]]
---@alias Handler fun(id: integer, label?: string)
---@alias Listener fun(source: string, ...CallbackArgs<Handler>)
```

Use `Node:slice(first, last)` to keep a range of entries, including both ends. Omit the last index to keep the rest. Each member of a tuple union is sliced separately. With varargs you can keep the full tail or take part of the fixed prefix. If the range depends on an unknown length, the method returns `nil` and the global helper `Slice` falls back to `any[]`.

```lua
--[[@@@ alias(transparent) MethodArgs<F: function>
    local args = F:parameters()
    return args and args:slice(2)
]]
```

Nodes also provide `signature` (which accepts an optional table of options), `fallback` (which takes a base type) and `array`. The context `lua` provides type arguments in `lua.args`, the constructors `lua.type`, `lua.value`, `lua.table`, `lua.tuple`, `lua.record` and `lua.field`, and module and file queries. Existing context functions still work. `lua.member` accepts string keys only. Use `get` for integer indices.

## Marking a type member as a guess

`Node:maybe()` applies the [`~` suffix](type-system.en.md#inferred-hints) to each member. It leaves the original node unchanged. To relax checks for a possible conversion failure, mark only the `nil` member.

```lua
return lua.type('integer') | lua.value(nil):maybe()
```

The result is `integer | nil~`. LuaLS still checks the integer part and keeps the `nil` branch reachable.

## Multiple results

In Lua 5.3 and later, `string.unpack` returns the values described by the format string, followed by the next position.

```lua
local data = string.pack('I2c4', 1, 'Lua!')
local id, text, pos = string.unpack('I2c4', data)
-- id: integer, text: string, pos: integer
```

`I2` reads an integer. `c4` reads four bytes as a string. Remove `c4` and the second result becomes the next position. Try this in the same file.

```lua
local first, nextPos = string.unpack('I2', data)
-- first: integer, nextPos: integer
```

The [library template](../../meta/template/string.lua#L166) uses this signature, shown without the documentation, version and result-use annotations.

```lua
---@generic F: string
---@param fmt F
---@param s string
---@param pos? integer
---@return ...Lua.UnpackResults<F>
function string.unpack(fmt, s, pos) end
```

`Lua.UnpackResults<F>` reads the format and builds a list of result types. It appends an integer for the next position. `lua.tuple` creates a fixed tuple. The leading `...` in the return annotation expands it in order.

The [`select` declaration](../../meta/template/basic.lua) takes its variadic arguments as a tuple. [`Lua.Unpack`](../../meta/template/tools-lua.lua) reads a range of table keys. A negative index counts from the end for `select` and is a literal table key for `unpack`.

```lua
local a, b = select(-2, 1, nil, 'end')       -- nil, 'end'
local x, y = table.unpack({ 1, 2 }, 0, 1)    -- nil, 1
```

If the format is only known as `string`, the declaration returns an array of `any`. An array can only expand at the end. A fixed tuple may have more results after it.

The [pack check](../../meta/template/format.lua) uses the same format parser. It accepts short strings for `c4` and numeric strings for integer fields. `type-invalid-format` marks a bad argument or a format item with no argument. A dynamic format, a format over 4096 bytes or one with more than 256 values falls back to a general signature.

## Checking format arguments

If your logger follows the rules of `string.format`, use `$Format` to name the parameter that holds the format string.

```lua
---@tag $Format fmt
local function log(level, fmt, ...)
    print(level, string.format(fmt, ...))
end

log('info', 'id=%d', '42')
log('info', 'id=%d', false)
```

The first call can convert the string to a number. The second gets `type-invalid-format` on `false`. A missing argument marks the matching format item. `%%` takes no argument. LuaLS uses the project's Lua version and skips the check when the format string is unknown.

## Loading a file

Use `Lua.FileReturns<T>` to give a custom loader the same results as `dofile`.

```lua
---@generic T: Lua.FilePath
---@param path T
---@return ...Lua.FileReturns<T>
local function run(path)
    return dofile(path)
end
```

`lua.fileReturns` checks the first matching file in the caller's workspace. It reads the current snapshot without running the file. It preserves all slots, including a `nil` between two values. No results give an empty tuple. If the file cannot be resolved, the alias allows any number of results. Use `Lua.FileReturn<T>` or `lua.fileReturn` for the first value only.

`loadfile` returns a function on success. Call it to get the file's results. If loading fails, the second result holds the error message.

## Reading several values

```lua
local id, name, score = file:read('n', 'l', 'n')
if id ~= nil and score ~= nil then
    print(id, name, score)
end
```

A read can stop after any successful field. An I/O error returns `nil`, a message and an integer error code. Checking only `score` could accept that error code. Even a whole-file read can fail. Use `*n` and `*l` on Lua 5.1 and 5.2. [Lua.ReadResults](../../meta/template/tools-lua.lua#L464) tracks up to 32 formats. For a longer list or an unknown count, the result has variable length.

## Results from literals

Try this in a UTF-8 file with Lua 5.3 or later. A single code point can take several bytes.

```lua
local bytes = string.len('中')              -- 3
local a, b, c = string.byte('中', 1, -1)   -- 228, 184, 173
local count = utf8.len('中')               -- 1
local point = utf8.codepoint('中')         -- 20013
local value = tonumber('2b', 16)           -- 43
```

Both `string.byte` and `utf8.codepoint` use byte positions. An empty range gives no results. Above 256 results, LuaLS shows a variable number of integers. It checks UTF-8 ranges of up to 4096 bytes. For invalid text, `utf8.len` returns `nil` and the first bad byte position.

`tonumber` can read simple decimal integers or use a base from 2 to 36. LuaLS computes the value for up to 64 bytes of text and an absolute value of at most 16,777,215. For larger numbers, text with a decimal point or an unknown string, the result can still include `nil`.

## Captures in a pattern

```lua
local text = 'Lua 5'
for pos, word in text:gmatch('()(%w+)') do
    print(pos, word)
end
local first, last, name = text:find('(%w+)')
if first then
    print(last, name)
end
```

Empty parentheses capture a position. Other captures give you text. Here `pos` is an integer and `word` is a string. With no captures, `gmatch` yields the full match and a `gsub` callback gets the same text. `find` returns two positions before the captures. Inside the `if` block, `last` is an integer and `name` is a string.

`Lua.PatternCaptures` uses a union of tuples to keep success and failure separate. `match` works the same way. Pass `true` as the fourth argument to `find` to search for plain text. Parentheses then have no special meaning and a match only returns the two positions.

`Lua.PatternCaptures` accepts a string or number as its pattern. `Lua.PatternMode` offers four choices, `'find'`, `'match'`, `'iterate'` and `'replace'`. The optional plain search flag defaults to `false`. The starting index defaults to `1`.

If a capture contains only `%d`, `%d+`, `[0-9]` or `[0-9]+`, a match gives you a `Lua.DigitString`. It inherits the methods of `string`.

```lua
local count, cap = text:match('^(%d+)#(%d+)$')
if count then
    local value = tonumber(cap)  -- number
end
```

Checking `count` also tells LuaLS that `cap` contains at least one digit and nothing else. The result is a `number`. A long string of digits may be too large for an integer. With `%d*` the capture can be empty, so the result can still be `nil`.

## Execution and resources

- LuaLS analyzes project code and metaprogramming separately. Blocks use Lua 5.5 with restricted host APIs. The project's `runtime.version` selects the Lua version for application code.
- Declare names statically. Blocks can build anonymous records, arrays and tuples. Once a type is passed to the engine it is immutable. Build a new type to change it.
- `workspace:readServerText` reads the text seen by LuaLS, including unsaved edits. `workspace:readDiskBytes` reads raw bytes from disk. Check the result for a failed read.
- In a [virtual workspace](configuration.en.md#virtual-workspaces), relative paths start at the current project root. Reads may reach other files under the root opened by the editor. Reading a resource does not add Lua files to the project. External libraries can also read resources under their own root.
- Check the block that reported a syntax or runtime error. A static type diagnostic alone does not stop execution. Test with a known literal and then with an unknown key.
- `Lua.codeLens.metaprogram` shows execution counts and timing above each block. CPU time counts active work. Wall time also includes waits. Viewing the numbers does not run the code.

## Examples in the standard library

You can use [global tools](../../meta/template/tools.lua) and [tools with the `Lua.` prefix](../../meta/template/tools-lua.lua) in your annotations. For example, `Lua.DebugInfoFor` still works when `debug` is off. This does not enable `debug.getinfo`. The fields and results still follow your Lua version.

| Task | Example |
| --- | --- |
| Visit, select or change fields | [`Partial`, `Pick` and `Readonly`](../../meta/template/tools.lua) |
| Resolve modules, definitions and hover | [`Lua.Module` and `Lua.ModName`](../../meta/template/tools-lua.lua) |
| Load files by path | [`Lua.FilePath` and `Lua.FileReturns<T>`](../../meta/template/tools-lua.lua) use `lua.findFiles`, `lua.completeFiles` and `lua.fileReturns` |
| Look up missing fields in another type | [`Lua.WithFallback`](../../meta/template/tools-lua.lua) |
| Select the remaining arguments | [`Lua.Select`](../../meta/template/tools-lua.lua#L346) |
| Build results from a format string | [`Lua.UnpackResults`](../../meta/template/tools-lua.lua#L317) |
| Infer captures and callback parameters | [`Lua.PatternCaptures`](../../meta/template/tools-lua.lua#L138) |
| Select fields by `debug.getinfo` options | [`Lua.DebugInfoFor`](../../meta/template/tools-lua.lua#L425) |
| Build a tuple from a byte range | [`Lua.StringBytes`](../../meta/template/tools-lua.lua#L328), [`Lua.Utf8Results`](../../meta/template/tools-lua.lua#L505) |
| Read an integer in a given base | [`Lua.NumberFromText`](../../meta/template/tools-lua.lua#L368) |
