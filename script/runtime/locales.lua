local _, source = ...
local root = source:match('^(.*)script[/\\]runtime[/\\]') or ''
local M = {
    names = { 'en-us', 'zh-cn', 'zh-tw', 'ja-jp', 'es-419', 'pt-br' },
}
local languages = { ja = 'ja-jp', es = 'es-419', pt = 'pt-br' }

--- 将客户端或命令行的区域标记解析为随附的资源目录。
---@param name? string
---@return string
function M.normalize(name)
    if type(name) ~= 'string' then return 'en-us' end
    local tag = name:lower():gsub('_', '-'):match('^[^.@]+') or ''
    local language = tag:match('^[^-]+')
    if language == 'zh' then
        local variant = tag:match('^zh%-([^-]+)')
        if variant == 'hant' or variant == 'tw' or variant == 'hk' or variant == 'mo' then
            return 'zh-tw'
        end
        return 'zh-cn'
    end
    return languages[language] or 'en-us'
end

--- 加载一种语言的一组翻译，损坏或缺失的资源由调用方回退。
---@param language string
---@param group 'script' | 'setting' | 'meta' | 'client' | 'cli'
---@return table<string, string>
function M.load(language, group)
    local path = root .. 'locale/' .. M.normalize(language) .. '/' .. group .. '.lua'
    local chunk = loadfile(path, 't', {})
    local entries = {}
    if chunk then
        local ok, translations = pcall(chunk)
        if ok and type(translations) == 'table' then
            for key, value in pairs(translations) do
                if type(key) == 'string' and type(value) == 'string' and value ~= '' then
                    entries[key] = value
                end
            end
        end
    end
    return entries
end

return M
