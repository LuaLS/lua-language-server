local lm = require 'luamake'

lm.c = lm.compiler == 'msvc' and 'c89' or 'c11'
lm.cxx = 'c++17'

local function patchedSource(name, directory, source, ...)
    local base = '3rd/EmmyLuaCodeStyle/' .. directory
    local target = '$builddir/patched/' .. name
    local patch = 'make/' .. name .. '.patch'
    local inputs = { patch }
    local outputs = {}
    for _, file in ipairs { source, ... } do
        inputs[#inputs+1] = base .. '/' .. file
        outputs[#outputs+1] = target .. '/' .. file
    end
    lm:runlua('apply-' .. name) {
        rootdir = '..',
        script = '3rd/bee.lua/compile/apply_patch.lua',
        args = { '@' .. base, target, '@' .. patch },
        inputs = inputs,
        outputs = outputs,
        restat = true,
    }
    return target .. '/' .. source
end

local binding = patchedSource('code-format', 'CodeFormatLib/src', 'CodeFormatLib.cpp', 'LuaCodeFormat.h', 'Types.h')
local indentation = patchedSource('code-indent', 'CodeFormatCore/src/Format/Analyzer', 'IndentationAnalyzer.cpp')

lm:lua_src 'code_format' {
    luaversion = 'lua' .. lm.lua,
    rootdir = '../3rd/EmmyLuaCodeStyle',
    includes = {
        "Util/include",
        "CodeFormatCore/include",
        "LuaParser/include",
        "3rd/wildcards/include"
    },
    sources = {
        -- codeFormatLib
        binding,
        "CodeFormatLib/src/LuaCodeFormat.cpp",
        -- LuaParser
        "LuaParser/src/**/*.cpp",
        -- Util
        "Util/src/StringUtil.cpp",
        "Util/src/Utf8.cpp",
        "Util/src/SymSpell/*.cpp",
        "Util/src/InfoTree/*.cpp",
        --CodeService
        "CodeFormatCore/src/**/*.cpp",
        "!CodeFormatCore/src/Format/Analyzer/IndentationAnalyzer.cpp",
        indentation,
    },
    windows = {
        flags = "/utf-8",
    },
    macos = {
        flags = "-Wall -Werror",
    },
    linux = {
        flags = "-Wall -Werror"
    }
}
