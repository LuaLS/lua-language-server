local prefix = [[
---@class Parent
---@class Child: Parent
---@class Sibling: Parent
---@class GrandChild: Child
---@class Unrelated
---@param obj Child
local function start(obj) end
---@param obj Sibling
local function other(obj) end
---@param obj Parent
local function wide(obj) end
---@param obj Unrelated
local function wrong(obj) end
---@param obj string
local function text(obj) end
---@type Parent
local parent
---@type Child
local child
---@type GrandChild
local desc
---@type Sibling
local sibling
]]

---@async
local function check(text)
    TEST_FRAME(prefix .. text, function (marks, uri)
        local errors = {}
        for _, issue in ipairs(ls.feature.diagnostic(uri)) do
            if issue.code == 'type-param-mismatch' then
                errors[#errors+1] = { issue.start, issue.finish }
            end
        end
        table.sort(errors, function (a, b) return a[1] < b[1] end)
        lt.assertEquals(errors, marks['?'] or {}, text)
    end, {
        ['Lua.diagnostics.neededFileStatus'] = {
            ['type-param-mismatch'] = 'Any',
        },
    })
end

check([[
---@generic T: Parent
---@param init fun(obj:T)
---@return T
local function build(init) end
---@type fun(obj:Child)
local typed
---@param obj Child|Sibling
local function either(obj) end
build(start)
build(other)
build(wide)
build(typed)
build(<?wrong?>)
build(<?text?>)
build(<?either?>)
build(start)
]])

check([[
---@generic T: Parent, P
---@param class {init:fun(self:T, ...:P)}
---@param ... P
---@return T
local function create(class, ...) end
---@param self Child
---@param n integer
local function init(self, n) end
local cfg = {init=init}
create({init=init}, 1)
create(cfg, 1)
local late = {}
---@param self Child
---@param ... integer
function late.init(self, ...) end
create(late, 2)
---@type {init:fun(self:Child, n:integer)}
local declared
create(declared, 1)
create({init=<?wrong?>}, 1)
]])

check([[
---@alias Setup<T> {init:fun(obj:T)}
---@generic T: Parent
---@param init fun(obj:T)
---@param base T
local function build(init, base) end
---@generic T: Parent
---@param base T
---@param config {inner:Setup<T>}
local function make(base, config) end
build(start, child)
build(start, desc)
build(wide, child)
build(<?start?>, parent)
build(<?start?>, sibling)
make(child, {inner={init=start}})
make(desc, {inner={init=start}})
make(child, {inner={init=wide}})
make(parent, {inner={init=<?start?>}})
make(sibling, {inner={init=<?start?>}})
]])

check([[
---@class Holder<A>
local holder = {}
---@generic T: Parent
---@param self Holder<T>
---@param init fun(obj:T)
function holder:build(init) end
---@generic T: Parent
---@param self Holder<T>
---@param config {init:fun(obj:T)}
function holder:make(config) end
---@type Holder<Child>
local hc
---@type Holder<Parent>
local hp
hc:build(start)
hc:build(wide)
hc:build(<?other?>)
hp:build(<?start?>)
hc:make({init=start})
hc:make({init=<?other?>})
holder.make(hp, {init=<?start?>})
]])

check([[
---@generic T: Parent
---@param config {a:fun(obj:T), b:fun(obj:T)}
local function pair(config) end
pair({a=start,b=start})
pair({a=<?start?>,b=other})
pair({a=start,b=<?wrong?>})
---@generic T: Parent
---@param arg fun(obj:T):boolean
local function checkResult(arg) end
---@param obj Child
---@return boolean
local function yes(obj) return true end
---@param obj Child
---@return string
local function no(obj) return 'no' end
checkResult(yes)
checkResult(<?no?>)
---@generic T: Parent
---@param arg {init:fun(obj:T,n:integer)}
local function checkArg(arg) end
---@param obj Child
---@param n string
local function bad(obj,n) end
checkArg({init=<?bad?>})
]])

check([[
---@overload fun<T:Parent>(arg:fun(obj:T)):T
---@overload fun(arg:string):string
local function over(arg) end
over(start)
over('ok')
over(<?wrong?>)
---@generic T: Parent
---@param init T|(fun(obj:T))
---@return T
local function either(init) end
either(start)
either(child)
either(<?wrong?>)
---@type fun<...P, ...R>(fn: fun(...P): (...R)): fun(...P): (...R)
local wrap
---@generic T: Parent
---@param arg {init:fun(obj:T)}
---@return T
local function make(arg) end
local build = wrap(make)
build({init=start})
build({init=<?wrong?>})
]])

check([[
---@type any
local unknown
---@type Child|Sibling
local both
---@param obj Child|Sibling
local function either(obj) end
---@generic T: Parent
---@param cb fun(obj:T)
---@param seed T
local function direct(cb, seed) end
---@generic T: Parent
---@param cfg {init:fun(obj:T)}
---@param seed T
local function record(cfg, seed) end
direct(start, unknown)
record({init=start}, unknown)
direct(<?wrong?>, unknown)
record({init=<?wrong?>}, unknown)
direct(<?start?>, both)
record({init=<?start?>}, both)
record({init=either}, both)
]])

check([[
---@class Base<T>
---@class Yes: Base<integer>
---@class No: Base<string>
---@param x Yes
local function good(x) end
---@param x No
local function bad(x) end
---@generic T: Base<integer>
---@param arg fun(obj:T)
local function make(arg) end
make(good)
make(<?bad?>)
]])

check([[
---@class CoreBase
---@class CoreBase
---@class Fragment: CoreBase
---@class Fragment
---@class Another: CoreBase
---@param x Fragment
local function single(x) end
---@param x Fragment & Another
local function multiple(x) end
---@generic T: CoreBase
---@param arg fun(obj:T)
local function build(arg) end
build(single)
build(<?multiple?>)
]])
