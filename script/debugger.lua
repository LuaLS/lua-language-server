local fs = require 'bee.filesystem'

local INSIDERS = false

local function searchDebugger(luaDebugs, tag)
    if INSIDERS then
        tag = tag .. "-insiders"
    end
    local isWindows = package.config:sub(1,1) == "\\"
    local home = isWindows and os.getenv "USERPROFILE" or os.getenv "HOME"
    if not home then
        return
    end
    local extensionPath = fs.path(home) / (".vscode" .. tag) / "extensions"
    if not fs.is_directory(extensionPath) then
        return
    end
    for path in fs.pairs(extensionPath) do
        local name = path:filename():string()
        local a, b, c = name:match "^actboy168%.lua%-debug%-(%d+)%.(%d+)%.(%d+)"
        if a and fs.is_directory(path) then
            luaDebugs[#luaDebugs+1] = { a * 10000 + b * 100 + c, path:string() }
        end
    end
end

local function getLatestDebugger()
    local luaDebugs = {}
    searchDebugger(luaDebugs, "")
    searchDebugger(luaDebugs, "-server")
    if #luaDebugs == 0 then
        error "Cant find `actboy168.lua-debug`"
    end
    table.sort(luaDebugs, function (a, b) return a[1] == b[1] and a[2] > b[2] or a[1] > b[1] end)
    return luaDebugs[1][2]
end

local function dofile(filename)
    local f = assert(io.open(filename))
    local str, readError = f:read "*a"
    f:close()
    assert(str, readError)
    return assert(load(str, "=(debugger.lua)"))(filename)
end

local path = getLatestDebugger()
return dofile(path .. "/script/debugger.lua")
