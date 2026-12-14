local define           = require 'proto.define'
local config           = require 'config'

local savedDetail      = Cared['detail']
local savedDescription = Cared['description']
local savedInsertText  = Cared['insertText']
local _ <close>        = function ()
    Cared['detail']      = savedDetail
    Cared['description'] = savedDescription
    Cared['insertText']  = savedInsertText
end

Cared['detail']        = true
Cared['description']   = true
Cared['insertText']    = true

TEST [[
---@param age? number = 18 User's age
local function f(age)
    ag<??>
end
]]
{
    include = true,
    {
        label       = 'age',
        kind        = define.CompletionItemKind.Variable,
        detail      = 'number? = 18',
        description = [[
```lua
(parameter) age?: number = 18
```

---

User's age]],
    },
}

TEST [[
---@param limit number = math.huge
local function f(limit)
    lim<??>
end
]]
{
    include = true,
    {
        label       = 'limit',
        kind        = define.CompletionItemKind.Variable,
        detail      = 'number? = math.huge',
        description = [[
```lua
(parameter) limit?: number = math.huge
```]],
    },
}

TEST [[
---@param ratio? number = -0.5
local function f(ratio)
    rat<??>
end
]]
{
    include = true,
    {
        label       = 'ratio',
        kind        = define.CompletionItemKind.Variable,
        detail      = 'number? = -0.5',
        description = EXISTS,
    },
}

TEST [[
---@param mode? "r"|"w" = "r"
local function f(mode)
    mod<??>
end
]]
{
    include = true,
    {
        label       = 'mode',
        kind        = define.CompletionItemKind.Variable,
        detail      = '("r"|"w")? = "r"',
        description = [[
```lua
(parameter) mode?: "r"|"w" = "r"
```]],
    },
}

TEST [[
---@param flag? boolean = false
local function f(flag)
    fla<??>
end
]]
{
    include = true,
    {
        label       = 'flag',
        kind        = define.CompletionItemKind.Variable,
        detail      = 'boolean? = false',
        description = EXISTS,
    },
}

TEST [[
---@param nothing? nil = nil
local function f(nothing)
    noth<??>
end
]]
{
    include = true,
    {
        label       = 'nothing',
        kind        = define.CompletionItemKind.Variable,
        detail      = 'nil? = nil',
        description = EXISTS,
    },
}

TEST [[
---@param opts? table = {}
local function f(opts)
    opt<??>
end
]]
{
    include = true,
    {
        label       = 'opts',
        kind        = define.CompletionItemKind.Variable,
        detail      = 'table? = {}',
        description = EXISTS,
    },
}

TEST [[
---@param expr? table = `{ a = 1, b = 2 }`
local function f(expr)
    exp<??>
end
]]
{
    include = true,
    {
        label       = 'expr',
        kind        = define.CompletionItemKind.Variable,
        detail      = 'table? = { a = 1, b = 2 }',
        description = [[
```lua
(parameter) expr?: table = { a = 1, b = 2 }
```]],
    },
}

TEST [[
---@type fun(x: number, y?: number = 42)
local function f(x, y)
    y<??>
end
]]
{
    include = true,
    {
        label       = 'y',
        kind        = define.CompletionItemKind.Variable,
        detail      = 'number? = 42',
        description = [[
```lua
(parameter) y?: number = 42
```]],
    },
}

TEST [[
---@overload fun(x: number, y?: number = 42)
---@param x number
---@param y? number
local function f(x, y)
    y<??>
end
]]
{
    include = true,
    {
        label       = 'y',
        kind        = define.CompletionItemKind.Variable,
        detail      = 'number? = 42',
        description = [[
```lua
(parameter) y?: number = 42
```]],
    },
}

TEST [[
---@param age? number = 18
local function f(age)
    age = 20
    ag<??>
end
]]
{
    include = true,
    {
        label       = 'age',
        kind        = define.CompletionItemKind.Variable,
        detail      = 'number? = 18',
        description = EXISTS,
    },
}

TEST [[
---@class Config
---@field host? string = "localhost"
---@field port? integer = 8080 Server port
---@field retries number = 3

---@type Config
local cfg
cfg.<??>
]]
{
    {
        label       = 'host',
        kind        = define.CompletionItemKind.Field,
        detail      = 'string? = "localhost"',
        description = [[
```lua
(field) Config.host?: string = "localhost"
```]],
    },
    {
        label       = 'port',
        kind        = define.CompletionItemKind.Field,
        detail      = 'integer? = 8080',
        description = [[
```lua
(field) Config.port?: integer = 8080
```

---

Server port]],
    },
    {
        label       = 'retries',
        kind        = define.CompletionItemKind.Field,
        detail      = 'number? = 3',
        description = [[
```lua
(field) Config.retries?: number = 3
```]],
    },
}

TEST [[
---@class CodeCfg
---@field opts? table = `{ a = 1, b = 2 }`

---@type CodeCfg
local cfg
cfg.<??>
]]
{
    {
        label       = 'opts',
        kind        = define.CompletionItemKind.Field,
        detail      = 'table? = { a = 1, b = 2 }',
        description = [[
```lua
(field) CodeCfg.opts?: table = { a = 1, b = 2 }
```]],
    },
}

TEST [[
---@class BaseCfg
---@field host? string = "localhost"

---@class SubCfg : BaseCfg
---@field timeout integer = 30

---@type SubCfg
local sub
sub.<??>
]]
{
    {
        label       = 'host',
        kind        = define.CompletionItemKind.Field,
        detail      = 'string? = "localhost"',
        description = [[
```lua
(field) BaseCfg.host?: string = "localhost"
```]],
    },
    {
        label       = 'timeout',
        kind        = define.CompletionItemKind.Field,
        detail      = 'integer? = 30',
        description = [[
```lua
(field) SubCfg.timeout?: integer = 30
```]],
    },
}

TEST [[
---@class ServerCfg
---@field port? integer = 8080
local cfg = {
    FAST = 1,
    port = 9000,
}
cfg.<??>
]]
{
    {
        label       = 'FAST',
        kind        = define.CompletionItemKind.Enum,
        detail      = 'integer = 1',
        description = EXISTS,
    },
    {
        label       = 'port',
        kind        = define.CompletionItemKind.Enum,
        detail      = 'integer? = 8080',
        description = EXISTS,
    },
}

TEST [[
---@class ServerOpts
---@field host? string = "localhost"
---@field name string
---@field retries integer = 3

---@type ServerOpts
local opts = {
    <??>
}
]]
{
    {
        label       = 'name',
        kind        = define.CompletionItemKind.Property,
        detail      = 'string',
        description = [[
```lua
(field) ServerOpts.name: string
```]],
    },
    {
        label       = 'host?',
        insertText  = 'host',
        kind        = define.CompletionItemKind.Property,
        detail      = 'string? = "localhost"',
        description = [[
```lua
(field) ServerOpts.host?: string = "localhost"
```]],
    },
    {
        label       = 'retries?',
        insertText  = 'retries',
        kind        = define.CompletionItemKind.Property,
        detail      = 'integer? = 3',
        description = [[
```lua
(field) ServerOpts.retries?: integer = 3
```]],
    },
}

TEST [[
---@type { timeout?: number = 30, verbose: boolean = false }
local opts
opts.<??>
]]
{
    {
        label       = 'timeout',
        kind        = define.CompletionItemKind.Field,
        detail      = 'number? = 30',
        description = [[
```lua
(field) timeout?: number = 30
```]],
    },
    {
        label       = 'verbose',
        kind        = define.CompletionItemKind.Field,
        detail      = 'boolean? = false',
        description = [[
```lua
(field) verbose?: boolean = false
```]],
    },
}

TEST [[
---@type { required: string, timeout?: number = 30, verbose: boolean = false }
local opts = {
    <??>
}
]]
{
    {
        label       = 'required',
        kind        = define.CompletionItemKind.Property,
        detail      = 'string',
        description = [[
```lua
(field) required: string
```]],
    },
    {
        label       = 'timeout?',
        insertText  = 'timeout',
        kind        = define.CompletionItemKind.Property,
        detail      = 'number? = 30',
        description = [[
```lua
(field) timeout?: number = 30
```]],
    },
    {
        label       = 'verbose?',
        insertText  = 'verbose',
        kind        = define.CompletionItemKind.Property,
        detail      = 'boolean? = false',
        description = [[
```lua
(field) verbose?: boolean = false
```]],
    },
}

TEST [[
---@param name string
---@param age? number = 18
---@param mode "r"|"w" = "r"
local function addPerson(name, age, mode) end

addPer<??>
]]
{
    {
        label       = 'addPerson(name, age, mode)',
        insertText  = 'addPerson',
        kind        = define.CompletionItemKind.Function,
        detail      = 'function',
        description = [[
```lua
function addPerson(name: string, age?: number = 18, mode?: "r"|"w" = "r")
```

---

```lua
mode:
    | "r"
    | "w"
```]],
    },
}

do
    local orig = config.get(TESTURI, 'Lua.completion.callSnippet')
    config.set(TESTURI, 'Lua.completion.callSnippet', 'Replace')
    local _ <close> = function ()
        config.set(TESTURI, 'Lua.completion.callSnippet', orig)
    end
    TEST [[
---@param name string
---@param age? number = 18
---@param mode "r"|"w" = "r"
local function addPerson(name, age, mode) end

addPer<??>
]]
    {
        {
            label       = 'addPerson(name, age, mode)',
            insertText  = 'addPerson(${1:name}, ${2:age?}, ${3:mode?})',
            kind        = define.CompletionItemKind.Function,
            detail      = 'function',
            description = [[
```lua
function addPerson(name: string, age?: number = 18, mode?: "r"|"w" = "r")
```

---

```lua
mode:
    | "r"
    | "w"
```]],
        },
    }
end

TEST [[
---@param name string
---@param age? number = 18 User's age
---@param retries integer = 3
local function addPerson(<??>)
]]
{
    {
        label = 'name, age, retries',
        kind  = define.CompletionItemKind.Snippet,
    },
    {
        label  = 'name',
        kind   = define.CompletionItemKind.Interface,
        detail = 'string',
    },
    {
        label       = 'age',
        kind        = define.CompletionItemKind.Interface,
        detail      = 'number? = 18',
        description = "User's age",
    },
    {
        label  = 'retries',
        kind   = define.CompletionItemKind.Interface,
        detail = 'integer? = 3',
    },
}

TEST [[
---@param mode? "r"|"w" = "r"
local function open(mode) end

open(<??>)
]]
{
    {
        label = '"r"',
        kind  = define.CompletionItemKind.EnumMember,
    },
    {
        label = '"w"',
        kind  = define.CompletionItemKind.EnumMember,
    },
}

TEST [[
---@overload fun(name: string, age?: number = 18)
local function greet(...) end

gree<??>
]]
{
    {
        label       = 'greet(name, age)',
        insertText  = 'greet',
        kind        = define.CompletionItemKind.Function,
        detail      = 'function',
        description = [[
```lua
function greet(name: string, age?: number = 18)
```]],
    },
}

TEST [[
---@class QuotedCfg
---@field ['max-retries']? integer = 5

---@type QuotedCfg
local cfg
cfg.<??>
]]
{
    {
        label               = "'max-retries'",
        kind                = define.CompletionItemKind.Field,
        detail              = 'integer? = 5',
        textEdit            = EXISTS,
        additionalTextEdits = EXISTS,
        description         = [[
```lua
(field) QuotedCfg['max-retries']?: integer = 5
```]],
    },
}

TEST [[
---@type { ['max-retries']?: integer = 5 }
local opts
opts.<??>
]]
{
    {
        label               = "'max-retries'",
        kind                = define.CompletionItemKind.Field,
        detail              = 'integer? = 5',
        textEdit            = EXISTS,
        additionalTextEdits = EXISTS,
        description         = [[
```lua
(field) ['max-retries']?: integer = 5
```]],
    },
}
