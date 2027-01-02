# LuaLS V4 · 1. The type system

[Guide](../README.en.md) · [Configuration](../configuration.en.md) · [Metaprogramming](metaprogramming.en.md) · [中文](README.md)

Annotations describe the types of values, arguments and results. LuaLS uses them for completion, navigation and diagnostics. They leave runtime values unchanged. When there is too little information to infer a type, LuaLS may fall back to `any`.

[Reading order](#reading-order) · [Annotation reference](#annotation-reference)

## Quick start

Use `@param` for the parameter type and `@return` for the return type.

```lua
---@param text string
---@return integer
local function byteCount(text)
    return #text
end

local size = byteCount('hello')
--    ^^^^
--    integer

byteCount(123)
--        ^^^
--        Warning: expected string, got integer (type-param-mismatch)
```

### Annotations in long comments

Start a Lua long comment with a single `@` and a recognized LuaCats tag. Use one annotation per comment. Adjacent annotations can share a line or appear on consecutive lines.

```lua
--[[@generic T]] --[[@param x T]] --[[@return T]]
local function identity(x) return x end
```

To annotate several locals in one declaration, put `@type` after each name. When the type ends in `]`, use a long bracket with an equals sign to keep the comment from closing early.

```lua
local width --[[@type integer]], name --[[@type string]]
local names --[=[@type string[]]=]
```

## Values and type operators

### Built-in types

| Type | Meaning |
| --- | --- |
| `nil` | The single value `nil` |
| `boolean` | Either `true` or `false` |
| `number` | A number, including integers and floating-point numbers |
| `integer` | An integer |
| `float` | A floating-point number |
| `string` | A string |
| `table` | A table |
| `function` | A function |
| `thread` | A coroutine, such as the result of `coroutine.create` |

Sometimes all you need to know is whether a value can be `nil` or how it behaves in a condition.

| Type | Meaning |
| --- | --- |
| `any` | Any value, including `nil` |
| `unknown` | Any value except `nil`, including `false` |
| `truly` | Any truthy value, including zero and the empty string |
| `falsy` | A falsy value, either `false` or `nil` |
| `never` | The empty type. No value has this type. |

These types are useful when describing C libraries or LuaJIT code.

| Type | Meaning |
| --- | --- |
| `userdata` | An object created by C code, such as a file handle |
| `lightuserdata` | A C pointer represented as light userdata |
| `cdata` | LuaJIT C data, including long integers and imaginary numbers |
| `imaginary` | A LuaJIT imaginary number |

### The question mark `?`

Append `?` to a type to include `nil`. For example, `string?` is short for `string | nil`.

Append `?` to a parameter or field name to let callers omit the argument or leave the field out of the table.

```lua
---@param user { name?: string }
---@param fallback? string
---@return string?
local function getName(user, fallback)
    return user.name or fallback
end

local name = getName({})
--    ^^^^
--    string?
```

### Type guesses

A tilde (`~`) in a hover means LuaLS guessed that type.

For example, calling `sub` suggests that `s` is a string, so LuaLS offers other string methods.

```lua
local function trim(s) -- s: string~
    return s:sub(2)    --> string~
end
```

LuaLS uses guesses for completion, hover and parameter hints. Type checking uses only the known parts of a type.

#### Question marks and tildes

With `?` the value can be `nil`. With `?~` only the `nil` part is a guess.

For example, `tonumber` converts a hexadecimal string to an integer and returns `nil` if conversion fails.

```lua
---@param text string
local function readByte(text)
    local n = tonumber(text, 16) --> integer?~
    return string.char(n)        -- With integer?, LuaLS would suggest checking for nil first
end
```

Here is what LuaLS checks in assignments, arguments and return values.

| Hover | Known | Guessed |
| --- | --- | --- |
| `string?` | `string`, `nil` | None |
| `string?~` | `string` | `nil` |
| `(string?)~` | None | `string`, `nil` |
| `string~?` | `nil` | `string` |

💡 In `string?~[]` an element might be `nil`. In `string[]?~` the array itself might be `nil`.

### How do `any` and `unknown?` differ?

Both accept any value, including `nil`. Before you read a field on an `unknown?` value, LuaLS prompts you to check for `nil`. It skips this check for `any`.

```lua
---@param a any
---@param b unknown?
local function run(a, b)
    a.run()
    b.run()
--  ^
--  Possibly nil (type-need-check-nil)

    if b ~= nil then
        b.run()
--      ^
--      unknown
    end
end
```

### Literal types

`string` represents any string. The literal type `'read'` represents just that string. You can also use numbers and booleans as types.

```lua
---@type 'read'
local mode = 'read'

---@type 200
local status = 200

---@type true
local enabled = true
```

### Unions

Join types with `|` to accept any of them. For example, you can look up a player by ID or name.

```lua
---@param player integer | string
local function findPlayer(player) end

findPlayer(42)
findPlayer('Alice')
```

List the possible values directly to offer them as completions while the caller types.

```lua
---@param mode 'read' | 'write' | 'append'
local function open(mode) end

open('')
--    ^ Suggestions: read, write, append
```

For more ways to use `|`, see [Argument completion](advanced.en.md#argument-completion).

Give a type a name with [`@alias`](class.en.md#type-aliases) to reuse it in other annotations.

### Intersections

Use `&` to intersect two table types. The result includes the fields from both.

```lua
---@alias Point { x: integer } & { y: integer }
--        ^^^^^
--        { x: integer, y: integer }
```

When both tables have a field with the same name, LuaLS intersects its two types.

```lua
---@alias A { x: integer? } & { x: integer } -- { x: integer }
---@alias B { x: string }   & { x: integer } -- { x: never }
```

### Differences

```lua
---@alias Active ('ready' | 'busy' | 'closed') - 'closed'
--        ^^^^^^
--        'ready' | 'busy'
```

From highest to lowest precedence, the operators are `-`, `&` and `|`. Use parentheses to change the order.

### Tables

List field names and their types inside `{}`.

```lua
---@alias Player { name: string, score: integer }
---@type Player
local player = { name = 'Alice', score = 42 }
```

You can put a key type in square brackets. For example, a team has a name and uses integer indices for its members.

```lua
---@alias Team { name: string, [integer]: Player }
---@type Team
local team = { name = 'Blue', [1] = player }
```

A field with no explicit type defaults to `unknown`.

```lua
---@alias Data { id, note?, [integer] }
--        ^^^^
--        { id: unknown, note?: unknown, [integer]: unknown }
```

💡 **Set a default field type**

Use `[any]` to set the type of all other fields.

```lua
---@type { timeout: integer, [any]: boolean }
local options = { timeout = 3, debug = true, retry = false }
--                ^^^^^^^      ^^^^^         ^^^^^
--                integer      boolean       boolean
```

💡 **Allow only the listed fields**

Set the default type to `never` to limit the table to the fields you list.

```lua
---@type { timeout: integer, [any]: never }
local options = { timeout = 3 } -- Only timeout is allowed
```

Combine an index signature with the fallback to restrict both keys and values. The dictionary can omit any of the allowed keys.

```lua
---@alias State 'ready' | 'running'
---@type { [State]: number, [any]: never }
local scores = { ready = 1 }
scores = { running = false } -- Expected a number
scores = { other = 2 }       -- Key not allowed
```

### Arrays

Append `[]` to the element type to describe an array.

```lua
---@alias Players Player[] -- Each element is a Player
```

You can start an array with an empty table and add named fields alongside its elements. A nonempty record with only named fields or a dictionary with only string keys cannot serve as an array. To name an array type and add fields, let a class extend the array.

```lua
---@class Team: Player[]
---@field name string
```

💡 **Check an array element for nil**

Add `?` to the element type if you want LuaLS to prompt you to check for `nil` before reading a field.

```lua
---@param players Player?[]
local function show(players)
    local player = players[1] -- Player?
    if player == nil then return end
    print(player.name)        -- player is a Player
end
```

Put `?` after `[]` if the array itself can be `nil`.

```lua
---@alias OptionalPlayers Player[]? -- Player[] or nil
```

### Dictionaries

The [generic alias](generic.en.md#generics) `table<K, V>` describes a dictionary with keys of type `K` and values of type `V`.

```lua
---@alias Scores table<string, integer>
--        ^^^^^^
--        { [string]: integer }
```

### Tuples

List the element types in order inside square brackets.

```lua
---@alias Entry [string, integer] -- A string followed by an integer
```

A tuple accepts only the declared positions. Both extra elements and undeclared named fields trigger warnings. Use an intersection to declare a named field alongside the tuple.

```lua
---@type Entry
local extra = { 'item', 1, 2 }       -- Extra third element
---@type Entry
local named = { 'item', 1, id = 2 }  -- Undeclared field id

---@type Entry & { id: integer }
local valid = { 'item', 1, id = 2 }
```

LuaLS checks out-of-range reads, writes and appends. Use an array if the list needs to grow or shrink. The type expression `Entry[2]` selects the second element's type, `integer`.

```lua
---@type [integer, integer]
local point = { 10, 20 }
point[3] = 30            -- Out of bounds
table.insert(point, 30)  -- Cannot append to a fixed-length tuple
```

Overloads and generics often combine several types into a tuple or unpack one into parameters or return values. See [Packing and unpacking tuples](function.en.md#packing-and-unpacking-tuples).

### Field lookup

Put a field name or index in square brackets to get its type.

```lua
---@alias Name Player['name']   --> string
---@alias Score Player['score'] --> integer
---@alias First Entry[1]        --> string
```

You can also use a key type. If it matches several fields, the result is a union of their types.

```lua
---@alias Value Player[string] --> string | integer
---@alias Key 'name' | 'score'
---@alias Selected Player[Key] --> string | integer
```

### Witness types

Use `$` to get the type of a variable.

```lua
---@type string
local name

---@type $name
local other -- string
```

You can reuse a function's type the same way.

```lua
---@param x number
---@return string
local function convert(x) end

---@type $convert
local fn

local result = fn(1) --> string
```

### Functions

A function type starts with `fun`. Put parameters in parentheses and return types after the colon.

```lua
---@type fun(player: Player): string, integer
local getInfo

local name, score = getInfo(player) --> string, integer
```

See [Functions](function.en.md) for multiple results, overloads and callbacks.

## Reading order

1. [The type system](#quick-start) covers basic types and type operators, starting with a function annotation.
2. [Classes, fields and aliases](class.en.md) shows how to declare classes, methods, fields and inheritance, and how to name a type.
3. [Functions](function.en.md) covers signatures, callbacks, [parameter inference](function.en.md#parameter-inference) and overloads.
4. [Generics and utility types](generic.en.md) shows how to derive new types and relate return types to arguments.
5. [Type narrowing](narrowing.en.md) uses `narrow` to preserve subclass information and `@narrow` to describe what a function checks.
6. [Modules and loaders](module.en.md) covers sharing types across files and declaring modules and custom loaders.
7. [Advanced annotations](advanced.en.md) covers class factories and custom argument completions.
8. [Metaprogramming](metaprogramming.en.md) uses Lua to compute types, for example to [make fields optional](metaprogramming.en.md#writing-your-own-partial) or [compute multiple results](metaprogramming.en.md#expanding-one-type-into-multiple-return-values).

## Annotation reference

### Types and classes

| Annotation | Purpose | See also |
| --- | --- | --- |
| [`@type`](class.en.md#declaring-a-class) | Set a variable's type | [Tables](#tables) · [Arrays](#arrays) · [Functions](function.en.md#function-types) |
| [`@as`](narrowing.en.md#specifying-an-expression-type) | Specify the type of one expression | Applies to this use only |
| [`@cast`](narrowing.en.md#changing-a-variable-or-field-type) | Change a variable or field type | Add or remove union members |
| [`@alias`](class.en.md#type-aliases) | Name a type | [Unions](#unions) · [Intersections](#intersections) |
| [`@enum`](class.en.md#enums) | Declare an enum from table values or keys | `@enum(key)` uses keys |
| [`@class`](class.en.md#declaring-a-class) | Declare a class | [Inheritance](class.en.md#inheritance) · [Class attributes](class.en.md#annotation-reference) |
| [`@operator`](class.en.md#operator-overloading) | Declare operand and result types | [Operator reference](class.en.md#operator-reference) |
| [`@field`](class.en.md#declaring-a-class) | Declare a field | [Visibility](class.en.md#visibility) · [Read-only fields](class.en.md#read-only-fields) · [Read and write types](class.en.md#separate-read-and-write-types) |
| [`@public`](class.en.md#standalone-visibility-annotations), [`@private`](class.en.md#standalone-visibility-annotations), [`@protected`](class.en.md#standalone-visibility-annotations), [`@package`](class.en.md#standalone-visibility-annotations) | Control member access | [Access rules](class.en.md#visibility) |
| [`@declareclass`](advanced.en.md#declaring-a-class-with-a-function) | Declare a class with a function | [Base classes](advanced.en.md#specifying-a-base-class-at-creation) · [Adding fields](advanced.en.md#adding-fields-to-generated-classes) |

### Function annotations

| Annotation | Purpose | See also |
| --- | --- | --- |
| [`@param`](function.en.md#parameters-and-results) | Set a parameter type | [Optional parameters](function.en.md#optional-parameters) · [Variadic parameters](function.en.md#variadic-parameters) · [Argument completion](advanced.en.md#argument-completion) |
| [`@vararg`](function.en.md#variadic-parameters) | Specify the type of variadic arguments | Also written as `@param ...` |
| [`@return`](function.en.md#multiple-return-values) | Set return types | [Variadic returns](function.en.md#variadic-returns) · [Alternative results](function.en.md#alternative-results) · [Generic packs](generic.en.md#generic-packs) |
| [`@overload`](function.en.md#overloads) | Add call signatures | [Type guards](narrowing.en.md#type-guards-with-overloads) |
| [`@generic`](generic.en.md#generics) | Declare a type parameter | [Utility types](generic.en.md#utility-types) |
| [`@nodiscard`](function.en.md#requiring-callers-to-use-a-result) | Require callers to use a result | [Selected overloads](function.en.md#requiring-a-result-only-for-reads) |
| [`@async`](function.en.md#yielding) | Mark a function that may yield | [Callbacks](function.en.md#callbacks) |
| [`@narrow`](narrowing.en.md#narrowing-arguments) | Describe an argument after a normal return | [Type guards](narrowing.en.md#type-guards-with-overloads) |
| [`@reads`](narrowing.en.md#narrowing-fields-from-return-values) | Narrow a field based on a return value | [Field names supplied by callers](narrowing.en.md#field-names-supplied-by-callers) |
| [`@writes`](narrowing.en.md#declaring-writes-to-arguments) | Describe which fields a function writes | [Writing a field](narrowing.en.md#writing-one-field) · [Appending elements](narrowing.en.md#writing-your-own-append-function) |

### Modules, versions and diagnostics

| Annotation | Purpose |
| --- | --- |
| [`@import`](module.en.md#importing-types) | Import types from a file or library |
| [`@meta`](module.en.md#module-declarations) | Mark a declaration file and name a module |
| [`@version`](module.en.md#specifying-third-party-library-versions) | Specify which versions provide an API |
| [`@see`](module.en.md#referencing-types-and-members) | Reference a type or member |
| [`@deprecated`](module.en.md#marking-an-api-as-deprecated) | Mark an API as deprecated |
| [`@module` (V3)](module.en.md#annotating-your-own-loader) | Migrate to `Lua.Module` |
| [`@diagnostic`](../configuration.en.md#controlling-diagnostics-with-annotations) | Disable or re-enable diagnostics in code |

### Metaprogramming

| Annotation | Purpose |
| --- | --- |
| [`@@@ alias`](metaprogramming.en.md#computing-types-with-lua) | Define a type alias in Lua |
| [`@value`](metaprogramming.en.md#computing-types-with-lua) | Compute the type of an alias |
| [`@completion`](metaprogramming.en.md#customizing-completion-hover-and-navigation) | Provide completion items |
| [`@hover`](metaprogramming.en.md#customizing-completion-hover-and-navigation) | Provide hover documentation |
| [`@definition`](metaprogramming.en.md#customizing-completion-hover-and-navigation) | Set the Go to Definition target |
| [`@tag`](metaprogramming.en.md#tagging-functions) | Tag a function for a diagnostic rule |
| [`@@@diagnostic`](metaprogramming.en.md#writing-a-diagnostic) | Define a diagnostic rule |
