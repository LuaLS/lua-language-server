local json     = require 'json'
local template = require 'config.template'
local util     = require 'utility'
local english  = require 'cli.config-locale'['en-us']

local function getType(temp)
    if temp.name == 'Boolean' then
        return 'boolean'
    end
    if temp.name == 'String' then
        return 'string'
    end
    if temp.name == 'Integer' then
        return 'integer'
    end
    if temp.name == 'Nil' then
        return 'null'
    end
    if temp.name == 'Array' then
        return 'array'
    end
    if temp.name == 'Hash' then
        return 'object'
    end
    if temp.name == 'Or' then
        local types = {}
        for i, sub in ipairs(temp.subs) do
            types[i] = getType(sub)
        end
        return types
    end
    error('Unknown type: ' .. temp.name)
end

local function getDefault(temp)
    local default = temp.default
    if default == nil and temp.hasDefault then
        default = json.null
    end
    if  type(default) == 'table'
    and not next(default)
    and getType(temp) == 'object' then
        default = json.createEmptyObject()
    end
    return default
end

local function getEnumDesc(name, temp)
    if not temp.enums then
        return nil
    end
    local descs = {}
    for _, enum in ipairs(temp.enums) do
        local key = name:gsub('^Lua', 'config') .. '.' .. enum
        if not english[key] then
            return nil
        end
        descs[#descs+1] = '%' .. key .. '%'
    end
    return descs
end

local function describe(temp)
    ---@class (shape) ConfigTool.Property
    ---@field title? string
    ---@field type? string|string[]
    ---@field default? any
    ---@field scope? string
    ---@field description? string
    ---@field markdownDescription? string
    ---@field enum? string[]
    ---@field enumDescriptions? string[]
    ---@field markdownEnumDescriptions? string[]
    ---@field deprecated? boolean
    ---@field deprecationMessage? string
    ---@field doNotSuggest? boolean
    ---@field items? ConfigTool.Property
    ---@field anyOf? ConfigTool.Property[]
    ---@field properties? table<string, ConfigTool.Property>
    ---@field additionalProperties? ConfigTool.Property
    ---@field ['$ref']? string
    local conf = {
        type = getType(temp),
        enum = temp.enums,
    }
    if temp.name == 'Array' then
        conf.items = describe(temp.sub)
    elseif temp.name == 'Hash' then
        conf.additionalProperties = describe(temp.subvalue)
    elseif temp.name == 'Or' then
        local alternatives = {}
        for i, sub in ipairs(temp.subs) do
            alternatives[i] = describe(sub)
        end
        conf.anyOf = alternatives
    end
    return conf
end

local function insertHash(name, conf, temp)
    conf.title = name:match '[^%.]+$'
    if type(conf.default) == 'table' and next(conf.default) then
        conf.properties = {}
        local descHead = name:gsub('^Lua', 'config')
        for key, value in pairs(conf.default) do
            local property = describe(temp.subvalue)
            property.default = value
            local id = descHead .. '.' .. key
            if english[id] then
                property.description = '%' .. id .. '%'
            end
            conf.properties[key] = property
        end
    end
end

local config = {}

for name, temp in pairs(template) do
    if not util.stringStartWith(name, 'Lua.') then
        goto CONTINUE
    end
    local conf = describe(temp)
    conf.scope = 'window'
    conf.default = getDefault(temp)
    conf.markdownDescription = name:gsub('^Lua', '%%config') .. '%'
    conf.markdownEnumDescriptions = getEnumDesc(name, temp)
    if temp.deprecated then
        conf.deprecationMessage = conf.markdownDescription
    elseif temp.inactive then
        conf.doNotSuggest = true
    end
    if temp.name == 'Hash' then
        insertHash(name, conf, temp)
    end
    if name == 'Lua.workspace.addonOptions' then
        conf.additionalProperties = {
            type = 'object',
            properties = {
                path = { type = 'string', minLength = 1 },
                features = { type = 'object', additionalProperties = { type = { 'string', 'number', 'boolean', 'null' } } },
            },
        }
    end
    config[name] = conf

    ::CONTINUE::
end

return config
