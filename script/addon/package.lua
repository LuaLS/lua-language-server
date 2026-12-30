local fs = require 'bee.filesystem'
local files = require 'addon.files'
local template = require 'config.template'
local M = {}

---@class Addon.Contribution
---@field library? string[]
---@field settings? table<string, any>

---@class Addon.Feature: Addon.Contribution
---@field description? string
---@field type 'boolean'|'string'|'number'|'enum'
---@field default boolean|string|number
---@field values? (boolean|string|number)[]
---@field setting? string
---@field cases? table<string, Addon.Contribution>

---@class Addon.Package
---@field name string
---@field revision? integer
---@field description? string
---@field tags? string[]
---@field path string
---@field dependencies string[]
---@field features table<string, Addon.Feature>
---@field base Addon.Contribution
---@field directories string[]
local Package = {}
Package.__index = Package

local function array(t)
    return type(t) == 'table' and not ls.json.isObject(t)
end

local function scalar(value)
    return type(value) == 'boolean' or type(value) == 'string'
        or type(value) == 'number' and math.abs(value) < math.huge
end

local analysis = {
    runtime = true, diagnostics = true, completion = true, type = true, codeLens = true,
    semantic = true, signatureHelp = true, hover = true, hint = true,
}

local function settingName(key)
    if type(key) ~= 'string' then return nil end
    local full = key:sub(1, 4) == 'Lua.' and key or 'Lua.' .. key
    local group = full:match('^Lua%.(%w+)%.')
    if not analysis[group] and full ~= 'Lua.workspace.preloadFileSize'
    and full ~= 'Lua.workspace.maxPreload' and full ~= 'Lua.workspace.ignoreDir'
    or full:match('^Lua%.runtime%.plugin') or full == 'Lua.runtime.meta' then return nil end
    if template[full] then return full end
    local parent, id = full:match('^(.*)%.([%w_%-]+)$')
    if parent and template[parent]?.name == 'Hash' then return parent, id end
    return nil
end

local function mapping(feature, value)
    local key, id = settingName(feature.setting)
    if not key then return nil, 'unknown or unsupported setting ' .. tostring(feature.setting) end
    local unit = template[key]
    local entry = id and { [id] = value } or value
    if not unit:checker(entry) then return nil, 'invalid value for ' .. feature.setting end
    return { [key] = unit:loader(entry) }
end

local function check(feature, value)
    if feature.type == 'enum' then
        local found = false
        for _, item in ipairs(feature.values or {}) do
            if item == value then found = true break end
        end
        if not found then return false, 'expected one of ' .. ls.json.encode(feature.values) end
    elseif type(value) ~= feature.type or not scalar(value) then
        return false, 'expected ' .. feature.type
    end
    if feature.setting then
        local settings, err = mapping(feature, value)
        if not settings then return false, err end
    end
    return true
end

local function convert(raw, kind)
    if kind == 'boolean' then
        if raw == 'true' then return true end
        if raw == 'false' then return false end
    elseif kind == 'number' then
        return tonumber(raw)
    elseif kind == 'string' then
        return raw
    end
    return nil
end

--- 根据选项声明转换命令行原文并校验目标设置。
---@param id string
---@param raw string
---@return boolean|string|number|nil
---@return string?
function Package:parse(id, raw)
    local feature = self.features[id]
    local prefix = self.name .. '.' .. id .. ': '
    if not feature then return nil, prefix .. 'unknown option' end
    local value = convert(raw, feature.type)
    if feature.type == 'enum' then
        for _, item in ipairs(feature.values or {}) do
            if raw == item then
                value = item
                break
            elseif convert(raw, type(item)) == item then
                value = item
            end
        end
    end
    local ok, err = check(feature, value)
    if not ok then return nil, prefix .. err end
    return value
end

--- 从目录提供的选项声明构造只用于预览的包。
---@param name string
---@param features table<string, Addon.Feature>
---@return Addon.Package
function M.preview(name, features)
    return setmetatable({
        name = name, path = '', dependencies = {}, features = features, base = {}, directories = {},
    }, Package)
end

--- 计算项目的选项值和声明贡献，分别报告手工配置中的无效选项。
---@param features? table<string, any>
---@param report fun(message: string)
---@return table<string, any>
---@return Addon.Contribution[]
function Package:resolve(features, report)
    local effective = {}
    local layers = { self.base }
    for id in pairs(features or {}) do
        if not self.features[id] then report(self.name .. '.' .. tostring(id) .. ': unknown option') end
    end
    for _, id in ipairs(ls.util.getTableKeys(self.features, true)) do
        local feature = self.features[id]
        local value = features?[id]
        if value ~= nil then
            local ok, err = check(feature, value)
            if not ok then
                report(self.name .. '.' .. id .. ': ' .. err .. ' (using default)')
                value = nil
            end
        end
        if value == nil then value = feature.default end
        effective[id] = value
        if feature.setting then layers[#layers+1] = { settings = mapping(feature, value) } end
        if feature.type == 'boolean' and value then layers[#layers+1] = feature end
        local selected = feature.cases?[tostring(value)]
        if selected then layers[#layers+1] = selected end
    end
    return effective, layers
end

local function analysisSettings(settings, rules)
    local result = {}
    for key, value in pairs(settings) do
        if type(key) == 'string' and key:match('^%[.+%]$') and type(value) == 'table' and not rules then
            result[key] = analysisSettings(value, true)
        else
            local name = settingName(key)
            if name and template[name]:checker(value) then result[name] = value end
        end
    end
    return result
end

local function contribution(pkg, item)
    if type(item) ~= 'table' then return 'expected a declaration or settings object' end
    if item.settings ~= nil then
        if type(item.settings) ~= 'table' then return 'expected settings object' end
        item.settings = analysisSettings(item.settings)
    end
    if item.library ~= nil then
        if not array(item.library) then return 'expected a library array' end
        for _, dir in ipairs(item.library) do
            if not files.member(dir) then return 'invalid library directory: ' .. tostring(dir) end
            local path = pkg.path .. '/' .. dir
            if not fs.is_directory(path) then return 'missing declaration directory: ' .. path end
            pkg.directories[#pkg.directories+1] = dir
        end
    end
    return nil
end

local function featureError(pkg, feature)
    if type(feature) ~= 'table' then return 'expected option object' end
    if feature.type == 'enum' then
        if not array(feature.values) or #feature.values == 0 then return 'expected enum values' end
        for _, item in ipairs(feature.values or {}) do
            if not scalar(item) then return 'invalid enum value' end
        end
    elseif feature.type == 'string' or feature.type == 'number' then
        if not feature.setting or feature.cases then return 'expected a fixed setting' end
    elseif feature.type ~= 'boolean' then
        return 'unsupported option type'
    end
    if feature.type ~= 'boolean' and (feature.library or feature.settings) then
        return 'only a boolean option can select an unconditional contribution'
    end
    local ok, err = check(feature, feature.default)
    if not ok then return 'invalid default: ' .. err end
    local why = contribution(pkg, feature)
    if why then return why end
    if feature.cases ~= nil then
        if type(feature.cases) ~= 'table' then return 'expected cases object' end
        for _, item in pairs(feature.cases) do
            local problem = contribution(pkg, item)
            if problem then return problem end
        end
    end
    return nil
end

--- 读取声明、直接依赖及选项，不加载包中的可执行代码。
---@param name string
---@param path string
---@return Addon.Package?
---@return string?
function M.open(name, path)
    if path == '' then return nil, 'Expected a local package directory for ' .. name .. '.path' end
    local data, err = files.json(path .. '/config.json')
    if not data then return nil, err end
    local prefix = name .. ' (' .. path .. '): '
    local deps = data.dependencies
    if deps ~= nil and not array(deps) then return nil, prefix .. 'expected dependencies array' end
    if data.features ~= nil and type(data.features) ~= 'table' then return nil, prefix .. 'expected features object' end
    local tags = {}
    if type(data.tags) == 'table' then
        for _, tag in ipairs(data.tags) do
            if type(tag) == 'string' then tags[#tags+1] = tag end
        end
    end
    local pkg = setmetatable({
        name = name,
        description = type(data.description) == 'string' and data.description or nil,
        tags = tags[1] and tags or nil,
        path = path,
        dependencies = {},
        features = data.features or {},
        base = { settings = data.settings, library = data.library or { 'library' } },
        directories = {},
    }, Package)
    local settings = data.settings
    local legacy = type(settings) == 'table' and settings['Lua.workspace.library']
    local list = deps or {}
    if type(legacy) == 'table' then
        for _, value in ipairs(legacy) do
            local id = type(value) == 'string' and value:match('^%${addons}/([^/]+)/library/?$')
            if id then list[#list+1] = id end
        end
    end
    local seen = {}
    for _, id in ipairs(list) do
        if not files.name(id) or id == name then return nil, prefix .. 'invalid dependency ' .. tostring(id) end
        if not seen[id] then
            seen[id] = true
            pkg.dependencies[#pkg.dependencies+1] = id
        end
    end
    local why = contribution(pkg, pkg.base)
    if why then return nil, prefix .. why end
    for id, feature in pairs(pkg.features) do
        if not files.name(id) then return nil, prefix .. 'invalid option name' end
        local problem = featureError(pkg, feature)
        if problem then return nil, prefix .. id .. ': ' .. problem end
    end
    return pkg
end

return M
