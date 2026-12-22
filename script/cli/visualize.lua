local parser = require 'parser'
local guide = require 'parser.guide'
local M = {}

local function label(text)
    return text:gsub('\\', '\\\\'):gsub('"', '\\"'):gsub('\r', '\\r'):gsub('\n', '\\n'):gsub('%c', ' ')
end

--- 将指定 Lua 文件的快照节点和父子关系输出为 DOT。
---@return integer
---@return string?
function M.run()
    local path = ls.args.VISUALIZE
    if type(path) ~= 'string' or path == '' then
        return 2, 'Expected a file for --visualize'
    end
    local runtime = require 'config.template'['Lua.runtime.version']
    local version = ls.args.LUA_VER or runtime.default
    if not runtime:checker(version) then
        return 2, 'Invalid Lua version for --lua-ver'
    end
    local text, err = ls.util.loadFile(path)
    if not text then
        return 2, err or ('Cannot read ' .. path)
    end
    local ast = parser.parse(text, {
        version = version == 'LuaJIT' and 'Lua 5.1' or version,
        jit = version == 'LuaJIT',
    })
    print('digraph AST {')
    print('  node [shape=box]')
    for id, kind in ipairs(ast.kind) do
        local first, last = guide.getRange(ast, id)
        local value = ast.data[id]
        local detail = ''
        if value ~= nil and type(value) ~= 'table' then
            detail = '\\n' .. label(tostring(value))
        end
        print('  n{} [label="{}{}\\n[{}, {})"]' % { id, kind, detail, first, last })
        local child = ast.first[id]
        while child do
            print('  n{} -> n{}' % { id, child })
            child = ast.next[child]
        end
    end
    print('}')
    return 0
end

return M
