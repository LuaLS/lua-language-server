---@alias Meta.Resource { affectsTypes?: boolean, serverText?: boolean, text?: string, bytes?: string, ready?: boolean, allowed?: boolean, waiters?: table<function, boolean> }
local M = {}
local encoding = { utf8 = 'utf-8', ansi = 'ansi', utf16le = 'utf-16-le', utf16be = 'utf-16-be' }

local function decode(bytes, config, uri)
    if bytes:sub(1, 3) == '\xEF\xBB\xBF' then
        return ls.encoder.decode('utf-8', bytes:sub(4))
    end
    if bytes:sub(1, 2) == '\xFF\xFE' then
        return ls.encoder.decode('utf-16-le', bytes:sub(3))
    end
    if bytes:sub(1, 2) == '\xFE\xFF' then
        return ls.encoder.decode('utf-16-be', bytes:sub(3))
    end
    return ls.encoder.decode(encoding[config:get(uri, 'Lua.runtime.fileEncoding')] or 'utf-8', bytes)
end

local function notify(record)
    local waiters = record.waiters
    record.waiters = nil
    for resume in pairs(waiters or {}) do
        resume()
    end
end

local function key(path)
    return ls.env.IGNORE_CASE and path:lower() or path
end

local function invalidate(vm, path, managed)
    local resources = vm.resources
    if not resources then return end
    local types, changed = false, {}
    local base = key(path)
    for uri, record in pairs(resources) do
        local target = key(uri)
        if (not managed or record.serverText) and (target == base or ls.uri.relativePath(target, base)) then
            types = types or record.affectsTypes
            if managed and record.ready and record.allowed then
                resources[uri] = { ready = true, allowed = true, bytes = record.bytes, affectsTypes = record.affectsTypes }
            else
                resources[uri] = nil
            end
            changed[#changed+1] = record
        end
    end
    if not changed[1] then return end
    vm.metaEpoch = vm.metaEpoch + 1
    require 'metaprogram.registry'.invalidate(vm)
    local scope = vm.metaScope
    for _, document in pairs(scope.documents) do
        document.diagnostic?:scheduleRefresh()
    end
    scope.diagnostic?:schedule('OnChange')
    if types then
        vm.pendingTypeReset = true
        if not next(vm.evaluations) then vm:flushPublications() end
    end
    for _, record in ipairs(changed) do notify(record) end
end

--- 在文件筛选之前处理临时资源变化。
---@param scope Scope
---@param uri Uri
function M.changed(scope, uri)
    invalidate(scope.vm, uri, false)
end

--- 释放旧快照的内容，增量保留的类型仍依赖原来的监听。
---@param vm VM
---@param reset boolean
function M.clear(vm, reset)
    local resources = vm.resources
    if not resources then return end
    local kept = ls.fs.newMap()
    vm.resources = kept
    for uri, record in pairs(resources) do
        if not reset and record.affectsTypes then
            kept[uri] = { affectsTypes = true, serverText = record.serverText }
        end
    end
    for _, record in pairs(resources) do notify(record) end
end

local function resolve(scope, declaration, path)
    if type(path) ~= 'string' or path == '' or path:find('\0', 1, true) then return end
    local normalized = ls.path.normalize(path)
    if not ls.path.isAbsolute(normalized) then
        if normalized:find('^%a:') then return end
        normalized = ls.path.join(ls.uri.decode(scope.uri), normalized)
    end
    local uri = ls.uri.encode(normalized)
    local target = key(uri)
    local client = scope.clientRoot or scope.uri
    if ls.uri.relativePath(target, key(client)) and not scope.standalone then return uri, client end
    local root = scope:findRoot(declaration)
    if root and ls.uri.relativePath(target, key(root.uri)) then return uri, root.uri end
    return nil
end

---@param scope Scope
---@param uri Uri
---@param root Uri
local function watchParents(scope, uri, root)
    local watcher = scope.directoryWatcher
    if not watcher then return end
    local parent = ls.fs.parent(uri)
    while parent == root or ls.uri.relativePath(parent, root) do
        watcher:add(ls.uri.decode(parent))
        if parent == root then break end
        parent = ls.fs.parent(parent)
    end
end

---@async
local function disk(scope, uri, root, record)
    local function load()
        local fs = scope.fs
        if fs == ls.fs and ls.afs and coroutine.isyieldable() then fs = ls.afs end
        local ok, result = pcall(fs.readResource, uri, root)
        if scope.vm.resources[uri] ~= record then return end
        record.ready = true
        record.allowed = ok and result and result.allowed
        if record.allowed then
            record.bytes = result.bytes
            watchParents(scope, uri, root)
        end
        notify(record)
    end
    if not record.waiters then
        record.waiters = {}
        if coroutine.isyieldable() then
            ls.await.call(load)
        else
            load()
        end
    end
    if not record.ready and coroutine.isyieldable() then
        local handle
        local cleanup <close> = ls.gc.node(function ()
            if handle and record.waiters then record.waiters[handle] = nil end
        end)
        ls.await.yield(function (resume)
            handle = resume
            if record.waiters then record.waiters[resume] = true else resume() end
        end)
    end
end

---@async
local function read(vm, declaration, request, path, raw)
    local scope = vm.metaScope
    if not scope or request.expired() then return nil end
    local uri, root = resolve(scope, declaration, path)
    if not uri or not root then return nil end
    if request.fileOnly and key(uri) ~= key(request.uri) then return nil end
    if not vm.resources then vm.resources = ls.fs.newMap() end
    local record = vm.resources[uri] or {}
    vm.resources[uri] = record
    record.affectsTypes = record.affectsTypes or request.types
    if not raw then
        record.serverText = true
        local managed = ls.file.get(uri)?:getText()
        if managed then
            if not record.ready and not record.authorized and scope.fs.checkResource then
                record.authorized = scope.fs.checkResource(uri, root)
                if record.authorized then watchParents(scope, uri, root) end
            end
            if record.allowed == false or record.authorized == false then return nil end
            return managed
        end
        if record.text then return record.text end
    end
    if not record.ready then disk(scope, uri, root, record) end
    if request.expired() or vm.resources[uri] ~= record or not record.allowed then return nil end
    if raw or not record.bytes then return record.bytes end
    local config = scope:findRoot(uri)?.config or scope.config
    record.text = decode(record.bytes, config, uri)
    return record.text
end

--- 为每层定义文件生成受调用入口约束的工作区视图。
---@param vm VM
---@param declaration Uri
---@param request table
---@return table
function M.view(vm, declaration, request)
    return {
        readServerText = function (_, path) ---@async
            return read(vm, declaration, request, path, false)
        end,
        readDiskBytes = function (_, path) ---@async
            return read(vm, declaration, request, path, true)
        end,
    }
end

--- 监听服务器文本的替换与撤回。
function M.listen()
    local function changed(uri)
        for _, scope in ipairs(ls.scope.all) do
            if scope.vm.resources and scope.vm.resources[uri] then invalidate(scope.vm, uri, true) end
        end
    end
    ls.file.onDidChange:on(changed)
    ls.file.onDidRemove:on(changed)
end

return M
