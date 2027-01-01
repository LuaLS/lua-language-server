local locales = require 'runtime.locales'
local M = {}
local messages = {}

--- 在初始化工作区之前选择命令行界面语言。
---@param name? string
function M.select(name)
    if not name or name == 'auto' then
        for _, key in ipairs { 'LC_ALL', 'LC_MESSAGES', 'LANG' } do
            local value = os.getenv(key)
            if value and value ~= '' then
                name = value
                break
            end
        end
    end
    messages = locales.load(name or 'en-us', 'cli')
end

--- 查询面向用户的命令行文本，保留未知消息。
---@param text string
---@return string
function M.get(text)
    return messages[text] or text
end

--- 翻译错误的固定部分，保留路径、选项名和底层错误。
---@param text string
---@return string
function M.error(text)
    if text:sub(1, 6) == 'Usage:' then return M.get('Usage') .. text:sub(6) end
    local exact = messages[text]
    if exact then return exact end
    local prefix = ''
    local translation = text
    for key, value in pairs(messages) do
        if #key > #prefix and text:sub(1, #key) == key
        and (text:sub(#key+1, #key+1) == ' ' or key:sub(-2) == '--') then
            prefix, translation = key, value
        end
    end
    if prefix == '' then return text end
    local rest = text:sub(#prefix+1)
    if prefix:sub(-2) == '--' then return translation % { rest } end
    return translation .. rest
end

--- 只翻译帮助中的说明，保留示例命令与选项的原始拼写。
---@param text string
---@return string
function M.help(text)
    local translated = text:gsub('[^\n]+', function (line)
        if line:sub(1, 6) == 'Usage:' then
            return M.get('Usage') .. line:sub(6)
        end
        local help = line:match('^  .*%s%s(%S.*)$')
        if help then return line:sub(1, #line-#help) .. M.get(help) end
        if line:sub(-11) == '(one-based)' then return line:sub(1, -12) .. M.get('(one-based)') end
        return M.get(line)
    end)
    return translated
end

return M
