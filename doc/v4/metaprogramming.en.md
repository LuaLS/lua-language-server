# LuaLS V4 metaprogramming

[Migration guide](README.en.md) · [Settings](configuration.en.md) · [Type system](type-system.en.md) · [中文](metaprogramming.md)

A declaration file can use Lua to compute a type. This helps when the result depends on a string, a set of fields or a project file. Use a plain signature for a fixed result. A few fixed cases may only need overloads.

**Compatibility** — Metaprogramming APIs may change during the preview and early V4 releases. When shipping declarations, record the LuaLS version you tested and check the examples again after an update.

## Results based on a key

Suppose a project reads an integer port and a string name through the same function. Save this as `options.lua` in a project directory or a folder listed in `workspace.library`.

```lua
---@meta

--[[@@@ alias(transparent) Option<K>
local key = c.literal(c.args.K)
if key == 'port' then return c.type 'integer' end
if key == 'name' then return c.type 'string' end
return c.type 'any'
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
3. LuaLS runs the code in the long comment. `c.args.K` is a type. `c.literal` extracts its literal value. The matching branch returns the integer type. `transparent` shows the result directly in hover.
4. If LuaLS only knows the key is a string, or no key matches, the last line returns `any`. To catch misspelled keys, restrict the parameter to the allowed names.

Lua skips the long comment. LuaLS runs it in a restricted environment. A block can use its type arguments to build new types. It cannot rewrite the project's AST. The declaration supplies the name `Option`. Evaluation cannot register new type names on demand.

## Implementing Partial

The built-in `Partial` uses the same mechanism. To avoid a name clash, call this version `Patch`. Put the block in a declaration file.

```lua
--[[@@@ alias(transparent) Patch<T>
local fields = {}
for field in c.fields(c.args.T) do
    fields[#fields+1] = c.optional(field)
end
return c.record(fields)
]]
```

`c.fields` visits the fields of the input type. `c.optional` creates an optional field. `c.record` builds a record from the new list. In the calling file, define the type to update.

```lua
---@class Settings
---@field volume number
---@field muted boolean

---@type Patch<Settings>
local change = { muted = true }
local volume = change.volume  -- number | nil
```

`Settings` still requires `volume`. `Patch<Settings>` allows it to be missing. Add another field to `Settings` and it also appears as an optional field in the patch. Use `c.readonly` in place of `c.optional` for read-only fields. See the [utility types](../../meta/template/tools.lua).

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

The [library template](../../meta/template/string.lua#L157) uses this signature, shown without the documentation, version and result-use annotations.

```lua
---@generic F: string
---@param fmt F
---@param s string
---@param pos? integer
---@return ...Lua.UnpackResults<F>
function string.unpack(fmt, s, pos) end
```

`Lua.UnpackResults<F>` reads the format and builds a list of result types. It appends an integer for the next position. `c.tuple` creates a fixed tuple. The leading `...` in the return annotation expands it in order.

If the format is only known as `string`, the declaration returns an array of `any`. An array can only expand at the end. A fixed tuple may have more results after it.

## Execution and resources

- LuaLS analyzes project code and metaprogramming separately. Blocks use Lua 5.5 with restricted host APIs. The project's `runtime.version` selects the Lua version for application code.
- Declare names statically. Blocks can build anonymous records, arrays and tuples. Once a type is passed to the engine it is immutable. Build a new type to change it.
- `workspace:readServerText` reads the text seen by LuaLS, including unsaved edits. `workspace:readDiskBytes` reads raw bytes from disk. Check the result for a failed read.
- In a [virtual workspace](configuration.en.md#virtual-workspaces), relative paths start at the current project root. Reads may reach other files under the root opened by the editor. Reading a resource does not add Lua files to the project. External libraries can also read resources under their own root.
- Check the block that reported a syntax or runtime error. A static type diagnostic alone does not stop execution. Test with a known literal and then with an unknown key.

## Examples in the standard library

| Task | Example |
| --- | --- |
| Visit, select or change fields | [`Partial`, `Pick` and `Readonly`](../../meta/template/tools.lua) |
| Resolve modules, definitions and hover | [`Lua.Module` and `Lua.ModName`](../../meta/template/tools.lua) |
| Load files by path | [`Lua.FilePath` and `Lua.FileReturn<T>`](../../meta/template/tools.lua) use `c.findFiles`, `c.completeFiles` and `c.fileReturn` |
| Look up missing fields in another type | [`Lua.WithFallback`](../../meta/template/tools.lua) |
| Build results from a format string | [`Lua.UnpackResults`](../../meta/template/string.lua#L157) |
