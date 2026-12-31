local files = require 'addon.files'
local manifest = require 'addon.package'
local selection = require 'addon.selection'
local M = {}

local function describe(entry)
    local state = entry.explicit and 'explicit' or 'dependency'
    if #entry.parents > 0 then state = state .. ', required by ' .. table.concat(entry.parents, ', ') end
    local source = entry.selection.path or ('shared r' .. tostring(entry.declaration?.revision))
    return '{} [{}] {}' % { entry.name, state, source }
end

---@param project Addon.Project
---@param args Addon.Command
---@param store Addon.Store
---@param output fun(message: string)
---@param report fun(message: string)
---@return boolean
---@return string?
local function install(project, args, store, output, report)
    local name = args.name
    local dest = args.path and files.absolute(args.path)
    if dest then
        local available, why = files.available(dest)
        if not available then return false, why end
    end
    local options = project.options
    local from = args.from and files.absolute(args.from)
    if from then options[name] = { path = from, features = options[name]?.features } end
    local entries = selection.collect(name and { name } or project.names, options, function (id)
        return store:get(id, 'install')
    end)
    if #entries == 0 then output('No addons enabled in ' .. project.dir) end
    local failed = false
    for _, entry in ipairs(entries) do
        if not entry.declaration then
            report(selection.message(entry))
            failed = true
        end
    end
    if failed then return false end
    if name then
        local pkg = entries[1]?.declaration
        if not pkg then return false, 'Missing package: ' .. name end
        local changes = {}
        for id, raw in pairs(args.options) do
            local value, err = pkg:parse(id, raw)
            if value == nil then return false, err end
            changes[id] = value
        end
        if dest then
            local copied, err = files.copy(pkg.path, dest)
            if not copied then return false, err end
            entries[1].selection.path = dest
        end
        local saved, err = project:save(name, true, dest or from, changes)
        if not saved then return false, err end
    end
    for _, entry in ipairs(entries) do output(describe(entry)) end
    return true
end

---@param project Addon.Project
---@param args Addon.Command
---@param store Addon.Store
---@param output fun(message: string)
---@param report fun(message: string)
---@return boolean
---@return string?
local function option(project, args, store, output, report)
    local name, id = args.name, args.key
    if not name then return false, 'Missing package name.' end
    local choice = project.options[name] or {}
    local pkg, err
    if choice.path then
        pkg, err = manifest.open(name, choice.path)
    else
        pkg, err = store:get(name, 'local')
    end
    if not pkg then return false, name .. ': ' .. (err or 'Package unavailable.') end
    if id and not pkg.features[id] then return false, name .. '.' .. id .. ': unknown option' end
    if (args.reset or args.value ~= nil) and not id then return false, 'Missing option name.' end
    if args.reset and id then
        local ok, why = project:save(name, nil, nil, nil, id)
        if not ok then return false, why end
        if choice.features then choice.features[id] = nil end
    elseif args.value ~= nil and id then
        local value, why = pkg:parse(id, args.value)
        if value == nil then return false, why end
        local ok, reason = project:save(name, nil, nil, { [id] = value })
        if not ok then return false, reason end
        choice.features = choice.features or {}
        choice.features[id] = value
    end
    local effective = pkg:resolve(choice.features, report)
    local ids = id and { id } or ls.util.getTableKeys(pkg.features, true)
    if #ids == 0 then output(name .. ': no options') end
    for _, key in ipairs(ids) do
        local feat = pkg.features[key]
        local kind = feat.type
        if feat.values then kind = kind .. ' ' .. ls.json.encode(feat.values) end
        local current = choice.features?[key]
        output('{}.{} ({}) default={} explicit={} effective={}' % {
            name, key, kind, ls.json.encode(feat.default),
            current ~= nil and ls.json.encode(current) or '<unset>', ls.json.encode(effective[key]),
        })
    end
    return true
end

---@param project Addon.Project
---@param args Addon.Command
---@param store Addon.Store
---@param output fun(message: string)
---@param report fun(message: string)
---@return boolean
---@return string?
local function inspect(project, args, store, output, report)
    local update = args.action == 'update'
    local name = args.name
    if name then
        if project.options[name]?.path then
            output(name .. ': user-managed, skipped')
            return true
        end
        local pkg, err = store:get(name, 'update')
        if not pkg then return false, name .. ': ' .. tostring(err) end
        pkg:resolve(project.options[name]?.features, report)
        output(name .. ': shared r' .. tostring(pkg.revision))
        return true
    end
    local entries = selection.collect(project.names, project.options, function (id)
        return store:get(id, update and 'update' or 'local')
    end)
    if #entries == 0 then output('No addons enabled in ' .. project.dir) end
    local ok = true
    for _, entry in ipairs(entries) do
        if entry.declaration then
            entry.declaration:resolve(entry.selection.features, report)
            local detail = describe(entry)
            if update and entry.selection.path then detail = detail .. ' (skipped)' end
            output(detail)
        else
            report(selection.message(entry))
            ok = false
        end
    end
    return ok
end

--- 针对一次命令选择项目和共享安装，每次操作结束后释放占用。
---@param args Addon.Command
---@param output fun(message: string)
---@param report fun(message: string)
---@return boolean
---@return string?
function M.run(args, output, report)
    local action = args.action
    if action == 'list' and args.json then
        return require 'addon.snapshot'.list(args, output)
    end
    if action == 'search' or action == 'refresh' then
        local catalog = require 'addon.catalog'
        if action == 'search' then return catalog.search(args.name, output) end
        local index, err = catalog.refresh()
        if not index then return false, err end
        output('Updated the local addon index.')
        return true
    end
    local project, err = require 'addon.project'.open(args.project, args.workspace)
    if not project then return false, err end
    if action == 'uninstall' then
        if not args.name then return false, 'Missing package name.' end
        local ok, why = project:save(args.name, false)
        if ok then output('Removed explicit selection: ' .. args.name .. ' (files and options retained)') end
        return ok, why
    end
    local store <close> = require 'addon.store'.create(args.offline, report)
    if action == 'install' then return install(project, args, store, output, report) end
    if action == 'option' then return option(project, args, store, output, report) end
    return inspect(project, args, store, output, report)
end

return M
