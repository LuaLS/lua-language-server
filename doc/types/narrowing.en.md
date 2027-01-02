# LuaLS V4 · 5. Type narrowing

[Guide](../README.en.md) · [Type system](README.en.md) · [中文](narrowing.md)

A value may have several possible types. As your code checks the value, LuaLS rules out types that no longer fit. This is **type narrowing**.

For example, `name` can be a string or `nil`. If you return early for `nil`, it must be a string in the remaining code.

```lua
---@param name string?
local function greet(name)
    if name == nil then return end
    print('Hello, ' .. name) -- name: string
end
```

LuaLS automatically narrows types after nil checks, `type` tests and assertions with `assert`. Annotations describe what your own functions check and which fields they change.

## Annotation reference

| Annotation | Purpose |
| --- | --- |
| [`@as`](#specifying-an-expression-type) | Specify the type of one expression |
| [`@cast`](#changing-a-variable-or-field-type) | Change a variable or field type |
| [`@narrow`](#narrowing-arguments) | Specify an argument's type after a normal return |
| [`@overload`](#type-guards-with-overloads) | Identify an argument's type from a result |
| [`@return`](#narrowing-other-results-of-a-call) | Narrow other results based on one return value |
| [`@field (narrow)`](#narrowing-fields) | Infer a subclass for the field when possible |
| [`@reads`](#narrowing-fields-from-return-values) | Narrow a field based on a return value |
| [`@writes`](#declaring-writes-to-arguments) | Describe which fields a function writes |

## Specifying an expression type

If you know the type of an expression, put `@as` immediately after it.

```lua
---@param value string|number
local function example(value)
    local text = value --[[@as string]]
    print(text)  -- text: string
    print(value) -- value: string | number
end
```

## Changing a variable or field type

Use `@cast` to change the type for subsequent uses of the variable.

```lua
---@param value string|number
local function example(value)
    ---@cast value string
    print(value) -- value: string
end
```

Use `+` to add a type and `-` to remove one. Here `?` stands for `nil`.

```lua
---@param value string?
local function example(value)
    ---@cast value -?
    print(value) -- value: string

    ---@cast value +number
    print(value) -- value: string | number
end
```

You can also specify the type of a field.

```lua
---@param user { name: string? }
local function example(user)
    ---@cast user.name string
    print(user.name) -- user.name: string
end
```

## Narrowing arguments

Use `@narrow` to specify the type an argument has after the function returns normally.

For example, `checkName` returns normally only for a string.

```lua
---@param value any
---@narrow value string
local function checkName(value)
    assert(type(value) == 'string')
end

---@type string | number
local name
checkName(name)
-- name: string
```

Without a type, `@narrow` rules out `nil` and `false` just like `assert`.

```lua
---@narrow value
local function check(value)
    assert(value)
end

---@type string?
local name
check(name)
-- name: string
```

## Type guards with overloads

Some functions tell you the type of an argument through their return value. Describe this relationship with [overloads](function.en.md#overloads) so LuaLS can narrow the argument.

For example, only a hero's `isHero` method returns `true`.

```lua
---@class Unit
local Unit = {}

---@class Hero: Unit
---@field attack fun(self: Hero)
local Hero = {}

---@overload fun(self: Hero): true
---@overload fun(self: Unit): false
function Unit:isHero() return false end

function Hero:isHero() return true end

---@param unit Unit
local function act(unit)
    if unit:isHero() then
        unit:attack() -- unit: Hero, suggests attack
    else
        -- unit: Unit
    end
end
```

💡 You can also use [`Is`](generic.en.md#checking-class-membership) to check class membership.

## Narrowing other parameters of an overload

Suppose `sum` accepts a position or two numbers. When the first argument is a table, the caller omitted the second argument. Once that branch returns, LuaLS knows both parameters are numbers.

```lua
---@class Position
---@field x number
---@field y number

---@overload fun(pos: Position): number
---@param x number
---@param y number
---@return number
local function sum(x, y)
    if type(x) == 'table' then
        return x.x + x.y  -- y: nil
    end
    return x + y          -- y: number
end
```

If several overloads still match, LuaLS keeps all their possible types at the corresponding position. Separate union annotations on two parameters do not establish this relationship. Reassigning either parameter breaks the link.

## Narrowing other results of a call

In `@return`, group values returned together in one tuple. Use `|` to separate [alternative results](function.en.md#alternative-results).

For example, parsing returns `true` and a table on success, or `false` and an error message on failure. Checking `ok` determines the type of `result`.

```lua
---@return ...[true, table] | ...[false, string]
local function parse(text) end

local ok, result = parse(text) -- result: table | string
if ok then
    -- result: table
else
    -- result: string
end
```

A type check also narrows related results. For example, if a function returns two numbers or a single table, checking that the first result is a number tells LuaLS that the second is a number too.

Before the check, hover over `ok` or `result` to see which types go together. Hover also shows related parameters inside an overloaded function.

For a union of records, completion lists shared fields first. You can still discover fields specific to one branch. Completion details and hover show which branch has the field. Once a check selects a branch, only its fields appear.

## Narrowing fields

Mark a field `narrow` so LuaLS can use the values assigned to it to infer its type in other functions and files.

Here `pet1` and `pet2` are both declared as `Animal`. Only `pet2` has `narrow`. We assign the same dog to both fields.

```lua
---@class Animal
---@field name string

---@class Dog: Animal
---@field breed string

---@class Home
---@field pet1 Animal
---@field (narrow) pet2 Animal

---@type Home
local home = getHome()

---@param dog Dog
local function adopt(dog)
    home.pet1 = dog
    home.pet2 = dog
    -- Both fields are Dog here
end

local function show()
    -- Read both fields in another function
    local a = home.pet1 --> Animal, suggests name
    local b = home.pet2 --> Dog, suggests name and breed
end
```

💡 If you also assign a cat to `home.pet2`, LuaLS infers `Cat | Dog` in `show`.

## Narrowing fields from return values

Use `@reads` to identify the field that supplies the first return value. LuaLS can then narrow that field when you check the result.

For example, `getName` returns `player.name`. Checking its result has the same effect as checking `player.name`.

```lua
---@reads player['name']
local function getName(player)
    return player.name
end

---@param player { name?: string }
local function show(player)
    local before = player.name --> string?
    if not getName(player) then return end
    local after = player.name  --> string
end
```

### Field names supplied by callers

If the caller chooses the field, use a [generic](generic.en.md#generic-functions) for the key type.

```lua
---@generic K
---@param key K
---@reads t[K]
local function lookup(t, key)
    return t[key]
end

---@param player { name?: string }
local function show(player)
    if not lookup(player, 'name') then return end
    local name = player.name --> string
end
```

## Declaring writes to arguments

Use `@writes` to specify which fields a function writes and the type of each value.

For example, `reset` writes two coordinates to the table it receives.

```lua
---@writes t: { x: number, y: number }
local function reset(t)
    t.x, t.y = 0, 0
end

local point = {}
reset(point)
local x = point.x --> number
local y = point.y --> number
```

### Writing one field

Put the key type in brackets and the value type after the colon.

```lua
---@writes t['name']: string
local function setName(t)
    t.name = 'Alice'
end

local player = {}
setName(player)
local name = player.name --> string
```

If callers supply both the key and the value, use generics to preserve their types.

```lua
---@generic K, V
---@param key K
---@param value V
---@writes t[K]: V
local function put(t, key, value)
    t[key] = value
end

local player = {}
put(player, 'name', 'Alice')
local name = player.name --> 'Alice'
```

You can describe the same write with a table type.

```lua
---@writes t: { [K]: V }
```

You can also build the table type with a type alias or [metaprogramming](metaprogramming.en.md).

### Writing your own append function

Add `[]` after the parameter name to indicate that the function writes array elements. Put the element type after the colon.

```lua
---@generic T
---@param value T
---@writes list[]: T
local function push(list, value)
    list[#list + 1] = value
end

local names = {}
push(names, 'Lua') -- names: string[]
```

If the function creates the element itself, write its type directly.

```lua
---@writes list[]: number
local function fillRandomNumbers(list)
    list[1] = math.random()
end
```

`[]` describes the type of the elements written. Their positions can still be unknown.

💡 As with [arrays](README.en.md#arrays), add `?` to the element type to get a reminder to check for `nil` after a lookup.
