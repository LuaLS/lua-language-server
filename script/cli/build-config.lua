local messages = require 'cli.messages'
local fs = require 'bee.filesystem'
local json = require 'json-edit'
local schema = require 'cli.config-schema'
local util = require 'utility'
local M = {}
local format = { newline = '\r\n' }
local manifest = 'package.json'
local locales = {}
for _, language in ipairs(require 'runtime.locales'.names) do
    local suffix = language == 'en-us' and '' or '.' .. language
    locales[#locales+1] = {
        language = language,
        nls = 'package.nls' .. suffix .. '.json',
        schema = 'luarc' .. suffix .. '.schema.json',
    }
end

local function encode(data)
    return json.beautify(data, format) .. '\r\n'
end

local function isObject(data)
    return type(data) == 'table' and json.isObject(data)
end

local function readObject(text)
    if not text then
        return json.createEmptyObject()
    end
    local ok, data = pcall(json.decode, text)
    if ok and isObject(data) then
        return data
    end
    return nil
end

local function mergeSettings(groups)
    local owners, sections, first = {}, {}, nil
    for _, group in ipairs(groups) do
        if not isObject(group) or group.properties ~= nil and not isObject(group.properties) then
            return false
        end
        for key in pairs(group.properties or {}) do
            if schema.isHidden(key) then
                group.properties[key] = nil
            else
                owners[key] = group
                local section = key:match('^Lua%.([^.]+)%.')
                if section then
                    sections[section] = sections[section] or group
                    first = first or group
                end
            end
        end
    end
    for key, value in pairs(schema.settings()) do
        local group = owners[key] or sections[key:match('^Lua%.([^.]+)%.')] or first or groups[1]
        group.properties = group.properties or {}
        group.properties[key] = value
    end
    return true
end

local function packageText(text)
    local data = readObject(text)
    if not data or data.contributes ~= nil and not isObject(data.contributes) then
        return nil
    end
    local config = data.contributes?.configuration
    local path = '/contributes/configuration'
    if config == nil then
        config = { title = 'Lua', properties = schema.settings() }
    elseif isObject(config) then
        if not mergeSettings { config } then
            return nil
        end
        path = path .. '/properties'
        config = config.properties
    elseif type(config) == 'table' then
        if #config == 0 then
            config[1] = { title = 'Lua' }
        end
        if not mergeSettings(config) then
            return nil
        end
    else
        return nil
    end
    local updated = json.edit(text or '{}', { op = 'add', path = path, value = config }, { newline = '\r\n' })
    return updated:gsub('\r?\n', '\r\n'):gsub('%s*$', '') .. '\r\n'
end

--- 根据已有清单和译文生成扩展设置以及多语言目录配置 Schema。
---@param inputs table<string, string>
---@return ...[table<string, string>] | ...[nil, string]
function M.build(inputs)
    local files = {}
    files[manifest] = packageText(inputs[manifest])
    if not files[manifest] then
        return nil, manifest
    end
    for _, locale in ipairs(locales) do
        local messages = schema.messages(locale.language)
        local nls = readObject(inputs[locale.nls])
        if not nls then
            return nil, locale.nls
        end
        for key, text in pairs(messages) do
            nls[key] = text
        end
        files[locale.nls] = encode(nls)
        files[locale.schema] = encode(schema.luarc(messages))
    end
    return files
end

local function generate(dir)
    local inputs = {}
    local names = { manifest }
    for _, locale in ipairs(locales) do
        names[#names+1] = locale.nls
    end
    for _, name in ipairs(names) do
        local path = dir / name
        if fs.exists(path) then
            local content, err = util.loadFile(path:string())
            if not content then
                return false, err
            end
            inputs[name] = content
        end
    end
    local files, invalid = M.build(inputs)
    if not files then
        return false, 'Invalid configuration in ' .. (dir / invalid):string()
    end
    local created, reason = pcall(fs.create_directories, dir)
    if not created or not fs.is_directory(dir) then
        return false, tostring(reason or dir)
    end
    for _, name in ipairs(util.getTableKeys(files, true)) do
        local path = (dir / name):string()
        local ok, err = util.saveFile(path, files[name])
        if not ok then
            return false, err
        end
        print(path)
    end
    return true
end

--- 生成配置文件或显示命令用法，返回进程退出码。
---@param output? string
---@param extra? string
---@return integer
function M.run(output, extra)
    local usage = messages.get('Usage') .. ': luals --build-config[=<output-directory>]\n' .. messages.get('Default') .. ': tmp/config'
    if output == '--help' and not extra then
        print(usage)
        return 0
    end
    if extra or output == '' or output and output:sub(1, 1) == '-' then
        io.stderr:write(usage, '\n')
        return 1
    end
    local ok, err = generate(fs.path(output or 'tmp/config'))
    if not ok then
        io.stderr:write(tostring(err), '\n')
        return 1
    end
    return 0
end

--- 从命令行保留原始目录名，避免数字或布尔值转换改变路径。
---@param argv string[]
---@return integer
function M.runCommand(argv)
    local parser = require 'runtime.argparser'
    local output
    local i = 1
    while argv[i] do
        local key, _, consumed = parser.parseOne(argv[i], argv[i+1])
        if not key then
            return M.run(nil, argv[i])
        end
        if key:upper():gsub('-', '_') == 'BUILD_CONFIG' then
            output = argv[i]:match('=(.*)$') or (consumed and argv[i+1] or nil)
        end
        i = i + (consumed and 2 or 1)
    end
    return M.run(output)
end

return M
