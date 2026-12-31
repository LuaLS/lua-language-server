local compatibility = require 'config.compatibility'
local template = require 'config.template'
local diagnostic = require 'config.diagnostic'
local expandLibraryPath = require 'config.library-path'

local libraryBindings = {}
local diagnosticLayers = {}
local diagnosticKeys = {}
for key, group in pairs(diagnostic.groupKeys) do
    diagnosticKeys[key] = true
    diagnosticKeys[group] = true
end

---@class Config
---@field workspaceFolderNames? table<Uri, string>
---@field libraryFolderReferences? table<string, true>
---@field addonSettings? table[]
---@field addonPacks? table[]
local M = Class 'Config'

---@param root Uri
function M:__init(root)
    self.root = root
    ---@type table<string, table<string, any>?>
    self.configMap = ls.fs.newMap()
    ---@type table<string, any>
    self.clientMap = {}
    ---@type table<string, any>
    self.overrides = {}
    self.clientRoot = root
    self.mounts = {}
    self.effective = {}
end

---@param uri Uri
---@return boolean changed
function M:loadRC(uri)
    local content = ls.fs.read(uri)
    if not content and ls.util.stringEndWith(uri, '/.luarc.json') then
        content = ls.fs.read(uri .. 'c')
    end
    if not content then
        return false
    end
    local suc, res = pcall(ls.json.decode_jsonc, content)
    if not suc then
        log.warn('Failed to parse `.luarc.json`: %s', res)
    end
    if type(res) ~= 'table' then
        return false
    end
    return self:applyRC(uri, res)
end

--- 按配置文件所在目录解析相对路径并折叠点段。
---@param dir Uri
---@param path string
---@return Uri
function M:resolvePath(dir, path)
    local prefix, base = dir:match('^(%a[%w+.-]*://[^/]*)(.*)$')
    local parts = {}
    for item in ((base or dir) .. '/' .. path):gmatch('[^/\\]+') do
        if item == '..' then
            local first = parts[1]
            if first and not (#parts == 1 and first:lower():match('^%a%%3a$')) then
                parts[#parts] = nil
            end
        elseif item ~= '.' then
            parts[#parts+1] = item
        end
    end
    return ls.uri.normalize((prefix or '') .. '/' .. table.concat(parts, '/'))
end

local function makeLookInto(setter)
    local keys, values = {}, {}

    ---@param field any
    local function lookInto(field)
        local key = table.concat(keys, '.')
        if not ls.util.stringStartWith(key, 'Lua.') then
            key = 'Lua.' .. key
        end
        if type(field) ~= 'table' then
            values[key] = field
            return
        end
        local _, dotCount = key:gsub('%.', '')
        if dotCount >= 2 then
            values[key] = field
            return
        end
        for k, v in pairs(field) do
            keys[#keys+1] = k
            lookInto(v)
            keys[#keys] = nil
        end
    end

    return function (data)
        lookInto(data)
        for key, value in pairs(compatibility.canonicalize(compatibility.keys, values)) do
            setter(key, value)
        end
    end
end

---@class Config.PathRule
---@field target Uri
---@field path string
---@field pack table<string, any>
---@field base? Uri

---@type table<Config.PathRule, Glob>
local ruleMatchers = setmetatable({}, { __mode = 'k' })

---@param config Config
---@param dir Uri
---@param rule Config.PathRule
local function setRulePattern(config, dir, rule)
    local path = rule.path:gsub('\\', '/')
    if not path:find('[*?]') then return end
    local prefix = path:match('^([^*?]*/)[^/]*[*?]') or ''
    rule.base = config:resolvePath(dir, prefix)
    local pattern = path:sub(#prefix + 1):gsub('([%[{},])', '\\%1')
    ruleMatchers[rule] = ls.glob.glob('/' .. pattern, { ignoreCase = ls.env.IGNORE_CASE, fullPath = true })
end

---@param uri Uri
---@param data table
---@return boolean changed
function M:applyRC(uri, data)
    local dirUri = ls.fs.parent(uri)
    self.effective = {}
    local oldPack = self.configMap[dirUri]
    local newPack = {}
    self.configMap[dirUri] = newPack
    local ordinary, rules = {}, {}
    for name, block in pairs(data) do
        local path = type(name) == 'string' and name:match('^%[(.+)%]$')
        if path and type(block) == 'table' then
            local target = self:resolvePath(dirUri, path)
            ---@type Config.PathRule
            local rule = { target = target, path = path, pack = {} }
            setRulePattern(self, dirUri, rule)
            makeLookInto(function (key, value)
                if template[key] then
                    rule.pack[key] = value
                end
            end)(block)
            rules[#rules+1] = rule
        else
            ordinary[name] = block
        end
    end
    if #rules > 0 then
        table.sort(rules, function (a, b)
            if (a.base == nil) ~= (b.base == nil) then
                return a.base ~= nil
            end
            if #a.target ~= #b.target then
                return #a.target < #b.target
            end
            return a.path < b.path
        end)
        newPack.rules = rules
    end
    makeLookInto(function (key, value)
        self:set(dirUri, key, value)
    end)(ordinary)
    if next(newPack) == nil then
        self.configMap[dirUri] = nil
    end
    return not ls.util.equal(oldPack, newPack)
end

--- 独立编译声明包设置，保留原始配置以便诊断线程重建路径规则。
---@param settings? table[]
function M:setAddonSettings(settings)
    if not self.addonSettings and not settings then return end
    self.addonSettings = settings
    self.addonPacks = nil
    self.effective = {}
    if not settings or #settings == 0 then return end
    local packs = {}
    local config = ls.config.create(self.root)
    for _, data in ipairs(settings) do
        config:applyRC(self.root / '.luarc.json', data)
        local pack = config.configMap[self.root]
        if pack then packs[#packs+1] = pack end
    end
    self.addonPacks = packs
end

---@param uri Uri
---@return boolean changed
function M:removeRC(uri)
    self.effective = {}
    local dirUri = ls.fs.parent(uri)
    local oldPack = self.configMap[dirUri]
    if not oldPack then
        return false
    end
    self.configMap[dirUri] = nil
    return next(oldPack) ~= nil
end

---@param data table
function M:applyClientConfig(data)
    self.effective = {}
    self.clientMap = {}
    makeLookInto(function (key, value)
        self:setClient(key, value)
    end)(data)
end

---@param key string
---@param value any
---@return any
local function normalize(key, value)
    local unit = template[key]
    if not unit then
        return value
    end
    if type(value) == 'table' then
        if key == 'Lua.workspace.addonOptions' then return value end
        if key == 'Lua.workspace.library' and #value == 0 and next(value) then
            return value
        end
        if unit.name == 'Array' and #value > 0 then
            return value
        end
        if unit.name == 'Hash' then
            local map = {}
            for id, item in pairs(value) do
                if item == ls.json.null or unit:checker { [id] = item } then
                    map[id] = item
                end
            end
            if key == 'Lua.diagnostics.severity' or key == 'Lua.diagnostics.neededFileStatus' then
                return compatibility.canonicalize(compatibility.codes, map)
            end
            return map
        end
    end
    if unit:checker(value) then
        return unit:loader(value)
    end
    return unit.default
end

---@param uri Uri
---@param key string
---@param value any
function M:set(uri, key, value)
    self.effective = {}
    if not ls.util.stringStartWith(key, 'Lua.') then
        key = 'Lua.' .. key
    end
    key = compatibility.resolve(compatibility.keys, key)
    if value == nil then
        local pack = self.configMap[uri]
        if pack then
            pack[key] = nil
        end
        return
    end
    value = normalize(key, value)
    local pack = self.configMap[uri]
    if not pack then
        pack = {}
        self.configMap[uri] = pack
    end
    if ls.util.equal(pack[key], value) then
        return
    end
    pack[key] = value
end

---@param key string
---@param value any
function M:setClient(key, value)
    self.effective = {}
    if not template[key] and not ls.util.stringStartWith(key, 'Lua.') then
        key = 'Lua.' .. key
    end
    key = compatibility.resolve(compatibility.keys, key)
    self.clientMap[key] = normalize(key, value)
end

--- 加载命令行指定的配置，解析失败时保留上次有效值。
---@param uri Uri
function M:loadOverride(uri)
    self.effective = {}
    local content = ls.fs.read(uri)
    if not content then
        self.overrides = {}
        return
    end
    local ok, data = pcall(ls.json.decode_jsonc, content)
    if not ok or type(data) ~= 'table' then
        log.warn('Invalid configuration file', uri)
        return
    end
    local pack = {}
    makeLookInto(function (key, value)
        pack[key] = normalize(key, value)
    end)(data)
    self.overrides = pack
end

---@param uri Uri
---@param key string
---@return any
function M:getRaw(uri, key)
    key = compatibility.resolve(compatibility.keys, key)
    local pack = self.configMap[uri]
    if not pack then
        return nil
    end
    return pack[key]
end

local mountKeys = {
    ['Lua.workspace.addons'] = true,
    ['Lua.workspace.addonOptions'] = true,
    ['Lua.workspace.dofileRoots'] = true,
    ['Lua.workspace.shared'] = true,
    ['Lua.workspace.imports'] = true,
    ['Lua.workspace.library'] = true,
}
local workspaceKeys = {
    ['Lua.runtime.version'] = true,
    ['Lua.runtime.libraryVersions'] = true,
    ['Lua.runtime.builtin'] = true,
}

local function under(uri, root)
    return uri == root or root == '' or ls.util.stringStartWith(uri, root .. '/', ls.env.IGNORE_CASE)
end

---@param target Uri
---@param rule Config.PathRule
---@param cached table
---@return boolean
local function matchesRule(target, rule, cached)
    if not rule.base then
        return under(target, rule.target)
    end
    if cached[rule] == nil then
        local matches = false
        if target ~= rule.base and under(target, rule.base) then
            local path = ls.uri.decode(target):sub(#ls.uri.decode(rule.base) + 2)
            matches = ruleMatchers[rule]:check(path)
        end
        cached[rule] = matches
    end
    return cached[rule]
end

local function pathItem(dir, item, libraryConfig)
    if libraryConfig then
        item = expandLibraryPath(libraryConfig, item)
        if not item then return nil end
    end
    if item == '' or item:find('^%$') then
        return item
    end
    if ls.uri.isFile(item) then
        return ls.uri.normalize(item)
    end
    if item:find('^%a:[/\\]') or item:sub(1, 1) == '/' then
        return ls.uri.normalize(ls.uri.encode(item))
    end
    return M:resolvePath(dir, item)
end

local function mergeArray(key, unit, parent, incoming, dir, libraryConfig)
    local result, seen, explicit = {}, {}, false
    local function add(item)
        if not seen[item] then
            seen[item] = true
            result[#result+1] = item
        end
    end
    local function inherit()
        for _, item in ipairs(parent or {}) do
            add(item)
        end
    end
    for _, item in ipairs(incoming) do
        if item == '...' or item == '- ...' then
            explicit = true
        end
    end
    if not explicit then
        inherit()
    end
    for _, item in ipairs(incoming) do
        if item == '...' then
            inherit()
        elseif item ~= '- ...' and type(item) == 'string' then
            local prefix = item:sub(1, 2)
            if prefix == '+ ' or prefix == '- ' then
                item = item:sub(3)
            end
            if key == 'Lua.diagnostics.disable' then
                item = compatibility.resolve(compatibility.codes, item)
            end
            if unit.sub:checker(item) then
                if dir then
                    item = pathItem(dir, item, libraryConfig)
                    if not item then goto continue end
                else
                    item = unit.sub:loader(item)
                end
                if prefix == '- ' then
                    if seen[item] then
                        for i, v in ipairs(result) do
                            if v == item then
                                table.remove(result, i)
                                break
                            end
                        end
                        seen[item] = nil
                    end
                else
                    add(item)
                end
            end
        end
        ::continue::
    end
    return result
end

--- 设置配置继承的客户端根和附加源码目录。
---@param clientRoot Uri
---@param mounts Uri[]
function M:setRoots(clientRoot, mounts)
    self.clientRoot = clientRoot
    self.mounts = mounts
    self.effective = {}
end

local function directories(config, uri)
    local list = {}
    local function append(current, root)
        local reverse = {}
        while current and under(current, root) do
            if config.configMap[current] then
                reverse[#reverse+1] = current
            end
            if current == root then
                break
            end
            local parent = ls.fs.parent(current)
            if parent == current then
                break
            end
            current = parent
        end
        for i = #reverse, 1, -1 do
            list[#list+1] = reverse[i]
        end
    end
    local root = config.root
    if not root then
        return list
    end
    if under(uri, root) then
        append(uri, config.clientRoot)
    else
        for _, mount in ipairs(config.mounts) do
            if under(uri, mount) then
                append(root, config.clientRoot)
                append(uri, mount)
                return list
            end
        end
        return nil
    end
    return list
end

---@param uri Uri?
---@param key string
---@return any
function M:get(uri, key)
    key = compatibility.resolve(compatibility.keys, key)
    local unit = template[key]
    local target = uri and uri ~= '' and uri or self.root or ''
    local cached = self.effective[target]
    if cached and cached[key] ~= nil then
        return cached[key]
    end
    local dirs = directories(self, target)
    if not dirs then
        return nil
    end
    local result
    local rank = 0
    local layers
    local bindings
    local libraryConfig = key == 'Lua.workspace.library' and self or nil
    if libraryConfig and target == self.root then self.libraryFolderReferences = nil end
    local function apply(value, dir, rule)
        rank = dir and rank + 1 or 0
        if value == nil then
            return
        end
        if dir then
            if key == 'Lua.workspace.folders' and (rule or dir ~= self.clientRoot)
            or mountKeys[key] and (rule or dir ~= self.root and dir ~= self.clientRoot)
            or workspaceKeys[key] and (rule and (dir ~= self.clientRoot or rule ~= self.root)
                                    or not rule and dir ~= self.root and dir ~= self.clientRoot) then
                return
            end
        end
        if rule then
            value = normalize(key, value)
        end
        if key == 'Lua.workspace.addonOptions' then
            result = result or {}
            for name, entry in pairs(value) do
                if entry == ls.json.null then
                    result[name] = nil
                elseif type(name) == 'string' and type(entry) == 'table' then
                    local option = result[name] or {}
                    if entry.path == ls.json.null then
                        option.path = nil
                    elseif entry.path ~= nil then
                        if type(entry.path) ~= 'string' or entry.path == '' or entry.path:find('%z') then
                            option.path = ''
                        elseif ls.uri.isFile(entry.path) then
                            option.path = ls.uri.decode(entry.path)
                        else
                            local base = ls.uri.decode(dir or self.clientRoot)
                            option.path = require 'addon.files'.absolute(entry.path, base)
                        end
                    end
                    if type(entry.features) == 'table' then
                        option.features = option.features or {}
                        for id, item in pairs(entry.features) do
                            if item == ls.json.null then
                                option.features[id] = nil
                            else
                                option.features[id] = item
                            end
                        end
                    end
                    result[name] = option
                end
            end
        elseif key == 'Lua.workspace.library' and #value == 0 and next(value) then
            bindings = bindings or {}
            result = result or {}
            for name, entry in pairs(value) do
                if type(name) ~= 'string' or name == '' then goto continue end
                if entry == ls.json.null then
                    bindings[name] = nil
                else
                    local path = type(entry) == 'string' and entry or type(entry) == 'table' and entry.path
                    if type(path) ~= 'string' or path == '' then goto continue end
                    local imports = type(entry) == 'table' and entry.imports or nil
                    local ignores = type(entry) == 'table' and entry.ignoreDir or nil
                    if type(ignores) == 'table' then
                        ignores = mergeArray('Lua.workspace.ignoreDir', template['Lua.workspace.ignoreDir'], nil, ignores)
                    else
                        ignores = nil
                    end
                    local resolved = pathItem(dir or self.clientRoot, path, self)
                    bindings[name] = resolved and {
                        path = resolved,
                        imports = type(imports) == 'table' and imports or nil,
                        ignoreDir = ignores,
                    }
                end
                ::continue::
            end
        elseif unit?.name == 'Array' then
            local paths = mountKeys[key] and key ~= 'Lua.workspace.imports' and key ~= 'Lua.workspace.addons'
                       or key == 'Lua.workspace.folders'
            result = mergeArray(key, unit, result, value, paths and (dir or self.clientRoot) or nil, libraryConfig)
        elseif unit?.name == 'Hash' then
            if diagnosticKeys[key] and next(value) then
                layers = layers or {}
                layers[#layers+1] = { rank = rank, values = value }
            end
            result = result or {}
            for id, item in pairs(value) do
                if item == ls.json.null then
                    result[id] = nil
                else
                    result[id] = item
                end
            end
        else
            result = value
        end
    end
    cached = cached or {}
    if self.addonPacks then
        for _, pack in ipairs(self.addonPacks) do
            apply(pack[key], self.root)
            for _, rule in ipairs(pack.rules or {}) do
                if rule.pack[key] ~= nil and matchesRule(target, rule, cached) then
                    apply(rule.pack[key], self.root, rule.target)
                end
            end
        end
        if result ~= nil then
            local value = self.overrides[key]
            if value == nil and not ls.util.equal(self.clientMap[key], unit?.default) then
                value = self.clientMap[key]
            end
            if value ~= nil then apply(value, self.root) end
        end
    end
    for _, dir in ipairs(dirs) do
        apply(self.configMap[dir][key], dir)
    end
    for i = #dirs, 1, -1 do
        local dir = dirs[i]
        for _, rule in ipairs(self.configMap[dir].rules or {}) do
            if matchesRule(target, rule, cached) or workspaceKeys[key] and rule.target == self.root then
                apply(rule.pack[key], dir, rule.target)
            end
        end
    end
    if result == nil then
        local fallback = self.overrides[key]
        if fallback == nil then
            fallback = self.clientMap[key]
        end
        apply(fallback)
    end
    if result == nil then
        result = unit?.default
    end
    if bindings then
        cached[libraryBindings] = bindings
        local names, seen = {}, {}
        for name in pairs(bindings) do names[#names+1] = name end
        table.sort(names)
        for _, path in ipairs(result) do seen[path] = true end
        for _, name in ipairs(names) do
            local path = bindings[name].path
            if not seen[path] then
                seen[path] = true
                result[#result+1] = path
            end
        end
    end
    if layers then
        cached[diagnosticLayers] = cached[diagnosticLayers] or {}
        cached[diagnosticLayers][key] = layers
    end
    cached[key] = result
    self.effective[target] = cached
    return result
end

--- 查询项目按名称挂载的库、直接类型来源及库内忽略规则。
---@return table<string, { path: string, imports?: string[], ignoreDir?: string[] }>
function M:getLibraryBindings()
    self:get(self.root, 'Lua.workspace.library')
    return self.effective[self.root]?[libraryBindings] or {}
end

--- 按诊断 ID 查询分层配置，保留旧分组的兼容设置。
---@param uri Uri
---@param key string
---@param name string
---@param group? string
---@return string?
function M:getDiagnostic(uri, key, name, group)
    local groupKey = diagnostic.groupKeys[key]
    if not groupKey then
        return nil
    end
    self:get(uri, key)
    if group then
        self:get(uri, groupKey)
    end
    local layers = self.effective[uri ~= '' and uri or self.root or '']?[diagnosticLayers]
    if not layers then
        return nil
    end
    return diagnostic.select(layers[key], name, layers[groupKey], group)
end

ls.config = {}

---@param root Uri
---@return Config
function ls.config.create(root)
    return New 'Config' (root)
end
