local fs = require 'bee.filesystem'
local M = {}

local function report(scope, messages)
    if #messages == 0 then return end
    local message = 'LuaLS addons (' .. scope.name .. ')\n' .. table.concat(messages, '\n')
    if ls.server?.client?:notify('window/showMessage', { type = 2, message = message }) then return end
    if not ls.args.TEST then io.stderr:write(message, '\n') end
end

local function exclude(scope, path)
    local uri = ls.uri.encode(path)
    local relative = ls.uri.relativePath(uri, scope.uri)
    local ignores = scope.addonIgnores
    if ignores and relative and relative ~= '' then
        ignores[#ignores+1] = '/' .. relative .. '/'
    end
end

local function resolve(scope, names, choices, warn)
    local store = require 'addon.store'.create(true, warn)
    scope.addonStore = store
    local entries = require 'addon.selection'.collect(names, choices, function (name)
        return store:get(name, 'local')
    end)
    local mounts, settings = {}, {}
    local revisions = {}
    scope.addonRevisions = revisions
    for _, entry in ipairs(entries) do
        local pkg = entry.declaration
        if not entry.selection.path then revisions[entry.name] = pkg?.revision or false end
        if not pkg then
            warn(require 'addon.selection'.message(entry))
            goto continue
        end
        local _, layers = pkg:resolve(entry.selection.features, warn)
        for _, layer in ipairs(layers) do
            for _, dir in ipairs(layer.library or {}) do
                mounts[#mounts+1] = ls.uri.encode(pkg.path .. '/' .. dir)
            end
            if layer.settings and next(layer.settings) then settings[#settings+1] = layer.settings end
        end
        ::continue::
    end
    scope.config:setAddonSettings(settings)
    return mounts
end

--- 只读已启用的声明包，挂载声明并为当前项目提供低优先级分析设置。
---@param scope Scope
---@return Uri[]?
function M.prepare(scope)
    scope.addonStore?:close()
    scope.addonStore = nil
    scope.addonRevisions = nil
    scope.addonIgnores = {}
    scope.config:setAddonSettings(nil)
    if not scope.uri or scope.standalone or not ls.uri.isFile(scope.uri) then return nil end
    local names = scope.config:get(scope.uri, 'Lua.workspace.addons')
    local choices = scope.config:get(scope.uri, 'Lua.workspace.addonOptions')
    local messages = {}
    local function warn(message)
        messages[#messages+1] = message
    end
    for name, choice in pairs(choices) do
        local path = choice.path
        if not path or path == '' then goto continue end
        local uri = ls.uri.encode(path)
        if uri ~= scope.uri and ls.uri.relativePath(uri, scope.uri) then
            if fs.is_regular_file(path .. '/config.json') then
                exclude(scope, path)
            else
                exclude(scope, path .. '/library')
                exclude(scope, path .. '/features')
            end
        elseif uri == scope.uri then
            local pkg = require 'addon.package'.open(name, path)
            for _, dir in ipairs(pkg?.directories or { 'library', 'features' }) do
                exclude(scope, path .. '/' .. dir)
            end
        end
        ::continue::
    end
    if #names == 0 then return nil end
    local ok, mounts = pcall(resolve, scope, names, choices, warn)
    if not ok then
        warn(tostring(mounts))
        mounts = nil
    end
    report(scope, messages)
    return mounts
end

return M
