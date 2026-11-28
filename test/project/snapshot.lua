local snapshot = require 'parser.snapshot'
local newVM = require 'vm.snapshot'.new
local fs = require 'bee.filesystem'

local function heapMiB()
    collectgarbage 'collect'
    return collectgarbage 'count' / 1024
end

local function loadDirectory(vm, root)
    local directories = { root }
    local uris = {}
    local bytes, errors = 0, 0
    while #directories > 0 do
        local directory = assert(table.remove(directories))
        for _, uri in ipairs(assert(ls.fs.getChilds(directory), directory)) do
            local kind = ls.fs.getTypeWithSymlink(uri)
            if kind == 'directory' then
                directories[#directories+1] = uri
            elseif kind == 'file' and uri:lower():sub(-4) == '.lua' then
                local text = assert(ls.fs.read(uri), uri)
                local ast = snapshot.parse(text)
                uris[#uris+1] = uri
                bytes = bytes + #text
                errors = errors + #ast.errors
                vm:publish(uri, ast)
            end
        end
    end
    return uris, bytes, errors
end

local function evaluateProject(vm, uris)
    local complete, total = 0, 0
    vm:withEvaluation(function ()
        for _, uri in ipairs(uris) do
            local ast = assert(vm.files[uri])
            for nodeId, kind in ipairs(ast.kind) do
                if kind == 'read' or kind == 'field' or kind == 'call' then
                    local _, ready = vm:evaluate(uri, nodeId)
                    total = total + 1
                    if ready then
                        complete = complete + 1
                    end
                end
            end
        end
    end)
    return complete, total
end

local projectPath = ls.args.TEST_PROJECT
local fixtureRoot = ls.env.ROOT_URI / 'test' / 'project' / 'fixtures' / 'snapshot'
local root = fixtureRoot
if type(projectPath) == 'string' and projectPath ~= '' then
    root = ls.uri.encode(fs.absolute(fs.path(projectPath)):string())
end
assert(ls.fs.getType(root) == 'directory', root)

local before = heapMiB()
local start = os.clock()
local vm = newVM()
local uris, bytes, errors = loadDirectory(vm, root)
assert(#uris > 0, root)
local loadTime = os.clock() - start
local loaded = heapMiB()
start = os.clock()
local complete, total = evaluateProject(vm, uris)
local evaluationTime = os.clock() - start
local evaluated = heapMiB()

if root == fixtureRoot then
    lt.assertEquals(#uris, 2)
    lt.assertEquals(errors, 0)
    local value, ready = vm:getMainReturn(root / 'entry.lua')
    assert(ready and type(value) == 'table')
    lt.assertEquals(value.type, 'integer')
end

print('项目：{}，Lua 文件：{}，源码：{} 字节，语法错误：{}' % { root, #uris, bytes, errors })
print('加载 CPU：{%.3f}s，求值 CPU：{%.3f}s，求值完成：{}/{}' % { loadTime, evaluationTime, complete, total })
print('Lua 堆（GC 后，MiB）：加载前 {%.2f}，加载后 {%.2f}，求值后 {%.2f}' % { before, loaded, evaluated })
