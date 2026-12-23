
local files = require 'files'
local code  = require 'plugins.ffi.searchCode'
local cdefRerence = require 'plugins.ffi.cdefRerence'

do
    local streams = {}
    local function newStream()
        local stream = {
            closed = false,
        }
        function stream:lines()
            return function () end
        end
        function stream:close()
            assert(not self.closed, 'stream closed more than once')
            self.closed = true
            streams[#streams+1] = self
            return true
        end
        return stream
    end
    local environment = setmetatable({
        io = setmetatable({
            popen = function ()
                return newStream()
            end,
        }, { __index = io }),
    }, { __index = _G })
    local path = assert(package.searchpath('plugins.ffi.c-parser.cpp', package.path))
    local cpp = assert(loadfile(path, 't', environment))()
    local result, err = cpp.parse_file('missing-header-for-test.h')
    assert(not result and err)
    assert(#streams == 2)
    assert(streams[1].closed and streams[2].closed)
end

do
    local uri = 'file:///meta/ffi.lua'
    local sourceFields = {}
    local state = { uri = uri, ast = {} }
    local calls = 0
    local dependencies = {
        files = {
            eachFile = function ()
                return next, { [uri] = true }
            end,
            getState = function ()
                return state
            end,
        },
        ['parser.guide'] = {
            getKeyName = function (value)
                return value.name
            end,
        },
        vm = {
            getFields = function ()
                return sourceFields
            end,
        },
        ['core.reference'] = function (_, position)
            assert(position == 10)
            calls = calls + 1
            return {}
        end,
    }
    local environment = setmetatable({
        require = function (name)
            return dependencies[name]
        end,
    }, { __index = _G })
    local path = assert(package.searchpath('plugins.ffi.cdefRerence', package.path))
    local lookup = assert(loadfile(path, 't', environment))()
    assert(lookup() == nil)
    assert(calls == 0)
    state.ast.returns = { { {} } }
    assert(lookup() == nil)
    assert(calls == 0)
    sourceFields[1] = { name = 'cdef', field = { start = 10 } }
    assert(#lookup() == 0)
    assert(calls == 1)
end

rawset(_G, 'TEST', true)

function TEST(wanted)
    ---@async
    return function (script)
        files.setText(TESTURI, script)
        local codeResults = code(cdefRerence(), TESTURI)
        assert(codeResults)
        table.sort(codeResults)
        assert(table.concat(codeResults, '|') == wanted, table.concat(codeResults, '|') .. ' ~= ' .. wanted)
        files.remove(TESTURI)
    end
end

TEST 'aaa|bbb' [[
local ffi = require 'ffi'
local cdef = ffi.cdef
cdef('aaa')
cdef = function ()
end
cdef('bbb')
]]

TEST 'aaa' [[
local ffi = require 'ffi'

ffi.cdef('aaa')
]]

TEST 'aa.aa' [[
local ffi = require 'ffi'
local t1 = ffi

t1.cdef"aa.aa"
]]

TEST 'aaa' [[
local ffi = require 'ffi'
local code = 'aaa'
ffi.cdef(code)
]]

TEST 'aaa|bbb' [[
local ffi = require 'ffi'
local code = 'aaa'
code = 'bbb'
local t1 = ffi
t1.cdef(code)
]]

TEST 'aa.aa' [[
local ffi = require 'ffi'
local cdef = ffi.cdef

cdef"aa.aa"
]]
