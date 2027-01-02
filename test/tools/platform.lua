---@param system string
---@param arch? string|false
---@param target? string
---@param configuredArch? string
---@param hostArch? string
---@return boolean
---@return string
---@return string?
local function skipsTests(system, arch, target, configuredArch, hostArch)
    ---@type { platform?: string, arch?: string, notest: boolean, fast_setjmp?: string }
    local lm = { platform = target, arch = configuredArch, notest = false }
    local env = setmetatable({
        require = function (name)
            if name == 'luamake' then return lm end
            assert(name == 'bee.platform')
            return { os = system, Arch = hostArch }
        end,
        io = {
            popen = function (command)
                assert(command == 'uname -m')
                if arch == false then return nil end
                return setmetatable({ read = function () return arch end }, { __close = function () end })
            end,
        },
    }, { __index = _ENV })
    local targetArch = assert(loadfile('make/detect_platform.lua', 't', env))()
    if target == 'win32-arm64' then
        lt.assertEquals(lm.arch, 'arm64')
    end
    return lm.notest, targetArch, lm.fast_setjmp
end

lt.assertEquals(skipsTests('Linux', 'aarch64', 'linux-arm64'), false)
lt.assertEquals(skipsTests('Linux', 'x86_64', 'linux-x64'), false)
lt.assertEquals(skipsTests('Linux', 'aarch64', 'linux-x64'), true)
lt.assertEquals(skipsTests('Linux', 'x86_64', 'linux-arm64'), true)
lt.assertEquals(skipsTests('macOS', 'arm64', 'darwin-arm64'), false)
lt.assertEquals(skipsTests('macOS', 'arm64', 'darwin-x64'), true)
lt.assertEquals(skipsTests('macOS', 'x86_64', 'darwin-x64'), false)
lt.assertEquals({ skipsTests('macOS', 'arm64', 'darwin-x64') }, { true, 'x64' })
lt.assertEquals({ skipsTests('macOS', 'x86_64', 'darwin-arm64') }, { true, 'arm64' })
lt.assertEquals({ skipsTests('Linux', 'x86_64') }, { false, 'x64' })
lt.assertEquals({ skipsTests('Linux', 'aarch64') }, { false, 'arm64' })
lt.assertEquals({ skipsTests('windows', 'x86_64', nil, 'x86') }, { false, 'ia32' })
lt.assertEquals({ skipsTests('windows', 'x86_64', 'win32-x64', 'x86') }, { false, 'x64' })
lt.assertEquals({ skipsTests('windows', 'arm64', nil, 'arm64') }, { false, 'arm64', 'off' })
lt.assertEquals({ skipsTests('windows', 'arm64', 'win32-arm64', 'x86_64') }, { false, 'arm64', 'off' })
lt.assertEquals({ skipsTests('windows', 'arm64', 'win32-x64', 'arm64') }, { false, 'x64' })
lt.assertEquals({ skipsTests('windows', 'arm64', 'win32-ia32', 'arm64') }, { false, 'ia32' })

lt.assertEquals({ skipsTests('Linux', false, nil, nil, 'x86_64') }, { false, 'x64' })
lt.assertEquals({ skipsTests('Linux', nil, 'linux-x64', nil, 'arm64') }, { true, 'x64' })
lt.assertEquals({ skipsTests('macOS', '', 'darwin-arm64', nil, 'arm64') }, { false, 'arm64' })
lt.assertEquals({ skipsTests('Linux', 'X86_64', 'linux-x64', nil, 'arm64') }, { false, 'x64' })
