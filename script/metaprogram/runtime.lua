local performance = require 'metaprogram.performance'
local registry = require 'metaprogram.registry'
local faults = require 'metaprogram.faults'
local resources = require 'metaprogram.resources'
local host = require 'metaprogram.host'
local markup = require 'metaprogram.markup'
local M = {}
local waiting = setmetatable({}, { __mode = 'k' })
local interrupt = rawget(debug, 'interrupt')

local function clear(cache)
    for key in pairs(cache) do cache[key] = nil end
end

---@async
local function acquire(entry, thread)
    while entry.owner do
        local current = entry.owner
        while current do
            if current == thread then return false end
            current = waiting[current]?.owner
        end
        if not coroutine.isyieldable() then return false end
        waiting[thread] = entry
        local handle
        local cleanup <close> = ls.gc.node(function ()
            waiting[thread] = nil
            if handle then entry.waiters[handle] = nil end
        end)
        ls.await.yield(function (resume)
            handle = resume
            entry.waiters[resume] = true
        end)
    end
    entry.waiters = entry.waiters or {}
    entry.owner = thread
    return true
end

local function release(entry)
    entry.owner = nil
    for resume in pairs(entry.waiters) do
        entry.waiters[resume] = nil
        ls.task.wake(resume)
    end
end

local function environment(vm, entry, request, input, shared)
    local env = {
        assert = assert, error = error, type = type, select = select,
        tonumber = tonumber, tostring = tostring, ipairs = ipairs, pairs = pairs, next = next,
        path = ls.util.deepCopy(ls.path),
        scriptDir = ls.path.dirname(ls.uri.decode(entry.uri)),
        workspace = resources.view(vm, entry.uri, request),
        cache = request.cache,
    }
    host.install(env)
    for key, value in pairs(input) do
        if not shared or key ~= 'push' then env[key] = value end
    end
    return setmetatable({ api = env }, {
        __index = function (_, name)
            if type(name) ~= 'string' then return nil end
            local target = registry.lookup(vm, entry.uri, name)
            if not target then return env[name] end
            if target.exports then return target.exports[name] end
            return function (...)
                if request.expired() then error('Expired snapshot', 0) end
                return target.fn(environment(vm, target, request, input, true), ...)
            end
        end,
    })
end

--- 在独占入口中执行一次回调，取消、异常或失效时撤回本次计算。
---@param vm VM
---@param entry table
---@param uri Uri
---@param input table
---@param setup? fun(input: table, request: table)
---@return boolean
---@return any
---@async
function M.run(vm, entry, uri, input, setup)
    local generation, epoch = vm.generation, vm.metaEpoch
    local thread = coroutine.running()
    local nested = entry.event == 'value' and entry.owner == thread
    if not nested and not acquire(entry, thread) then return false end
    local fileOnly = entry.options?.fileOnly == true
    local cache = entry.cache
    if fileOnly then
        entry.fileCaches = entry.fileCaches or {}
        cache = entry.fileCaches[uri] or {}
        entry.fileCaches[uri] = cache
    end
    local success = false
    local guard <close> = ls.gc.node(function ()
        if not success then clear(cache) end
        if not nested then release(entry) end
    end)
    local function expired()
        return vm.generation ~= generation or vm.metaEpoch ~= epoch
    end
    if expired() then return false end
    if entry.generation ~= generation or entry.epoch ~= epoch then
        clear(entry.cache)
        entry.generation, entry.epoch = generation, epoch
    end
    local request = {
        uri = uri, types = entry.event == 'value', cache = cache, expired = expired, fileOnly = fileOnly,
    }
    local lifetime <close> = ls.gc.node(function ()
        request.closed = true
        request.submit = nil
    end)
    input.markdown = markup.environment(entry.options?.links)
    input.document = { dir = ls.path.dirname(ls.uri.decode(uri)) }
    if setup then setup(input, request) end
    local env = environment(vm, entry, request, input)
    local active = interrupt and interrupt(true)
    local timer <close> = performance.start(entry, 'callback')
    local ok, result = xpcall(entry.fn, function (message)
        return faults.capture(vm, entry, message)
    end, env, input.lua)
    performance.finish(timer)
    if interrupt and not active then interrupt(false) end
    if expired() then return false end
    if not ok then
        if type(result) == 'table' and result.path then
            entry.runtimeError = result.message
            faults.record(vm, result)
        end
        return false
    end
    success = true
    entry.runtimeError = nil
    return true, result
end

--- 将 Custom Alias 各段作为独立入口执行。
---@async
---@param vm VM
---@param source Uri
---@param id integer
---@param event string
---@param body string
---@param uri Uri
---@param lua table
---@return boolean
---@return any
function M.alias(vm, source, id, event, body, uri, lua)
    local ast = vm.files[source]
    if not ast then return false end
    local aliases = vm.metaAliases or ls.util.weakKTable()
    vm.metaAliases = aliases
    local entries = aliases[ast] or {}
    aliases[ast] = entries
    local key = event .. id
    local entry = entries[key]
    if not entry?.fn then
        if not load(body, '=meta', 't', {}) then return false end
        entry = entry or performance.aliasEntry(ast, id, event, body)
        local chunkName = '@' .. (ls.uri.decode(source) or source)
        local firstLine = math.max(2, ast.customLines?[entry.block.bodyStart] or 2)
        local bindings = ''
        if event == 'value' then
            local locals = {}
            for name in pairs(host.aliasParameters(ast, id) or {}) do
                locals[#locals+1] = ' local ' .. name .. ' = args.' .. name
            end
            bindings = table.concat(locals)
        end
        local factory = load(('\n'):rep(firstLine - 2)
            .. 'return function(_ENV, ...) local lua = ... '
            .. 'local args, value, moduleReturn = lua.args, lua.value, lua.moduleReturn' .. bindings .. '\n'
            .. body .. '\nend', chunkName, 't', {})
        if not factory then return false end
        entry.fn = factory()
        entry.uri = source
        entry.source = chunkName
        entry.firstLine = firstLine
        entry.lineCount = select(2, body:gsub('\n', '')) + 1
        entries[key] = entry
    end
    return M.run(vm, entry, uri, { lua = lua })
end

return M
