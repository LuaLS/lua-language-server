print(test.message('Testing {}...') % { 'ls.afs' })

local uri = ls.env.ROOT_URI / 'testfile'
local content = '--' .. math.random(1000, 9999) .. os.time()
ls.afs.remove(uri)
assert(ls.afs.read(uri) == nil)
ls.afs.write(uri, content)
assert(ls.afs.read(uri) == content)
ls.afs.remove(uri)

local fs = require 'bee.filesystem'
local dir = fs.path(ls.env.ROOT_PATH) / ('tmp/afs-resource-{}-{}' % { os.time(), math.random(10000, 99999) })
assert(fs.create_directories(dir))
local root = dir / 'workspace'
local other = dir / 'workspace-other'
local sub = root / 'sub'
local alias = root / 'alias'
local outside = root / 'outside'
local file = sub / 'data.bin'
local sibling = other / 'data.bin'
local cleanup <close> = function ()
    fs.remove(alias)
    fs.remove(outside)
    fs.remove(file)
    fs.remove(sibling)
    fs.remove(sub)
    fs.remove(root)
    fs.remove(other)
    fs.remove(dir)
end
local bytes = '\xEF\xBB\xBF\0\xFF\r\n'
local rootUri = ls.uri.encode(root:string())
local fileUri = ls.uri.encode(file:string())
assert(ls.fs.write(fileUri, bytes))
assert(ls.fs.write(ls.uri.encode(sibling:string()), 'outside'))
local result = ls.afs.readResource(fileUri, rootUri)
assert(result.allowed and result.bytes == bytes)
assert(ls.fs.readResource(rootUri / './sub/data.bin', rootUri .. '/').bytes == bytes)
local missing = ls.afs.readResource(rootUri / 'missing/data.bin', rootUri)
assert(missing.allowed and missing.bytes == nil)
for _, invalid in ipairs {
    rootUri,
    rootUri / 'sub',
    fileUri / 'child',
    rootUri / 'missing/../../workspace-other/data.bin',
    rootUri / '%2E%2E/workspace-other/data.bin',
    ls.uri.encode(sibling:string()),
    fileUri .. '%00.txt',
    'untitled:resource',
    'file://other-server/share/data.bin',
    'file:///z%3A/other/data.bin',
} do
    local rejected = ls.fs.readResource(invalid, rootUri)
    assert(not rejected.allowed and rejected.bytes == nil, invalid)
end
if pcall(fs.create_directory_symlink, other, outside) then
    assert(not ls.afs.readResource(rootUri / 'outside/data.bin', rootUri).allowed)
    assert(not ls.fs.readResource(rootUri / 'outside/missing', rootUri).allowed)
    fs.create_directory_symlink(sub, alias)
    assert(ls.fs.readResource(rootUri / 'alias/data.bin', rootUri).bytes == bytes)
end

if require 'bee.platform'.os == 'windows' then
    assert(not ls.fs.readResource(fileUri .. '%3Astream', rootUri).allowed)
    assert(not ls.fs.readResource('file://host/share2/data', 'file://host/share').allowed)
    local drive = rootUri:match('^file:///%a%%3A/')
    if drive then
        assert(ls.fs.readResource(fileUri, drive).bytes == bytes)
    end
end
