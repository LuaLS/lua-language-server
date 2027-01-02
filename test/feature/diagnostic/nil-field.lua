local prefix = [[
---@class Item
---@field id integer
---@class Owner
---@field item? Item
---@field run? fun()
---@field child Owner
local Owner = {}
]]

---@async
local function check(text, expected, hideDead)
    TEST_FRAME(prefix .. text, function (_, uri, scope)
        local source = assert(scope:getDocument(uri)).text
        local found = {}
        lt.assertEquals(#scope.vm.files[uri].errors, 0, text)
        for _, d in ipairs(ls.feature.diagnostic(uri)) do
            if hideDead then assert(d.code ~= 'unreachable-code') end
            if d.code == 'type-need-check-nil' then
                found[#found+1] = source:sub(d.start+1, d.finish)
            end
        end
        table.sort(found)
        table.sort(expected)
        lt.assertEquals(found, expected, text)
    end, {
        ['Lua.diagnostics.disable'] = hideDead and { 'unreachable-code' } or {},
        ['Lua.diagnostics.neededFileStatus'] = { ['type-need-check-nil'] = 'Any' },
        ['Lua.runtime.nonstandardSymbol'] = { '?.', '?:', '?(', '?[' },
    })
end

check([[
---@param clear boolean
local function read(clear)
    ---@type Item?
    local current = { id = 1 }
    local first = current.id
    if clear then current = nil end
    local last = current.id
    return first, last
end
]], { 'current' })

check([[
---@type Item?
local current = { id = 1 }
---@type (fun(): integer)?
local read = function() return 1 end
return current.id, read()
]], {})

check([[
---@class ActivePage
local Active = {}
function Active:open() end
---@class StaticPage
local Static = {}
---@type (ActivePage | StaticPage)~
local guessed
---@type ActivePage | StaticPage
local certain
---@type ActivePage | StaticPage~
local mixed
---@type Owner
local owner
guessed:open()
certain:open()
mixed:open()
owner.run()
]], { 'certain:open', 'owner.run' })

check([[
---@class ActivePanel
local Active = {}
function Active:open() end
---@class StaticPanel
local Static = {}
---@class PanelList
local List = {}
function List:init()
    self.items = {}
end
---@param a ActivePanel
---@param b StaticPanel
function List:fill(a, b)
    self.items[#self.items + 1] = a
    self.items[#self.items + 1] = b
end
---@param i integer
function List:show(i)
    local page = self.items[i]
    page:open()
end
]], {})

check([[
---@class Worker
---@field item? Item
local Worker = factory()
Worker.depth = 0
function Worker:enter()
    if self.depth ~= 0 then return end
    local item = self.item
    local first = item.id
    if not item then return end
    self.depth = self.depth + 1
    return first, item.id
end
]], { 'item' })

check([[
local mail
local function get()
    if not mail then
        mail = {}
        function mail:save(data)
            self.value = data
            return function () return self.value end
        end
    end
    return mail
end
]], {})

check([[
local view = {}
function view:save()
    self.value = true
    return view.value
end
view = nil
]], { 'view' })

check([[
local view = {}
---@param self Owner?
function view:save()
    self.value = true
end
view = {}
]], { 'self' })

check([[
local view
view = {}
function view:save()
    self.value = true
    self = nil
    self.value = false
end
]], { 'self' })

check([[
local view = {}
function view:save(reset)
    if reset then self = nil end
    self.value = true
end
]], { 'self' })

check([[
---@param view Owner?
local function install(view)
    if not view then return end
    function view:save()
        self.value = true
    end
end
]], {})

check([[
local view = {}
function view:reset()
    self = nil
    view.value = true
    view = {}
    self.value = false
end
]], { 'self' })

check([[
local view = {}
function view:reset()
    view = nil
    self.value = true
end
]], {})

check([[
local view = {}
function view:reset()
    self = {}
    return function ()
        self = nil
        self.value = true
        view.value = true
    end
end
]], { 'self' })

check([[
function Owner:read()
    local item = self.item
    return item.id, self.item.id, self['item'].id
end
---@param o Owner
local function call(o)
    o.run()
    o:run()
    o.run?()
    if o.run then o.run() end
    if o.run then o:run() end
    return o.item?.id, o?.item?.id
end
]], { 'item', 'self.item', "self['item']", 'o.run', 'o:run' })

check([[
---@param o Owner
---@param v { item?: Item }
---@param items Item?[]
---@param dict table<string, Item | nil>
---@param i integer
local function read(o, v, items, dict, i)
    local a = o.child.item.id
    local b = items[i].id
    local c = items[1].id
    local d = dict['key'].id
    local e = v.item.id
    if items[1] then return items[1].id end
    if dict.key then return dict.key.id end
    if v['item'] then return v.item.id end
    if not o.item then return end
    return o.item.id
end
]], { 'items[1]', "dict['key']", 'v.item' })

check([[
---@param o Owner
---@param other Owner
---@param update fun()
local function invalidated(o, other, update)
    if o.item then
        update()
        local a = o.item.id
    end
    if o.item then
        o.item = nil
        local b = o.item.id
    end
    if o.item then
        o = other
        local c = o.item.id
    end
    return o.item and o.item.id
end
]], { 'o.item', 'o.item' })

check([[
---@param o Owner
---@param anyValue any
---@param lookup fun(): Item?
local function skip(o, anyValue, lookup)
    return o.missing.id, anyValue.item.id, lookup().id, o.item
end
local obj = {}
return obj.noSuchField.id
]], { 'lookup()' })

check([[
---@class Library
local M = {}
function M:read()
    self:finish()
    M.done()
    return M.options.value
end
function M:finish() end
function M.done() end
M.options = { value = 7 }
]], {})

check([[
---@class Module
local M = {}
function M.done() end
function M:reset()
    M.done = nil
    M.done()
end
]], { 'M.done' })

check([[
---@class Converted
---@field (get) item? Item
---@field (set) item string
---@param o Converted
local function read(o)
    o.item = 'key'
    return o.item.id
end
]], { 'o.item' })

check([[
function Owner:early()
    do return end
    if self.item then return self.item.id end
end
]], {})

check([[
---@param item Item?
local function visit(item)
    do return end
    local ignored = function ()
        return item.id
    end
end
]], { 'item' })

check([[
function Owner:jump()
    goto use
    self.run()
    ::use::
    return self.item.id
end
]], { 'self.item' })

check([[
function Owner:early()
    do return end
    self.run()
    return self.item.id
end
]], {}, true)

check([[
local function outer()
    do return end
    ---@param owner Owner
    local function inner(owner)
        local item = owner.item.id
        do return end
        owner.run()
    end
end
]], { 'owner.item' })

check([[
---@class Queue
---@field pending? Item[]
local Queue = {}
---@param item Item
function Queue:push(item)
    if not self.pending then
        self.pending = {}
    end
    self.pending[#self.pending+1] = item
end
---@param o Owner
---@param item Item
---@param make fun(): Item
local function fill(o, item, make)
    if o.item == nil then o['item'] = item end
    local a = o.item.id
    if not o.run then o.run = function () end end
    o.run()
    if not o.item then o.item = make() end
    return o.item.id
end
]], {})

check([[
---@param o Owner
---@param other Owner
---@param maybe fun(): Item?
---@param update fun()
---@param flag boolean
local function unsafe(o, other, maybe, update, flag)
    if flag then o.item = {} end
    local a = o.item.id
    if not o.item then o.item = maybe() end
    local b = o.item.id
    if not o.item then other.item = {} end
    local c = o.item.id
    if not o.item then o.item = {} end
    update()
    local d = o.item.id
    if not o.item then o.item = {} end
    o = other
    local e = o.item.id
    if not o.item then o.item = {} end
    o.item = nil
    return o.item.id
end
]], { 'o.item', 'o.item', 'o.item', 'o.item', 'o.item' })

check([[
---@class Property
---@field (get) item? Item
---@field (set) item string
---@param o Property
local function fill(o)
    if not o.item then o.item = 'id' end
    return o.item.id
end
]], { 'o.item' })

check([[
---@param initial Owner
---@param flag boolean
local function loop(initial, flag)
    while flag do
        initial.item = {}
    end
    return initial.item.id
end
---@param dynamicKey Owner
---@param name string
local function dynamic(dynamicKey, name)
    if not dynamicKey.item then dynamicKey.item = {} end
    dynamicKey[name] = nil
    return dynamicKey.item.id
end
---@param skippedPath Owner
---@param flag boolean
local function skipped(skippedPath, flag)
    if not skippedPath.item and flag then skippedPath.item = {} end
    return skippedPath.item.id
end
]], { 'initial.item', 'dynamicKey.item', 'skippedPath.item' })

check([[
---@alias MaybeItem Item?
---@class AliasBox
---@field item MaybeItem
---@param box AliasBox
---@param items Item?[]
---@param record { item?: Item }
---@param value Item
local function init(box, items, record, value)
    if not box.item then box.item = value end
    local a = box.item.id
    box.item = nil
    box.item = value
    local direct = box.item.id
    if items[1] == nil then items[1] = value end
    local b = items[1].id
    record.item = record.item or value
    return record.item.id
end
]], {})

check([[
---@param create fun(): Item
---@param maybe fun(): Item?
---@param run fun(cb: fun())
---@param pair fun(): (Item, Item?)
local function register(create, maybe, run, pair)
    local current
    local optional
    local second
    run(function()
        if not current then current = create() end
        local id = current.id
        if not optional then optional = maybe() end
        local fallback = optional.id
        if not second then
            local first
            first, second = pair()
        end
        local other = second.id
        run(function() current = nil end)
        return current.id
    end)
    current = current or create()
    optional = optional or maybe()
end
]], { 'optional', 'second', 'current' })

check([[
---@param create fun(): Item
---@param maybe fun(): Item?
---@param run fun(cb: fun())
local function setup(create, maybe, run)
    local result, optional, cleared, unchecked
    run(function() result = create() end)
    run(function() optional = maybe() end)
    run(function() cleared = create() end)
    run(function() unchecked = create() end)
    local function reset() cleared = nil end
    if result and result.id then
        run(function() use(result.id) end)
    end
    if optional then run(function() use(optional.id) end) end
    if cleared then run(function() use(cleared.id) end) end
    run(function() use(unchecked.id) end)
end
]], { 'optional', 'cleared', 'unchecked' })

check([[
---@param create fun(): Item
---@param maybe fun(): Item?
---@param run fun(cb: fun())
local function setup(create, maybe, run)
    local mixed, stable
    run(function() mixed = create() end)
    run(function() mixed = maybe() end)
    run(function() stable = create() end)
    run(function() stable = { id = 2 } end)
    if mixed and stable then
        run(function() use(mixed.id, stable.id) end)
    end
end
]], { 'mixed' })

check([[
---@param (deferred) later fun()
local function queue(later) end
---@param run fun(cb: fun())
local function setup(run)
    local current
    run(function() current = { id = 1 } end)
    if current then
        run(function() use((current).id) end)
        queue(function() use(current.id) end)
        local saved = function() use(current.id) end
        run(saved)
        run(function()
            return function() use(current.id) end
        end)
    end
end
]], { 'current', 'current', 'current' })

check([[
local map, reverse
local function reset()
    map = nil
    reverse = nil
end
local function build(list)
    if map then return end
    map = {}
    reverse = {}
    for i, k in ipairs(list()) do
        map[k] = i
        reverse[i] = k
    end
    use(map.id)
    reset()
    return reverse.id
end
]], { 'reverse' })

check([[
---@param make fun(): Item
---@param maybe fun(): Item?
local function setup(make, maybe)
    local good, bad
    local function clear() good, bad = nil, nil end
    local function use()
        if not good then good = make() end
        if not bad then bad = maybe() end
        update()
        return good.id, bad.id
    end
    return use, clear
end
]], { 'bad' })

check([[
---@param make fun(): Item
---@param maybe fun(): Item?
local function setup(make, maybe)
    ---@type Item?, Item?, Item?
    local current, cleared, optional
    local function clear() current, cleared = nil, nil end
    local function start()
        if current then return end
        current = make()
        local id = current.id
        cleared = make()
        clear()
        local after = cleared.id
        optional = maybe()
        return optional.id
    end
    return start, clear
end
]], { 'cleared', 'optional' })

check([[
---@param run fun(a: fun(), b: fun())
local function setup(run)
    ---@type Item?
    local current
    local function clear() current = nil end
    local function fill() current = { id = 1 } end
    if not current then return end
    run(fill, clear)
    use(current.id)
    if not current then return end
    fill()
    use(current.id)
    run(clear, fill)
    use(current.id)
end
]], { 'current', 'current' })

check([[
---@class Button
---@field root { show: fun(self: table) }
---@field enable fun(self: Button)
---@class Panel
---@field button? Button
local Panel = {}
function Panel:refresh()
    if self.button then
        self.button.root:show()
        self.button:enable()
        self['button']:enable()
    end
end
---@param panel Panel
---@param update fun(p: Panel)
---@param make fun(): Button
local function init(panel, update, make)
    panel.button = make()
    update(panel)
    panel.button:enable()
    update(panel)
    panel.button:enable()
end
]], {})

check([[
---@generic K, V
---@param key K
---@param value V
---@writes target: { [K]: V }
local function put(target, key, value) end
---@writes target: { item: nil }
local function clear(target) end
---@param same Owner
---@param dynamic Owner
---@param fixed Owner
---@param other Owner
---@param optional Owner
---@param key string
local function writes(same, dynamic, fixed, other, optional, key)
    if same.item then
        put(same, 'item', nil)
        local a = same.item.id
    end
    if dynamic.item then
        put(dynamic, key, nil)
        local b = dynamic.item.id
    end
    if fixed.item then
        clear(fixed)
        local c = fixed.item.id
    end
    if other.item then
        put(other, 'extra', nil)
        put(other, 1, nil)
        put(other, false, nil)
        local d = other.item.id
    end
    if optional.item then
        clear?(optional)
        local e = optional.item.id
    end
end
]], { 'same.item', 'dynamic.item', 'fixed.item', 'optional.item' })

check([[
local result
---@param value Owner
local function update(value)
    result = value
    local id = result and result.item and consume(result.item.id) or 0
    if result.item then
        return result['item'].id
    end
end
]], {})

check([[
---@param current Owner
---@param other Owner
local function run(current, other)
    local function replace() current = other end
    if current.item then
        consume(current['item'].id, replace(), current.item.id)
    end
    if current.item then
        replace()
        consume(current.item.id)
    end
    if current.item then
        current = other
        consume(current.item.id)
    end
    if current.item then
        current.item = nil
        consume(current.item.id)
    end
    if current.item then
        return function () return current.item.id end
    end
end
]], { 'current.item', 'current.item', 'current.item', 'current.item', 'current.item' })

check([[
---@param captured Owner
---@param changed Owner
---@param replaced Owner
---@param other Owner
local function writes(captured, changed, replaced, other)
    local function clear() captured.item = nil end
    local function reset(o) o.item = nil end
    local function replace() replaced = other end
    if captured.item then
        clear()
        local a = captured.item.id
    end
    if changed.item then
        reset(changed)
        local b = changed.item.id
    end
    if replaced.item then
        replace()
        local c = replaced.item.id
    end
end
]], { 'captured.item', 'changed.item', 'replaced.item' })

check([[
---@generic K, V
---@param key K
---@param value V
---@writes target: { [K]: V }
local function put(target, key, value) end
---@param owner Owner
---@param flag boolean
local function bind(owner, flag)
    local assign = put
    if not owner.item then return end
    if flag then assign(owner, 'item', nil) end
    return owner.item.id
end
]], { 'owner.item' })

check([[
---@param value Item
function Owner:prepare(value)
    self.ready = nil
    local before = self.ready.id
    self['ready'] = value
    self.item = nil
    self.item = value
    self.conditional = nil
    if flag then self.conditional = value end
    self.reset = nil
    self.reset = value
    self.early = nil
    if skip then return end
    self.early = value
end
function Owner:clear()
    self.reset = nil
end
---@param owner Owner
local function read(owner)
    return owner.ready.id, owner.item.id, owner.conditional.id, owner.reset.id, owner.early.id
end
]], { 'self.ready', 'owner.item' })

check([[
---@param value Item
---@param maybe Item?
function Owner:prepare(value, maybe)
    self.optional = nil
    self.optional = maybe
    local current = self.optional.id
    self.jumped = nil
    if skip then goto done end
    self.jumped = value
    ::done::
end
---@param owner Owner
local function read(owner)
    return owner.optional.id, owner.jumped.id
end
]], { 'self.optional' })

check([[
---@class Buffer
local Buffer = {}
---@param item Item
function Buffer:prepare(item)
    self.active = nil
    self.active = item
    self.pending = nil
    if flag then self.pending = item end
end
function Buffer:read()
    return self.active.id, self.pending.id
end
]], {})

check([[
---@param item Item
---@param other Owner
function Owner:prepare(item, other)
    self.rebound = nil
    self = other
    self.rebound = item
end
---@param owner Owner
local function read(owner)
    return owner.rebound.id
end
]], {})

check([[
---@param item Item
---@param acquire fun(): Item?
function Owner:load(item, acquire)
    self.tab = item
    self.page = acquire()
    local first = self.page.id
    if self.page then return self.page.id end
end
function Owner:clear()
    local before = self.tab.id
    self.tab = nil
    return self.tab.id
end
function Owner:read()
    return self.tab.id, self.page.id
end
---@param owner Owner
local function read(owner)
    return owner.tab.id, owner.page.id
end
]], { 'self.tab', 'self.page' })

check([[
---@generic K, V
---@param key K
---@param value V
---@writes target: { [K]: V }
local function put(target, key, value) end
local api = {}
function api.log(a, b, c) end
api.put = put
---@param guarded Owner
---@param filled Owner
---@param changed Owner
---@param factory fun(): Item
local function calls(guarded, filled, changed, factory, key)
    if guarded.item then
        visit(api.log(guarded, key, 1), guarded.item.id)
        api.log(guarded, key, guarded.item.id)
        local a = guarded.item.id
    end
    if not filled.item then filled.item = factory() end
    api.log(filled, key, 1)
    local b = filled.item.id
    if changed.item then
        visit(api.put(changed, key, nil), changed.item.id)
        local c = changed.item.id
    end
end
]], { 'changed.item', 'changed.item' })

check([[
---@param nested Owner
---@param direct Owner
---@param alias Owner
local function writes(nested, direct, alias, key)
    if not nested.item then nested.item = {} end
    if not nested.item[key] then nested.item[key] = 1 end
    local a = nested.item.id
    if direct.item then
        direct[key] = nil
        local b = direct.item.id
    end
    local other = alias
    if alias.item then
        other[key] = nil
        local c = alias.item.id
    end
end
]], { 'direct.item', 'alias.item' })

check([[
---@param data Owner
---@param make fun(): Item
local function branch(data, make, target)
    if not data.item then data.item = make() end
    if data.run and not data.run() then data.run = nil end
    local name = target.name
    if name == 'point' then
        return data.item.id
    elseif not target:missing() then
        return data.item.id
    end
end
]], {})

check([[
---@param config Owner
---@param queue Owner
---@param value Item
---@param changed Owner
---@param rebound Owner
local function loops(config, queue, value, changed, rebound, other)
    config.item = value
    for k in iterator do visit(k) end
    for k in iterator do visit(k, config.item.id) end
    if not queue.item then return end
    for i = 1, limit do
        visit(queue.item.id)
        queue.child[i] = i
    end
    queue.item = nil
    local a = queue.item.id
    if not changed.item then return end
    for i = 1, limit do
        visit(changed.item.id)
        changed.item = nil
    end
    rebound.item = value
    for k in iterator do
        visit(rebound.item.id)
        rebound = other
    end
end
]], { 'queue.item', 'changed.item', 'rebound.item' })

check([[
---@param copied Owner
---@param overwritten Owner
---@param iteratorWrite Owner
local function copy(copied, overwritten, iteratorWrite, dest, source)
    copied.item = {}
    for group in groups do
        if not group then goto continue end
        group:init()
        for k, v in pairs(source) do
            if not dest[k] and not k:match '^__' then
                copied.item[k] = true
                dest[k] = v
            end
        end
        for k, v in pairs(source.extra) do
            if not dest.extra[k] then
                copied.item[k] = true
                dest.extra[k] = v
            end
        end
        ::continue::
    end
    overwritten.item = {}
    local target = overwritten
    for k, v in pairs(source) do
        if not dest.extra[k] then
            overwritten.item[k] = true
            target[k] = v
        end
    end
    local function step() iteratorWrite.item = nil end
    if iteratorWrite.item then
        for k in step do visit(iteratorWrite.item.id) end
    end
end
]], { 'overwritten.item', 'iteratorWrite.item' })

check([[
---@param direct Owner
---@param indirect Owner
local function recursive(direct, indirect, key)
    direct.child = direct
    if direct.item then
        direct.child[key] = nil
        local a = direct.item.id
    end
    local alias = indirect
    indirect.child = alias
    if indirect.item then
        indirect.child[key] = nil
        local b = indirect.item.id
    end
end
]], { 'direct.item', 'indirect.item' })

check([[
---@param now fun()
---@param (deferred) later fun()
local function run(now, later) end
---@param active Owner
---@param delayed Owner
---@param replaced Owner
local function check(active, delayed, replaced)
    if active.item and delayed.item then
        run(function() visit(active.item.id) end,
            function() visit(delayed.item.id) end)
    end
    if replaced.item then
        run(function()
            replaced.item = nil
            visit(replaced.item.id)
        end, function() end)
    end
end
]], { 'delayed.item', 'replaced.item' })

check([[
---@alias Schedule async[f] fun((deferred) f: async fun())
---@type Schedule
local schedule
---@type fun(cb: fun())
local run
---@param later Owner
---@param now Owner
---@param saved Owner
---@param unguarded Owner
local function check(later, now, saved, unguarded)
    if later.run then schedule(function() later.run() end) end
    if now.run then run(function() now:run() end) end
    if saved.item then
        local cb = function() return saved.item.id end
        run(cb)
    end
    run(function() visit(unguarded.item.id) end)
end
]], { 'later.run', 'saved.item', 'unguarded.item' })

check([[
local Queue = {}
---@param (deferred) delayed fun()
---@param immediate fun()
function Queue:add(delayed, immediate) end
---@param first Owner
---@param second Owner
---@param third Owner
local function check(first, second, third)
    if first.item and second.item then
        Queue:add(function() visit(first.item.id) end, function() visit(second.item.id) end)
    end
    if third.item then
        Queue.add(Queue, function() visit(third.item.id) end, function() end)
    end
end
]], { 'first.item', 'third.item' })

check([[
---@param cb fun()
local function run(cb) cb() end
---@param inside Owner
---@param nested Owner
---@param cleared Owner
local function check(inside, nested, cleared)
    if inside.item then
        run(function()
            update()
            visit(inside.item.id)
        end)
    end
    if nested.item then
        run(function()
            return function() visit(nested.item.id) end
        end)
    end
    local function clear() cleared.item = nil end
    if cleared.item then
        run(function() clear() visit(cleared.item.id) end)
    end
end
]], { 'nested.item', 'cleared.item' })

check([[
---@overload fun(mode: 'now', cb: fun())
---@overload fun(mode: 'later', (deferred) cb: fun())
local function choose(mode, cb) end
---@param now Owner
---@param later Owner
local function test(now, later)
    if now.item then choose('now', function() visit(now.item.id) end) end
    if later.item then choose('later', function() visit(later.item.id) end) end
end
]], { 'later.item' })

check([[
---@param (deferred) ... fun()
local function hooks(...) end
---@param now Owner
---@param first Owner
---@param second Owner
local function check(now, first, second)
    if first.item and second.item then
        hooks(function() visit(first.item.id) end, function() visit(second.item.id) end)
    end
    if now.item then
        hooks(function()
            if not now.item then return end
            visit(now.item.id)
        end)
    end
end
]], { 'first.item', 'second.item' })

check([[
---@param f fun()
local function call(f, arg) f() end
---@param before Owner
---@param during Owner
---@param assigned Owner
local function check(before, during, assigned)
    local function clear() before.item = nil end
    if before.item then
        call(function() visit(before.item.id) end, clear())
    end
    if during.item then
        call(function()
            if reset then during.item = nil end
            visit(during.item.id)
        end)
    end
    if assigned.item then
        call(function()
            assigned = other
            visit(assigned.item.id)
        end)
    end
end
]], { 'before.item', 'during.item', 'assigned.item' })

check([[
---@type (fun((deferred) f: fun()))?
local schedule
---@generic T
---@param value T
---@param (deferred) callback fun(arg: T)
local function queue(value, callback) end
---@param delayed Owner
---@param generic Owner
---@param immediate Owner
local function check(delayed, generic, immediate)
    if delayed.item then schedule?(function() visit(delayed.item.id) end) end
    if generic.item then queue(1, function(n) visit(generic.item.id, n) end) end
    if immediate.item then
        local function run(cb) cb() end
        run(function() visit(immediate.item.id) end)
    end
end
]], { 'delayed.item', 'generic.item' })

do
    local reads = [[
---@generic K
---@param key K
---@reads object[K]
---@return Item?
local function get(object, key) end
---@reads object['item']
local function find(object) end
---@generic K
---@param key K
---@reads object[K]
local function reverse(key, object) end
]]
    check(reads .. [[
---@reads obj['item']
local function fixed(obj, item) end
---@generic K
---@param item K
---@reads obj[K]
local function byKey(obj, item) end
---@reads obj[MissingKey]
local function missing(obj) end
---@param t Owner
local function test(t)
    if fixed(t, 'run') then print(t.item.id) end
    if byKey(t, 'run') then print(t.item.id) end
    if missing(t) then print(t.item.id) end
end
]], { 't.item', 't.item' })
    check(reads .. [[
---@alias ItemKey 'item'
---@reads t[ItemKey]
local function byAlias(t) end
---@generic K
---@param options { key: K }
---@reads t[K]
local function nested(t, options) end
---@param t Owner
---@param key 'item' | 'run'
local function test(t, key)
    if byAlias(t) then print(t.item.id) end
    if nested(t, { key = 'item' }) then print(t.item.id) end
    if get(t, key) then print(t.item.id) end
end
]], { 't.item' })
    check(reads .. [[
function Owner:fill()
    local fetch = get
    if not fetch(self, 'item') then
        self.item = { id = 1 }
    end
    notify()
    return self.item.id
end
function Owner:checks()
    if get(self, 'item') then print(self['item'].id) end
    if nil ~= reverse('item', self) then print(self.item.id) end
    if find(self) then print(self.item.id) end
    if get(self, 'item') == nil then return end
    return self.item.id
end
]], {})

    check(reads .. [[
---@param a Owner
---@param b Owner
---@param k string
local function check(a, b, k)
    if get(a, 'item') then print(b.item.id) end
    if get(a, 'run') then print(a.item.id) end
    if get(a, k) then print(a.item.id) end
    if not get(a, 'item') then print(a.item.id) end
    if get(a, 'item') == nil then print(a.item.id) end
    if get(a, 'item') or enabled then print(a.item.id) end
    if get(a, 'item') then
        a.item = nil
        print(a.item.id)
    end
    if get(a, 'item') then
        a = b
        print(a.item.id)
    end
    local function get(object, key) end
    if get(a, 'item') then print(a.item.id) end
end
]], { 'b.item', 'a.item', 'a.item', 'a.item', 'a.item', 'a.item', 'a.item', 'a.item', 'a.item' })

    check(reads .. [[
---@param cb fun()
local function now(cb) end
---@param (deferred) cb fun()
local function later(cb) end
---@writes o: { item: nil }
local function clear(o) end
function Owner:callbacks()
    if not get(self, 'item') then return end
    now(function() print(self.item.id) end)
    later(function() print(self.item.id) end)
    clear(self)
    print(self.item.id)
end
]], { 'self.item', 'self.item' })

    check(reads .. [[
function Owner:both()
    if get(self, 'item') and get(self, 'run') then
        print(self.item.id)
        self.run()
    end
end
]], {})

    check(reads .. [[
---@generic K
---@param key K
---@reads self[K]
function Owner:query(key) end
function Owner:read()
    if self:query('item') then return self.item.id end
    if self.query(self, 'item') then return self.item.id end
end
]], {})
end

check([[
---@generic T
---@declareclass name
---@param name `T`
---@return T
local function Class(name) end
---@class PendingView
local View = Class('PendingView')
function View:__init()
    ---@type table|nil
    self.pending = nil
end
function View:request()
    print(self['pending'].id)
    send(function(result)
        self.pending = { id = result.id, time = clock() }
        notify()
        publish({ id = self.pending.id })
    end)
end
]], { "self['pending']" })

check([[
---@class CombatBase
---@field find (fun(self: CombatBase): Item?)?
---@field hit? fun(self: CombatBase)
local Base = {}
---@class Hero: CombatBase
local Hero = {}
function Hero:find() end
function Hero:hit() end
function Hero:run()
    self:find()
    later(function() self:hit() end)
end
---@class Other: CombatBase
local Other = {}
function Other:run()
    self:find()
    self:hit()
end
function Base:run()
    self:find()
end
---@class SubHero: Hero
local SubHero = {}
function SubHero:run()
    self:find()
end
]], { 'self:find', 'self:find', 'self:hit' })

check([[
---@class ActionBase
---@field hit? fun(self: ActionBase)
local Base = {}
---@class ConditionalAction: ActionBase
local Conditional = {}
if enabled then
    function Conditional:hit() end
end
---@class ResetAction: ActionBase
local Reset = {}
function Reset:hit() end
Reset.hit = nil
---@class PrivateAction: ActionBase
local Private = {}
---@private
function Private:hit() end
---@param a ConditionalAction
---@param b ResetAction
---@param c PrivateAction
local function run(a, b, c)
    a:hit()
    b:hit()
    c:hit()
end
]], { 'a:hit', 'b:hit', 'c:hit' })

check([[
---@param value Item?
local function get(value)
    if not value then return nil end
    return value
end
---@param value Item?
function Owner:load(value)
    local result = get(value)
    self.cache = result
    self.item = result
    ---@type Item?
    self.other = result
    return result.id, self.cache.id, self.item.id, self.other.id
end
function Owner:read()
    return self.cache.id, self.item.id, self.other.id
end
]], { 'result', 'self.cache', 'self.item', 'self.item', 'self.other', 'self.other' })

check([[
---@generic T
---@declareclass name
---@param name `T`
---@return T
local function Class(name) end
---@class Logger
local Logger = Class('Logger')
Logger.clock = function() return 1 end
---@param option { clock?: fun(): number }
function Logger:init(option)
    self.custom = option.clock
    self.custom()
    self.clock = option.clock
    self.clock()
    self['clock'] = nil
    self.clock()
end
]], { 'self.custom' })

TEST_FRAME([[
---@class Options
---@field owner? Player
---@param data Options
local function create(data)
    if not data.owner then data.owner = engine.players.find() end
    return data.owner.id
end
---@param other Options
local function tryCreate(other)
    if not other.owner then other.owner = engine.players.tryFind() end
    return other.owner.id
end
]], function (_, uri, scope)
    scope:buildRoots({})
    local root, meta = scope.roots[1], scope.roots[2]
    local tools <close> = test.openBuiltin(scope, meta.uri / 'tools-lua.lua')
    local packageLib <close> = test.openBuiltin(scope, meta.uri / 'package.lua')
    local module = root.uri / 'players.lua'
    local main = root.uri / 'engine.lua'
    local mock = root.uri / 'mock.lua'
    local players <close> = ls.file.setServerText(module, [[
---@class Player
---@field id integer
local M = {}
---@return Player
function M.find() end
---@return Player?
function M.tryFind() end
function M.current() return 1 end
return M
]])
    local engine <close> = ls.file.setServerText(main, [[
---@class Engine
engine = {}
engine.players = require 'players'
]])
    local patch <close> = ls.file.setServerText(mock, 'engine.players.current = function() return 2 end')
    for _, source in ipairs { module, main, mock } do
        root.uriSet[source] = true
        assert(scope:awaitSnapshot(source))
    end
    local source = assert(scope:getDocument(uri)).text
    local warnings = {}
    for _, d in ipairs(ls.feature.diagnostic(uri)) do
        if d.code == 'type-need-check-nil' then
            warnings[#warnings+1] = source:sub(d.start+1, d.finish)
        end
    end
    lt.assertEquals(warnings, { 'other.owner' })

    players:setServerText([[
---@class Player
---@field id integer
local Player = {}
local api = {}
function api.current() return 1 end
return api
]])
    patch:setServerText([[
engine.players.current = function() return 2 end
local api = require 'players'
function api.find() end
function api.tryFind() end
]])
    assert(scope:awaitSnapshot(module))
    assert(scope:awaitSnapshot(mock))
    for _, d in ipairs(ls.feature.diagnostic(uri)) do
        assert(d.code ~= 'type-undefined-field', d.message)
    end
    for _, file in ipairs { module, main, mock } do
        root.uriSet[file] = nil
        scope.vm:publish(file, nil)
    end
end)

local returnedList = [[
local function build(flag)
    if flag then return {} end
    local list = {}
    list[#list+1] = { id = 1 }
    return list
end
---@param (mutable) values any[]
local function change(values) end
local items = build(unknown)
]]

check(returnedList .. [[
local ready = #items > 0
if not ready then return end
local first = items[1].id
local second = items[2].id
change(items)
return items[1].id
]], { 'items[1]', 'items[2]' })

check(returnedList .. [[
local alias = items
local ready = 1 <= #items
if unknown then change(alias) end
if ready then return items[1].id end
]], { 'items[1]' })

check(returnedList .. [[
local ready = #items > 0
ready = true
if ready then return items[1].id end
]], { 'items[1]' })

check(returnedList .. [[
local ready = #items > 0
if ready or unknown then return items[1].id end
]], { 'items[1]' })

check(returnedList .. [[
if #items == 0 then return end
return items[1].id
]], {})

check([[
---@alias MaybeRunner (fun())?
---@class Registry
---@field find fun(self: Registry): Item?
---@param r Registry
---@param f fun(): Item?
---@param get fun(): MaybeRunner
---@param maybe fun(): Item?~
---@param unknown fun(): any
local function use(r, f, get, maybe, unknown)
    local a = f().id
    local b = (f()).id
    local c = r:find()['id']
    local d = f()?.id
    local e = r:find()?['id']
    local g = maybe().id
    local h = unknown().id
    local i = missing().id
    get()()
    get()?()
end
]], { 'f()', '(f())', 'r:find()', 'get()' })

check([[
---@param f? fun(): Item
local function use(f)
    local a = f?().id
    local b = (f?()).id
end
]], { '(f?())' })

TEST_FRAME([[
local enabled = <?Options?>.enabled
<?Rules?>.check()
<?runTask?>()
local safe = Options?.enabled
if Options then local value = Options.enabled end
if Rules then
    local <!value!> = Rules.check()
end
if runTask then runTask() end
local inferred = MaybeOptions.enabled
local Options = {}
local localValue = Options.enabled
do
    local _ENV = { Rules = {} }
    local private = Rules.check
end
]], function (marks, uri, scope)
    local source = scope.uri / 'optional-globals.lua'
    local file <close> = ls.file.setServerText(source, [[
---@meta
---@type table?
Options = nil
---@type table?
Rules = nil
---@return boolean
function Rules.check() end
---@type table | nil~
MaybeOptions = nil
---@type (fun())?
runTask = nil
]])
    assert(scope:awaitSnapshot(source))
    for _, diag in ipairs(ls.feature.diagnostic(source)) do
        assert(diag.code ~= 'type-need-check-nil')
    end
    local hover = assert(ls.feature.hover(uri, marks['!'][1][1]))
    lt.assertEquals(hover.items[1].label, 'local value: boolean')
    local actual = {}
    for _, diag in ipairs(ls.feature.diagnostic(uri)) do
        if diag.code == 'type-need-check-nil' then
            actual[#actual+1] = { diag.start, diag.finish }
        end
    end
    lt.assertEquals(actual, marks['?'])
    scope.vm:publish(source, nil)
end, {
    ['Lua.runtime.nonstandardSymbol'] = { '?.' },
    ['Lua.diagnostics.neededFileStatus'] = { ['type-need-check-nil'] = 'Any' },
})
