# LuaLS V4 · 2. Classes, fields and aliases

[Guide](../README.en.md) · [Type system](README.en.md) · [中文](class.md)

[Annotation reference](#annotation-reference) · [Declaring a class](#declaring-a-class) · [Methods](#methods) · [Inheritance](#inheritance) · [Classes and plain tables](#classes-and-plain-tables) · [Fields](#fields) · [Type aliases](#type-aliases) · [Operator overloading](#operator-overloading) · [Enums](#enums) · [Advanced: class factories](advanced.en.md#class-factories)

## Annotation reference

| Annotation | Purpose |
| --- | --- |
| [`@class`](#declaring-a-class) | Declare a class |
| [`@field`](#declaring-a-class) | Declare a field |
| [`@type`](#declaring-a-class) | Set a variable's type |
| [`@alias`](#type-aliases) | Name a type |
| [`@enum`](#enums) | Declare an enum from table values or keys |
| [`@operator`](#operator-overloading) | Declare operand and result types |

| `@class` attribute | Purpose |
| --- | --- |
| [`local`](module.en.md#importing-types) | Keep the class name local to the file |
| [`shape`](#matching-by-field-shape) | Match fields like a plain table |
| [`exact`](#restricting-members-exact) | Restrict class members |

| `@field` attribute | Purpose |
| --- | --- |
| [`public`](#visibility) | Allow access from anywhere |
| [`private`](#visibility) | Allow access only within the class |
| [`protected`](#visibility) | Allow access from the class and its subclasses |
| [`package`](#visibility) | Allow access within the declaring file |
| [`readonly`](#read-only-fields) | Assign only during construction |
| [`get`](#separate-read-and-write-types) | Specify the type of a read |
| [`set`](#separate-read-and-write-types) | Specify the type of a write |
| [`narrow`](narrowing.en.md#narrowing-fields) | Infer a subclass for this field when possible |

| `@alias` attribute | Purpose |
| --- | --- |
| [`local`](module.en.md#importing-types) | Keep the alias local to the file |
| [`transparent`](#transparent-aliases-transparent) | Expand the alias automatically on hover |
| [`partial`](#extending-an-alias-partial) | Allow multiple declarations of the same alias |

## Declaring a class

Use `@class` to declare a class, `@field` to declare a field and `@type` to set a variable's type.

```lua
---@class Player
---@field id integer
---@field name string
---@field score? integer

---@type Player
local player = { id = 1, name = 'Alice' }

local name = player.name   -- string
local score = player.score -- integer?
```

💡 **Add fields to an existing class**

LuaLS combines members from declarations with the same class name. For example, a leaderboard module can add a rank to `Player`.

```lua
---@class Player
---@field rank? integer
```

## Methods

Put `@class` above the table definition. When you define a method with a colon, LuaLS infers the type of `self`.

```lua
---@class Counter
local Counter = { value = 0 }

---@param n integer
function Counter:add(n)
    self.value = self.value + n
--  ^^^^
--  Counter
end
```

LuaLS infers `value` from its initial value and `add` from the method definition. Both appear in completions.

### Standalone visibility annotations

Put a [visibility](#visibility) annotation above a method to specify who can call it. Use a separate line for each annotation.

```lua
---@private
function Counter:reset() end -- Only Counter can call this

---@private
---@package
function Counter:save() end  -- Counter and code in this file can call this
```

## Inheritance

Add a colon and the base class name after the class name. LuaLS offers inherited fields and methods in completions. You can pass a subclass instance wherever a function expects the base class.

⚠️ The annotation describes inheritance to LuaLS. Your code must implement it at runtime.

```lua
---@class VipPlayer: Player
---@field level integer

---@param player VipPlayer
local function show(player)
    print(player.name)  -- string, inherited from Player
    print(player.level) -- integer
end
```

Separate multiple base classes with commas.

```lua
---@class Button: Widget, Clickable
```

## Classes and plain tables

### Matching by field (shape)

With `shape`, the class behaves like a plain table. LuaLS matches it by its fields.

```lua
---@class (shape) HasId
---@field id integer
```

### Strict checking (strictClassCheck)

By default, a plain table with the required fields can stand in for a class instance. With strict checking, LuaLS also checks whether the variable belongs to that class or a subclass.

For example, these tables have identical fields. Only the second has a declared class.

```lua
---@param player Player
local function join(player) end

local data = { id = 1, name = 'Alice' }

---@type Player
local player = { id = 1, name = 'Alice' }

join(data)                       -- Default mode only
join(player)                     -- Both modes
join({ id = 1, name = 'Alice' }) -- Both modes allow creating an instance here
```

💡 LuaLS treats `table` as a broad type. If a variable has type `table`, either inferred or explicitly annotated, you can pass it to `join` in both modes.

Enable strict checking in `.luarc.json` for both assignments and arguments.

```json
{
    "type.strictClassCheck": true
}
```

### Building an instance in stages

You can fill in fields as you build an instance. LuaLS checks the fields you have filled in so far.

For example, set the ID first, add a name and then put the player in a list.

```lua
---@type Player[]
local players = {}

local data = { id = 1 }
data.name = 'Alice'

players[1] = data -- This works even with strict checking
players[2] = data -- But the second insertion triggers a warning
```

As long as `data` refers to the original table within this function, LuaLS treats the first insertion as the last step in creating a player. The variable still holds a plain table, so the next insertion follows the usual rules for plain tables.

💡 If other functions also expect a `Player`, annotate `data` when you create it.

```lua
---@type Player
local data = { id = 1 }
data.name = 'Alice'

players[1] = data
join(data) -- This works even with strict checking
```

### Creating instances with a function

Use `@return` to specify the class of the instance a function creates.

For example, `createPlayer` can return a plain table directly.

```lua
---@param id integer
---@param name string
---@return Player
local function createPlayer(id, name)
    return { id = id, name = name }
end

local player = createPlayer(1, 'Alice') -- Player
```

Even in strict mode, LuaLS matches directly returned plain tables and `shape` instances by field. It checks the values at named fields and numeric indices.

### Specifying the underlying type

Classes use `table` by default. If a C library represents instances as `userdata`, specify that after the class name.

For example, `File` inherits its underlying type. Use `type` to distinguish it from a table-based `MockFile`.

```lua
---@class MockFile
---@class Handle: userdata
---@class File: Handle

---@param file MockFile | File
local function read(file)
    if type(file) == 'table' then
        return file -- MockFile
    end
    return file     -- File
end
```

The standard library's `Lua.File` and LuaJIT's `Lua.FFINamespace` and `Lua.StringBuffer` all use `userdata`.

## Fields

To get completions for subclass members in other functions, see [Narrowing fields with `narrow`](narrowing.en.md#narrowing-fields).

### Restricting members (exact)

By default, LuaLS infers fields from assignments. With `exact`, declare fields using `@field`.

Both classes below assign to `enabled` inside a method. Hover over `x` and `y` to see the difference.

```lua
---@class Switch
local Switch = {}

function Switch:enable()
    self.enabled = true
end

---@class (exact) ExactSwitch
local ExactSwitch = {}

function ExactSwitch:enable()
    self.enabled = true
end

---@type Switch
local a
---@type ExactSwitch
local b

a:enable() -- function Switch:enable()
b:enable() -- function ExactSwitch:enable()

local x = a.enabled
--    ^ local x: true

local y = b.enabled
--    ^ local y: any
```

### Visibility

Add a visibility modifier before the field name to control access. For methods, see [Standalone visibility annotations](#standalone-visibility-annotations).

```lua
---@class Account
---@field private balance integer              -- Only Account
---@field (protected, package) owner string    -- Account, its subclasses and code in this file
```

Put multiple modifiers inside the same parentheses. Meeting any one condition grants access.

| Modifier | Who can access the field |
| --- | --- |
| `public` | Anyone |
| `private` | The declaring class |
| `protected` | The class and its subclasses |
| `package` | Code in the declaring file |

### Read-only fields

Mark a field `readonly` if you assign it only during construction.

```lua
---@class Item
---@field (readonly) id integer

---@type Item
local item = { id = 1 } -- Set the ID at creation
```

### Separate read and write types

Use `set` for the type a field accepts and `get` for the type it returns.

For example, a timer can accept a duration string and return a number of milliseconds.

```lua
---@class Timer
---@field (set) timeout string
---@field (get) timeout integer

---@param timer Timer
local function start(timer)
    timer.timeout = '2s'     -- Write a string
    local ms = timer.timeout -- Read an integer
end
```

⚠️ The timer must implement the conversion.

Index signatures also support separate read and write types. Here, reading a key returns a child node and writing to it takes an integer.

```lua
---@class Tree
---@field (get) [string] Tree
---@field (set) [string] integer

---@param tree Tree
---@param key string
local function visit(tree, key)
    tree[key] = 1
    local child = tree[key] -- child has type Tree
end
```

### Undeclared instance fields

When a method assigns to a field on `self`, LuaLS infers its type.

For example, `find` can return `nil` while loading a window title. In other methods, LuaLS assumes the title loaded successfully.

```lua
---@class Window
local Window = {}

---@param find fun(): string?
function Window:load(find)
    self.title = find()
    local title = self.title -- string?
end

function Window:show()
    local title = self.title -- string
end
```

LuaLS reports this assumption at the assignment with `type-assumed-initialized`.

💡 **Check for nil in every method**

If a window can have no title, declare the field as optional. Reading it in `show` then gives `string?` too.

```lua
---@class Window
---@field title? string
```

### Intersecting a class and a table

LuaLS combines fields as it does when [intersecting two tables](README.en.md#intersections). The result also keeps the class methods.

For example, `score` is optional on `Player` and required on `RankedPlayer`.

```lua
---@alias RankedPlayer Player & { score: integer }

---@param player Player
---@param ranked RankedPlayer
local function compare(player, ranked)
    local a = player.score -- integer?
    local b = ranked.score -- integer
end
```

## Operator overloading

Use `@operator` to tell LuaLS what an operation on an instance returns. For example, adding two vectors or multiplying a vector by a number produces a vector.

```lua
---@class Vector
---@operator add(Vector): Vector
---@operator mul(number): Vector
---@operator unm: Vector

---@param a Vector
---@param b Vector
local function example(a, b)
    local sum = a + b      --> Vector
    local scaled = a * 2   --> Vector
    local opposite = -a    --> Vector
end
```

Under `@class`, you can omit the first operand type. LuaLS fills it in with the current class. Specify both types to put the number on the left.

```lua
---@operator mul(number, Vector): Vector
```

⚠️ Implement the operations at runtime with metamethods such as `__add`, `__mul` and `__unm`.

### Operator reference

| Expression | Name | Expression | Name |
| --- | --- | --- | --- |
| `a + b` | `add` | `a - b` | `sub` |
| `a * b` | `mul` | `a / b` | `div` |
| `a // b` | `idiv` | `a % b` | `mod` |
| `a ^ b` | `pow` | `-a` | `unm` |
| `a .. b` | `concat` | `#a` | `len` |
| `a & b` | `band` | `a \| b` | `bor` |
| `a ~ b` | `bxor` | `~a` | `bnot` |
| `a << b` | `shl` | `a >> b` | `shr` |
| `a ~>> b` | `sar` | `a(...)` | `call` |
| `a < b` | `lt` | `a <= b` | `le` |
| `a == b` | `eq` | `a ~= b` | `eq` |

💡 `a > b` and `a >= b` reverse the operands and use `b < a` and `b <= a` respectively. Enable [syntax extensions](../configuration.en.md#luajit-syntax-extensions) for `~>>`.

## Type aliases

Give a type a name with `@alias` and use that name in later annotations.

```lua
---@alias Mode 'read' | 'write' | 'append'

---@type Mode
local defaultMode = 'read'

---@param mode Mode
local function open(mode) end

open(defaultMode)
```

### Transparent aliases (transparent)

With `transparent`, LuaLS expands the alias automatically when you hover over a variable.

```lua
---@alias UserId integer
---@alias(transparent) PlayerId integer

---@type UserId
local userId   -- Hover: local userId: UserId

---@type PlayerId
local playerId -- Hover: local playerId: integer
```

### Extending an alias (partial)

Mark the declarations of an alias with `partial` to combine their types into a union.

```lua
---@alias(partial) Direction 'up' | 'down'
---@alias(partial) Direction 'left' | 'right'

Direction --> 'up' | 'down' | 'left' | 'right'
```

## Enums

Use `@enum` to form a union of the values in a table.

```lua
---@enum Direction
local Direction = {
    Left = 1,
    Right = 2,
}

-- Direction is equivalent to 1 | 2
---@param dir Direction
local function move(dir) end

move(Direction.Left)
```

Use `@enum(key)` for a union of the keys.

```lua
---@enum(key) DirectionName
local directions = {
    Left = 1,
    Right = 2,
}

-- DirectionName is equivalent to 'Left' | 'Right'
---@param dir DirectionName
local function move(dir) end

move('Left')
```
