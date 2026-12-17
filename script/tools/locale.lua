---@class Locale.API
local API = {}

---@type table<string, table<string, string>>
local resources = {}
---@type string?
local selected

---@param name string
---@return table<string, string>
local function loadLanguage(name)
    if resources[name] then
        return resources[name]
    end
    local entries = {}
    for _, group in ipairs { 'script', 'setting', 'meta' } do
        local path = ls.env.ROOT_PATH .. '/locale/' .. name .. '/' .. group .. '.lua'
        local chunk = loadfile(path, 't', {})
        if chunk then
            local ok, translations = pcall(chunk)
            if ok and type(translations) == 'table' then
                for key, value in pairs(translations) do
                    if type(key) == 'string' and type(value) == 'string' then
                        entries[key] = value
                    end
                end
            end
        end
    end
    resources[name] = entries
    return entries
end

---@param name? string
---@return string
local function normalize(name)
    local language = type(name) == 'string' and name:lower():match '^[^_-]+'
    return language == 'zh' and 'zh-cn' or 'en-us'
end

--- 优先使用启动参数指定的语言，自动模式下跟随客户端。
---@param clientLocale? string
function API.select(clientLocale)
    local locale = ls.args.LOCALE
    if locale == 'auto' then
        locale = clientLocale or 'en-us'
    end
    selected = normalize(locale)
end

--- 将语言选项解析为实际使用的资源目录名。
---@param language? string
---@return string
function API.resolve(language)
    if language and language ~= 'auto' then
        return normalize(language)
    end
    return selected or normalize(ls.args.LOCALE)
end

--- 按完整键查询译文，缺失时依次使用英文和原文。
---@param tag string
---@param language? string
---@return string
function API.get(tag, language)
    if not ls.env or not ls.args then
        return tag
    end
    local entries = loadLanguage(API.resolve(language))
    return entries[tag] or loadLanguage('en-us')[tag] or tag
end

return API
