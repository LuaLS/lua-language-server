---@param system string
---@param arch string
---@param target string
---@return boolean
local function skipsTests(system, arch, target)
    local lm = { platform = target, notest = false }
    local env = setmetatable({
        require = function (name)
            if name == 'luamake' then return lm end
            assert(name == 'bee.platform')
            return { os = system }
        end,
        io = {
            popen = function (command)
                assert(command == 'uname -m')
                return setmetatable({ read = function () return arch end }, { __close = function () end })
            end,
        },
    }, { __index = _ENV })
    assert(loadfile('make/detect_platform.lua', 't', env))()
    return lm.notest
end

lt.assertEquals(skipsTests('Linux', 'aarch64', 'linux-arm64'), false)
lt.assertEquals(skipsTests('Linux', 'x86_64', 'linux-x64'), false)
lt.assertEquals(skipsTests('Linux', 'aarch64', 'linux-x64'), true)
lt.assertEquals(skipsTests('Linux', 'x86_64', 'linux-arm64'), true)
lt.assertEquals(skipsTests('macOS', 'arm64', 'darwin-arm64'), false)
lt.assertEquals(skipsTests('macOS', 'arm64', 'darwin-x64'), true)
lt.assertEquals(skipsTests('macOS', 'x86_64', 'darwin-x64'), false)
