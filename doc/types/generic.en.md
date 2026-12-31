# LuaLS V4 · 4. Generics and utility types

[Guide](../README.en.md) · [Type system](README.en.md) · [中文](generic.md)

## Generics

### Generic functions

Declare a type parameter with `@generic`. This function returns a value of the same type as its argument.

```lua
---@generic T
---@param value T
---@return T
local function identity(value) return value end

identity(42)      --> 42
identity('hello') --> 'hello'
```

In a function type, put type parameters after `fun`.

```lua
fun<T>(value: T): T
```

### Type names in backticks

Wrap `T` in backticks in a parameter annotation to treat the string argument as a type name.

Suppose you have a class named `Player`. These functions take the same string but have different return types.

```lua
---@generic T
---@param name `T`
---@return T
local function create(name) end

identity('Player') --> 'Player'
create('Player')   --> Player
```

### Generic classes

Declare a type parameter after the class name and use it for a field.

```lua
---@class Slot<T>
---@field value T
local Slot = {}

Slot<string>['value']  --> string
Slot<integer>['value'] --> integer
```

Methods can use the class's type parameters directly. For example, `toArray` returns an array containing the current value.

```lua
---@return T[]
function Slot:toArray() end

---@type Slot<string>
local slot
local values = slot:toArray() --> string[]
```

### Generic aliases

Add type parameters to an alias to use the same name for a family of types.

```lua
---@alias Box<T> { value: T }

Box<string>  --> { value: string }
Box<integer> --> { value: integer }
```

💡 The built-in [`table`](../../meta/template/tools.lua#L4) type is itself a generic alias.

```lua
---@alias table<K, V> { [K]: V }

table<string, integer> --> { [string]: integer }
```

### Default types

Classes and aliases can give type parameters default values. Here `B` defaults to the type of `A`.

```lua
---@alias Pair<A, B = A> { first: A, second: B }

Pair<string>          --> { first: string, second: string }
Pair<string, integer> --> { first: string, second: integer }
```

### Type constraints

Use `:` to constrain a type parameter. For example, LuaLS suggests `'read'` and `'write'` for `M`.

```lua
---@alias Request<M: 'read' | 'write'> { mode: M }

Request<'read'>  --> { mode: 'read' }
Request<'write'> --> { mode: 'write' }
```

## Generic packs

### Capturing a parameter pack

Use `...R` to capture any number of arguments. LuaLS packs their types into the tuple `R` in order.

```lua
---@type fun<...R>(...R): R
local function pack(...) end

---@type fun<...R>(...R): ...R
local function pass(...) end

local pair = pack(1, 'abc') --> [1, 'abc']
local a, b = pass(1, 'abc') --> 1, 'abc'
```

### Constraints on packs and ordinary type parameters

A constraint on a generic pack applies to each element. A constraint on an ordinary type parameter applies to the whole type.

```lua
fun<...R: number>(...R)   -- Any number of numbers
fun<R: number[]>(...R)    -- Any number of numbers
fun<...R: number[]>(...R) -- Any number of arrays of numbers
```

💡 For variadic arguments without a constraint, declaring `...R` has the same effect as declaring `R`. The dots make it clear that `R` represents a sequence of types.

## Utility types

Use [built-in utility types](../../meta/template/tools.lua) to make fields optional or required, or to select a subset of fields.

```lua
---@alias Point { x: number, y: number }

Partial<Point>           --> { x?: number, y?: number }
Required<Partial<Point>> --> { x: number, y: number }
Pick<Point, 'x'>         --> { x: number }
Omit<Point, 'x'>         --> { y: number }
Readonly<Point>          -- Both x and y are read-only
```

Use `Lua.WithFallback` to specify a fallback table. If the original field is `nil`, the read uses the fallback table.

```lua
---@alias Options Lua.WithFallback<{ x: 1 }, { x: 2, y: 3 }>

Options['x'] --> 1
Options['y'] --> 3
```

### Getting a function's parameter types

`ParamsOf` collects a function's parameter types into a [tuple](README.en.md#tuples) in order.

```lua
ParamsOf<fun(name: string, score: integer)> --> [string, integer]
```

### Slicing a tuple

`Slice` selects part of a tuple. Indices start at 1 and include both endpoints. Omit the end index to take everything through the last element.

```lua
---@alias Values [string, integer, boolean, number]

Slice<Values, 2>     --> [integer, boolean, number]
Slice<Values, 2, 3>  --> [integer, boolean]
Slice<Values, 2, -2> --> [integer, boolean], where -2 means the second-to-last element
```

💡 Combine `ParamsOf` and `Slice` to [reuse constructor parameters](advanced.en.md#reusing-constructor-parameters).

### Checking class membership

Use `Is<T, C>` to check whether `T` belongs to class `C`. Here is its [definition](../../meta/template/tools.lua#L7).

```lua
---@alias(transparent) Is<T, C> { [C]: true, [T - C]: false }[T]
```

Suppose `T` is either `Hero` or `Pet`. To check for `Hero`, use a [type difference](README.en.md#differences) to find the remaining type, then look up the result using the type as a key.

```lua
-- T = Hero | Pet, C = Hero
(Hero | Pet) - Hero --> Pet

Is<T, Hero> --> { [Hero]: true, [Pet]: false }[T]

{ [Hero]: true, [Pet]: false }[Hero] --> true
{ [Hero]: true, [Pet]: false }[Pet]  --> false
```

Use `Is<T, Hero>` as a return type so LuaLS can narrow the argument based on the result.

```lua
---@generic T
---@param value T
---@return Is<T, Hero>
local function isHero(value) end

---@type Hero | Pet
local unit
if isHero(unit) then
    -- unit: Hero
else
    -- unit: Pet
end
```

### Checking by class name or tag

Use [backticks](#type-names-in-backticks) to turn a class name into a type, then check membership with `Is`.

```lua
---@generic T, C = any
---@param obj T
---@param name `C`
---@return Is<T, C>
local function isInstanceOf(obj, name) end

---@type Hero | Pet
local unit
if isInstanceOf(unit, 'Hero') then
    -- unit: Hero
end
```

For custom tags, use a table to map tags to classes.

```lua
---@alias ByKind { hero: Hero, pet: Pet }

ByKind['hero'] --> Hero
ByKind['pet']  --> Pet
```

Pass the class for the tag to `Is` to check the type.

```lua
Is<T, ByKind['hero']> --> Is<T, Hero>
Is<T, ByKind['pet']>  --> Is<T, Pet>
```

If `Hero` and `Pet` both inherit from `Unit`, you can add a method to `Unit` that checks a tag.

```lua
---@generic T: Unit, K: 'hero' | 'pet'
---@param self T
---@param kind K
---@return Is<T, ByKind[K]>
function Unit:is(kind) end

---@type Hero | Pet
local unit
if unit:is('hero') then
    -- unit: Hero
end
```
