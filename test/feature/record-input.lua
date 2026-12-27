---@async
local function check(text)
    local config = {
        ['type-param-mismatch'] = 'Any',
        ['type-assign-mismatch'] = 'Any',
    }
    TEST_FRAME(text, function (marks, uri)
        local errors = {}
        for _, issue in ipairs(ls.feature.diagnostic(uri)) do
            if config[issue.code] then
                errors[#errors+1] = { issue.start, issue.finish }
            end
        end
        table.sort(errors, function (a, b) return a[1] < b[1] end)
        lt.assertEquals(errors, marks['?'] or {}, text)
    end, { ['Lua.diagnostics.neededFileStatus'] = config })
end

check([[
---@param box {value:integer}
local function accept(box) end
---@generic T
---@param box {value:T}
local function infer(box) end
local t = {}
local alias = t
infer(<?t?>)
alias.value = 3
accept(t)
infer(alias)
---@type {value:integer}
local first = alias
t.value = 'bad'
accept(<?alias?>)
---@type {value:integer}
local other = <?t?>
alias.value = nil
infer(<?t?>)
accept(<?t?>)
]])

check([[
---@type boolean
local flag
---@param box {value:string}|{value:integer}
local function accept(box) end
local t = {}
local alias = t
if flag then t.value=1 else t.value=4 end
accept(alias)
---@type {value:integer}
local first = t
---@type {value:integer}
local second
second = alias
local other = {}
if flag then other.value=5 end
---@type {value:integer}
local partial = <?other?>
]])

check([[
---@param t {nested:{value:integer}}
local function expect(t) end
local t = {}
t.nested = {}
t.nested.value = 1
expect(t)
t.nested.value = 'bad'
expect(<?t?>)
local child = {value=1}
child.value = false
expect({nested=<?child?>})
]])

check([[
local function make()
    local item = {}
    item.value = 4
    return item
end
---@param box {value:integer}
local function expect(box) end
expect(make())
local one, other = make(), make()
one.value = 'changed'
expect(<?one?>)
expect(other)
---@type {value:string}
local wrong = <?make()?>
]])

check([[
---@param t {value:integer}
local function expect(t) end
local t = {}
---@type string
local key
t[key] = 1
expect(t)
local shared = {value='initial'}
local function update() shared.value = 5 end
update()
expect(shared)
]])

check([[
---@param t {nested:{value:integer}}
local function expect(t) end
local t = {nested={value=1}}
t.value = false
expect(t)
local missing = {nested={}}
missing.value = 3
expect(<?missing?>)
]])

check([[
---@overload fun(t:{other:number}):number
---@overload fun(t:{nested:{value:integer}}):integer
---@overload fun(t:{nested:{value:string}}):string
local function choose(t) end
local t = {nested={value=1}}
t.nested.value = 'x'
---@type string
local correct = choose(t)
---@type integer
local wrong = <?choose(t)?>
]])

check([[
---@param item {value:integer}
local function accept(item) end
local function make() return {child={value='old'}} end
local t = make()
local alias = t.child
accept(<?t.child?>)
if a then t.child.value=1 else alias.value=2 end
accept(t.child)
accept(alias)
---@type {value:integer}
local ok = t.child
local other = make()
if a then other.child.value=1 end
accept(<?other.child?>)
---@type {value:integer}
local wrong = <?other.child?>
]])

check([[
---@param item {value:integer}
local function accept(item) end
local t = {left={value='old'}, right={value='bad'}}
local alias = t.left
local function update() alias.value = 4 end
update()
accept(t.left)
accept(alias)
accept(<?t.right?>)
]])
