local json = require 'json'
local compatibility = require 'config.compatibility'
local define = require 'feature.diagnostic.define'
local config = require 'cli.configuration'
local util = require 'utility'
local M = {}

--- 判断配置项是否只保留旧配置读取能力。
---@param name string
---@return boolean
function M.isDeprecated(name)
    return compatibility.keys[name] ~= nil or config[name]?.deprecationMessage ~= nil
end

--- 判断旧键和当前版本未启用的设置是否应从推荐列表中隐藏。
---@param name string
---@return boolean
function M.isHidden(name)
    return M.isDeprecated(name) or config[name]?.doNotSuggest == true
end

local diagnosticMaps = {
    ['Lua.diagnostics.severity'] = define.diagnosticDatas,
    ['Lua.diagnostics.neededFileStatus'] = define.diagnosticDatas,
}

---@param name string
---@param source ConfigTool.Property
---@return ConfigTool.Property
local function property(name, source)
    local prop = {}
    for key, value in pairs(source) do
        prop[key] = value
    end
    if diagnosticMaps[name] then
        prop.properties = {}
        for code in pairs(diagnosticMaps[name]) do
            prop.properties[code] = source.additionalProperties
        end
    elseif name == 'Lua.diagnostics.disable' then
        local names = util.tableMerge({}, define.diagnosticDatas)
        util.tableMerge(names, require 'feature.diagnostic.syntax-codes')
        prop.items = {
            type = 'string',
            anyOf = { { enum = util.getTableKeys(names, true) }, { type = 'string' } },
        }
    end
    return prop
end

--- 生成扩展设置页可配置的属性，保留本地化占位符。
---@return table<string, ConfigTool.Property>
function M.settings()
    local result = {}
    for name, source in pairs(config) do
        if name ~= 'Lua.workspace.folders' and not M.isHidden(name) then
            result[name] = property(name, source)
        end
    end
    return result
end

--- 从设置译文中取出扩展清单使用的文本。
---@param language string
---@return table<string, string>
function M.messages(language)
    local entries = require 'cli.config-locale'[language]
    local messages = {}
    for key, value in pairs(entries) do
        messages[key] = value
    end
    local runtimePath = messages['config.runtime.path']
    if runtimePath then messages['config.runtime.path'] = runtimePath:gsub('{}', '?.lua') end
    return messages
end

---@param value ConfigTool.Property
---@return ConfigTool.Property
local function nullable(value)
    return { anyOf = { value, { type = 'null' } } }
end

---@param values string[]
---@return ConfigTool.Property
local function arrayItems(values)
    local items = { '...', '- ...' }
    for _, value in ipairs(values) do
        items[#items+1] = value
        items[#items+1] = '+ ' .. value
        items[#items+1] = '- ' .. value
    end
    return { type = 'string', enum = items }
end

---@param name string
---@param prop ConfigTool.Property
---@param messages table<string, string>
---@return ConfigTool.Property
local function localize(name, prop, messages)
    local function translate(text)
        return messages[text:sub(2, -2)]
    end
    prop.scope = nil
    prop.description = translate(prop.markdownDescription)
    prop.markdownDescription = nil
    if prop.markdownEnumDescriptions then
        local descriptions = {}
        prop.enumDescriptions = descriptions
        for i, text in ipairs(prop.markdownEnumDescriptions) do
            descriptions[i] = translate(text)
        end
        prop.markdownEnumDescriptions = nil
    end
    if prop.deprecationMessage then
        prop.deprecationMessage = translate(prop.deprecationMessage)
        prop.deprecated = true
        prop.doNotSuggest = true
    end
    local values = prop.items?.enum
    if values then
        prop.items = arrayItems(values)
    end
    if prop.additionalProperties then
        local value = prop.additionalProperties
        prop.additionalProperties = nullable(value)
        if prop.properties then
            local properties = {}
            for key, sub in pairs(prop.properties) do
                if sub == value then
                    properties[key] = { ['$ref'] = '#/definitions/' .. name .. '/additionalProperties' }
                else
                    local item = util.deepCopy(sub)
                    if item.description then
                        item.description = translate(item.description)
                    end
                    properties[key] = nullable(item)
                end
            end
            prop.properties = properties
        end
    end
    return prop
end

local function object()
    return {
        type = 'object',
        properties = json.createEmptyObject(),
        additionalProperties = false,
    }
end

local function exact(key)
    return '^' .. key:gsub('%.', '\\.') .. '$'
end

local function addSetting(root, sections, name, current, alias)
    local key = name:sub(5)
    local ref = { ['$ref'] = '#/definitions/' .. current }
    local group, field = key:match('^([^.]+)%.(.+)$')
    if group then
        local section = sections[group]
        if not section then
            section = object()
            sections[group] = section
        end
        if alias then
            section.patternProperties = section.patternProperties or {}
            section.patternProperties[exact(field)] = ref
        else
            section.properties[field] = ref
        end
    end
    if alias then
        root.patternProperties[exact(key)] = ref
    else
        root.properties[key] = ref
    end
    root.patternProperties[exact(name)] = ref
end

local rootOnly = {
    ['Lua.workspace.addons'] = true,
    ['Lua.workspace.addonOptions'] = true,
    ['Lua.workspace.dofileRoots'] = true,
    ['Lua.workspace.folders'] = true,
    ['Lua.workspace.library'] = true,
    ['Lua.workspace.imports'] = true,
    ['Lua.workspace.shared'] = true,
}

local function settingsObject(rule, definitions)
    local root, sections = object(), {}
    root.patternProperties = {}
    for name in pairs(config) do
        if not rule or not rootOnly[name] then
            addSetting(root, sections, name, name, M.isHidden(name))
        end
    end
    for alias in pairs(compatibility.keys) do
        local current = compatibility.resolve(compatibility.keys, alias)
        if config[current] and (not rule or not rootOnly[current]) then
            addSetting(root, sections, alias, definitions[alias] and alias or current, true)
        end
    end
    local prefix = rule and '#/definitions/rule/properties/' or '#/properties/'
    local lua = object()
    lua.patternProperties = {}
    for key, ref in pairs(root.patternProperties) do
        if key:sub(1, 5) ~= '^Lua\\' then
            lua.patternProperties[key] = ref
        end
    end
    for key, ref in pairs(root.properties) do
        lua.properties[key] = ref
    end
    for group, section in pairs(sections) do
        if next(section.properties) then
            local ref = { ['$ref'] = prefix .. group }
            root.properties[group] = section
            root.patternProperties[exact('Lua.' .. group)] = ref
            lua.properties[group] = ref
        else
            root.patternProperties[exact(group)] = section
            root.patternProperties[exact('Lua.' .. group)] = section
            lua.patternProperties[exact(group)] = section
        end
    end
    root.patternProperties['^Lua$'] = lua
    return root
end

--- 生成带本地化说明的目录配置 Schema，路径规则内不能再嵌套规则。
---@param messages table<string, string>
---@return table
function M.luarc(messages)
    local definitions = {}
    for name, source in pairs(config) do
        definitions[name] = localize(name, property(name, source), messages)
    end
    local libraries = definitions['Lua.workspace.library']
    definitions['Lua.workspace.library'] = {
        description = libraries.description,
        anyOf = {
            libraries,
            {
                type = 'object',
                additionalProperties = { anyOf = {
                    { type = 'string', minLength = 1 },
                    {
                        type = 'object',
                        required = { 'path' },
                        properties = {
                            path = { type = 'string', minLength = 1 },
                            imports = { type = 'array', items = { type = 'string' } },
                            ignoreDir = { type = 'array', items = { type = 'string' } },
                        },
                        additionalProperties = false,
                    },
                    { type = 'null' },
                } },
            },
        },
    }
    for alias in pairs(compatibility.keys) do
        local current = compatibility.resolve(compatibility.keys, alias)
        local description = messages['config.' .. alias:sub(5)]
        if description and definitions[current] then
            local legacy = util.tableMerge({}, definitions[current])
            legacy.description = description
            legacy.doNotSuggest = true
            definitions[alias] = legacy
        end
    end
    local root = settingsObject(false, definitions)
    root['$schema'] = 'http://json-schema.org/draft-07/schema#'
    root.title = 'LuaLS'
    root.properties['$schema'] = { type = 'string' }
    root.patternProperties['^\\[.+\\]$'] = { ['$ref'] = '#/definitions/rule' }
    definitions.rule = settingsObject(true, definitions)
    root.definitions = definitions
    return root
end

return M
