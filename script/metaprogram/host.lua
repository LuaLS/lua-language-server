local identifier = require 'feature.identifier'
local common = {
    cache = 'table', scriptDir = 'string', document = 'Document', workspace = 'Workspace',
    path = 'Path', markdown = 'Markdown', string = 'table', math = 'table', table = 'table',
    utf8 = 'table', assert = 'function', error = 'function', pairs = 'function', ipairs = 'function',
    type = 'function', next = 'function', select = 'function', tonumber = 'function', tostring = 'function',
}
local inputs = {
    diagnostic = {
        push = 'fun(range: Range, message: string): Diagnostic',
        callsWithTag = 'fun(name: string): fun(): Call, Tag',
        callsWithType = 'fun(name: string): fun(): Call, integer',
        functionsWithTag = 'fun(name: string): fun(): Node, Tag',
        moduleReturns = 'fun(): fun(): Node',
    },
    hover = { offset = 'integer', node = 'Node?', push = 'fun(value: string|Markdown, range?: Range)' },
    definition = { offset = 'integer', node = 'Node?', push = 'fun(target: Range, origin?: Range)' },
}
local shared = {}
for _, names in pairs(inputs) do
    for name, signature in pairs(names) do
        if name ~= 'push' then shared[name] = signature end
    end
end
inputs['function'] = shared
local M = { shared = shared }
local names = {
    math = 'abs acos asin atan ceil cos deg exp floor fmod huge log max maxinteger min mininteger modf pi rad sin sqrt tan tointeger type ult',
    string = 'byte char find format gmatch gsub len lower match pack packsize rep reverse sub unpack upper',
    table = 'concat create insert move pack remove sort unpack',
    utf8 = 'char charpattern codepoint codes len offset',
}
local libraries, fields = {}, {}
for name, list in pairs(names) do
    local library, types = {}, {}
    for key in list:gmatch('%S+') do
        local value = _G[name][key]
        if value ~= nil then
            library[key] = value
            types[key] = type(value)
        end
    end
    libraries[name], fields[name] = library, types
end
M.fields = fields
M.common = common

local reserved = {
    _ENV = true, _G = true, api = true, lua = true,
    args = true, value = true, moduleReturn = true,
}

--- 取得求值段可直接引用的类型参数名及其在别名头中的声明节点。
---@param ast LuaParser.Ast
---@param id integer
---@return table<string, integer>?
function M.aliasParameters(ast, id)
    local group = require 'vm.generic'.genericAliasBody(ast, id)
    if not group then return nil end
    local names = {}
    local entry = ast.first[group]
    while entry do
        local key = ast.first[entry]
        local name = ast.data[key]
        if ast.kind[key] == 'cat-entry-name' and type(name) == 'string'
        and not reserved[name] and not common[name] and identifier.valid(name, 'Lua 5.5') then
            names[name] = key
        end
        entry = ast.next[entry]
    end
    return names
end

--- 创建每次调用独享的标准库副本。
---@param env table
function M.install(env)
    for name, values in pairs(libraries) do
        local copy = {}
        for k, v in pairs(values) do copy[k] = v end
        env[name] = copy
    end
end

local limited = { push = inputs.diagnostic.push }

--- 取得当前入口可见的宿主名字及其展示签名。
---@param entry table
---@return table<string, string>?
function M.inputs(entry)
    if entry.block.kind == 'diagnostic' and entry.options?.fileOnly then return limited end
    return inputs[entry.block.kind]
end

--- 为宿主回调生成局部签名，避免向用户块暴露额外的全局名字。
---@async
---@param inner VM
---@return table<string, VM.Value>
local function signatures(inner)
    local uri = 'luals-meta:///host.lua'
    local ast = require('parser').parse([[
---@type fun(range: table, message: string): table
local diagnostic
---@type fun(value: string|table, range?: table)
local hover
---@type fun(target: table, origin?: table)
local definition
]], { version = 'Lua 5.5' })
    inner:publish(uri, ast)
    local result = {}
    for node, annotation in pairs(assert(inner:getBindings(uri)).declaredTypes) do
        result[ast.data[node]] = ls.vm.evaluateType(inner, uri, annotation)
    end
    return result
end

--- 按当前块的位置解析宿主输入，显式访问与裸名使用同一签名。
---@async
---@param inner VM
---@param state table
---@return fun(uri: Uri, offset: integer, name: string): VM.Value?
function M.resolver(inner, state)
    local push = signatures(inner)
    local records = {}
    return function (uri, offset, name)
        if name ~= 'push' and name ~= 'api' then return nil end
        for _, entry in ipairs(state.files[uri] or {}) do
            local b = entry.block
            if b.bodyStart <= offset and offset <= b.bodyStart + #b.body then
                local signature = push[b.kind]
                if not signature or name == 'push' then return signature end
                records[b.kind] = records[b.kind] or ls.vm.createRecord { { name = 'push', value = signature } }
                return records[b.kind]
            end
        end
        return nil
    end
end

local function visible(entry, name)
    if name == 'api' or common[name] or M.inputs(entry)?[name] then return true end
    return false
end

--- 按沙盒能力检查未绑定名字与标准库成员，局部同名绑定优先。
---@param vm VM
---@param inner VM
---@param uri Uri
---@param entries table[]
---@param emit fun(diag: Feature.Diagnostic)
function M.checkNames(vm, inner, uri, entries, emit)
    local guide = require 'parser.guide'
    local registry = require 'metaprogram.registry'
    local ast = assert(inner.files[uri])
    local graph = assert(inner:getBindings(uri))
    local function hostName(id)
        if ast.kind[id] ~= 'read' or graph.environments[id] ~= true then return nil end
        local name = ast.data[id]
        if name ~= 'api' and registry.lookup(vm, uri, name) then return nil end
        return name
    end
    for id, kind in ipairs(ast.kind) do
        if kind == 'read' then
            local name = hostName(id)
            if name then
                local start, finish = guide.getRange(ast, id)
                for _, entry in ipairs(entries) do
                    local b = entry.block
                    if b.kind ~= 'const' and b.bodyStart <= start and start <= b.bodyStart + #b.body then
                        if not visible(entry, name) then
                            emit {
                                start = start, finish = finish, level = 0, code = 'undefined-global',
                                message = ~'Undefined global `{}`.' % { name },
                            }
                        end
                        break
                    end
                end
            end
        elseif kind == 'field' or kind == 'safe-field' then
            local receiver = ast.first[id]
            local library = fields[hostName(receiver)]
            local key = ast.next[receiver]
            if library and key and ast.kind[key] == 'field-name' and not library[ast.data[key]] then
                local start, finish = guide.getRange(ast, key)
                emit {
                    start = start, finish = finish, level = 0, code = 'undefined-field',
                    message = ~'Undefined field `{}`.' % { ast.data[key] },
                }
            end
        end
    end
end

return M
