local performance = require 'metaprogram.performance'
local parser = require 'parser'
local M = {}
local defaultRoot = { priority = 0 }

local function root(vm, uri)
    return vm.resolveTypeRoot and vm.resolveTypeRoot(uri) or defaultRoot
end

local function order(a, b)
    if a.filename ~= b.filename then
        return a.filename < b.filename
    end
    if a.uri ~= b.uri then
        return a.uri < b.uri
    end
    return a.block.start < b.block.start
end

local function fault(entry, message)
    entry.failure = message
end

local forbidden = {
    ['function'] = true, ['while'] = true, ['repeat'] = true, ['for'] = true,
    ['for-in'] = true, ['for-numeric'] = true, ['goto'] = true, ['do'] = true,
    ['if'] = true, ['method'] = true, ['safe-method'] = true,
}

local function static(entry, code, lookup, exporting)
    local ast = parser.parse(code)
    if #ast.errors > 0 then return nil end
    for id, kind in ipairs(ast.kind) do
        if forbidden[kind] or ls.vm.isCall(kind) or ast.data[id] == '_ENV'
        or exporting and kind == 'return' then return nil end
    end
    local values = {}
    local invalid = false
    local env = setmetatable({}, {
        __index = function (_, key)
            local value = values[key]
            if value ~= nil then return value end
            if lookup then
                value = lookup(key)
                if value ~= nil then return value end
            end
            invalid = true
            return nil
        end,
        __newindex = function (_, key, value)
            if not exporting or values[key] ~= nil or value == nil then
                invalid = true
                return
            end
            values[key] = value
        end,
    })
    local chunk = load(code, '=static', 't', env)
    if not chunk then return nil end
    local timer <close> = performance.start(entry, 'initialization')
    local result = table.pack(pcall(chunk))
    performance.finish(timer)
    if invalid or not result[1] then return nil end
    if exporting then return values end
    if result.n ~= 2 or type(result[2]) ~= 'table' then return nil end
    return result[2]
end

local function compile(entry)
    local block = entry.block
    if block.problem then return fault(entry, block.problem) end
    if block.kind == 'const' then
        entry.exports = static(entry, block.body, nil, true)
        if not entry.exports then fault(entry, 'Invalid constant initializer') end
        return
    end
    local arguments = block.parameters and table.concat(block.parameters, ',') or ''
    local valid, syntaxError = load(block.body, '=meta', 't', {})
    if not valid then
        local line = syntaxError and tonumber(syntaxError:match(':(%d+):'))
        if line then entry.line = line + 1 end
        return fault(entry, 'Invalid metaprogram body')
    end
    local factory, err = load('return function(_ENV' .. (arguments ~= '' and ',' .. arguments or '')
        .. ')\n' .. block.body .. '\nend', '=meta', 't', {})
    if not factory then
        entry.line = err and tonumber(err:match(':(%d+):'))
        return fault(entry, 'Invalid metaprogram body')
    end
    entry.fn = factory()
end

local function index(t, name, entry)
    local list = t[name] or {}
    list[#list+1] = entry
    t[name] = list
end

local function selectEntry(vm, list, uri)
    if not list then return nil end
    local view = root(vm, uri)
    local best, rank
    for _, entry in ipairs(list) do
        local r = root(vm, entry.uri)
        local priority
        if entry.block.private then
            if entry.uri == uri then priority = math.huge end
        elseif r == view then
            priority = math.maxinteger
        elseif r.priority <= view.priority then
            priority = r.priority
        end
        if priority and (not rank or priority > rank) then
            best, rank = entry, priority
        end
    end
    return best
end

local function sameLayer(vm, a, b)
    if a.block.private or b.block.private then
        return a.block.private and b.block.private and a.uri == b.uri
    end
    return root(vm, a.uri) == root(vm, b.uri)
end

local function conflicts(vm, group, providers)
    for _, list in pairs(group) do
        for i, entry in ipairs(list) do
            for j = 1, i - 1 do
                if providers or sameLayer(vm, entry, list[j]) then
                    entry.conflict = true
                    list[j].conflict = true
                end
            end
        end
    end
end

local function register(vm, registry, entry)
    local block = entry.block
    if entry.dependencies then
        local current = true
        for name, selected in pairs(entry.dependencies) do
            local def = selectEntry(vm, registry.constants[name], entry.uri)
            if (def or false) ~= selected then current = false break end
        end
        if current then
            if not entry.invalidOptions then index(registry[block.kind], block.name, entry) end
            return
        end
    end
    local options = {}
    entry.dependencies = {}
    entry.invalidOptions = nil
    if block.options and block.options:find('%S') then
        options = static(entry, 'return ' .. block.options, function (name)
            local def = selectEntry(vm, registry.constants[name], entry.uri)
            entry.dependencies[name] = def or false
            if def then return def.exports[name] end
            return nil
        end)
    end
    if not options or options.status and options.status ~= 'Any' and options.status ~= 'None'
    and options.status ~= 'Opened' or options.severity and not ({
        Error = true, Warning = true, Information = true, Hint = true,
    })[options.severity] or options.group and type(options.group) ~= 'string'
    or options.links and type(options.links) ~= 'table' then
        entry.invalidOptions = true
        return
    end
    entry.options = ls.util.deepCopy(options)
    index(registry[block.kind], block.name, entry)
end

local function clear(entry)
    for key in pairs(entry.cache) do entry.cache[key] = nil end
    entry.fileCaches = nil
    entry.misuse = nil
    entry.runtimeError = nil
end

--- 立即释放过期缓存内引用的语义对象，保留入口和根表身份。
---@param vm VM
function M.invalidate(vm)
    if vm.meta then
        for _, file in pairs(vm.meta.files) do
            for _, entry in ipairs(file) do clear(entry) end
        end
    end
    if vm.metaAliases then
        for _, aliases in pairs(vm.metaAliases) do
            for _, entry in pairs(aliases) do clear(entry) end
        end
    end
end

--- 声明即提供名称。编辑未完成的入口时，抑制注解仍可用，查询无需注册或求值。
---@param vm VM
---@return table<string, table[]>
function M.diagnosticNames(vm)
    local state = vm.meta
    if not state then return {} end
    if state.names then return state.names end
    local names = {}
    for _, file in pairs(state.files) do
        for _, entry in ipairs(file) do
            if entry.block.kind == 'diagnostic' and entry.block.name ~= '' then
                index(names, entry.block.name, entry)
            end
        end
    end
    for _, group in pairs(names) do table.sort(group, order) end
    state.names = names
    return names
end

--- 仅在声明发生变化后重建可见名称和注册项。
---@param vm VM
---@return table?
function M.get(vm)
    local state = vm.meta
    if not state then return nil end
    if state.registry then return state.registry end
    local entries = {}
    for _, file in pairs(state.files) do
        for _, entry in ipairs(file) do
            entries[#entries+1] = entry
            entry.conflict = nil
        end
    end
    table.sort(entries, order)
    local registry = {
        constants = {}, functions = {}, hover = {}, definition = {},
        diagnostic = {}, entries = entries,
    }
    for _, entry in ipairs(entries) do
        if entry.exports then
            for name in pairs(entry.exports) do index(registry.constants, name, entry) end
        elseif entry.fn and entry.block.kind == 'function' then
            index(registry.functions, entry.block.name, entry)
        end
    end
    conflicts(vm, registry.constants)
    conflicts(vm, registry.functions)
    for _, entry in ipairs(entries) do
        if entry.fn and entry.block.kind ~= 'function' then
            register(vm, registry, entry)
        end
    end
    for _, kind in ipairs { 'hover', 'definition', 'diagnostic' } do
        conflicts(vm, registry[kind], true)
    end
    state.registry = registry
    return registry
end

--- 在声明文件的可见范围解析共享名字。
---@param vm VM
---@param uri Uri
---@param name string
---@return table?
function M.lookup(vm, uri, name)
    local registry = M.get(vm)
    if not registry then return nil end
    return selectEntry(vm, registry.functions[name], uri) or selectEntry(vm, registry.constants[name], uri)
end

--- 逐文件替换声明，未变化的块保留编译产物。
---@param vm VM
---@param uri Uri
---@param ast? LuaParser.Ast
function M.update(vm, uri, ast)
    local blocks = ast?.metaBlocks
    if not (vm.enableCustomAliases or ast and vm.trustedCustomSnapshots[ast]) then blocks = nil end
    if not blocks and not vm.meta?.files[uri] then return end
    vm.meta = vm.meta or { files = {} }
    local state = assert(vm.meta)
    local old = state.files[uri]
    local entries = {}
    for i, block in ipairs(blocks or {}) do
        local entry = old and old[i]
        local prior = entry?.block
        if not entry or not prior or block.kind ~= prior.kind or block.body ~= prior.body or block.name ~= prior.name
        or block.private ~= prior.private or block.signature ~= prior.signature
        or block.problem ~= prior.problem or block.options ~= prior.options then
            entry = { uri = uri, block = block, filename = uri:match('[^/\\]+$') or uri, cache = {} }
            compile(entry)
        else
            entry.block = block
        end
        entries[i] = entry
    end
    state.files[uri] = blocks and entries or nil
    state.registry = nil
    state.names = nil
end

return M
