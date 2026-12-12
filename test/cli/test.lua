require 'cli.visualize.test'

do
    local fs = require 'bee.filesystem'
    local furi = require 'file-uri'
    local root = fs.current_path():string()
    local scriptPath = (fs.path(root) / 'build.lua'):string()
    local configuredPath
    local ranScript = false
    local dependencies = {
        workspace = {
            rootUri = furi.encode(root),
            awaitReady = function () end,
        },
        ['config.config'] = {
            get = function (_, key)
                return key == 'Lua.docScriptPath' and configuredPath or false
            end,
            set = function () end,
        },
        await = {
            sleep = function () end,
        },
        progress = {
            create = function ()
                return setmetatable({}, { __close = function () end })
            end,
        },
        ['cli.doc.export'] = {
            gatherGlobals = function () return {} end,
            makeDocs = function () return {} end,
            serializeAndExport = function (_, output)
                return true, { output }
            end,
        },
    }
    local environment = setmetatable({
        require = function (name)
            return dependencies[name] or require(name)
        end,
        io = {
            open = function (path)
                assert(path == scriptPath)
                return setmetatable({}, { __close = function () end })
            end,
        },
        loadfile = function (path)
            assert(path == scriptPath)
            return function ()
                ranScript = true
            end
        end,
    }, {
        __index = function (_, key)
            assert(key ~= 'DOC', 'runtime documentation must not depend on CLI arguments')
            return _G[key]
        end,
    })
    local path = assert(package.searchpath('cli.doc', package.path))
    local doc = assert(loadfile(path, 't', environment))()
    for _, path in ipairs { 'build.lua', '/build.lua', '\\build.lua' } do
        configuredPath = path
        ranScript = false
        assert(doc.makeDoc('output') == 'output')
        assert(ranScript)
    end
end
