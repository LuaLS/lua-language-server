local parser = require 'parser'
local returnRead = require 'test.vm.return-read'

---@async
local function publish(vm, uri, text)
    local ast = parser.parse(text)
    lt.assertEquals(ast.errors, {}, text)
    vm:publish(uri, ast)
    return ast
end

---@async
local function check(text, expected)
    local vm = ls.vm.create()
    local ast = publish(vm, 'use', text)
    local read = returnRead(ast)
    for _, name in ipairs(expected) do
        local value, complete = vm:evaluate('use', read)
        lt.assertEquals(complete, true, text)
        local members = ls.vm.asUnion(value) or { value, n = 1 }
        local labels = {}
        for i = 1, members.n do labels[i] = ls.vm.viewValue(members[i]) end
        table.sort(labels)
        lt.assertEquals(table.concat(labels, ' | '), name, text)
        read = ast.next[read]
    end
    return vm, ast
end

local before = [[
local function create()
    local t = {}
    local alias = t
    ---@param count integer
    ---@return string
    function t.read(count) end
    ---@return boolean
    function alias:ready() end
    t[2] = false
    t[false] = 12
]]
for _, target in ipairs { 't', '(t)', 'alias', '((alias))', 't, true' } do
    local text = before .. '    return ' .. target .. [[

end
local obj = create()
return obj.read(1), obj:ready(), obj[2], obj[false], obj.missing
]]
    local vm, ast = check(text, { 'string', 'boolean', 'false', '12', 'nil' })
    local field = assert(ast.first[returnRead(ast)])
    local receiver = assert(ast.first[field])
    lt.assertEquals(vm:getFieldStatus('use', field), 'found')
    local fields = vm:getFieldCompletionNames('use', receiver)
    assert(fields.read and fields.ready and not fields.missing)
    local definitions = assert(vm:getFieldDefinitions('use', field))
    lt.assertEquals(#assert(definitions.use), 1, target)
end

local original = [[
local function create()
    local t = { n = 1 }
]]
local after = [[

    return t
end
local obj = create()
return obj.n
]]
for _, pair in ipairs {
    { 't.n = 2', '2' },
    { 't.n = nil', 'nil' },
    { 't.n = false', 'false' },
    { 't.n = 2; if flag then return t end; t.n = 3', '2 | 3' },
    { 'if flag then return t end; t.n = 3', '1 | 3' },
    { 'if flag then t.n = 2 end', '1 | 2' },
    { 'if flag then t.n = nil end', '1 | nil' },
    { 't.n = 2; if flag then t.n = nil end', '2 | nil' },
    { 't.n = 2; t.n = nil; t.n = 4', '4' },
} do
    check(original .. pair[1] .. after, { pair[2] })
end

check([[
local function create()
    local t = {}
    local early = t.n
    t.n = 3
    return t, early
end
local obj, early = create()
local before = obj.n
obj.n = false
local replaced = obj.n
obj.n = nil
return early, before, replaced, obj.n
]], { 'nil', '3', 'false', 'nil' })

check([[
local function create()
    local t = {}
    t.n = 1
    return t, t
end
local first, same = create()
local second = create()
local alias = first
alias.n = false
return first.n, same.n, second.n, create().n
]], { 'false', 'false', '1', '1' })

check([[
local shared = {}
shared.n = 1
local function singleton() return shared end
local first = singleton()
local second = singleton()
first.n = false
return first.n, second.n, shared.n
]], { 'false', 'false', 'false' })

for _, pair in ipairs {
    { 'if a then t.n = 1 else t.n = 2 end', '1 | 2' },
    { 'if a then t.n = 1; t.n = 4 else t.n = 2 end', '2 | 4' },
    { 'if a then t.n = 1 else alias.n = 2 end', '1 | 2' },
    { 'if a then t.n = 1 elseif b then t.n = 2 else t.n = false end', '1 | 2 | false' },
    { 'if a then t.n = 1 elseif b then t.n = 2 end', '0 | 1 | 2' },
    { 'if a then t.n = 1 else other.n = 2 end', '0 | 1' },
    { 'if a then t.n = 1 else alias = {}; alias.n = 2 end', '0 | 1' },
    { 'if a then t.n = 1 else t.n = nil end', '1 | nil' },
    { 'if a then t.n = 1 else t.n = 2 end; if b then t.n = 3 end', '1 | 2 | 3' },
    { 'if a then t.n = 1 else t.n = 2 end; t.n = 4', '4' },
    { 'while a do if b then t.n = 1 else t.n = 2 end end', '0 | 1 | 2' },
} do
    local body = [[
local t = { n = 0 }
local alias = t
local other = {}
]] .. pair[1]
    check(body .. '\nreturn t.n', { pair[2] })
    check('local function create()\n' .. body .. after, { pair[2] })
end

for _, body in ipairs {
    'local t = {}; t.item = 1; return t',
    'return { item = 1 }',
    'local t = { item = 1 }; return t',
} do
    local vm, ast = check('local function factory() ' .. body .. ' end\n' .. [[
local obj = factory()
local other = factory()
obj.item = nil
return obj.item, other.item
]], { 'nil', '1' })
    local field = returnRead(ast)
    local first = vm:getFieldCompletionNames('use', assert(ast.first[field]))
    local second = vm:getFieldCompletionNames('use', assert(ast.first[ast.next[field]]))
    lt.assertEquals(first.item, nil)
    lt.assertEquals(second.item, true)
end

for _, pair in ipairs {
    { '', '3' },
    { 'rewrite()', '4' },
    { 'if condition then rewrite() end', '3 | 4' },
    { 'rewrite(); t.n = 5', '5' },
    { 'if condition then return t end; rewrite()', '3 | 4' },
    { 'local call = rewrite; call()', '4' },
} do
    check([[
local function create()
    local t = {}
    t.n = 3
    local alias = t
    local function rewrite() alias.n = 4 end
]] .. pair[1] .. after, { pair[2] })
end

for _, text in ipairs {
    'local t = { n = 4 }; t[key] = 0; if a then t.n = 1 else t.n = 2 end',
    'local t = { n = 4 }; local alias = t; alias[key] = 0; if a then t.n = 1 else t.n = 2 end',
} do
    local prefix = '---@type string\nlocal key\n'
    check(prefix .. text .. '\nreturn t.n, t.other', { '1 | 2', '0 | nil' })
    check(prefix .. 'local function create()\n' .. text .. after, { '1 | 2' })
end

check([[
---@type string
local key
local t = {}
local other = {}
other[key] = 0
if flag then t.n = 1 else t.n = 2 end
return other.n
]], { '0 | nil' })

do
    local vm, ast = check([[
local function make()
    local t = { [1] = false }
    t[2] = 9
    return t
end
local first, second = make(), make()
first[1] = nil
return first[1], second[1]
]], { 'nil', 'false' })
    local field = returnRead(ast)
    local first, second = {}, {}
    vm:getFieldCompletionNames('use', assert(ast.first[field]), first)
    vm:getFieldCompletionNames('use', assert(ast.first[ast.next[field]]), second)
    lt.assertEquals(first, { [2] = true })
    lt.assertEquals(second, { true, true })
end

for _, pair in ipairs {
    { 'return { sub = s }' },
    { 'return ({ sub = ((s)) })' },
    { 'local alias = s; return { sub = alias }' },
    { 'return { nested = { sub = s } }', 'root.nested.sub' },
    { 'return { s }', 'root[1]' },
    { 'return { [false] = s }', 'root[false]' },
    { 'return { ["sub"] = s }' },
    { 'local t = { sub = s }; return t' },
    { 'local t = {}; t.sub = s; return t' },
    { 'local t = { sub = s }; s.value = 3; return t', nil, '3' },
    { 'local t = { sub = s }; s.value = nil; return t', nil, 'nil' },
    { 'local t = {}; t.sub = s; s.value = 3; return t', nil, '3' },
    { 'local t = { sub = {} }; t.sub.value = 3; return t', nil, '3' },
    { 'local t = { sub = s }; s.parent = t; return t', 'root.sub.parent.sub' },
    { 's.sub = s; return { sub = s }', 'root.sub.sub' },
    { 'if flag then return { sub = s } end; s.value = 3; return { sub = s }', nil, '1 | 3' },
    { 'local t = { sub = s }; if flag then return t end; s.value = 3; return t', nil, '1 | 3' },
} do
    check([[
local function make(flag)
    local s = {}
    s.value = 1
]] .. pair[1] .. [[

end
local root = make(...)
return ]] .. (pair[2] or 'root.sub') .. '.value', { pair[3] or '1' })
end

check([[
local shared = { count = 0 }
local function make()
    local inner = {}
    inner.count = 1
    return { a = inner, b = inner, public = shared }, inner
end
local first, same = make()
local second = make()
first.a.count = false
first.public.count = 3
return first.b.count, same.count, second.a.count, second.public.count, shared.count
]], { 'false', 'false', '1', '3', '3' })

check([[
local function make()
    return { sub = { value = 1 } }
end
local first = make()
first.sub.value = 3
local second = make()
return first.sub.value, second.sub.value
]], { '3', '1' })

for _, pair in ipairs {
    { '', '1' },
    { 'change()', '2' },
    { 'if flag then change() end', '1 | 2' },
    { 'change(); part.count = 3', '3' },
} do
    for _, expression in ipairs { 'tree', '{ part = part }' } do
        check([[
local function create(flag)
    local part = { count = 1 }
    local tree = { part = part }
    local function change() part.count = 2 end
]] .. pair[1] .. '\nreturn ' .. expression .. [[

end
return create(...).part.count
]], { pair[2] })
    end
end

for _, pair in ipairs {
    { 'return inner()' },
    { 'return (inner())' },
    { 'local t = inner(); return t' },
    { 'local t = inner(); local a = t; return a' },
    { 'local t = inner(); t.n = 2; return t', '2' },
    { 'local t = inner(); t.n = nil; return t', 'nil' },
    { 'local t = inner(); if flag then t.n = 2 end; return t', '1 | 2' },
    { 'return { sub = inner() }', '1', '.sub' },
    { 'local t = {}; t.sub = inner(); return t', '1', '.sub' },
    { 'return shared', '1', '', 'false' },
    { 'return singleton()', '1', '', 'false' },
    { 'return { sub = shared }', '1', '.sub', 'false' },
    { 'return { sub = singleton() }', '1', '.sub', 'false' },
} do
    local suffix = pair[3] or ''
    local expected = pair[2] or '1'
    check([[
local function inner()
    local t = {}
    t.n = 1
    t.keep = 9
    return t
end
local shared = inner()
local function singleton() return shared end
local function make(flag)
]] .. pair[1] .. '\nend\nlocal first = make(...)' .. suffix .. [[

local before = first.n
first.n = false
local nextObject = make(...)]] .. suffix .. [[

return before, first.n, nextObject.n, nextObject.keep
]], { expected, 'false', pair[4] or expected, '9' })
end

check([[
local function inner()
    local t = { n = 1 }
    return t, t
end
local function outer() return inner() end
local first, same = outer()
first.n = false
return first.n, same.n, outer().n
]], { 'false', 'false', '1' })

do
    local vm, ast = check([[
local function leaf()
    local o = {}
    o.count = 3
    o.remove = 4
    return o
end
local function branch()
    local o = leaf()
    o.added = 5
    o.remove = nil
    return o
end
local function wrap() return branch() end
local obj = wrap()
return obj.count, obj.added, obj.remove
]], { '3', '5', 'nil' })
    local field = returnRead(ast)
    local receiver = assert(ast.first[field])
    local names = vm:getFieldCompletionNames('use', receiver)
    lt.assertEquals(names, { count = true, added = true })
    local defs = assert(vm:getFieldDefinitions('use', field))
    lt.assertEquals(#assert(defs.use), 1)
    local value = vm:evaluate('use', receiver)
    local preview = vm:withEvaluation(ls.vm.tablePreviewFields, 'use', receiver, value)
    lt.assertEquals(preview, { count = 3, added = 5 })
end

for _, pair in ipairs {
    { 'local t = inner(); if flag then t.n = 2 else t.n = 3 end; return t', '2 | 3' },
    { 'local t = inner(); local a = t; if flag then a.n = 2 else t.n = 3 end; return t', '2 | 3' },
    { 'local a, b = pair(); if flag then a.n = 2 else b.n = 3 end; return a', '1 | 2' },
    { 'local a, b = pair(); if flag then a.n = 2 else b.n = 3 end; return b', '1 | 3' },
    { 'local t = inner(); local function update() t.n = 2 end; update(); return t', '2' },
    { 'local t = inner(); local function update() t.n = 2 end; if flag then update() end; return t', '1 | 2' },
} do
    check([[
local function inner()
    local t = {}
    t.n = 1
    return t
end
local function pair() return inner(), inner() end
local function make(flag)
]] .. pair[1] .. [[

end
return make(...).n
]], { pair[2] })
end

do
    local lines = { 'local function make0() local t = {}; t.value = 1; return t end' }
    for i = 1, 14 do
        lines[#lines+1] = [[
local function make{}()
    local t = make{}()
    t.count = {}
    if flag then return t end
    t.count = -{}
    return t
end]] % { i, i - 1, i, i }
    end
    lines[#lines+1] = 'local obj = make14()\nreturn obj.value, obj.count'
    local vm, ast = check(table.concat(lines, '\n'), { '1', '-14 | 14' })
    local field = returnRead(ast)
    local receiver = assert(ast.first[field])
    local names = vm:getFieldCompletionNames('use', receiver)
    lt.assertEquals(names, { count = true, value = true })
    local defs = assert(vm:getFieldDefinitions('use', field))
    lt.assertEquals(#assert(defs.use), 1)
end

for _, pair in ipairs {
    { 'if a then t.child.n=1 else t["child"].n=2 end', '1 | 2' },
    { 'if a then t.child.n=1 else alias.n=2 end', '1 | 2' },
    { 'if a then alias.n=1 alias.n=4 else t.child.n=2 end', '2 | 4' },
    { 'if b then alias.n=3 end if a then t.child.n=1 else t.child.n=2 end', '1 | 2' },
    { 't.child[key]=3 if a then t.child.n=1 else t.child.n=2 end', '1 | 2' },
    { 'if a then t.child.n=1 else t.child.n=2 end t.child[key]=3', '1 | 2 | 3' },
    { 'if a then t.child.n=false else t.child.n=nil end', 'false | nil' },
    { 'if a then t.child.n=1 elseif b then t.child.n=2 end', '0 | 1 | 2' },
    { 'if a then t.child.n=1 else t.right.n=2 end', '0 | 1' },
    { 'if a then t.child.n=1 else alias={} alias.n=2 end', '0 | 1' },
    { 'while b do if a then t.child.n=1 else t.child.n=2 end end', '0 | 1 | 2' },
    { 'if a then t.child.n=1 elseif b then goto skip else t.child.n=2 end ::skip::', '0 | 1 | 2' },
} do
    local body = [[
---@type string
local key
local t = {child={n=0},right={n=3}}
local alias = t.child
]] .. pair[1]
    check(body .. '\nreturn t.child.n', { pair[2] })
end

check([[
local x = { n=0 }
local t = { left=x, right=x }
if a then
    t.left.n = 1
    t.right.n = 3
else
    t.right.n = 4
    t.left.n = 2
end
return t.left.n, x.n
]], { '2 | 3', '2 | 3' })

check([[
local t = {child={n=0}}
local old = t.child
t.child = {n=5}
if a then old.n=1 else t.child.n=2 end
return old.n, t.child.n
]], { '0 | 1', '2 | 5' })

check([[
local function create()
    local t = { { n=0 }, [false]={n=4} }
    if a then
        t[1].n=1
        t[false].n=5
    else
        t[false].n=6
        t[1].n=2
    end
    return t
end
local t = create()
return t[1].n, t[false].n
]], { '1 | 2', '5 | 6' })

do
    local code = [[
local function read()
    local t = { child={n=0} }
    if flag then t.child.n=1 else t.child.n=2 end
    return t.child.n
end
local other = 1
return read()
]]
    local vm = check(code, { '1 | 2' })
    local ast = publish(vm, 'use', code:gsub('other = 1', 'other = 2'))
    local result = returnRead(ast)
    local value, ready = vm:evaluate('use', result)
    lt.assertEquals(ready, true)
    lt.assertEquals(ls.vm.viewValue(value), '1 | 2')
    local graph = assert(vm:getGraph('use'))
    local verified = false
    for _, writes in pairs(graph.fieldReadWrites) do
        for _, item in ipairs(writes) do
            if type(item.branch) == 'table' and item.branch.proof then
                assert(graph.fieldWritesByNode[item.write.target] == item.write)
                verified = true
            end
        end
    end
    assert(verified)
end

for _, item in ipairs {
    { 'local t={child={n=0}}', 't.child', 't.child' },
    { 'local t={child={n=0}}', 't.child', '((t)["child"])' },
    { 'local t={child={n=0}}\nlocal c=t.child', 't.child', 'c' },
    { 'local t={child={n=0}}\nlocal c=t.child', 'c', 't.child' },
    { 'local t={{n=0}}', 't[1]', 't[1]' },
    { 'local t={[false]={n=0}}', 't[false]', 't[false]' },
    { 'local t={child={leaf={n=0}}}', 't.child.leaf', 't.child.leaf' },
    { 'local t=inner()', 't.child', 't.child' },
    { 'local _,t=pair()', 't.child', 't.child' },
} do
    check([[
local function inner() return {} end
local function pair() return 0,inner() end
local function make(flag)
    {}
    if flag then {}.n=1 else {}.n=2 end
    return {}
end
local first=make(...)
local before=first.n
first.n=42
local second=make(...)
return before, first.n, second.n
]] % { '{child={n=0}}', item[1], item[2], item[2], item[3] }, { '1 | 2', '42', '1 | 2' })
end

check([[
local function make()
    local t={child={n=0}}
    t.child.n=1
    return t.child,t,t.child
end
local x,t,y=make()
local before=x.n
x.n=2
local seen=t.child.n
y.n=nil
return before, seen, x.n, t.child.n, make().n
]], { '1', '2', 'nil', 'nil', '1' })

check([[
local shared={n=1}
local function make()
    local t={child=shared}
    return t.child
end
local first=make()
first.n=2
return shared.n, make().n
]], { '2', '2' })

check([[
local function make(flag)
    local t={child={n=0}}
    if flag then t.child={n=2} end
    return t.child
end
local a=make(...)
a.n=42
return make(...).n
]], { '0 | 2' })

check([[
local function make()
    local t={child={n=0}}
    t={child={n=2}}
    t.child.n=1
    return t.child
end
local a=make()
a.n=42
return make().n
]], { '1' })

check([[
local function make(key)
    local t={a={n=0},b={n=2}}
    t.a.n=1
    return t[key]
end
local a=make(...)
a.n=42
return make(...).n
]], { '1 | 2' })

for _, pair in ipairs {
    { 't.child', '', '0', '0' },
    { 't.child', 'set()', '1', '1' },
    { 't.child', 'if flag then set() end', '0 | 1', '0 | 1' },
    { 't.child', 't.child={n=3}; set()', '1', '0' },
    { 't.child', 'set(); t.child={n=3}', '3', '1' },
    { 't.child', 'set(); t.child={n=3}; set()', '1', '1' },
    { 'alias', 't.child={n=3}; set()', '3', '1' },
    { 't["child"]', 'local other=t; other.child={n=3}; set()', '1', '0' },
} do
    check([[
local function make(flag)
    local old={}
    local t={}
    local alias=t.child
    local function set() {}.n=1 end
    {}
    return t.child,t,old
end
local x,t,original=make(...)
return x.n, t.child.n, original.n
]] % { '{n=0}', '{child=old}', pair[1], pair[2] }, { pair[3], pair[3], pair[4] })
end

check([[
local function make()
    local t={child={n=0}}
    local function set() t.child.n=1 end
    return t.child.n,t.child,set()
end
local before,child=make()
return before,child.n
]], { '0', '1' })

do
    local calls = ('set()\n'):rep(48)
    check([[
local function make()
    local t={n={n=0}}
    local function set() t.n.n=1 end
]] .. calls .. [[
    return t.n
end
return make().n
]], { '1' })
end

local picked = [[
local function pick()
    local rows = {}
    rows[#rows+1] = { type = 7, fields = false, title = 'title' }
    local first = rows[1]
    return first, first
end
]]
check(picked .. [[
local a, b = pick()
return a.type, b.fields, a.title
]], { 'integer', 'boolean', 'string' })

do
    local vm = ls.vm.create()
    local ast = publish(vm, 'pick', picked .. [[
local a, b = pick()
local c = pick()
return a, b, c
]])
    local first = returnRead(ast)
    local second = ast.next[first]
    local a = assert(vm:evaluate('pick', first))
    local b = assert(vm:evaluate('pick', second))
    local c = assert(vm:evaluate('pick', ast.next[second]))
    assert(ls.vm.asType(a) and rawequal(a, b) and not rawequal(a, c))
end
