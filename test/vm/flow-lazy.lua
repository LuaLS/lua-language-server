local parser = require 'parser'
local guide = require 'parser.guide'
local uri = 'flow.lua'

local padding = '\nlocal function unrelated() return {' .. ('1,'):rep(4096) .. '} end\n'

---@param code string
---@return VM
---@return LuaParser.Ast
---@return integer[]
---@return table<string, integer>
local function fixture(code)
    local vm = ls.vm.create()
    local ast = parser.parse(code .. padding)
    lt.assertEquals(ast.errors, {})
    vm:publish(uri, ast)
    local functions = {}
    ---@type table<string, integer>
    local reads = {}
    for node, kind in guide.eachKind(ast, 'function', 'read') do
        if kind == 'function' then
            functions[#functions+1] = node
        else
            reads[ast.data[node]] = node
        end
    end
    return vm, ast, functions, reads
end

---@async
local function expect(vm, read, expected)
    local value, ready = vm:evaluate(uri, read)
    assert(ready)
    lt.assertEquals(ls.vm.viewValue(value), expected)
end

local function compare(vm, ast, graph)
    local other = ls.vm.create()
    other:publish(uri, ast)
    local full = assert(other:getGraph(uri))
    assert(vm:getGraph(uri) == graph and graph.flowReady)
    for _, name in ipairs {
        'returnFlows', 'flowReads', 'valueReads', 'fieldReadWrites', 'castReads',
        'typeReads', 'arrayPlans', 'tableArguments', 'bindingDiagnostics', 'inheritedFlows',
        'deferredRootFieldWrites', 'implicitEnvironmentReads', 'assumedReads',
    } do
        lt.assertEquals(graph[name], full[name], name)
    end
end

-- 首次查询内层读点保留创建时的条件。其他方法按需补齐，最后仍得到同一张完整图。
do
    local vm, ast, f, r = fixture [[
---@param captured integer?
local function outer(captured)
    if not captured then return end
    return function() return captured end
end
local function second()
    local list = {}
    list[#list+1] = 42
    local element = list[1]
    return element
end
local function third()
    local extra = true
    return extra
end
]]
    local graph = assert(vm:getBindings(uri))
    expect(vm, r.captured, 'integer')
    assert(graph.returnFlows[ast.root] and graph.returnFlows[f[1]] and graph.returnFlows[f[2]])
    assert(not graph.flowReady and not graph.returnFlows[f[3]] and not graph.returnFlows[f[5]])
    local first = graph.returnFlows[f[1]]
    expect(vm, r.extra, 'true')
    assert(graph.returnFlows[f[4]] and not graph.returnFlows[f[3]])
    expect(vm, r.element, 'integer')
    assert(graph.returnFlows[f[3]] and not graph.returnFlows[f[5]])
    compare(vm, ast, graph)
    assert(graph.returnFlows[f[1]] == first)
end

-- 捕获写入和调用证明必须一起计算。
do
    local vm, ast, f, r = fixture [[
local function prepare()
    local saved
    local function init() saved = 1 end
    init()
    return saved
end
local function sample()
    local other = 2
    return other
end
]]
    expect(vm, r.other, '2')
    local graph = assert(vm:getBindings(uri))
    assert(not graph.returnFlows[f[1]] and not graph.returnFlows[f[2]])
    expect(vm, r.saved, 'any')
    assert(graph.returnFlows[f[1]] and graph.returnFlows[f[2]] and not graph.returnFlows[f[4]])
    compare(vm, ast, graph)
end

-- 文件级局部变量被其他函数写入时，不能把本应共同核对的调用链拆开。
do
    local vm, ast, _, r = fixture [[
local value
local function write() value = 1 end
local function read() return value end
write()
local result = read()
]]
    expect(vm, r.value, '1')
    compare(vm, ast, assert(vm:getBindings(uri)))
end

-- 替换快照丢弃待计算的函数和旧读点。
do
    local vm, _, _, r = fixture [[
local function first()
    local old = 1
    return old
end
]]
    expect(vm, r.old, '1')
    local previous = assert(vm:getBindings(uri))
    assert(not previous.flowReady)
    local ast = parser.parse('local function nextValue() local fresh = false return fresh end' .. padding)
    vm:publish(uri, ast)
    local graph = assert(vm:getBindings(uri))
    assert(graph ~= previous and not graph.flowReady)
    expect(vm, guide.eachKind(ast, 'read')(), 'false')
    compare(vm, ast, graph)
    assert(not previous.flowReady)
end

-- 外层只触及其他字段时，独立的内层回调不必连带分析所有兄弟函数。
do
    local vm, ast, f, r = fixture [[
local function setup()
    local state
    local function change() state = 1 end
    if Registry.other then change() end
    register(function()
        Registry.active = 42
        local selected = Registry.active
        return selected
    end)
    check(Registry)
    return state
end
]]
    local graph = assert(vm:getBindings(uri))
    vm:evaluate(uri, r.selected)
    assert(graph.returnFlows[f[3]] and not graph.returnFlows[f[1]] and not graph.returnFlows[f[2]])
    local first = graph.returnFlows[f[3]]
    vm:evaluate(uri, r.state)
    assert(graph.returnFlows[f[1]] and graph.returnFlows[f[2]] and graph.returnFlows[f[3]] == first)
    compare(vm, ast, graph)
end

-- 同字段、整表传参和动态下标都需要保留创建点的事实。
for _, guard in ipairs { 'Registry.active', 'check(Registry)', 'Registry[key]' } do
    local vm, ast, f, r = fixture([[
local function setup(key)
    if ]] .. guard .. [[ then
        register(function()
            local selected = Registry.active
            return selected
        end)
    end
end
]])
    vm:evaluate(uri, r.selected)
    local graph = assert(vm:getBindings(uri))
    assert(graph.returnFlows[f[1]] and graph.returnFlows[f[2]], guard)
    assert(not graph.returnFlows[f[3]], guard)
    compare(vm, ast, graph)
end

-- 跨文件切换回调的延迟属性时，按读点准备与完整分析都要重新核实外层判空。
do
    local vm, _, _, r = fixture [[
local function setup()
    if State.name then
        schedule(function()
            local text = State.name
            return text
        end)
    end
end
]]
    for _, deferred in ipairs { false, true, false } do
        local annotation = deferred and '(deferred) ' or ''
        local api = parser.parse([[
---@class State
---@field name? string
State = {}
---@param ]] .. annotation .. [[cb fun()
function schedule(cb) end
]])
        lt.assertEquals(api.errors, {})
        vm:publish('api.lua', api)
        local expected = deferred and 'string | nil' or 'string?~'
        expect(vm, r.text, expected)
        assert(vm:getGraph(uri))
        vm:resetValues()
        expect(vm, r.text, expected)
    end
end

-- 不可只比较文本先后。循环后段和后退跳转可在下一次创建闭包之前执行。
for _, region in ipairs {
    { 'while running do', 'end' },
    { 'repeat', 'until done' },
    { 'for i = 1, 10 do', 'end' },
    { 'for k in iter do', 'end' },
    { '::again::', 'if running then goto again end' },
} do
    local vm, ast, f, r = fixture('local function setup()\n' .. region[1] .. [[

    register(function()
        local value = Registry.active
        return value
    end)
    Registry.active = true
]] .. region[2] .. '\nend')
    vm:evaluate(uri, r.value)
    local graph = assert(vm:getBindings(uri))
    assert(graph.returnFlows[f[1]] and graph.returnFlows[f[2]], region[1])
    compare(vm, ast, graph)
end

-- 诊断先进入或从编辑器的局部图进入，都取得完整图。
for _, warm in ipairs { false, true } do
    local vm, ast, f, r = fixture [[
local function first()
    local x = 1
    return x
end
]]
    local graph = assert(vm:getBindings(uri))
    if warm then
        expect(vm, r.x, '1')
        assert(not graph.flowReady and graph.returnFlows[f[1]])
    end
    do
        local diagnostic <close> = require 'vm.value-cache'.beginDiagnostic(vm)
        expect(vm, r.x, '1')
    end
    assert(graph.flowReady and graph.returnFlows[f[2]] and not graph.pendingFlow)
    compare(vm, ast, graph)
end

-- 交错的后台建图只发布完整结果，不能把尚有待办函数的前台图交给工作线程。
do
    local vm, ast, f, r = fixture [[
local function first()
    local x = 1
    return x
end
local function second()
    local y = 2
    return y
end
]]
    expect(vm, r.x, '1')
    local partial = assert(vm:getBindings(uri))
    vm:compactGraph(uri)
    assert(partial.pendingFlow and not partial.packedColumns)
    local seen = false
    local prepared = assert(vm:prepareGraph(uri, function ()
        if seen then return end
        seen = true
        expect(vm, r.y, '2')
        assert(partial.returnFlows[f[2]] and not partial.returnFlows[f[3]])
        assert(vm:getBindings(uri) == partial and not partial.flowReady)
    end))
    assert(seen and prepared ~= partial and prepared.flowReady and not prepared.pendingFlow)
    assert(vm:getBindings(uri) == prepared)
    compare(vm, ast, prepared)
end

-- 查询外层签名不进入回调。回调里改写同一局部变量的函数仍然共同计算。
do
    local vm, ast, f, r = fixture [[
local function outer(seed)
    if not seed then return end
    register(function()
        local saved
        local function init() saved = seed end
        init()
        return saved
    end)
    return seed
end
]]
    local graph = assert(vm:getNodeGraph(uri, f[1]))
    assert(graph.returnFlows[f[1]] and not graph.returnFlows[f[2]] and not graph.returnFlows[f[3]])
    vm:evaluate(uri, r.saved)
    assert(graph.returnFlows[f[2]] and graph.returnFlows[f[3]] and not graph.returnFlows[f[4]])
    compare(vm, ast, graph)
end

-- 孙函数读取祖先作用域的收窄值时，保留已经算完的创建点。
do
    local vm, ast, f, r = fixture [[
---@param source string?
local function outer(source)
    if not source then return end
    register(function()
        register(function() return source end)
    end)
end
]]
    local graph = assert(vm:getNodeGraph(uri, f[2]))
    assert(graph.returnFlows[f[1]] and graph.returnFlows[f[2]] and not graph.returnFlows[f[3]])
    expect(vm, r.source, 'string')
    compare(vm, ast, graph)
end

-- 列表的追加顺序不能受函数的访问顺序影响。
do
    local vm, ast, f, r = fixture [[
local function outer()
    local list = {}
    list[#list+1] = 1
    register(function() list[#list+1] = 'x' end)
    return list
end
local function other()
    local values = {}
    values[#values+1] = true
    return values
end
]]
    local graph = assert(vm:getNodeGraph(uri, r.values))
    assert(graph.returnFlows[f[3]] and not graph.returnFlows[f[1]])
    vm:getNodeGraph(uri, r.list)
    assert(graph.returnFlows[f[1]] and graph.returnFlows[f[2]])
    compare(vm, ast, graph)
end

-- 文件级列表可由闭包追加，必须保留所有写入。
do
    local vm, ast, _, r = fixture [[
local list = {}
local function append()
    list[#list+1] = 1
end
local function get() return list end
]]
    local graph = assert(vm:getNodeGraph(uri, r.list))
    assert(graph.flowReady and graph.arrayPlans)
    compare(vm, ast, graph)
end

-- 后台被抢占时，前台已完成的图保留原身份，快照已替换时丢弃旧计算。
for _, replace in ipairs { false, true } do
    local vm, ast, _, r = fixture [[
local function first() local x = 1 return x end
]]
    local graph = assert(vm:getNodeGraph(uri, r.x))
    local seen = false
    local result = vm:prepareGraph(uri, function ()
        if seen then return end
        seen = true
        if replace then
            vm:publish(uri, parser.parse('return 1'))
        else
            vm:getGraph(uri)
        end
    end)
    assert(seen)
    if replace then
        assert(result == nil and vm:getBindings(uri) ~= graph)
    else
        assert(result and result == graph and result.flowReady)
        compare(vm, ast, graph)
    end
end

-- 跳转可以先于任何求值。工厂函数的局部表声明仍是字段定义。
do
    local vm, ast, f = fixture [[
local function make()
    local result = { id = 42 }
    return result
end
local function get()
    local obj = make()
    return obj.id
end
]]
    local field = assert(guide.eachKind(ast, 'field')())
    local key = assert(guide.eachKind(ast, 'table-name')())
    lt.assertEquals(vm:getDefinitions(uri, field), { [uri] = { key } })
    local graph = assert(vm:getBindings(uri))
    assert(graph.returnFlows[f[1]] and graph.returnFlows[f[2]])
    compare(vm, ast, graph)
end

-- 跨文件签名写入变化使待计算的图一起失效，按原有调用点重新求值。
do
    local vm, ast, f, r = fixture [[
local function appendOne()
    local list = {}
    push(list, 1)
    local item = list[1]
    return item
end
local function read()
    local active = true
    return active
end
]]
    vm:publish('lib', parser.parse [[
---@param value integer
---@writes list[]: integer
function push(list, value) end
]])
    expect(vm, r.active, 'true')
    local graph = assert(vm:getBindings(uri))
    assert(not graph.flowReady and not graph.returnFlows[f[1]])
    expect(vm, r.item, 'integer')
    assert(graph.arrayPlans and not graph.flowReady)
    vm:publish('lib', nil)
    local current = assert(vm:getNodeGraph(uri, r.item))
    assert(current ~= graph and not current.arrayPlans)
    compare(vm, ast, current)
end

-- 完整移交不携带延迟任务和临时求解状态。
do
    local native = require 'luals.native'
    if native.beginGraphTransfer then
        local transfer = require 'vm.graph-transfer'
        local vm, _, f = fixture [[
local function first() return 1 end
local function second() return 2 end
]]
        local graph = assert(vm:getNodeGraph(uri, f[1]))
        assert(not graph.flowReady and graph.pendingFlow)
        assert(vm:getGraph(uri) == graph)
        local batch = native.beginGraphTransfer()
        local restored = assert(transfer.receive(transfer.pack(graph, batch), batch))
        assert(native.endGraphTransfer(batch) == 0)
        assert(restored.flowReady and not restored.pendingFlow)
        lt.assertEquals(restored.returnFlows, graph.returnFlows)
    end
end
