# LuaLS V4 type system

[Migration guide](README.en.md) · [Settings](configuration.en.md) · [Metaprogramming](metaprogramming.en.md) · [中文](type-system.md)

Annotations describe values, calls and results. LuaLS uses them for completion, navigation and diagnostics. They have no effect on values at runtime. Inference may fall back to `any` when information is missing.

## Values and type operators

### Unions and intersections

A contest signup can include a name, a score, or both. A score sheet needs both. Use `@alias` to name each requirement and `@type` to say which values a variable accepts.

```lua
---@alias Named { name: string }
---@alias Scored { score: integer }

---@type Named | Scored
local entry = { name = 'Ada' }

---@type Named & Scored
local result = { name = 'Ada', score = 10 }

print(entry, result.score)
```

A **union** uses `|` and accepts a value that meets at least one requirement. The name alone is enough for `entry`. A record with just an integer score also works, as does a record with both fields.

An **intersection** uses `&` and requires the same value to meet both requirements. The record in `result` has a name and an integer score, so you can read its score directly. Try removing the `score` field. LuaLS reports `type-assign-mismatch` because the table no longer meets both requirements.

| Fields in the record | Signup (union) | Score sheet (intersection) |
| --- | --- | --- |
| Only a string name | Accepted | Missing score |
| Only an integer score | Accepted | Missing name |
| Both, with the expected types | Accepted | Accepted |
| Neither | Rejected | Rejected |

Annotations describe requirements. They do not add fields to a table at runtime. Before reading the score from a signup, check that this particular record has one.

### Preselecting and appending argument values

Use `>` after the union separator on a continuation line to mark a preferred argument. Matching preferred values appear first. If several match, LuaLS preselects the first in declaration order.

```lua
---@alias Mode
---| "append"
---|> "write"
---@param mode Mode
local function open(mode) end
```

Completion at an empty argument preselects `write`. Type `a` inside the quotes and only `append` matches. Preselection has no effect on what happens at runtime when you omit the argument.

For flags that can be combined, as in `debug.getinfo`, use `+` to mark each string that completion can insert.

```lua
---@param flags string
---|+ "n" # Name
---|+ "S" # Source
---|+ "l" # Line number
local function inspect(flags) end
```

With `Sl` already entered, only `n` is offered. Accepting it between the two letters gives `Snl`. LuaLS checks both sides of the cursor and leaves the existing text intact. The `string` type here allows combinations. Both markers affect argument completion only. They leave the declared type unchanged and do not check for duplicate flags.

### Documenting argument choices

Describe the parameter on its own line. Put each choice's description above it or after its value. Use `#` to separate a description that could be read as part of the type.

```lua
---@param mode @Access mode
--- Read an existing file
---|> "r"
---| "w" Write a new file
local function open(mode) end
```

Completion shows each mode's description. This parameter accepts only the two listed strings. To accept other strings, add `string` between the parameter name and the description.

Enclose a single line of code in backticks to suggest a callback with spaces and parentheses. Backticks supply only the text to insert. To accept callbacks, declare the parameter as `function` or give it a specific function signature.

```lua
---@param callback function
---| `function(data) end` # Handle data
---| `function(err) end` # Handle errors
local function listen(callback) end
```

### Combining types and operator precedence

```lua
---@alias State 'ready' | 'busy' | 'closed'
---@alias ActiveState State - 'closed'
---@alias Request { id: integer, note?: string }
---@alias Job Request & { state: ActiveState }
```

- `|` forms a union. `State` accepts three string literals.
- `-` removes the type on the right from the type on the left. `ActiveState` excludes `'closed'`.
- `&` requires both types. A `Job` needs `id` and `state`. It can omit `note`.
- From highest to lowest precedence, the operators are `-`, `&` and `|`. Use parentheses to make grouping clear.

```lua
---@param job Job
---@return string
local function label(job)
    if job.note == nil then
        return job.state
    end
    return job.note:upper()
end
```

`note` is optional. The first branch returns early. On the remaining path, `note` is a string. `T?` allows `nil` as well as `T`. Use `T[]` for an array of `T`, `table<K, V>` for keys and values, and `[string, integer]` for a tuple with two positions.

### Combining a class with a record

```lua
---@class Player
---@field name string
---@field score integer?

---@alias RankedPlayer Player & { score: integer }
```

A `RankedPlayer` has all the members and methods of `Player`. It must also have an integer `score`. Other players can still have no score. A field shared by both types must satisfy both. If they have no value in common, the field has type `never`.

LuaLS can also use checks in a function body.

```lua
---@param player Player
---@return Player?
local function ranked(player)
    if player.score == nil then return nil end
    return player
end

local p = ranked(player)
if p then
    print(p.score + 1)
end
```

Every path that returns a player checks `score`. Once you check `p`, LuaLS knows `p.score` is an integer. Check again after writing the field or passing the object to a mutable parameter. If you only have a declaration, use `RankedPlayer?` as the return type.

## Inferred hints

The suffix `~` marks a type member as a guess. LuaLS uses it for completion, hover and signature help. When checking assignments, arguments and return values, LuaLS checks the known members of the source type.

```lua
local function trim(s)
    return s:sub(2)
end
```

Without an annotation or a clear type from a call, LuaLS may infer `string~` for `s` from the method name. The result is also `string~`. You can still pass other objects with a `sub` method to `trim`. Annotate `s` as `string` to check it as a string.

A single method call can also help LuaLS identify a user-defined class.

```lua
local function inspect(obj)
    return obj:getAbility(1)
end
```

If only `Unit` has a public `getAbility` method, hover shows `obj: Unit~`. Completion also lists other methods of `Unit`. If `Player` has the same method, LuaLS drops the guess. If `obj` also calls `getOwner` and only `Unit` has both methods, LuaLS suggests `Unit~` again.

LuaLS finds candidate classes through method definitions and assignments. A method with more than 32 writes or only an `@field` declaration can help check a candidate, but cannot identify one on its own.

Read suffixes from left to right. Two adjacent symbols `?~` form one suffix. It adds a possible `nil` and leaves the original type intact.

| Type | What LuaLS checks |
|---|---|
| `string?` | Both the string and `nil` |
| `string?~` | Same as `string \| nil~`. Only `nil` is a guess |
| `(string?)~` | Both members are guesses |
| `string~?` | The string is a guess. LuaLS checks `nil` |

Earlier previews treated `T?~` as `(T?)~`. Add the parentheses to keep that behavior. `T?~[]` marks individual elements. `T[]?~` marks the array itself.

```lua
---@param text string
local function readByte(text)
    local n = tonumber(text, 16) -- integer?~
    if n == nil then return end
    return string.char(n)        -- n is an integer
end
```

Conversion can still fail at runtime. If you skip the check, LuaLS accepts `n` as an integer. Passing it to a function that expects a string still gives a warning. An explicit `nil` from a declaration or a write takes priority over `nil~`.

If a callback is registered before a captured local gets its value, LuaLS may have to assume that the assignment runs first. In that case the callback sees `T?~`. A call known to run too early still needs a nil check. If both functions are assigned before either runs, mutual recursion alone adds no `nil~`.

The same assumption applies to an undeclared instance field initialized from a nullable value. Other methods see `T?~`. The method that wrote the field still checks `nil`. Declare the field as optional to require checks everywhere.

## Classes and tables

Classes use tables by default. Writing `table` as the base gives the same rules for construction and assignment. If a C library returns userdata, declare that base once. Subclasses inherit it.

```lua
---@class MockFile
---@class Handle: userdata
---@class File: Handle

---@param f MockFile | File
local function read(f)
    if type(f) == 'table' then
        return f -- MockFile
    end
    return f -- File
end
```

Type checks keep the class name. A table with `__call` is still a table. The standard library declares `Lua.File` and the LuaJIT types `Lua.FfiNamespace` and `Lua.StringBuffer` as userdata.

Both players and orders have an integer ID. An API that displays an ID can take either one. An API that spends a player's energy should only accept a player.

```lua
---@class Player
---@field id integer
local player = { id = 1 }

---@class Order
---@field id integer
local order = { id = 2 }

---@class (shape) HasId
---@field id integer

---@param item HasId
local function showId(item)
    print(item.id)
end

showId(player)
showId(order)
```

The target type `HasId` uses `shape`. LuaLS checks that the argument has the required fields. Plain record types also use field checks. Change the parameter type to `Player` and an existing `Order` no longer matches. A subclass of `Player` can still match.

By default, you can assign a plain table or a shape to a table-based class. You can also pass it as an argument. LuaLS checks required fields and their types. The variable keeps its original type.

```lua
---@param player Player
local function join(player) end

local data = { id = 1 }
join(data)         -- OK by default. Strict mode warns here.
join({ id = 1 })   -- A new table works in both modes.
```

Set `type.strictClassCheck` to `true` in `.luarc.json` to require the target class or a subclass for existing values. You can still build a table in steps and assign it to a class for the first time. A factory can still return a table directly. A `shape` target always checks fields. A plain table cannot create a `userdata` instance. The setting does not change type narrowing.

If all LuaLS knows about a value is that it is a `table`, it could be an instance of any table-based class. You can assign it to such a class or pass it to a function that expects an instance. This applies both to an explicit `table` annotation and to a value narrowed from `any` to `table`. Declare a specific type to catch a mix-up between classes. LuaLS still checks records, arrays, tuples and dictionaries with known structure.

You can fill in a local table before storing it in a slot that expects a class instance.

```lua
---@type Player[]
local players = {}
local data = {}
data.id = 1
players[1] = data
```

If you initialize a local with a table constructor and never reassign it, its first assignment to a class in the same function can omit fields. LuaLS checks the fields you have written. For an explicitly typed record or `shape`, it checks the declared fields. The assignment leaves the type of `data` unchanged. In strict mode, later assignments and function arguments still require an instance of the target class or a subclass.

A factory can return a plain table or a `shape` instance. LuaLS checks known fields against the return type, including fixed numeric keys.

```lua
---@param id integer
---@return Player
local function createPlayer(id)
    local data = { id = id }
    return data
end
```

Callers get a `Player`. Inside the function, `data` is still a plain table. Returning an unrelated class such as `Order` still gives a warning, even if all fields match.

### Inferred instance fields

`find` can return `nil`. In `load`, check the field before using it. Other methods assume initialization succeeded, so `title` has type `string` in `show`.

```lua
---@class Panel
local Panel = {}

---@param find fun(): string?
function Panel:load(find)
    self.title = find()
    if self.title then
        print(self.title:upper())
    end
end

function Panel:show()
    print(self.title:upper())
end
```

This assumption applies only to inferred instance fields. The return type of `find` stays the same. If the title is missing, `show` can still fail. LuaLS gives a `type-assumed-initialized` hint at the assignment. To check for `nil` in every method, add this line below the class declaration for `Panel`.

```lua
---@field title? string
```

Use `@declareclass` on the functions that create classes or register base classes. The functions below show the signatures. Your library supplies the bodies.

```lua
---@class Class.Base
---@field(protected, package) __getter table

---@generic T
---@param name `T`
---@declareclass T: Class.Base
---@return T
function Class(name) end

---@generic T, Parent
---@param child `T`
---@param parent `Parent`
---@param init? fun(self: T, super: fun(...), ...Slice<ParamsOf<T['__init']>, 2>)
---@declareclass T: Parent
function RegisterBase(child, parent, init) end

local Extends = RegisterBase
local Panel = Class 'Panel'
function Panel:show() end

local ShopPanel = Class 'ShopPanel'
Extends('ShopPanel', 'Panel', function(self, super, parent)
    super(parent, nil)
end)

---@param parent Panel
function ShopPanel:__init(parent)
    self.selected = false
end

ShopPanel:show()
```

The backticks on `T` and `Parent` tell LuaLS to read type names from string literals. The first call for `ShopPanel` declares a class. The call to `Extends` adds `Panel` as a base, so the editor can find `show`. You can add more bases with more calls. You can still use `@class` to add fields.

LuaLS checks local initializers and standalone calls. It follows the function signature through aliases. It does not run your code or register names computed at runtime. Use `@return T` when the function returns the class prototype. A call that only registers a base needs no return value.

The older `@declareclass name: Class.Base` form uses a parameter name. It still assumes the first result is the prototype and uses the base only when no explicit base is present.

If your factory uses `Lua.Constructor` to forward `__init`, list all constructor parameters on `__init`. Include parameters used only by the callback. The callback can pass different arguments to the base class.

`ParamsOf<F>` extracts the parameters of a function type as a tuple. Spread it in a parameter list to keep parameter names, optional parameters and varargs. Here, the callback gets `parent: Panel` from `__init`, even though the method appears later. The first entry for a colon method is the implicit `self`. The callback already declares its own `self`, so `Slice` starts at the second entry.

`Slice<T, Start, End>` takes a range of tuple entries, including both ends. Indices start at 1. Negative indices count from the end. Omit `End` to keep the rest.

```lua
---@alias Args [string, integer, boolean, number]
---@alias Tail Slice<Args, 2>       -- [integer, boolean, number]
---@alias Middle Slice<Args, 2, -2> -- [integer, boolean]
```

The prototype returned by a factory can also provide defaults for instance fields.

```lua
local Log = Class 'Log'
Log.clock = os.clock

---@param options { clock?: fun(): number }
function Log:init(options)
    self.clock = options.clock
    self.started = self.clock()
end
```

If you omit `clock`, assigning `nil` removes the key from the instance. The next read finds `Log.clock`. LuaLS uses a default only when the prototype has a single unconditional top-level assignment with a known non-nil value. Fields declared optional still need a nil check.

A prototype and its instances have the same type for assignments, arguments and return values. Member access still differs. You can read `Log.clock` directly, but only instances have `started`. If the metatable passed to `setmetatable` has `__index` set to `Log`, LuaLS infers a `Log` instance.

### Wrapping a method

At the top level of a module, save the old method before you replace it.

```lua
local old = Log.write
function Log.write(message)
    return old('[app] ' .. message)
end
```

`old` keeps the original signature. LuaLS infers the return type of the wrapper from its `return` statement. To reuse the original parameter types, generics and overloads, add `---@type $old` above the new function.

## Reading and writing fields

Suppose a library takes a time as a string and returns an integer in milliseconds.

```lua
---@class Timer
---@field (readonly) id integer
---@field (get) timeout integer
---@field (set) timeout string
local timer = { id = 1 }

timer.timeout = '2s'
local duration = timer.timeout
return duration
```

You can initialize `id` when creating the object. A later write gives a type diagnostic. Reads of `timeout` give `integer`. Writes require `string`. The annotations describe the library's behavior. An ordinary Lua table won't do the conversion on its own.

`shape` controls matching by fields. `exact` controls which declarations contribute members. An exact class uses explicit fields and colon methods on the class table. Member visibility can be `public`, `protected`, `private` or `package`. Visibility and write access are separate checks.

### Reading a subclass from a field

When you store a subclass in a field, LuaLS can use that subclass on later reads in the same function if the write still applies. Use `(narrow)` to consider writes in other functions or files.

```lua
---@class Animal
---@class Dog: Animal
---@field breed string

---@class Home
---@field (narrow) pet Animal
---@type Home
local home = getHome()

---@param dog Dog
local function adopt(dog)
    home.pet = dog
end

local function breed()
    return home.pet.breed
end
```

Here, completion in `breed` includes the fields of `Dog`. Each `Home` has its own writes. Several known subclasses form a union. LuaLS falls back to the declared type if the receiver changes, a source is unknown, or there are too many candidates. It still checks writes against `Animal`. Optional fields can still be nil. Properties with `get` or `set` keep their declared read type.

## Functions and control flow

Parentheses mark the list of results in a function type. This callback returns a string and an integer.

```lua
---@alias ReadPair fun(): (string, integer)

---@param read ReadPair
local function nextPair(read)
    local name, count = read()
    return name, count
end
```

A signature can also describe a condition that holds after a normal return. This function only returns normally if the argument is a string.

```lua
---@param value any
---@narrow value string
local function checkName(value)
    assert(type(value) == 'string')
end
```

After the call, LuaLS can narrow the local variable passed to the function to `string`. With no type, `@narrow` means the argument is truthy. The annotation must agree with the implementation. For a path that never returns normally, see `never` in the [basic library](../meta/template/basic.lua).

A truth assertion also works on a single field or a literal index. Both accesses below refer to the same field.

```lua
---@param root { info: string? }
local function size(root)
    assert(root.info)
    return #root['info']
end
```

Asserting that the field is truthy rules out both `nil` and `false`. Checking only for a non-nil value still allows `false`. Writing to the field or reassigning `root` invalidates the assertion.

### Require a result only for reads

`@nodiscard` applies to all overloads on a function declaration. If a function reads a setting with no arguments and updates it with a string, declare the two forms separately in the same `@meta` file. Mark only the read.

```lua
---@meta

---@nodiscard
---@return string
function setting() end

---@param value string
---@return boolean
function setting(value) end
```

To use `@overload`, reference a local function marked with `@nodiscard` through its witness type. This also works for callable classes.

```lua
---@nodiscard
---@return string
local function readSetting() end

---@overload $readSetting
---@param value string
---@return boolean
function setting(value) end
```

Both forms report `discard-returns` when a caller ignores the setting but allow callers to ignore the status of an update. If several overloads match equally well, LuaLS warns only when all of them require callers to use the result.

### Type guards with overloads

If a method returning `true` proves that its receiver belongs to a subclass, use literal overloads on the base method.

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
        unit:attack()
    end
end
```

Inside the `if` block, `unit` has type `Hero`. The second overload allows any `Unit` to return `false`, so the other branch keeps the original type. This also works with a function that takes one argument and with direct comparisons to literal values.

The overloads must cover the input type. For a direct boolean test, each signature must return the literal `true` or `false`. An extra `@return boolean` prevents narrowing. An `@narrow` assertion applies after any normal return, even when the result is `false`.

You can save the result of a one-argument function in a local and compare it with a literal. Hover over `tp` in the condition to see how it narrows `obj`. Hover over `obj` in the branch to find the check.

```lua
local tp = type(obj)
if tp == 'function' then
    local info = debug.getinfo(obj, 'S')
    print(info.what)
end
```

This also works with your own literal overloads. Keep both variables unchanged. LuaLS does not follow the result through another local.

### Read-only and mutable parameters

A call can add fields to a local table even if it already has some fields. For an untyped table that you never reassign, LuaLS treats a new field as `any` after the call. Known fields, explicit records and classes still keep their types.

| Parameter | Keep field and length checks | Allow new fields | Allow writes inside the function |
|---|---|---|---|
| No marker | Yes | Yes | Yes |
| `(readonly)` | Yes | No | No |
| `(mutable)` | No | Yes | Yes |

Use `(mutable)` if a function can clear a field or empty an array. Without it, LuaLS may miss a change. Use `@writes` to describe a specific write.

```lua
---@param (mutable) box { item?: string }
local function clear(box)
    box.item = nil
end

---@param box { item?: string }
local function use(box)
    if not box.item then return end
    clear(box)
    -- Check box.item again before using it.
end
```

Mark a parameter with `(readonly)` to keep missing-field checks after the call.

```lua
---@param (readonly) t table
local function inspect(t)
    print(t)
end

local t = {}
inspect(t)
print(t.id) -- Warning, id is undefined
```

In a function type, write `fun((readonly) t: table)`. LuaLS reports `type-assign-mismatch` if the function writes a field on the table or passes it to a parameter marked with `(mutable)` or targeted by `@writes`. It also checks local aliases when it can trace them back to the parameter.

```lua
---@param (readonly) t table
local function inspect(t)
    t.id = 1           -- Warning
    table.insert(t, 2) -- Warning
    t = {}             -- You can reassign the parameter
    t.id = 3           -- This writes to the new table
end
```

The check only covers fields on this table. Nested tables can still change. The function can have other side effects. Passing the table to a function with unknown effects does not cause a warning.

Expand the hover to see `(readonly)`, `(mutable)` and `(deferred)`. They are hidden in the default hover and in signature help.

### Deferred callbacks

An inline callback can use a field you checked or set to a non-nil value before the call. This works for a direct field with a fixed key on a local table or a global table in the default environment. LuaLS checks each field separately. If a function may keep a callback for later, mark that parameter with `(deferred)`. Without this marker, LuaLS may miss a nil access.

```lua
local queue = {}

---@param (deferred) callback fun()
local function register(callback)
    queue[#queue + 1] = callback
end

---@param button { click?: fun() }
local function connect(button)
    if button.click then
        register(function()
            if button.click then button.click() end
        end)
    end
end
```

The outer check only tells us that `click` exists when we register the callback. It may be gone when the callback runs. Check it again inside the callback. The same parameter can appear in a function type as `fun((deferred) callback: fun())`.

`async[f]` means that the call may yield if `f` can yield. `(deferred)` means the callback may run later. You can use both.

### Type packs

```lua
---@alias PassThrough fun<T, ...R>(first: T, ...R): (T, ...R)

---@type PassThrough
local pass = function(...) return ... end
local one, two = pass(1, 'abc')  -- 1, 'abc'
```

`T` stands for one type. `...R` in the generic list declares a sequence of types. The parameters capture the sequence and the results expand it in order. An array has an unknown length and can only expand at the end. A fixed tuple can expand in the middle. See [`string.unpack`](metaprogramming.en.md#multiple-results).

A colon after `...` changes how the result type is used.

```lua
---@alias Pair fun(): ...[1, 2]
---@alias Ones fun(): ...: 1
---@alias Pairs fun(): ...: [1, 2]
```

`Pair` returns exactly two values, `1` followed by `2`. `Ones` returns zero or more copies of `1`. `Pairs` returns zero or more tuples. Each tuple takes one position.

LuaLS also accepts the trailing dots used in V3. Both forms return one integer followed by zero or more strings.

```lua
---@return integer, string ...   # V3
local function readOld() return 0 end

---@return integer, ...: string  # V4
local function read() return 0 end
```

```lua
local sign, digits = text:match('^([+-]?)(%d+)$')
if not sign then error('bad input') end
print(digits)
```

Hover over `match` to see `...[string, Lua.DigitString] | nil`. A match returns both captures. A failed match returns just `nil`. Each branch with multiple results has its own `...`. A single result shows only its type. The failure branch calls a function that never returns. By the time execution reaches `print`, both captures are present.

## Generics and utility types

Use a generic when the result depends on the argument type. Each call here keeps its own type.

```lua
---@generic T
---@param value T
---@return T
local function identity(value)
    return value
end

return identity(42), identity('hello')
```

You can omit trailing type arguments with defaults on classes and aliases. Here `Pair<string>` means `Pair<string, string>`.

```lua
---@alias Pair<A, B = A> { first: A, second: B }
---@type Pair<string>
local names
```

Both regular and metaprogrammed aliases can constrain type parameters. The check preserves literal types. Completion offers both choices for `Mode`.

```lua
---@alias Request<Mode: 'read' | 'write', N: integer = 1> { mode: Mode, count: N }
---@type Request<'read'>
local request
```

The type of `request.mode` is `'read'`. The type of `request.count` is `1`. `cats-type-argument-mismatch` marks the argument that breaks a constraint. If a default value already breaks the constraint, the warning appears on that default.

If you pass too many or too few type arguments, `cats-type-argument-count` shows the expected and actual counts on the type name. Use `table` for a plain table. For an indexed table, give both the key and value types, as in `table<string, integer>`. Add the diagnostic name to `diagnostics.disable` to turn off this check.

Type arguments also matter when comparing classes. To accept a partial update, derive a type from the original settings.

```lua
---@class Settings
---@field volume number
---@field muted boolean

---@type Partial<Settings>
local patch = { muted = true }
return patch
```

| Type | Effect |
| --- | --- |
| `Is<T, C>` | Keep matching members in the true branch of a class test and the remaining members in the false branch |
| `Partial<T>`, `Required<T>` | Make each field optional or required |
| `Readonly<T>` | Make the fields read-only |
| `Pick<T, K>`, `Omit<T, K>` | Keep or drop fields by key |
| `Lua.WithFallback<T, F>` | Read a non-nil value from `T` first. For a missing or nil value, look in `F` |

The [bundled definitions](../meta/template/tools.lua) use metaprogramming. A project can use these types without loading any helper at runtime.

An array can be empty. To return its first item, bind the whole array to a type parameter and return `A[1]`. A length check on a local array or a fixed field tells LuaLS when that item exists. Without that check the result includes `nil~`. The array's element type stays the same.

```lua
---@generic A: any[]
---@param (readonly) list A
---@return A[1]
local function peek(list)
    return list[1]
end

---@param queue string[]
local function take(queue)
    if #queue == 0 then return end
    local front = peek(queue)
    local first = table.remove(queue, 1)
    local nextItem = table.remove(queue, 1)
end
```

`front` and `first` are both `string`. Removing the first item may empty the queue, so `nextItem` has type `string?~`. Reading the first item directly also gives a possible `nil~`. Check the length again to rule it out. Ordinary and read-only calls keep the length check. A positive length alone does not guarantee an item at position 2. For `T?[]`, even the first item can be `nil`.

### Test for a fixed class

A test with one argument can name the class directly in `Is<T, C>`. It can also test for several classes. Suppose your existing `isActor` function returns true only for heroes and pets.

```lua
---@generic T
---@param value T
---@return Is<T, Hero | Pet>
function isActor(value) end

---@param value Hero | Pet | Item
local function update(value)
    if isActor(value) then
        -- value is Hero | Pet
    else
        -- value is Item
    end
end
```

To read a field that only heroes have, use a second test with `Is<T, Hero>`. For a method, put the generic parameter on `self`. Use this signature only if a false result rules out every class in the test.

### Type tests by class name or tag

Use `Is<T, C>` when a function tests whether an object belongs to a class. Suppose `Hero` and `Pet` both extend `Unit`. Add this signature to your existing test function. The backticks let LuaLS read a string as a type name.

```lua
---@generic T, C = any
---@param obj T
---@param name `C`
---@return Is<T, C>
function isInstanceOf(obj, name) end

---@param unit Hero | Pet
local function update(unit)
    if isInstanceOf(unit, 'Hero') then
        unit:attack() -- Hero
    else
        unit:follow() -- Pet
    end
end
```

With a literal class name, LuaLS keeps matching members in the true branch and excludes them in the false branch. If all you know is that the input is a `Unit`, success gives you a `Hero`. Failure still leaves a `Unit`. The explicit default `any` keeps the result boolean for an unknown class name. A dynamic string leaves the object type unchanged.

A method can also take a custom tag. Map each tag to a class and test the receiver.

```lua
---@alias ByKind { hero: Hero, pet: Pet }

---@generic T: Unit, K: 'hero' | 'pet'
---@param self T
---@param kind K
---@return Is<T, ByKind[K]>
function Unit:is(kind) end
```

Pass the tag as a string literal. If the method also checks whether the hero is alive, it can return false for a hero. In that case, use boolean overloads that only narrow the true branch.

### Parameter inference

Explicit annotations take priority, including `any`. A single direct call or a single use as a callback can supply parameter types for a local function. If LuaLS can prove that a parameter returns unchanged, separate calls can keep different result types.

LuaLS can infer a callback parameter from a single lookup. Here `key` is an `integer` because the only read of `cache` uses `id`.

```lua
local cache = setmetatable({}, {
    __index = function(_, key)
        return tostring(key)
    end,
})

---@param id integer
local function lookup(id)
    return cache[id]
end
```

The library signature uses the same type parameter for the callback parameter and the key of the returned table. Your own factory can do this too. A second read of `cache` turns off this inference.

An inline function also gets its parameter types from the declared callback signature. Here the event name selects the first overload. Completion offers `id` with type `integer`.

```lua
---@overload fun(event: 'login', cb: fun(e: { id: integer }))
---@overload fun(event: 'chat', cb: fun(e: { text: string }))
local function on(...) end

on('login', function(e) print(e.id) end)
```

If the other arguments leave the choice open, LuaLS does not use the callback body to pick an overload. An override can get missing parameter types from a base method declared with `@field` or a field annotated with `@type`.

If overloads accept different types at the same position, the implementation sees their union. A call still has to match a complete overload. That overload determines the return types.

A subclass can use `@field` to add overloads to a function it inherits. Files with the same priority can also add overloads to the same class. Other fields keep their usual override order.

```lua
---@class BaseBus
---@field listen fun(self: BaseBus, name: string, callback: fun(data: string))
---@class Bus: BaseBus
---@field listen fun(self: Bus, name: 'ready', callback: fun(data: integer))
---@type Bus
local bus

bus:listen('ready', function(data) print(data) end) -- integer
bus:listen('other', function(data) print(data) end) -- string
```

Here, `ready` selects the subclass signature. If you pass a callback that requires a string, LuaLS reports an error on the callback. Other events still use the base signature.

Use `@param self T` to bind `T` to the receiver. Here, both `value` and `result` have type `Child`. Calling the same method on `Parent` gives both the type `Parent`. With a colon call, signature help lists only `callback`.

```lua
---@class Parent
local Parent
---@generic T
---@param self T
---@param callback fun(value: T)
---@return T
function Parent:visit(callback) end

---@class Child: Parent
local Child
local result = Child:visit(function(value) end)
```

### Migrating special functions

V3 also used `runtime.special` for assertions, table access, metatables and protected calls. V4 reads the declaration of the function at the call site. Check what your function actually does, then see the [basic library](../meta/template/basic.lua).

| Behavior | Example declaration |
| --- | --- |
| Narrow a parameter after a normal return | `@narrow` on `assert` |
| Write a field using a key from an argument | `@writes` on `rawset` |
| Insert an element into a list | `@writes` on [`table.insert`](../meta/template/table.lua) |
| Read a raw field or use fallback fields | `rawget`, `setmetatable` and the [utility types](../meta/template/tools-lua.lua) |
| Forward arguments and preserve several results | Type packs and results in `pcall` and `xpcall` |

### Describing fields written by a function

Use `@writes` to describe fields that a function writes when it returns normally. Give a record type for multiple fields. For a single key, put the key type in brackets after the table parameter and the value type after the colon. Existing fields outside that record keep their types.

```lua
---@writes t: { x: number, y: number }
local function reset(t)
    t.x, t.y = 0, 0
end

---@generic K, V
---@param key K
---@param value V
---@writes t[K]: V
local function put(t, key, value)
    t[key] = value
end
```

The first helper writes both fields. The second writes one key. Its `@writes t[K]: V` is shorthand for `@writes t: { [K]: V }`. If the key can be either `x` or `y`, each field can keep its old value. A previously missing field can still be `nil`. An optional field in the write record also allows the old value. Type aliases and metaprogramming can compute the record.

**Migrating from earlier previews** Replace `@writes t key value` with the explicit generic form above. Use `@writes t['name']: string` for a fixed field. Array inserts still use `@writes list[]: T`.

### Inferring an array from inserts

Start with an empty local table. LuaLS can infer its element type from both direct appends and `table.insert`.

```lua
local rows = {}
rows[#rows + 1] = { id = 1 }
table.insert(rows, { id = 2 })
local id = rows[1].id  -- integer
```

Hover over the declaration to preview the finished array. At each read, LuaLS only uses writes that can reach it. If you also write named fields or arbitrary keys, or reassign the variable, LuaLS keeps the usual table inference. Use `@type` to specify the element type yourself.

Use `@writes list[]: T` to describe the element type. The selected overload supplies the type arguments. For the old `@writes list [] value` form, declare the type parameter explicitly. The annotation does not specify a position or guarantee a non-empty array.

```lua
---@generic T
---@param value T
---@writes list[]: T
local function push(list, value)
    list[#list + 1] = value
end

local names = {}
push(names, 'Lua')  -- names: string[]
```

A helper that generates its own elements can declare their type directly.

```lua
---@writes list[]: number
local function fillRandomNumbers(list)
    list[1] = math.random()
end
```

When the element type resolves to `never` for a call, LuaLS skips that write and preserves the existing array types. This example excludes missing elements from the source. Keep `nil` if an empty source can clear elements in the destination.

```lua
---@generic Src: any[]
---@param (readonly) src Src
---@writes dest[]: Src[integer] - nil
local function append(dest, src)
    for i = 1, #src do
        dest[#dest + 1] = src[i]
    end
end

local items = { 1 }
append(items, {})
local first = items[1] -- 1
```

### Checking a field through a function

`@reads` identifies the field that supplies the first result. As with `@writes`, name the table parameter and put the key type in brackets. A generic `K` can be inferred from an argument. A string literal names a fixed field. Without `@return`, LuaLS infers one result using ordinary field lookup. An explicit `@return` determines all result types.

```lua
---@generic K
---@param key K
---@reads t[K]
local function lookup(t, key)
    return t[key]
end

---@reads t['name']
local function getName(t)
    return t.name
end

---@param t { name?: string }
local function show(t)
    local name = getName(t)  -- string | nil
    if not lookup(t, 'name') then return end
    print(t.name:upper())
end
```

**Migrating from earlier previews** Replace `@reads t key` or `@reads t[key]` with `@reads t[K]` and bind `K` with `@generic K` and `@param key K` as shown above. Names in brackets refer to types even when a parameter has the same name. Fixed keys such as `@reads t['key']` need no changes. A union of keys can produce a union of results. Narrowing a field requires a single known key.

The standard library declares `rawget` with `@reads table[K]` and an explicit `@return Lua.RawMember<T, K>` to skip fallback fields. A non-nil result rules out `nil` for the same field. When a raw read returns `nil`, an ordinary field access can still find a value through `__index`.

## Importing types

`@import` introduces type names in annotations in the current file. It never runs a module or creates a Lua variable. Enter the source first to get completion for the types it provides.

Suppose `ui/geometry.lua` in the [named library](configuration.en.md#named-libraries-and-type-visibility) Base declares a file-local type.

```lua
---@class(local) State
---@field active boolean
```

In another file, specify the library and a path relative to its root, then import the type by name. This path selects one file, even if another directory contains a file with the same name.

```lua
---@import Base 'ui/geometry.lua' { State as UIState }
---@type UIState
local state
```

A quoted module name can also select a file. With a library name alone, you can select public types or give the library a namespace and complete names after the dot.

```lua
---@import 'base.geometry' { State }
---@import Base { Point, Rect as Box }
---@import Base as geometry
---@type geometry.Point
local origin
```

Use a wildcard to bring all public type names from a source into the current file.

```lua
---@import Base as *
```

To import a class or alias marked `(local)`, select a module or file and list the type explicitly. No export marker is needed. Library-wide lookup, namespaces and wildcards exclude file-local names.

## Module declarations

A declaration file can give a module a name independent of its path. Save this as `vendor/clock.lua`.

```lua
---@meta app.clock
local clock = {}

---@return integer
function clock.now() end

return clock
```

Import it by its public name.

```lua
local clock = require 'app.clock'
local timestamp = clock.now()  -- integer
```

The named file only provides `app.clock`. It takes priority over a matching `app/clock.lua` path. A plain `@meta` uses path lookup. `@meta _` keeps the file out of module suggestions and lookup. The file must be inside the project or a library root.

## Custom loaders

V3 used `runtime.special` to mark a function name as a loader. V4 uses the declaration found at the call site. For module name completion, hover and navigation, annotate the parameter with `Lua.ModName`.

```lua
---@param name Lua.ModName
function runTest(name) end
```

If the loader also returns a module, link the name to the return type in its declaration.

```lua
---@generic T: Lua.ModName
---@param name T
---@return Lua.Module<T>
function import(name) end
```

Suppose `sample.lua` returns this table.

```lua
return { price = 42 }
```

At the call site, `T` is the literal type `'sample'`. `Lua.Module<T>` is a transparent alias for the module's first result. If LuaLS cannot find the module or determine its return type, hover and completion show `any`.

```lua
local lib = import('sample')
local price = lib.price  -- 42
```

In a declaration file, a variable or field can take the type of a module's first return value directly. Use this form to replace a V3 `@module` annotation on a variable.

```lua
---@type Lua.Module<'sample'>
local lib
```

LuaLS resolves the module relative to the file containing the type annotation. For a loader's return type, it resolves the module relative to the file that calls the loader.

If a function already exists, put the annotations above its implementation. A declaration alone cannot load a module at runtime.

### Loading by file path

`Lua.FilePath` adds completion, hover and navigation to file names. This is enough for `loadfile`, which returns a compiled function or an error. For a function like `dofile`, use `Lua.FileReturn<T>` to get the first value returned by the file.

```lua
---@generic T: Lua.FilePath
---@param path T
---@return Lua.FileReturn<T>
local function readConfig(path)
    return dofile(path)
end

local config = readConfig('config/game.lua')
```

If the [first matching file](configuration.en.md#file-search-directories) returns a table, completion on `config` lists its fields. LuaLS reads the source without running the script.

### Symbol links in comments

Type a symbol name after `lua://` in a doc comment to get completion. Press F12 on the name to go to its definition. If the target is unique, hover links the text in brackets to that line.

```lua
---@class Player
local Player = {}
function Player:login() end

---See [Sign in](lua://Player.login)
local function start() end
```

## Computing types in a declaration file

See [metaprogramming](metaprogramming.en.md) for results based on literal values, fields and project files. The examples cover [optional fields](metaprogramming.en.md#implementing-partial) and [multiple results](metaprogramming.en.md#multiple-results).

## Supporting multiple Lua versions

If you use a standard library function that your Lua version lacks, `version-mismatch` lists the versions that provide it. If you configured `undefined-global` or `type-undefined-field` for these warnings, use `version-mismatch` instead.

You can pick an available function or check that it exists before calling it. Both examples avoid the version warning.

```lua
local unpack = table.unpack or unpack
if table.create then
    return table.create(10)
end
```

If you call the function first and use `or` on its result, LuaLS still checks the call.

## Library versions

Add a version constraint to an API in a library declaration.

```lua
---@meta

---@version love >=11.4
function renderFrame() end
```

Set the installed version in the project root.

```json
{
  "runtime.libraryVersions": { "love": "11.3" }
}
```

Calling `renderFrame` now gives `version-mismatch`. Version `11.4` meets the constraint. If the project omits the version of `love`, LuaLS does not guess it. `runtime.version` selects Lua and its standard library. Other libraries use their own names.

## Checking new diagnostics

- For field-only APIs, use a record or `shape`. For class identity, check base classes, factory results and type arguments.
- Check read types, write types and visibility separately. Handle missing values for optional fields.
- For version warnings, check the project and library versions. See the [diagnostic ID map](README.en.md#diagnostic-id-map) for name changes.
