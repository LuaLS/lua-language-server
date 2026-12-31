local folder = 'file:///preload'
local a, b, c, d = folder / 'a.lua', folder / 'b.lua', folder / 'c.lua', folder / 'd.lua'
local content = { [a] = (' '):rep(1000), [b] = (' '):rep(999), [c] = 'return 3', [d] = 'return 4' }
local order, last = { d, c, b, a }, b
local reads = {}
---@type FileSystem
local fs = {}

function fs.getType(uri)
    if uri == folder then return 'directory' end
    if content[uri] then return 'file' end
    return nil
end

function fs.getChilds()
    return order
end

function fs.fileSizes(uris)
    local sizes = {}
    for i, uri in ipairs(uris) do sizes[i] = #content[uri] end
    return sizes
end

---@async
function fs.read(uri)
    if content[uri] then
        if uri == last then ls.await.sleep(0.01) end
        reads[#reads+1] = uri
    end
    return content[uri]
end

---@param kind 'workspace' | 'shared' | 'library'
---@return Scope
local function create(kind)
    local scope = ls.scope.create('preload', folder, fs)
    scope.config:setClient('Lua.workspace.maxPreload', 2)
    scope.config:setClient('Lua.workspace.preloadFileSize', 1)
    scope.roots[1] = New 'Scope.Root' (scope, kind, folder, fs, scope.config)
    return scope
end

local function loadProject(scope)
    reads = {}
    return scope:load({ watch = false }, function () end).uris
end

do
    local uri = ls.env.ROOT_URI / 'main.lua'
    lt.assertEquals(ls.fs.fileSizes({ uri, uri .. '.missing' }), { #assert(ls.fs.read(uri)), -1 })
end

do
    local scope <close> = create('workspace')
    lt.assertEquals(loadProject(scope), { b, c })
    lt.assertEquals(reads, { c, b })
    for _, uri in ipairs { a, d } do
        lt.assertEquals(scope.vm.files[uri], nil)
        lt.assertEquals(scope:testUri(uri), 'workspace')
        ls.file.setClientText(uri, content[uri], 1)
        scope:awaitSnapshot(uri)
        lt.assertEquals(scope.vm.files[uri] ~= nil, true)
        ls.file.removeByClient(uri)
        lt.assertEquals(ls.file.get(uri), nil)
    end
end

order, last = { a, b, c, d }, c
do
    local scope <close> = create('shared')
    lt.assertEquals(loadProject(scope), { b, c })
    lt.assertEquals(reads, { b, c })
    local other <close> = create('library')
    lt.assertEquals(loadProject(other), order)
    lt.assertEquals(scope:getDocument(d), nil)
    lt.assertEquals(other:getDocument(d) ~= nil, true)
end

do
    local scope <close> = create('workspace')
    scope.checkAllFiles = true
    lt.assertEquals(loadProject(scope), order)
end
