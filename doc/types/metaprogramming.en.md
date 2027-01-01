# LuaLS V4 · 8. Metaprogramming

[Guide](../README.en.md) · [Type system](README.en.md) · [中文](metaprogramming.md)

Write Lua code to compute types or customize completion, hover information and navigation.

For example, `splitWords` splits a string on whitespace. As you edit, LuaLS can work out how many words the resulting array contains and what each word is.

```lua
local words = splitWords('hello Lua') --> ['hello', 'Lua']
local first = words[1]               --> 'hello'
local last  = words[2]               --> 'Lua'
```

| Task | Syntax |
| --- | --- |
| [Compute a type alias](#computing-types-with-lua) | `@@@ alias`, `@value` |
| [Access type arguments](#accessing-type-arguments) | `lua.args`, `literal` |
| [Modify fields](#writing-your-own-partial) | `fields`, `optional`, `lua.record` |
| [Read fields and tuples](#reading-fields-and-tuples) | `get`, `len`, `slice` |
| [Mark a guessed type](#marking-a-guessed-member-of-a-union) | `maybe` |
| [Compute multiple return types from arguments](#expanding-one-type-into-multiple-return-values) | `lua.tuple` |
| [Customize completion, hover and navigation](#customizing-completion-hover-and-navigation) | `@completion`, `@hover`, `@definition` |
| [Tag functions](#tagging-functions) and [write diagnostics](#writing-a-diagnostic) | `@tag`, `@@@diagnostic` |
| [Reuse built-in tags](#reusing-built-in-tags) | `Lua.Format`, `Lua.Pack` |

## Computing types with Lua

You can write metaprogramming code in an ordinary Lua file or a [declaration file](module.en.md#module-declarations).

LuaLS represents types as `Node` objects. For example, `S` below is a `Node`. Its `literal` method extracts a string literal.

Define a [generic alias](generic.en.md#generic-aliases) with `@@@ alias`. LuaLS runs the code under `@value` and uses its result as the alias's type. This example combines the literal types of the words into a [tuple](README.en.md#tuples).

```lua
--[[@@@ alias(transparent) Words<S: string>
@value
    -- For Words<'hello Lua'>
    local text = S:literal()  -- Extract the string 'hello Lua' from the literal type
    if not text then         -- Can't extract a string literal?
        return lua.type('string'):array()  -- Return string[]
    end

    local words = {}  -- Store the word types in order
    for word in text:gmatch('%S+') do  -- Get 'hello', then 'Lua'
        words[#words + 1] = lua.value(word)  -- Wrap the word in a Node
    end
    return lua.tuple(words)  -- Build the tuple type ['hello', 'Lua']
]]
```

💡 If `@value` is the only section in the alias, you can omit the `@value` marker.

```lua
Words<'hello Lua'>  --> ['hello', 'Lua']
Words<'a  b  c'>    --> ['a', 'b', 'c']
Words<string>       --> string[]
```

Now use `Words` as the return type of `splitWords`. The example omits the function body.

```lua
---@generic S: string
---@param text S
---@return Words<S>
function splitWords(text) end
```

💡 [`transparent`](class.en.md#transparent-aliases-transparent) displays the computed type on hover. LuaLS runs the code in the long comment. Your project calls your own `splitWords` at runtime.

## Accessing type arguments

Inside `@value`, refer to type arguments by name or look them up in `lua.args`.

```lua
-- When evaluating Words<'hello Lua'>
S:literal()           --> 'hello Lua'
lua.args.S:literal()  --> 'hello Lua'
lua.args[1]:literal() --> 'hello Lua'
```

### Types and literals

Use `lua.type` to look up a type by name and `lua.value` to get the [literal type](README.en.md#literal-types) of a value.

```lua
lua.type('string')  --> string
lua.value('string') --> 'string'
lua.value(42)       --> 42
```

Going the other way, use `literal` to get the value and `valueType` to inspect its type.

```lua
local word = lua.value('Lua')
word:literal()   --> 'Lua'
word:valueType() --> 'string'
```

💡 Type `lua.` or `S:` to see available fields and methods in your editor. You can also jump to their declarations.

## Writing your own Partial

The [utility type](generic.en.md#utility-types) `Partial` makes every field optional. Let's write our own version called `Patch`.

```lua
Patch<{ x: number, y: number }> --> { x?: number, y?: number }
```

Iterate over the fields with `fields`, make each one optional with `optional` and build a new table type with `lua.record`.

```lua
--[[@@@ alias(transparent) Patch<T: table>
    local fields = {}
    for field in T:fields() do
        fields[#fields + 1] = field:optional()
    end
    return lua.record(fields)
]]
```

💡 Replace `optional` with `required` for required fields or `readonly` for read-only fields. To select specific fields, use `matchesKey` as in [`Pick`](../../meta/template/tools.lua#L50).

## Reading fields and tuples

### Looking up a field

Create a table type with `lua.table` and get a field's type with `get`.

```lua
local player = lua.table {
    name = lua.type 'string',
    score = lua.type 'integer',
}

player:get('name')  --> string
player:get('score') --> integer
```

Use `array` to get the corresponding array type.

```lua
local players = player:array()
players:get(1):get('name') --> string
```

💡 If you set a fallback table with `fallback`, call `raw` first to look up fields only in the original table.

### Reading tuple elements

Create a tuple with `lua.tuple`, get its length with `len` and read the type at a given position with `get`.

```lua
local pair = lua.tuple { lua.type 'integer', lua.value(nil) }

pair:len()  --> 2
pair:get(1) --> integer
pair:get(2) --> The type node for nil
pair:get(3) --> nil, 'missing'
```

You can also use `len` and `slice` on records whose numeric keys run from 1 without gaps. Each entry must be required and known to be non-nil. A slice of such a record is a tuple.

### Getting function parameters

Use `parameters` to get a tuple of function parameters and `slice` to take a section of it. This is how [`ParamsOf` and `Slice`](generic.en.md#getting-a-functions-parameter-types) work.

For example, a method defined with a colon takes `self` first. Start at the second element to skip it.

```lua
--[[@@@ alias(transparent) MethodArgs<F: function>
    local args = F:parameters()
    return args?:slice(2)
]]
```

```lua
MethodArgs<fun(self: Player, score: integer)> --> [integer]
```

💡 Metaprogramming supports optional chaining. Here `?:` calls the method if `args` is present and returns `nil` if `args` is `nil`.

## Marking a guessed member of a union

Use `maybe` to mark a type with [`~`](README.en.md#type-guesses). For example, if a conversion produces an integer but might fail, you can mark just `nil` with `~`.

```lua
local result = lua.type('integer') | lua.value(nil):maybe()
--    ^^^^^^
--    integer | nil~
```

## Expanding one type into multiple return values

Combine return types into a tuple with `lua.tuple`, then [unpack it](function.en.md#packing-and-unpacking-tuples) with `...`.

For example, `string.unpack`, available since Lua 5.3, reads several values according to a format string and returns the next read position last.

```lua
local data = string.pack('I2c4', 1, 'Lua!')
local id, pos = string.unpack('I2', data)         --> integer, integer
local id, text, pos = string.unpack('I2c4', data) --> integer, string, integer
```

`I2` reads an integer and `c4` reads a four-byte string. [`Lua.UnpackResults`](../../meta/template/tools-lua.lua#L332) puts these types in order and appends an `integer` for the position.

```lua
Lua.UnpackResults<'I2'>   --> [integer, integer]
Lua.UnpackResults<'I2c4'> --> [integer, string, integer]
```

Here is a simplified declaration of [`string.unpack`](../../meta/template/string.lua#L172).

```lua
---@generic F: string
---@param fmt F
---@param s string
---@param pos? integer
---@return ...Lua.UnpackResults<F>
function string.unpack(fmt, s, pos) end
```

## Customizing completion, hover and navigation

Add `@completion` to a type alias to choose which suggestions the editor shows.

For example, to suggest option names in calls to `getOption`, first define `OptionName`.

```lua
--[[@@@ alias OptionName string
@completion
    return {
        { label = 'port' },
        { label = 'name' },
    }
]]
```

Then annotate the parameter of `getOption` with `OptionName`.

```lua
---@param key OptionName
function getOption(key) end
```

```lua
getOption('')
--         ^ suggests port and name
```

In the same alias, use `@hover` to provide documentation and `@definition` to set the target of Go to Definition.

For example, this alias looks up a definition by module name. `lua.text` contains the current string.

```lua
--[[@@@ alias ModuleName string
@hover
    return { label = 'Module', description = lua.text }
@definition
    return lua.findModules(lua.text):map(lua.definition)
]]
```

💡 For a [custom loader](module.en.md#annotating-your-own-loader), use the built-in [`Lua.ModName`](../../meta/template/tools-lua.lua#L119). It also suggests module names based on the text already entered in `lua.prefix`.

## Tagging functions

Use `@tag` to tag a function. In a diagnostic rule, use `functionsWithTag` to find tagged functions and `callsWithTag` to find their call sites.

### Writing a diagnostic

Suppose we want LuaLS to check that the volume passed to `setVolume` is between 0 and 100.

```lua
---@tag MyLib.Range volume 0 100
local function setVolume(volume) end
```

`MyLib.Range` is the tag name. LuaLS skips the whitespace after the name and stores the rest of the line verbatim in `tag.text`. Here it contains `volume 0 100`.

Define a rule with `@@@diagnostic`. The diagnostic name is `out-of-range` and `status = 'Any'` enables it for all files.

```lua
--[[@@@diagnostic out-of-range { status = 'Any' }
    for call, tag in callsWithTag('MyLib.Range') do
        -- Extract the parameter name and bounds from 'volume 0 100'
        local name, min, max = tag.text:match('^(%S+)%s+(%d+)%s+(%d+)$')
        if name then
            local arg = call:arg(name)       -- Find the argument passed to volume
            local value = arg?:viewLiteral() -- Get its literal value
            if type(value) == 'number' and (value < tonumber(min) or value > tonumber(max)) then
                push(arg:range(), 'Expected a value between ' .. min .. ' and ' .. max)
            end
        end
    end
]]
```

```lua
setVolume(120)
--        ^^^ Expected a value between 0 and 100
```

### Reusing built-in tags

Built-in tags start with `Lua.`. Apply one to your function to reuse its checks. For custom tags, use your library name as a prefix, as in `MyLib.Range`.

| Tag | Standard library function | Checks |
| --- | --- | --- |
| `Lua.Format` | `string.format` | Matches arguments to the format string. For example, `%d` takes an integer |
| `Lua.Pack` | `string.pack` | Checks binary packing formats and arguments. For example, `B` takes an integer from 0 to 255 |

If your logger formats messages with `string.format`, use `Lua.Format` to identify the format string parameter.

```lua
---@tag Lua.Format fmt
local function log(level, fmt, ...) end

log('info', 'id=%d', 42)    -- %d takes an integer
log('info', 'id=%d', false) -- type-invalid-format on false
```

## Reading file return values

Use `lua.fileReturn` for the type of the first value a file returns and `lua.fileReturns` for a tuple of all its return types.

```lua
-- config/game.lua
return 1280, 720
```

```lua
lua.fileReturn('config/game.lua')  --> 1280
lua.fileReturns('config/game.lua') --> [1280, 720]
```

LuaLS infers types directly from the source. To annotate your own loader, see [Loading by file path](module.en.md#loading-by-file-path).

## Metaprogramming in the standard library

### Reading several values at once

[`Lua.ReadResults`](../../meta/template/tools-lua.lua#L480) infers each return type from the formats passed to `file:read`.

```lua
local id, name, score = file:read('n', 'l', 'n')
if id ~= nil and score ~= nil then
    -- id: number, name: string, score: number
end
```

💡 On error, `file:read` returns `nil`, an error message and an error code. Checking both `id` and `score` keeps you from treating an error code as a score.

### Computing results from literals

When the arguments are literals, LuaLS can compute exact return values. In this UTF-8 file, the character “中” occupies three bytes.

```lua
string.len('中')         --> 3
string.byte('中', 1, -1) --> 228, 184, 173
utf8.len('中')           --> 1
utf8.codepoint('中')     --> 20013
tonumber('2b', 16)       --> 43
```

### Captures in patterns

[`Lua.PatternCaptures`](../../meta/template/tools-lua.lua#L152) infers capture types from parentheses in a pattern. Empty parentheses capture a position. Other parentheses capture text.

```lua
local text = 'Lua 5'
for pos, word in text:gmatch('()(%w+)') do
    -- pos: integer, word: string
end

local first, last, word = text:find('(%w+)')
if first then
    -- first: integer, last: integer, word: string
end
```

LuaLS marks captures that always contain digits only as `Lua.DigitString`. For example, `%d+` matches one or more digits.

```lua
local text = '3#10'
local count, cap = text:match('^(%d+)#(%d+)$')
if count then
    -- cap: Lua.DigitString
    local value = tonumber(cap) --> number
end
```

## Execution environment

💡 The metaprogramming API may change during the preview and early V4 releases. When publishing a declaration library, list the LuaLS versions you tested.

LuaLS runs metaprogramming code in Lua 5.5 regardless of your project settings.

Metaprogramming code runs in a restricted environment.

- You can use basic functions such as `pairs` and `type` and selected functions from `string`, `table`, `math` and `utf8`.
- Project globals and module loading with `require` are unavailable.
- The environment excludes `io`, `os` and `debug`. Use `workspace` to read project files. Writing files and executing system commands are disabled.

See the [metaprogramming API declarations](../../meta/metaprogram.lua) for types, methods and parameters.

### Reading project files

| Method | What it reads |
| --- | --- |
| `workspace:readServerText` | Text in the editor, including unsaved changes |
| `workspace:readDiskBytes` | Raw bytes on disk |

In a [virtual workspace](../configuration.en.md#virtual-workspaces), relative paths start at the current subproject root. Metaprogramming code can read resources throughout the workspace. External libraries can also read resources in their own directories.

### Checking execution time

Enable `Lua.codeLens.metaprogram` to see the execution count, CPU time and elapsed time above metaprogramming code. Elapsed time includes time spent waiting.

## Examples in built-in declarations

Follow a type name to see its implementation.

| Task | Built-in declarations |
| --- | --- |
| Iterate over, filter or modify fields | [`Partial`](../../meta/template/tools.lua#L23), [`Pick`](../../meta/template/tools.lua#L50), [`Readonly`](../../meta/template/tools.lua#L41) |
| Get function parameters or slice a tuple | [`ParamsOf`](../../meta/template/tools.lua#L10), [`Slice`](../../meta/template/tools.lua#L15) |
| Specify fallback fields for a table | [`Lua.WithFallback`](../../meta/template/tools-lua.lua#L49) |
| Complete module names, jump to modules and get return types | [`Lua.ModName`](../../meta/template/tools-lua.lua#L119), [`Lua.Module`](../../meta/template/tools-lua.lua#L64) |
| Complete file paths and get file return values | [`Lua.FilePath`](../../meta/template/tools-lua.lua#L90), [`Lua.FileReturns`](../../meta/template/tools-lua.lua#L74) |
| Get remaining arguments from a given position | [`Lua.Select`](../../meta/template/tools-lua.lua#L363) |
| Get a range of table elements by index | [`Lua.Unpack`](../../meta/template/tools-lua.lua#L11) |
| Build return types from a format string | [`Lua.UnpackResults`](../../meta/template/tools-lua.lua#L332) |
| Infer captures and callback parameters from a pattern | [`Lua.PatternCaptures`](../../meta/template/tools-lua.lua#L152) |
| Select fields based on `debug.getinfo` options | [`Lua.DebugInfoFor`](../../meta/template/tools-lua.lua#L440) |
| Build a return tuple from a byte range | [`Lua.StringBytes`](../../meta/template/tools-lua.lua#L344), [`Lua.UTF8Results`](../../meta/template/tools-lua.lua#L522) |
| Convert an integer literal in a given base | [`Lua.NumberFromText`](../../meta/template/tools-lua.lua#L380) |
