local cache = require 'addon.cache'
local catalog = require 'addon.catalog'
local manifest = require 'addon.package'
local selection = require 'addon.selection'
local M = {}

---@param pkg Addon.Package
---@param choice Addon.Selection
---@param warn fun(message: string)
---@param inherited? Addon.Selection
---@return table[]
local function options(pkg, choice, warn, inherited)
    local effective = pkg:resolve(choice.features, warn)
    local features = {}
    for _, key in ipairs(ls.util.getTableKeys(pkg.features, true)) do
        local feature = pkg.features[key]
        local explicit = choice.features?[key]
        if type(explicit) == 'table' or explicit == ls.json.null then explicit = nil end
        features[#features+1] = {
            key         = key,
            type        = feature.type,
            default     = feature.default,
            values      = feature.values,
            effective   = effective[key],
            explicit    = explicit,
            resetToNull = inherited?.features?[key] ~= nil or nil,
            description = type(feature.description) == 'string' and feature.description or nil,
        }
    end
    return features
end

---@param project Addon.Project
---@param warn fun(message: string)
---@return table[]
local function packages(project, warn)
    local index, problem = catalog.read()
    local details = catalog.searchIndex()
    if problem then warn(problem) end
    local store <close> = require 'addon.store'.create(true, warn)
    local entries = selection.collect(project.names, project.options, function (name)
        return store:get(name, 'local')
    end)
    ---@type table<string, Addon.Entry>
    local active = {}
    local names = {}
    for _, entry in ipairs(entries) do
        active[entry.name] = entry
        names[entry.name] = true
    end
    for name in pairs(index?.packages or {}) do names[name] = true end
    for name in pairs(project.options) do names[name] = true end
    for _, name in ipairs(cache.names()) do names[name] = true end
    local items = {}
    for _, name in ipairs(ls.util.getTableKeys(names, true)) do
        local entry = active[name]
        local choice = project.options[name] or {}
        local history = index?.packages[name]
        local available = not choice.path and catalog.select(history) or nil
        local pkg, err
        if entry then
            pkg, err = entry.declaration, entry.reason
        elseif choice.path then
            pkg, err = manifest.open(name, choice.path)
        else
            local installed, _, reason = cache.acquire(name, store.release)
            pkg, err = installed, reason
        end
        if not entry and not history and not project.options[name] and not pkg then goto continue end
        local info = details[name]
        if choice.path or not available or info?.sha256 ~= available.sha256
        or pkg and pkg.revision ~= available.revision then
            info = nil
        end
        local preview = pkg
        if not preview and info and next(info.features) then
            preview = manifest.preview(name, info.features)
        end
        items[#items+1] = {
            name         = name,
            description  = pkg?.description or info?.en or not choice.path and index?.descriptions?[name] or nil,
            descriptionZh = info?.description,
            tags         = pkg?.tags or info?.tags,
            apis         = info?.apis,
            explicit     = entry?.explicit or false,
            afterToggle  = project:plan(name, not entry?.explicit),
            parents      = entry?.parents or {},
            dependencies = pkg?.dependencies or available?.dependencies or {},
            installed    = pkg ~= nil,
            path         = choice.path,
            revision     = pkg?.revision,
            available    = available?.revision,
            size         = available?.size,
            error        = err,
            features     = preview and options(preview, choice, warn, project.inheritedOptions[name]) or {},
        }
        ::continue::
    end
    return items
end

--- 输出编辑器使用的本机目录与项目快照，拆分根只列出待选项目。
---@param args Addon.Command
---@param output fun(message: string)
---@return boolean
---@return string?
function M.list(args, output)
    local project, err, projects = require 'addon.project'.open(args.project, args.workspace)
    if not project and not projects then return false, err end
    local warnings = {}
    local function warn(message)
        warnings[#warnings+1] = message
    end
    output(ls.json.encode {
        format    = 1,
        projects  = projects,
        project   = project?.dir,
        path      = project?.path,
        hasConfig = project?.raw ~= nil,
        config    = project?:preview(),
        packages  = project and packages(project, warn) or {},
        warnings  = warnings,
    })
    return true
end

return M
