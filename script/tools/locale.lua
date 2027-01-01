local locales = require 'runtime.locales'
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
        for key, value in pairs(locales.load(name, group)) do
            entries[key] = value
        end
    end
    resources[name] = entries
    return entries
end

--- 优先使用启动参数指定的语言，自动模式下跟随客户端。
---@param clientLocale? string
function API.select(clientLocale)
    local locale = ls.args.LOCALE
    if locale == 'auto' then
        locale = clientLocale or 'en-us'
    end
    selected = locales.normalize(locale)
end

--- 将语言选项解析为实际使用的资源目录名。
---@param language? string
---@return string
function API.resolve(language)
    if language and language ~= 'auto' then
        return locales.normalize(language)
    end
    return selected or locales.normalize(ls.args.LOCALE)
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
