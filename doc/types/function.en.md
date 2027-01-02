# LuaLS V4 · 3. Functions

[Guide](../README.en.md) · [Type system](README.en.md) · [中文](function.md)

[Annotation reference](#annotation-reference) · [Parameters and results](#parameters-and-results) · [Overloads](#overloads) · [Callbacks](#callbacks) · [Parameter inference](#parameter-inference) · [Table parameters](#table-parameters) · [Argument completion](advanced.en.md#argument-completion)

## Annotation reference

| Annotation | Purpose |
| --- | --- |
| [`@param`](#parameters-and-results) | Specify a parameter type |
| [`@vararg`](#variadic-parameters) | Specify the type of variadic arguments |
| [`@return`](#multiple-return-values) | Specify a return type |
| [`@overload`](#overloads) | Add another call signature |
| [`@nodiscard`](#requiring-callers-to-use-a-result) | Require callers to use the result |
| [`@async`](#yielding) | Mark a function that may yield |
| [`@generic`](generic.en.md#generics) | Declare a type parameter |
| [`@narrow`](narrowing.en.md#narrowing-arguments) | Specify an argument's type after a normal return |
| [`@reads`](narrowing.en.md#narrowing-fields-from-return-values) | Narrow a field based on a return value |
| [`@writes`](narrowing.en.md#declaring-writes-to-arguments) | Describe which fields the function writes |

| `@param` attribute | Purpose |
| --- | --- |
| [`readonly`](#read-only-parameters) | Read fields without modifying them |
| [`mutable`](#mutable-parameters) | Allow a function to change fields or clear an array |
| [`deferred`](#deferred-callbacks) | Allow a callback to run later |

💡 Expand the function's hover to see these attributes on its parameters.

## Parameters and results

Place the cursor on a function header without a signature and choose **Add function annotations** from the refactoring menu. LuaLS inserts the parameters and inferred return types above the function. To edit each type as you go, type `---` on the preceding line and select the `@param;@return` completion.

Use `@param` for parameter types and `@return` for return types.

```lua
---@param text string
---@return integer
local function byteCount(text)
    return #text
end

local size = byteCount('hello') -- integer
```

### Optional parameters

Put `?` after the parameter name or its type. Either way, callers can omit the argument or pass `nil`. Inside the function, account for `nil` before using the parameter.

```lua
---@param name string
---@param title? string
local function greet(name, title)
    print((title or '') .. name)
end

greet('Alice')
greet('Alice', 'Dr. ')
```

If the function supplies a default, write it after the parameter type. LuaLS shows it in hovers, signature help and completion details.

```lua
---@param age integer = 18
local function create(age)
    age = age or 18
    return age + 1
end

create()
```

All three parameters below are optional and can be `nil` on entry. The annotation documents a default. LuaLS neither evaluates the expression nor checks its type. Handle omitted arguments in the function itself.

```lua
---@param a? integer
---@param b integer = 18
---@param c integer?
local function compare(a, b, c) end
```

Function types and overloads also support defaults.

```lua
---@type fun(limit: integer = 10)
local list

---@overload fun(name: string, limit: integer = 10)
local function search(...) end
```

Defaults can be numbers, strings, booleans, `nil`, empty tables, names or dotted names. Wrap other expressions in backticks. LuaLS omits the backticks in hints.

```lua
---@param start number = `os.clock()`
```

### Variadic parameters

Write `...` after `@param` to specify the type of each extra argument.

```lua
---@param ... string
local function log(...)
    print(...)
end

log('ready')
log('player', 'joined')
```

💡 LuaLS still supports `@vararg` for compatibility. You can also declare `log` like this.

```lua
---@vararg string
local function log(...) end
```

### Multiple return values

Write one `@return` per value, in order. You can also name each result.

```lua
---@param player { name: string, score: integer }
---@return string name
---@return integer score
local function getInfo(player)
    return player.name, player.score
end

local name, score = getInfo({ name = 'Alice', score = 10 }) -- string, integer
```

For types alone, use a comma-separated list on one line.

```lua
---@return string, integer
```

### Function types

Use `fun` with parameters in parentheses and return types after the colon.

```lua
---@type fun(id: integer): string, integer
local getInfo

local name, score = getInfo(1) -- string, integer
```

💡 **Annotating several variables**

LuaLS treats comma-separated types after the colon as return types. To give the next variable its own type, wrap the function type in parentheses.

```lua
---@type (fun(): string), integer
local read, count -- read is a function, count is an integer
```

### Packing and unpacking tuples

Use `[]` to pack types into a tuple and `...` to unpack a tuple into parameters or return values.

```lua
fun(pair: [string, integer]) -- Takes one tuple
fun(...[string, integer])    -- Takes two arguments

fun(): [string, integer]     -- Returns one tuple
fun(): ...[string, integer]  -- Returns two values
```

For a variable number of arguments, see [Capturing a parameter pack](generic.en.md#capturing-a-parameter-pack).

### Variadic returns

Use `...:` to repeat the same type zero or more times.

```lua
fun(): ...: string            -- Zero or more strings
fun(): ...: [string, integer] -- Zero or more tuples
```

⚠️ Watch the colon. Without it, `...` unpacks the tuple into two return values.

```lua
fun(): ...[string, integer] -- Equivalent to fun(): string, integer
```

A fixed-length tuple can expand in the middle of a list. Expand a variable-length array at the end. See [string.unpack](metaprogramming.en.md#expanding-one-type-into-multiple-return-values) for an example.

💡 For compatibility with V3, LuaLS also accepts `...` after the last return type. Both forms below return an integer followed by zero or more strings.

```lua
---@return integer, string ...  # V3

---@return integer, ...: string # V4
```

### Alternative results

Use `|` to separate possible outcomes. For multiple values, unpack a tuple with `...`. For a single value, write its type directly.

```lua
-- A lookup returns two coordinates or nil
---@return ...[number, number] | nil

-- Parsing returns true and the result, or false and an error message
---@return ...[true, table] | ...[false, string]
```

Each return statement must match a complete alternative. For example, a successful parse returns a table as its second value.

```lua
---@return ...[true, table] | ...[false, string]
local function parse()
    return true, 'failed' -- Expected a table as the second value
end
```

Once the caller checks for success, LuaLS can [narrow the second result based on the first](narrowing.en.md#narrowing-other-results-of-a-call).

You can also write each group as a tuple and unpack the whole union. The following lines correspond to the two examples above.

```lua
---@return ...([number, number] | [nil])
---@return ...([true, table] | [false, string])
```

Remember that `...:` with a colon means [variadic returns](#variadic-returns). Each result of this function is a whole tuple or `nil`, and there may be any number of results.

```lua
---@return ...: [number, number] | nil
```

## Overloads

Use `@overload` to describe different ways to call the same function. LuaLS selects the return type from the arguments.

For example, a call with no arguments reads a setting. Passing a string updates it. The implementation is omitted here.

```lua
---@overload fun(): string
---@param value string
---@return boolean
local function setting(value) end

local value = setting()       -- string
local ok = setting('compact') -- boolean
```

When the result tells you the type of an argument, you can [write a type guard with overloads](narrowing.en.md#type-guards-with-overloads).

### Requiring callers to use a result

Mark a function `@nodiscard` to warn callers when they discard its results. The marker also applies to every overload on the same declaration.

Write a reason after the marker to include it in the diagnostic. If matching overloads give different reasons, only the general warning appears.

```lua
---@nodiscard Save the computed byte count.
---@param text string
---@return integer
local function byteCount(text)
    return #text
end

local size = byteCount('abc') -- integer
byteCount('abc')              -- Warning: discard-returns
```

In a declaration file, use [`$`](README.en.md#witness-types) to give a class field the signature of a function marked `@nodiscard`. Callers must use the result of `getPosition`. A colon call supplies the object as `self`.

```lua
---@meta
---@nodiscard
---@param self Item
---@return table
local function position(self) end

---@class Item
---@field getPosition $position
```

### Requiring a result only for reads

To require a result for selected calls, write separate declarations in the same declaration file.

For example, callers should use the result of a read but can ignore the success flag from a write.

```lua
---@meta

---@nodiscard
---@return string
function setting() end

---@param value string
---@return boolean
function setting(value) end
```

In code using these declarations, only the read requires a result.

```lua
local value = setting() -- string
setting('compact')      -- The write result can be ignored
```

You can also use [`$`](README.en.md#witness-types) to refer to a function marked `@nodiscard` and use it as an overload. This works for callable class tables as well.

```lua
---@nodiscard
---@return string
local function readSetting() end

---@overload $readSetting
---@param value string
---@return boolean
function setting(value) end
```

## Callbacks

Give a callback a function type so LuaLS can infer its parameter types.

```lua
---@param visit fun(name: string, score: integer)
local function eachPlayer(visit)
    visit('Alice', 10)
end

eachPlayer(function(name, score)
    -- name: string, score: integer
end)
```

Callbacks can return several values too.

```lua
---@param read fun(): string, integer
local function nextPair(read)
    local name, count = read() -- string, integer
    return name, count
end
```

### Deferred callbacks

Mark a callback `deferred` if it may run later.

For example, a user may be signed in when you register the callback and signed out by the time it runs.

```lua
---@class User

---@param (deferred) callback fun()
local function later(callback) end

---@type { user?: User }
local session

if session.user then
    later(function()
        local user = session.user -- User?
    end)
end
```

### Yielding

Use `@async` to mark a function that may yield. If this depends on a callback, write the callback name after `@async`.

```lua
---@async callback
---@param callback async fun()
local function run(callback)
    callback()
end
```

In a `fun` signature, put the callback name in square brackets.

```lua
---@type async[callback] fun(callback: async fun())
local run
```

`deferred` describes when a callback runs. `async` describes whether a call can yield. You can use both together.

## Parameter inference

### From arguments

If a local function has a single call site, LuaLS can infer its parameter types from the arguments there.

```lua
local function show(player)
    print(player.name) -- Type player. to complete name and score
end

show({ name = 'Alice', score = 10 })
```

💡 An explicit `@param` takes precedence, even when you specify `any`.

### From callback signatures

For a function with several [overloads](#overloads), LuaLS can use the other arguments to select a callback signature. Here the two events supply different data.

```lua
---@overload fun(event: 'login', cb: fun(e: { id: integer }))
---@overload fun(event: 'chat', cb: fun(e: { text: string }))
local function on(...) end

on('login', function(e)
    local id = e.id     --> integer
end)

on('chat', function(e)
    local text = e.text --> string
end)
```

### Matching the type of `self`

Use the same [type parameter](generic.en.md#generic-functions) for `self` and the callback parameter. When a subclass calls the inherited method, the callback receives the subclass type.

```lua
---@class Parent
local Parent = {}

---@generic T
---@param self T
---@param callback fun(value: T)
function Parent:visit(callback) end

---@class Child: Parent
local Child = {}

Parent:visit(function(value) end) -- value: Parent
Child:visit(function(value) end)  -- value: Child
```

## Table parameters

This table starts with just a name. Try reading the name and ID after calling `fill`.

```lua
---@param t table
local function fill(t) end

local data = { name = 'Alice' }
fill(data)

local name = data.name -- 'Alice'
local id   = data.id   -- any
```

By default, LuaLS assumes `fill` might add fields. Reading the new field `id` gives `any`, while `name` keeps its original type. The same applies with `mutable`.

This applies to unannotated locals that keep referring to the same table. If you specify a table type or class, LuaLS checks fields against that declaration.

| Parameter | May modify fields | Keeps nil and array length checks after the call | Allows reads of new, unknown fields |
| --- | --- | --- | --- |
| Default | Yes | Yes | Yes |
| `readonly` | No | Yes | No |
| `mutable` | Yes | No | Yes |

### Read-only parameters

Mark a parameter `readonly` if the function only reads the table it receives.

```lua
---@param (readonly) t table
local function inspect(t)
    print(t)
end

local data = { name = 'Alice' }
inspect(data)
local name = data.name -- 'Alice'
```

💡 **The original table is read-only**

```lua
---@param (readonly) t table
local function inspect(t)
    t = {}   -- Reassign the parameter to a new table
    t.id = 1 -- You can modify the new table
end
```

The restriction covers the first level of fields. You can still change nested tables.

### Mutable parameters

Mark a parameter `mutable` if a function can clear fields or empty an array. LuaLS will prompt you to check the fields or array length again after the call.

```lua
---@param (mutable) box { item?: string }
local function clear(box)
    box.item = nil
end

---@param box { item?: string }
local function use(box)
    if not box.item then return end
    local before = box.item -- string
    clear(box)
    local after = box.item  -- string?
end
```

💡 **Marking parameters in function types**

Put the attribute before the parameter name.

```lua
---@type fun((readonly) t: table)
local inspect

---@type fun((mutable) t: table)
local clear

---@type fun((deferred) callback: fun())
local register
```
