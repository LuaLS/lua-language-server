TEST [[
---@class Class
local m = {}

m.xx = 1 -- OK

---@type Class
local m

m.xx = 1 -- OK
m.<!yy!> = 1 -- Warning
]]

TEST [[
---@class Class
local m = {}

m.xx = 1 -- OK

---@class Class
local m

m.xx = 1 -- OK
m.yy = 1 -- OK
]]

TEST [[
---@type { xx: number }
local m

m.xx = 1 -- OK
m.<!yy!> = 1 -- Warning
]]

TEST [[
---@type { xx: number, [any]: any }
local m

m.xx = 1 -- OK
m.yy = 1 -- OK
]]

TEST [[
---@class Class
---@field x number

---@type Class
local t

t.x = 1 -- OK
t.<!y!> = 2 -- Warning
]]

TEST [[
---@class Class
---@field x number
---@field [any] any

---@type Class
local t

t.x = 1 -- OK
t.y = 2 -- OK
]]


TEST [[
---@class (exact) Class
---@field x number
local m = {
    x = 1, -- OK
    <!y!> = 2, -- Warning
}

m.x = 1 -- OK
m.<!y!> = 2 -- Warning

function m:init() -- OK
    self.x = 1 -- OK
    self.<!y!> = 2 -- Warning
    function self:<!xx!>() -- Warning
    end
end
]]

TEST [[
---@class Class
local m = {
    xx = 1, -- OK
}

---@type Class
local m

m.xx = 1 -- OK
m.<!yy!> = 1 -- Warning
]]

-- Default values in @field and inline table types do not break inject-field
TEST [[
---@class Config
---@field host? string = "localhost"
---@field port integer = 8080

---@type Config
local cfg
cfg.host = "127.0.0.1"
cfg.port = 3000
cfg.<!extra!> = true
]]

TEST [[
---@class (exact) ExactConfig
---@field host? string = "localhost"
---@field port integer = 8080
local cfg = {
    host = "127.0.0.1",
    port = 3000,
    <!extra!> = 1,
}
cfg.host = "0.0.0.0"
cfg.port = 80
cfg.<!unknown!> = true
]]

TEST [[
---@type { timeout: number = 30, verbose?: boolean = false }
local opts
opts.timeout = 60
opts.verbose = true
opts.<!extra!> = 1
]]
