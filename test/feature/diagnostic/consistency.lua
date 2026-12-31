local parallel = require 'feature.diagnostic.parallel'
local native = require 'luals.native'
local pool
if native.packSnapshotColumn then
    pool = ls.async.create('consistency-test', 2, 'parser.worker')
end

local model = [[
---@class Row
---@field score {}
]]

local caller, marks = test.catch([[
---@param rows Row[]
---@param data any
---@param known Row
local function read(rows, data, known)
    local key = data.id
    local row = rows[key]
    local <?score?> = row.<?score?>
    ---@type string
    local inferred = score
    ---@type string
    local explicit = <!known.score!>
    ---@type integer
    local wrong = <!'bad'!>
    return inferred, explicit, wrong
end
return read
]], '!?')

---@async
---@param uri Uri
---@param kind string
local function query(uri, kind)
    local hover = assert(ls.feature.hover(uri, marks['?'][1][1]))
    lt.assertEquals(hover.items[1].label, 'local score: {}~' % { kind })
    for _, item in ipairs(ls.feature.completion(uri, marks['?'][2][1])) do
        if item.label == 'score' then return end
    end
    assert(false, 'score')
end

---@async
---@param uris Uri[]
---@param kind string
---@param faulty Uri
---@return table<Uri, Feature.Diagnostic[]>
local function collect(uris, kind, faulty)
    local reports = {}
    for _, uri in ipairs(uris) do
        local result = ls.feature.diagnostic(uri)
        local mismatches = {}
        for _, item in ipairs(result) do
            if item.code == 'type-assign-mismatch' then
                mismatches[#mismatches+1] = { item.start, item.finish }
            end
        end
        local expected = {}
        if kind == 'integer' then expected[#expected+1] = marks['!'][1] end
        if uri == faulty then expected[#expected+1] = marks['!'][2] end
        lt.assertEquals(mismatches, expected)
        reports[uri] = result
    end
    return reports
end

---@async
---@param scope Scope
---@param batch Scope.GraphBatch
---@param uris Uri[]
---@return table<Uri, Feature.Diagnostic[]>
local function dispatch(scope, batch, uris)
    batch:start(scope.uris)
    assert(batch.task):await()
    local task = ls.task.create()
    local work = assert(parallel.start(scope, uris, task))
    local reports = {}
    for uri in pairs(work.versions) do
        local doc = assert(scope:getDocument(uri))
        local file = New 'Feature.Diagnostic.File' (scope, uri)
        doc.diagnostic = file
        reports[uri] = assert(work:receive(file))
    end
    task:resolve()
    assert(next(reports))
    return reports
end

---@async
---@param kind string
---@param expected? table<Uri, Feature.Diagnostic[]>
---@param changed? table<Uri, Feature.Diagnostic[]>
---@return table<Uri, Feature.Diagnostic[]>
local function replay(kind, expected, changed)
    local scope <close> = ls.scope.create('consistency', 'file:///consistency')
    local root = New 'Scope.Root' (scope, 'workspace', scope.uri, ls.fs, scope.config)
    scope.roots[1] = root
    local a, b, source = scope.uri / 'a.lua', scope.uri / 'b.lua', scope.uri / 'row.lua'
    local batch
    if pool and expected then
        batch = New 'Scope.GraphBatch' (scope, pool)
        batch.shared = true
        scope.graphBatch = batch
    end
    local decl <close> = ls.file.setServerText(source, model % { kind })
    local first <close> = ls.file.setServerText(a, (caller:gsub("'bad'", '0')))
    local second <close> = ls.file.setServerText(b, caller)
    scope.uris = expected and { b, a, source } or { source, a, b }
    for _, uri in ipairs(scope.uris) do
        root.uriSet[uri] = true
        assert(scope:awaitSnapshot(uri))
    end
    local order = expected and { b, a } or { a, b }
    local remote = batch and dispatch(scope, batch, order)
    if expected then query(b, kind) end
    local current = collect(order, kind, b)
    for uri, result in pairs(remote or {}) do
        lt.assertEquals(result, current[uri])
    end
    if expected then lt.assertEquals(current, expected) end
    query(a, kind)
    lt.assertEquals(collect({ b, a }, kind, b), current)
    scope.vm:resetValues()
    query(b, kind)
    lt.assertEquals(collect({ a, b }, kind, b), current)
    if changed then
        decl:setServerText(model % { 'string' })
        assert(scope:awaitSnapshot(source))
        query(a, 'string')
        lt.assertEquals(collect({ b, a }, 'string', b), changed)
        decl:setServerText(model % { kind })
        assert(scope:awaitSnapshot(source))
        lt.assertEquals(collect({ a, b }, kind, b), current)
        query(b, kind)
    end
    return current
end

local initial = replay('integer')
local modified = replay('string')
replay('integer', initial, modified)
if pool then
    replay('string', modified)
    parallel.shutdown()
end
