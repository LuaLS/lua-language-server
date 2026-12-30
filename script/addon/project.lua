local fs = require 'bee.filesystem'
local files = require 'addon.files'
local M = {}

---@class Addon.Selection
---@field path? string
---@field features? table<string, any>

---@class Addon.Project
---@field dir string
---@field path string
---@field raw? string
---@field data table
---@field names string[]
---@field options table<string, Addon.Selection>
---@field inherited table<string, boolean>
---@field inheritedOptions table<string, Addon.Selection>
local Project = {}
Project.__index = Project

local function configFile(dir)
    local path = dir .. '/.luarc.json'
    if not fs.exists(path) and fs.exists(path .. 'c') then return path .. 'c' end
    return path
end

local function folders(dir, data)
    local root = ls.uri.encode(dir)
    local config = ls.config.create(root)
    config:applyRC(root / '.luarc.json', data)
    return config:get(root, 'Lua.workspace.folders')
end

---@param start string
---@param explicit boolean
---@param workspace? string
---@return string?
---@return string?
---@return string[]?
local function locate(start, explicit, workspace)
    local nearest
    local dir = workspace or start
    local target = ls.uri.encode(start)
    while dir do
        local path = configFile(dir)
        if fs.exists(path) then
            local data, err = files.json(path)
            if not data and not nearest then return nil, err end
            nearest = nearest or dir
            local list = data and folders(dir, data) or {}
            if #list > 0 then
                local selected
                local projects = {}
                local root = ls.uri.encode(dir)
                for _, uri in ipairs(list) do
                    if uri ~= root and not ls.uri.relativePath(uri, root) then goto continue end
                    projects[#projects+1] = files.absolute(ls.uri.decode(uri))
                    if (uri == target or ls.uri.relativePath(target, uri))
                    and (not selected or #uri > #selected) then
                        selected = uri
                    end
                    ::continue::
                end
                if selected then
                    if explicit and target ~= selected then
                        return nil, 'Use --project with a workspace folder: ' .. ls.uri.decode(selected)
                    end
                    return files.absolute(ls.uri.decode(selected)), dir, projects
                end
                if not explicit or target == root then
                    return nil, 'Select a workspace folder with --project <directory> (' .. path .. ').', projects
                end
                break
            end
        end
        if workspace then break end
        local parent = files.absolute(fs.path(dir):parent_path():string())
        if parent == dir then break end
        dir = parent
    end
    if workspace and target ~= ls.uri.encode(workspace) then
        return nil, 'Not a project of this workspace: ' .. start
    end
    local root = explicit and start or nearest or start
    return root, root
end

--- 确定目标项目，按语言服务的继承规则读取清单和选项。
---@param choice? string
---@param workspace? string
---@return Addon.Project?
---@return string?
---@return string[]?
function M.open(choice, workspace)
    local start = files.absolute(choice or '.')
    if not fs.is_directory(start) then return nil, 'Not a project directory: ' .. start end
    local dir, client, projects = locate(start, choice ~= nil, workspace and files.absolute(workspace))
    if not dir or not client then return nil, client, projects end
    local root = ls.uri.encode(dir)
    local config = ls.config.create(root)
    config:setRoots(ls.uri.encode(client), {})
    local inherited, inheritedOptions = {}, {}
    if client ~= dir then
        local parent, err = files.json(configFile(client))
        if not parent then return nil, err end
        config:applyRC(ls.uri.encode(client) / '.luarc.json', parent)
        inheritedOptions = config:get(root, 'Lua.workspace.addonOptions')
        for _, name in ipairs(config:get(root, 'Lua.workspace.addons')) do
            inherited[name] = true
        end
    end
    local path = configFile(dir)
    local data, raw
    if fs.exists(path) then
        local obj, err, original = files.json(path)
        if not obj then return nil, err end
        data, raw = obj, original
        config:applyRC(root / '.luarc.json', data)
    end
    return setmetatable({
        dir = dir,
        path = path,
        raw = raw,
        data = data or {},
        inherited = inherited,
        inheritedOptions = inheritedOptions,
        names = config:get(root, 'Lua.workspace.addons'),
        options = config:get(root, 'Lua.workspace.addonOptions'),
    }, Project), nil, client == start and projects or { dir }
end

local function keyPath(data, key)
    for _, prefix in ipairs { 'workspace.', 'Lua.workspace.' } do
        if data[prefix .. key] ~= nil then return '/' .. prefix .. key, data[prefix .. key] end
    end
    for _, k in ipairs { 'workspace', 'Lua.workspace' } do
        if type(data[k]) == 'table' and data[k][key] ~= nil then
            return '/' .. k .. '/' .. key, data[k][key]
        end
    end
    if type(data.Lua) == 'table' then
        if data.Lua['workspace.' .. key] ~= nil then
            return '/Lua/workspace.' .. key, data.Lua['workspace.' .. key]
        end
        if type(data.Lua.workspace) == 'table' then
            return '/Lua/workspace/' .. key, data.Lua.workspace[key]
        end
    end
    if type(data.workspace) == 'table' then return '/workspace/' .. key end
    return '/workspace.' .. key
end

--- 只提取项目本层配置的声明包字段，保留相对路径和增减项。
---@return table
function Project:preview()
    local data = ls.json.createEmptyObject()
    for _, key in ipairs { 'addons', 'addonOptions' } do
        local _, value = keyPath(self.data, key)
        data['workspace.' .. key] = value
    end
    return data
end

--- 计算点名启停后的本层清单，写入时同步产生保留注释的逐项编辑。
---@param name string
---@param enabled boolean
---@param patch? fun(op: string, path: string, value?: any)
---@return string[]?
---@return string?
function Project:plan(name, enabled, patch)
    local key, names = keyPath(self.data, 'addons')
    if names ~= nil and (type(names) ~= 'table' or ls.json.isObject(names)) then
        return nil, 'Expected a package name array at ' .. key
    end
    local result = names and table.move(names, 1, #names, 1, {}) or {}
    local function remove(i)
        table.remove(result, i)
        patch?('remove', key .. '/' .. i)
    end
    local present, excluded, inheritLater = false, false, false
    for i = #(names or {}), 1, -1 do
        local item = names[i]
        if item == '...' then
            inheritLater = true
        elseif item == '- ' .. name then
            if enabled or inheritLater and self.inherited[name] then
                remove(i)
            else
                excluded = true
            end
        elseif item == name or item == '+ ' .. name then
            if not enabled or present then remove(i) end
            present = true
        end
    end
    if enabled and not present or not enabled and not excluded and self.inherited[name] then
        local entry = enabled and name or '- ' .. name
        result[#result+1] = entry
        if names then
            patch?('add', key .. '/-', entry)
        else
            patch?('add', key, { entry })
        end
    end
    if not enabled and present and #result == 0 then
        patch?('remove', key)
    end
    return result
end

---@param project Addon.Project
---@param name string
---@param enabled? boolean
---@param source? string
---@param features? table<string, any>
---@param reset? string
---@return string?
---@return string?
local function render(project, name, enabled, source, features, reset)
    local text = project.raw or '{}\r\n'
    local bom = text:match('^\239\187\191') or ''
    text = text:sub(#bom + 1)
    local format = {
        newline = text:find('\r\n', 1, true) and '\r\n' or '\n',
        indent = text:match('\n([ \t]+)"') or '    ',
    }
    local function patch(op, path, value)
        format.depth = 0
        text = ls.json.edit(text, { op = op, path = path, value = value }, format)
    end
    if enabled ~= nil then
        local _, err = project:plan(name, enabled, patch)
        if err then return nil, err end
    end
    local key = keyPath(project.data, 'addonOptions') .. '/' .. name
    if source then patch('add', key .. '/path', files.relative(source, project.dir)) end
    if features then
        for _, id in ipairs(ls.util.getTableKeys(features, true)) do
            patch('add', key .. '/features/' .. id, features[id])
        end
    end
    if reset then
        if project.inheritedOptions[name]?.features?[reset] ~= nil then
            patch('add', key .. '/features/' .. reset, ls.json.null)
        else
            patch('remove', key .. '/features/' .. reset)
        end
    end
    return bom .. text
end

--- 只修改当前项目的目标条目，写回前检查语法和并发变更。
---@param name string
---@param enabled? boolean
---@param source? string
---@param features? table<string, any>
---@param reset? string
---@return boolean
---@return string?
function Project:save(name, enabled, source, features, reset)
    local ok, raw, err = pcall(render, self, name, enabled, source, features, reset)
    if not ok then return false, 'Cannot edit ' .. self.path .. ': ' .. tostring(raw) end
    if not raw then return false, err end
    if raw == self.raw or not self.raw and raw == '{}\r\n' then return true end
    local value, why = files.decode(raw, self.path)
    if not value then return false, why end
    if fs.exists(self.path) ~= (self.raw ~= nil) or self.raw and files.read(self.path) ~= self.raw then
        return false, 'Project configuration changed. Retry: ' .. self.path
    end
    return files.replace(self.path, raw)
end

return M
