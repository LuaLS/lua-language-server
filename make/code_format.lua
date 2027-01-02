local lm = require 'luamake'

lm.c = lm.compiler == 'msvc' and 'c89' or 'c11'
lm.cxx = 'c++17'

local source = '3rd/EmmyLuaCodeStyle/CodeFormatLib/src'
local patched = '$builddir/patched/code_format'
lm:runlua 'apply_code_format_patch' {
    rootdir = '..',
    script = '3rd/bee.lua/compile/apply_patch.lua',
    args = { '@' .. source, patched, '@make/code-format.patch' },
    inputs = { source .. '/CodeFormatLib.cpp', source .. '/LuaCodeFormat.h', source .. '/Types.h', 'make/code-format.patch' },
    outputs = { patched .. '/CodeFormatLib.cpp', patched .. '/LuaCodeFormat.h', patched .. '/Types.h' },
    restat = true,
}

lm:lua_src 'code_format' {
    objdeps = 'apply_code_format_patch',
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
        patched .. "/CodeFormatLib.cpp",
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
