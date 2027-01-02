local lm = require 'luamake'

local platform = require 'bee.platform'

if     platform.os == 'macOS' then
    if     lm.platform == nil then
    elseif lm.platform == "darwin-arm64" then
        lm.target = "arm64-apple-macos11"
    elseif lm.platform == "darwin-x64" then
        lm.target = "x86_64-apple-macos10.12"
    else
        error "unknown platform"
    end
elseif platform.os == 'windows' then
    if     lm.platform == nil then
    elseif lm.platform == "win32-ia32" then
        lm.arch = "x86"
    elseif lm.platform == "win32-x64" then
        lm.arch = "x86_64"
    elseif lm.platform == "win32-arm64" then
        lm.arch = "arm64"
    else
        error "unknown platform"
    end
elseif platform.os:lower() == 'linux' and lm.platform then
    local targets = {
        ['linux-x64']         = 'x86_64-linux-gnu.2.17',
        ['linux-arm64']       = 'aarch64-linux-gnu.2.17',
        ['linux-x64-musl']    = 'x86_64-linux-musl',
        ['linux-arm64-musl']  = 'aarch64-linux-musl',
    }
    local target = targets[lm.platform]
    if not target then
        error "unknown platform"
    end
    if os.getenv 'USE_ZIG' == '1' or lm.platform:match '%-musl$' then
        lm.cc = 'bash make/zig-cc.sh ' .. target
        lm.ar = 'zig ar'
    elseif lm.platform == 'linux-arm64' and platform.Arch ~= 'arm64' then
        lm.cc = 'aarch64-linux-gnu-gcc'
    end
end

local function detectWindowsArch()
    if os.getenv "PROCESSOR_ARCHITECTURE" == "ARM64" then
        return "arm64"
    end
    if os.getenv "PROCESSOR_ARCHITECTURE" == "AMD64" or os.getenv "PROCESSOR_ARCHITEW6432" == "AMD64" then
        return "x64"
    end
    return "ia32"
end

local function detectPosixArch()
    local f <close> = io.popen("uname -m", 'r')
    if f then
        local arch = f:read 'l'
        if arch and arch ~= '' then
            return arch:lower()
        end
    end
    return platform.Arch
end

local ARCH <const> = {
    x86_64 = 'x64',
    x86 = 'ia32',
    i686 = 'ia32',
    arm64 = 'arm64',
    aarch64 = 'arm64',
}

local function detectArch()
    if platform.os == 'windows' then
        return detectWindowsArch()
    end
    local posixArch = detectPosixArch()
    return ARCH[posixArch]
end

local function targetPlatformArch()
    if lm.platform == nil then
        return ARCH[lm.arch] or lm.arch or detectArch()
    end
    return lm.platform:match "^[^-]*-([^-]+)"
end

local targetArch = targetPlatformArch()
if platform.os == 'windows' and targetArch == 'arm64' then
    lm.fast_setjmp = 'off'
end

if not lm.notest then
    lm.notest = (platform.os ~= 'windows' and targetArch ~= detectArch())
end

return targetArch
