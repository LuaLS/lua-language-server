local fs = require 'bee.filesystem'
local time = require 'bee.time'
require 'feature'
require 'language-server.progress'

local function heapMiB()
    collectgarbage 'collect'
    return collectgarbage 'count' / 1024
end

---@async
---@param scope Scope
---@param scanRoot Scope.Root
---@return Uri[] uris
---@return integer bytes
---@return integer errors
local function loadDirectory(scope, scanRoot)
    scanRoot:initGlob({})
    local uris = {}
    scanRoot.glob:scan(scanRoot.uri, function (uri)
        if scope:isValidUri(uri) and scope:findRoot(uri) == scanRoot then
            uris[#uris+1] = uri
            scanRoot.uriSet[uri] = true
        end
    end)
    scope:invalidateVisiblePaths()
    table.sort(uris)
    local bytes, errors = 0, 0
    for _, uri in ipairs(uris) do
        log.debug('解析开始：{}' % { uri })
        local start = os.clock()
        local text = assert(scanRoot.fs.read(uri), uri)
        ls.file.setServerText(uri, text)
        local ast = assert(scope:awaitSnapshot(uri), uri)
        scope.uris[#scope.uris+1] = uri
        bytes = bytes + #text
        errors = errors + #ast.errors
        if scanRoot.kind == 'builtin' then
            for _, err in ipairs(ast.errors) do
                log.warn('标准库语法错误：{}:{} {}' % { uri, err.start, err.code })
            end
        end
        log.debug('解析完成：{%.3f}s，节点：{}' % { os.clock() - start, #ast.kind })
    end
    return uris, bytes, errors
end

---@async
local function evaluateProject(vm, uris)
    local complete, total = 0, 0
    vm:withEvaluation(function () ---@async
        for _, uri in ipairs(uris) do
            log.debug('求值开始：{}' % { uri })
            _G.LAST_URI = uri
            local start = os.clock()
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
            log.debug('求值完成：{%.3f}s' % { os.clock() - start })
        end
    end)
    _G.LAST_URI = nil
    return complete, total
end

---@type boolean|string
local projectPath = ls.args.TEST_PROJECT
local fixtureRoot = ls.env.ROOT_URI / 'test' / 'project' / 'fixtures' / 'snapshot'
local root = fixtureRoot
if type(projectPath) == 'string' and projectPath ~= '' then
    root = ls.uri.encode(fs.absolute(fs.path(projectPath)):string())
end
assert(ls.fs.getType(root) == 'directory', root)

local before = heapMiB()
local start = os.clock()
local wallStart = time.monotonic()
local scope <close> = ls.scope.create('snapshot-project', root)
scope.config:loadRC(root / '.luarc.json')
local metaStart = time.monotonic()
scope:buildRoots({})
local workspace, meta = scope.roots[1], scope.roots[2]
local metaUris, metaBytes, metaErrors = loadDirectory(scope, meta)
assert(#metaUris > 0, meta.uri)
local metaWallTime = (time.monotonic() - metaStart) / 1000
print('标准库加载完成：{} 个文件，{} 字节，语法错误：{}，含生成墙钟 {%.3f}s' % {
    #metaUris, metaBytes, metaErrors, metaWallTime,
})
io.flush()
local libraryCount, libraryErrors = 0, 0
for _, library in ipairs(scope.roots) do
    if library.kind == 'library' then
        local libraryUris, _, errors = loadDirectory(scope, library)
        libraryCount = libraryCount + #libraryUris
        libraryErrors = libraryErrors + errors
    end
end
if libraryCount > 0 then
    print('配置库加载完成：{} 个文件，语法错误：{}' % { libraryCount, libraryErrors })
end
local uris, bytes, errors = loadDirectory(scope, workspace)
assert(#uris > 0, root)
local loadTime = os.clock() - start
local loadWallTime = (time.monotonic() - wallStart) / 1000
if root == fixtureRoot then
    print('项目加载完成：{} 个文件，含标准库总计 CPU {%.3f}s，墙钟 {%.3f}s；开始 VM 求值' % {
        #uris, loadTime, loadWallTime,
    })
else
    print('项目加载完成：{} 个文件，含标准库总计 CPU {%.3f}s，墙钟 {%.3f}s；开始工作区诊断' % {
        #uris, loadTime, loadWallTime,
    })
end
io.flush()
local loaded = heapMiB()
local complete, total = 0, 0
local evaluationTime, evaluationWallTime = 0, 0
local evaluated = loaded
if root == fixtureRoot then
    start = os.clock()
    wallStart = time.monotonic()
    complete, total = evaluateProject(scope.vm, uris)
    evaluationTime = os.clock() - start
    evaluationWallTime = (time.monotonic() - wallStart) / 1000
    evaluated = heapMiB()
end

start = os.clock()
wallStart = time.monotonic()
scope.diagnostic = New 'Feature.Diagnostic.Scope' (scope)
local diagnostics, diagnosticError = assert(scope.diagnostic):refreshNow():await()
assert(diagnostics, diagnosticError)
local diagnosticTime = os.clock() - start
local diagnosticWallTime = (time.monotonic() - wallStart) / 1000
local diagnosed = heapMiB()
local workspaceDiagnosticCount, metaDiagnosticCount, libraryDiagnosticCount = 0, 0, 0
for uri, fileDiagnostics in pairs(diagnostics) do
    local count = #fileDiagnostics
    if ls.args.LOGLEVEL == 'verb' and count > 0 then
        log.verb('工作区诊断明细：', uri, ls.inspect(fileDiagnostics))
    end
    local kind = scope:findRoot(uri)?.kind
    if kind == 'builtin' then
        metaDiagnosticCount = metaDiagnosticCount + count
    elseif kind == 'library' then
        libraryDiagnosticCount = libraryDiagnosticCount + count
    else
        workspaceDiagnosticCount = workspaceDiagnosticCount + count
    end
end
if root == fixtureRoot then
    assert(diagnostics[root / 'entry.lua'], root / 'entry.lua')
end

if root == fixtureRoot then
    lt.assertEquals(#uris, 2)
    lt.assertEquals(errors, 0)
    local value, ready = scope.vm:getMainReturn(root / 'entry.lua')
    lt.assertEquals(ready, true)
    lt.assertEquals(value, 42)
end

print('项目：{}，Lua 文件：{}，源码：{} 字节，语法错误：{}' % { root, #uris, bytes, errors })
if root == fixtureRoot then
    print('加载 CPU：{%.3f}s，求值 CPU：{%.3f}s，求值完成：{}/{}' % {
        loadTime, evaluationTime, complete, total,
    })
    print('加载墙钟：{%.3f}s，求值墙钟：{%.3f}s' % { loadWallTime, evaluationWallTime })
else
    print('加载 CPU：{%.3f}s；全量预求值跳过，由完整诊断按需求值' % { loadTime })
    print('加载墙钟：{%.3f}s' % { loadWallTime })
end
print('工作区诊断：项目 {} 条，标准库 {} 条，CPU {%.3f}s，墙钟 {%.3f}s' % {
    workspaceDiagnosticCount, metaDiagnosticCount, diagnosticTime, diagnosticWallTime,
})
if libraryCount > 0 then
    print('配置库诊断：{} 条' % { libraryDiagnosticCount })
end
if root == fixtureRoot then
    print('Lua 堆（GC 后，MiB）：加载前 {%.2f}，加载后 {%.2f}，求值后 {%.2f}，诊断后 {%.2f}' % {
        before, loaded, evaluated, diagnosed,
    })
else
    print('Lua 堆（GC 后，MiB）：加载前 {%.2f}，加载后 {%.2f}，诊断后 {%.2f}' % {
        before, loaded, diagnosed,
    })
end
