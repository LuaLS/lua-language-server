local M = {}

local function range(frame)
    local block = frame.entry.block
    if not frame.line then return block.start, block.finish end
    local body, offset = block.body, 1
    for _ = 2, frame.line do
        offset = (body:find('\n', offset) or #body) + 1
    end
    return block.bodyStart + offset - 1, block.bodyStart + (body:find('[\r\n]', offset) or #body + 1) - 1
end

local function refresh(vm, uri)
    local file = vm.metaScope?.documents[uri]?.diagnostic
    if file then
        file.fullResults = nil
        file:scheduleRefresh()
    end
end

local function samePath(left, right)
    if #left ~= #right then return false end
    for i, frame in ipairs(left) do
        if frame.entry ~= right[i].entry or frame.line ~= right[i].line then return false end
    end
    return true
end

--- 提取用户栈帧，不保留协程、调用参数或错误对象。
---@param vm VM
---@param entry table
---@param message any
---@return table
function M.capture(vm, entry, message)
    local path = {}
    local level = 2
    local function match(frame, source)
        if frame.source ~= source.source or frame.currentline < source.firstLine then return end
        local line = frame.currentline - source.firstLine + 1
        if line > source.lineCount then return end
        path[#path+1] = { entry = source, line = line }
    end
    while true do
        local frame = debug.getinfo(level, 'Sl')
        if not frame then break end
        if frame.what == 'Lua' then
            if entry.event then match(frame, entry) end
            for _, entries in pairs(vm.meta?.files or {}) do
                for _, source in ipairs(entries) do
                    if source.fn then match(frame, source) end
                end
            end
        end
        level = level + 1
    end
    if path[#path]?.entry ~= entry then path[#path+1] = { entry = entry } end
    local text = type(message) == 'string' and message or 'Metaprogram callback failed'
    return { path = path, message = text:gsub('^.-:%d+: ', '') }
end

--- 按原文件出错位置合并异常，保留每条不同的调用路径。
---@param vm VM
---@param failure table
function M.record(vm, failure)
    local origin = failure.path[1]
    local errors = vm.metaFaults or {}
    vm.metaFaults = errors
    for _, item in ipairs(errors) do
        if item.origin.entry == origin.entry and item.origin.line == origin.line then
            for _, path in ipairs(item.paths) do
                if samePath(path, failure.path) then return end
            end
            item.paths[#item.paths+1] = failure.path
            refresh(vm, origin.entry.uri)
            return
        end
    end
    errors[#errors+1] = { origin = origin, paths = { failure.path }, message = failure.message }
    refresh(vm, origin.entry.uri)
end

--- 仅撤回经过已替换入口的异常路径。
---@param vm VM
---@param uri Uri
---@param retained table<table, boolean>
function M.update(vm, uri, retained)
    local errors = vm.metaFaults
    if not errors then return end
    for i = #errors, 1, -1 do
        local item = errors[i]
        for j = #item.paths, 1, -1 do
            for _, frame in ipairs(item.paths[j]) do
                if frame.entry.uri == uri and not retained[frame.entry] then
                    table.remove(item.paths, j)
                    refresh(vm, item.origin.entry.uri)
                    break
                end
            end
        end
        if #item.paths == 0 then table.remove(errors, i) end
    end
end

--- 按文件生成运行时异常及其用户调用位置。
---@param vm VM
---@param uri Uri
---@param accept fun(diag: Feature.Diagnostic)
function M.diagnostics(vm, uri, accept)
    for _, item in ipairs(vm.metaFaults or {}) do
        if item.origin.entry.uri == uri then
            local start, finish = range(item.origin)
            local related = {}
            for i, path in ipairs(item.paths) do
                for j = 2, #path do
                    local frame = path[j]
                    local first, last = range(frame)
                    related[#related+1] = {
                        uri = frame.entry.uri, start = first, finish = last,
                        message = 'Call path #{}: {}' % { i, frame.entry.block.name or frame.entry.event },
                    }
                end
            end
            accept { code = 'metaprogram', level = 2, start = start, finish = finish,
                message = item.message, related = related, data = 'metaprogram-error' }
        end
    end
end

--- 清除指定位置或当前工作区的全部运行时异常。
---@param vm VM
---@param uri? Uri
---@param offset? integer
---@return boolean
function M.clear(vm, uri, offset)
    local errors = vm.metaFaults
    if not errors then return false end
    local changed = false
    for i = #errors, 1, -1 do
        local origin = errors[i].origin
        if not uri or origin.entry.uri == uri and range(origin) == offset then
            table.remove(errors, i)
            refresh(vm, origin.entry.uri)
            changed = true
        end
    end
    return changed
end

return M
