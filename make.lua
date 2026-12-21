local lm = require 'luamake'

lm.c = lm.compiler == 'msvc' and 'c89' or 'c11'
lm.cxx = 'c++17'
lm.lua = "55"

if lm.sanitize then
    lm.mode = "debug"
    lm.flags = "-fsanitize=address"
    lm.gcc = {
        ldflags = "-fsanitize=address"
    }
    lm.clang = {
        ldflags = "-fsanitize=address"
    }
end

local includeCodeFormat = true

local targetArch = require "make.detect_platform"
local fastLua = targetArch == 'x64' and lm.mode == 'release' and not lm.sanitize and not lm.noperf

if lm.compiler == 'msvc' and lm.hostshell == 'cmd' and not lm.ninja then
    lm.ninja = [[make\msvc-ninja.cmd]]
end

-- Increase Lua's max nested C-call depth.
-- Default is 200; deeply nested method chains (e.g. 70-level FCall chains)
-- consume ~8 C frames per level via __index getters, requiring ~560 slots.
lm:conf {
    defines = 'LUAI_MAXCCALLS=1000',
}

-- 启用 bee.lua 可选链支持（BEE_OPTCHAIN，bee.lua 的 feature/optional-chaining 分支）
lm.optchain = true

local runlua = lm.runlua
lm.runlua = function (workspace, name)
    local build = runlua(workspace, name)
    if name ~= 'apply_lua_patch' then return build end
    return function (options)
        local function addPatch(path)
            local patch = lm:path(path)
            options.args[#options.args+1] = patch
            options.inputs[#options.inputs+1] = patch
        end
        if fastLua then
            addPatch('make/lua55-perf.patch')
            if lm.os == 'windows' then
                addPatch('make/lua55-pool.patch')
            end
        end
        addPatch('make/lua-interrupt.patch')
        return build(options)
    end
end
lm:import "3rd/bee.lua/make.lua"
lm.runlua = runlua
lm:import "make/code_format.lua"

lm:source_set 'lpeglabel' {
    rootdir = '3rd',
    includes = "bee.lua/3rd/lua55",
    sources = "lpeglabel/*.c",
    defines = {
        'MAXRECLEVEL=1000',
    },
    deps = "source_lua",
}

lm:source_set 'luals_json' {
    cxx = 'c++20',
    includes = { "3rd/bee.lua/3rd/lua55", "3rd/yyjson/src" },
    sources = { "make/json.cpp", "3rd/yyjson/src/yyjson.c" },
    defines = {
        "YYJSON_DISABLE_READER=1",
        "YYJSON_DISABLE_FILE=1",
        "YYJSON_DISABLE_UTILS=1",
        "YYJSON_DISABLE_NON_STANDARD=1",
    },
    deps = "source_lua",
}

lm:source_set 'luals_native' {
    cxx = 'c++20',
    defines = fastLua and "LUALS_FAST_INDEX" or nil,
    includes = "3rd/bee.lua/3rd/lua55",
    sources = { "make/native.cpp", "make/graph-column.cpp", "make/snapshot-column.cpp" },
    windows = {
        sources = "make/cold-data.cpp",
        links = "cabinet",
    },
    deps = "source_lua",
}

lm:executable "luals" {
    deps = {
        "source_bee",
        "source_lua",
        "lpeglabel",
        "source_bootstrap",
        "luals_native",
        "luals_json",
        includeCodeFormat and "code_format" or nil,
    },
    includes = {
        "3rd/bee.lua",
        "3rd/bee.lua/3rd/lua55",
    },
    sources = "make/modules.cpp",
    windows = {
        sources = {
            "make/luals.rc",
        }
    },
    defines = {
        includeCodeFormat and 'CODE_FORMAT' or nil,
    },
    linux = {
        crt = "static",
        ldflags = { "-rdynamic" },
    }
}

local platform = require 'bee.platform'
local exe      = platform.os == 'windows' and ".exe" or ""

lm:copy "copy_luals" {
    inputs = "$bin/luals" .. exe,
    outputs = "bin/luals" .. exe,
}

lm:copy "copy_bootstrap" {
    inputs = "make/bootstrap.lua",
    outputs = "bin/main.lua",
}

lm:msvc_copydll 'copy_vcrt' {
    type = "vcrt",
    outputs = lm.vcrtdir or "bin",
}

lm:phony "all" {
    deps = {
        "luals",
        "copy_luals",
        "copy_bootstrap",
    },
    windows = {
        deps = {
            "copy_vcrt"
        }
    }
}

if lm.notest then
    lm:default {
        "all",
    }
    return
end

lm:rule "run-bee-test" {
    args = { "$bin/luals" .. exe, "$in" },
    description = "Run test: $in.",
    pool = "console",
}

lm:rule "run-unit-test" {
    args = { "bin/luals" .. exe, "--test" },
    description = "Run test: $in.",
    pool = "console",
}

lm:build "bee-test" {
    rule = "run-bee-test",
    deps = { "luals", "copy_script" },
    inputs = "3rd/bee.lua/test/test.lua",
}

lm:build 'unit-test' {
    rule = "run-unit-test",
    deps = { "bee-test", "all" },
}

lm:default {
    "unit-test",
}
