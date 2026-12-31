# LuaLS V4 · 7. Advanced topics

[Guide](../README.en.md) · [Type system](README.en.md) · [中文](advanced.md)

| Task | Syntax |
| --- | --- |
| [Declare a class](#declaring-a-class-with-a-function) · [Inherit from a class](#specifying-a-base-class-at-creation) · [Add fields](#adding-fields-to-generated-classes) · [Set a base class separately](#setting-a-base-class-with-a-function) | `@declareclass` |
| [Reuse constructor parameters](#reusing-constructor-parameters) | [`ParamsOf`](generic.en.md#getting-a-functions-parameter-types), [`Slice`](generic.en.md#slicing-a-tuple) |
| [Provide defaults on a prototype](#providing-defaults-on-a-prototype) | `__index` |
| [Wrap an existing method](#wrapping-an-existing-method) | [`$`](README.en.md#witness-types) |
| [Preselect a value](#preselecting-a-value) or [append characters](#appending-characters) | `\|>`, `\|+` |
| [Describe a suggestion](#describing-suggestions) or [insert code](#inserting-code) | `#`, backticks |

## Class factories

If your project creates classes with a function, use `@declareclass` to tell LuaLS which class the function creates.

### Declaring a class with a function

Use [backticks](generic.en.md#type-names-in-backticks) to get the class name from an argument and `@declareclass` to declare the class.

```lua
---@generic T
---@param name `T`
---@declareclass T
---@return T
function Class(name) end

local Panel = Class 'Panel' -- Equivalent to declaring Panel with @class
function Panel:show() end
```

Here `T` is `Panel`. `@return T` means the function returns the class prototype.

### Specifying a base class at creation

Add a colon and a base class name after the class name to specify inheritance in the same declaration.

For example, every class created with `CreatePanel` inherits from `Panel`.

```lua
---@generic T
---@param name `T`
---@declareclass T: Panel
---@return T
function CreatePanel(name) end

local SettingsPanel = CreatePanel 'SettingsPanel'
SettingsPanel:show() -- Inherits from Panel
```

### Adding fields to generated classes

Put `@field` below `@declareclass` to add a field to every class the function creates.

For example, add one annotation to `CreatePanel` to give every panel a title.

```lua
---@generic T
---@param name `T`
---@declareclass T: Panel
---@field title string
---@return T
function CreatePanel(name) end

local HelpPanel = CreatePanel 'HelpPanel'
local MapPanel = CreatePanel 'MapPanel'

HelpPanel['title'] --> string
MapPanel['title']  --> string
```

💡 If only `HelpPanel` needs extra fields, add them in a separate `@class` declaration with the same name.

```lua
---@class HelpPanel
---@field topic string
```

### Setting a base class with a function

Some libraries create a class first and set its base class with a separate function. If the function only sets the base class, you can omit `@return`.

```lua
---@generic T, Parent
---@param child `T`
---@param parent `Parent`
---@declareclass T: Parent
function RegisterBase(child, parent) end

local ShopPanel = Class 'ShopPanel'
RegisterBase('ShopPanel', 'Panel')

ShopPanel:show() -- Inherits from Panel
```

💡 Call `RegisterBase` multiple times to give a class several base classes.

### Reusing constructor parameters

If the library accepts an initializer when you set the base class, the callback can reuse the constructor's parameters.

For example, the constructor for `ShopPanel` takes a `Panel`.

```lua
---@param parent Panel
function ShopPanel:__init(parent) end
```

Use [`ParamsOf`](generic.en.md#getting-a-functions-parameter-types) to get the constructor parameters and [`Slice`](generic.en.md#slicing-a-tuple) to skip the first parameter, `self`.

```lua
ParamsOf<ShopPanel['__init']>           --> [ShopPanel, Panel]
Slice<ParamsOf<ShopPanel['__init']>, 2> --> [Panel]
```

Add an optional `init` parameter to `RegisterBase`. The callback takes the instance `self` and the base constructor `super` first. Use `...` to [unpack](function.en.md#packing-and-unpacking-tuples) the remaining parameters.

```lua
---@generic T, Parent
---@param child `T`
---@param parent `Parent`
---@param init? fun(self: T, super: fun(...), ...Slice<ParamsOf<T['__init']>, 2>)
---@declareclass T: Parent
function RegisterBase(child, parent, init) end

RegisterBase('ShopPanel', 'Panel', function(self, super, parent)
    -- self: ShopPanel
    -- parent: Panel
    super(parent)
end)
```

Unpacking preserves parameter names, optional markers and variadic parameters. If the library uses `Lua.Constructor` to get the constructor parameters, list them all in `__init`.

### Providing defaults on a prototype

If instances look up fields on a prototype through `__index`, you can store default values on the prototype.

For example, a logger can use a custom timer or default to `os.clock`.

```lua
local Log = Class 'Log'
Log.clock = os.clock

---@param options { clock?: fun(): number }
function Log:init(options)
    self.clock = options.clock
    self.started = self.clock() --> number
end

local log = setmetatable({}, { __index = Log })
log:init({}) -- Uses Log.clock

local clock = Log.clock     -- Default from the prototype
local started = log.started -- Field on the instance
```

Omitting `clock` assigns `nil` to `self.clock`. The next time Lua reads the field, it finds `Log.clock` through `__index`.

💡 Set the default at the top level of the module so LuaLS can recognize it inside instance methods.

### Wrapping an existing method

LuaLS can infer a wrapper's return type from its body. To check that its parameters and return values match the original method, use [`$`](README.en.md#witness-types) to reference the original type.

For example, prefix every message that `Log.write` logs and still return whether the write succeeded.

```lua
---@param message string
---@return boolean
function Log.write(message) end

local old = Log.write

---@type $old
function Log.write(message)
    -- message: string
    return old('[app] ' .. message) --> boolean
end
```

## Argument completion

Use `|` to list suggestions for an argument. You can preselect one, describe each option or insert code when the user picks one.

### Preselecting a value

Use `|>` to select a value by default when the completion list opens.

```lua
---@param mode
---| "append"
---|> "write"
local function open(mode) end

open('')
--    ^ write is selected by default

open('a')
--     ^ suggests append
```

### Appending characters

Use `|+` to combine options in a single string. LuaLS suggests only characters that are still missing.

```lua
---@param flags string
---|+ "n" # Name
---|+ "S" # Source
---|+ "l" # Line number
local function inspect(flags) end

inspect('Sl')
--        ^ insert n between S and l to get 'Snl'
```

### Describing suggestions

Write the description above the suggestion or after it with `#`.

```lua
---@param mode
--- Read an existing file
---| "r"
---| "w" # Write a new file
local function open(mode) end

open('')
--    ^ r  Read an existing file
--      w  Write a new file
```

### Inserting code

Wrap the code to insert in backticks. For example, offer two callback templates.

```lua
---@param callback function
---| `function(data) end` # Handle data
---| `function(err) end`  # Handle errors
local function listen(callback) end

listen()
--     ^ selecting “Handle data” inserts the callback below

listen(function(data) end)
```
