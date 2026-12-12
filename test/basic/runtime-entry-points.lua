local function fresh(name)
    return assert(loadfile(assert(package.searchpath(name, package.path))))()
end

do
    local json = fresh 'json'
    assert(json._encode_map.string('a"b') == '"a\\"b"')
    assert(json._encode_map.table({ 'item' }) == '["item"]')
    local circular = {}
    circular[1] = circular
    local ok, err = pcall(json.encode, circular)
    assert(not ok and err:find('circular reference', 1, true))
    assert(json.encode({ key = { 'item' } }) == '{"key":["item"]}')
end

do
    local await = fresh 'await'
    local closed = 0
    assert(await.call(function ()
        local enqueueOnClose <close> = setmetatable({}, {
            __close = function ()
                for _ = 1, 15 do
                    assert(await.call(function ()
                        local countOnClose <close> = setmetatable({}, {
                            __close = function ()
                                closed = closed + 1
                            end,
                        })
                        await.stop()
                    end))
                end
            end,
        })
        await.stop()
    end))
    assert(await.step())
    assert(closed == 0)
    assert(not await.step())
    assert(closed == 15)
end

do
    local fsu = require 'fs-utility'
    local files = { ['source.lua'] = 'local example' }
    local dir = fsu.dummyFS(files)
    local target = dir / 'target.lua'
    local copied = fsu.fileCopy(dir / 'source.lua', target)
    assert(files['target.lua'] == files['source.lua'])
    assert(#copied.add == 1 and copied.add[1] == target:string())
    local removed = fsu.fileRemove(target)
    assert(files['target.lua'] == nil)
    assert(#removed.del == 1 and removed.del[1] == target:string())
    assert(#fsu.fileRemove(target).del == 0)
end

do
    local logger = fresh 'log'
    local message = logger.raw(0, 'info', 'before init', '@test', 1, 0)
    assert(message:find('before init', 1, true))
    assert(not logger.file)
end
