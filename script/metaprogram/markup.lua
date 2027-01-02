local M = {}

---@alias MetaFragment { kind: string, value: string, extra: string }
---@type table<table, MetaFragment[]>
local documents = setmetatable({}, { __mode = 'k' })

local function fragment(kind, value, extra)
    if type(value) ~= 'string' then
        return nil
    end
    local token = {}
    documents[token] = {{ kind = kind, value = value, extra = extra or '' }}
    return token
end

local function concat(...)
    local parts = {}
    for i = 1, select('#', ...) do
        local value = select(i, ...)
        if type(value) == 'string' then
            parts[#parts+1] = { kind = 'text', value = value, extra = '' }
        else
            local fragments = documents[value]
            if not fragments then return nil end
            for _, item in ipairs(fragments) do
                parts[#parts+1] = item
            end
        end
    end
    local token = {}
    documents[token] = parts
    return token
end

local function validUrl(url)
    if type(url) ~= 'string' or url:find('[%c%s<>"\\`]') then
        return false
    end
    local host = url:match('^https://([^/?#]+)')
    if not host or not host:find('%w') then
        return false
    end
    return host:match('^[%w%.%-]+$') or host:match('^[%w%.%-]+:%d+$')
end

--- 为回调创建仅能选用已声明文档目标的排版接口。
---@param links? table<string, string>
---@return table
function M.environment(links)
    local targets = {}
    local names = {}
    if type(links) == 'table' then
        for name, url in next, links do
            if type(name) == 'string' and validUrl(url) then
                local token = {}
                targets[token] = url
                names[name] = token
            end
        end
    end
    return {
        links = names,
        concat = concat,
        text = function (value)
            return fragment('text', value)
        end,
        bold = function (value)
            return fragment('bold', value)
        end,
        code = function (value)
            return fragment('code', value)
        end,
        block = function (value, language)
            if language ~= nil and (type(language) ~= 'string' or language:find('[^%w_+%-]')) then
                return nil
            end
            return fragment('block', value, language)
        end,
        link = function (label, target)
            local url = targets[target]
            if not url then
                return nil
            end
            return fragment('link', label, url)
        end,
    }
end

local function escape(value)
    local escaped = value:gsub('%p', function (char)
        return '&#' .. char:byte() .. ';'
    end)
    escaped = escaped:gsub('^[ \t]', '&#32;'):gsub('\n[ \t]', '\n&#32;')
    return escaped
end

local function fence(value, size)
    for run in value:gmatch('`+') do
        size = math.max(size, #run + 1)
    end
    return ('`'):rep(size)
end

--- 为一行代码选择能容纳内容中反引号的 Markdown 分隔符。
---@param value string
---@return string
function M.inlineCode(value)
    local ticks = fence(value, 1)
    if value:find('^`') or value:find('`$') or value:find('^ .* $') and value:find('%S') then
        value = ' ' .. value .. ' '
    end
    return ticks .. value .. ticks
end

---@param part MetaFragment
---@param plaintext? boolean
---@return string
---@return string
local function renderPart(part, plaintext)
    local value = part.value
    local block = part.kind == 'block' or part.kind == 'code' and value:find('[\r\n]')
    if plaintext then
        return value, block and 'block' or part.kind
    end
    value = value:gsub('\r\n?', '\n')
    if block then
        local ticks = fence(value, 3)
        return ticks .. part.extra .. '\n' .. value .. '\n' .. ticks, 'block'
    end
    if part.kind == 'code' and value ~= '' then
        return M.inlineCode(value), 'code'
    end
    if part.kind == 'module' then
        return part.extra, 'module'
    end
    if part.kind == 'link' then
        local url = part.extra:gsub('&', '&amp;')
        return '[' .. escape(value):gsub('\n', '&#10;') .. '](<' .. url .. '>)', 'link'
    end
    if part.kind == 'bold' and value ~= '' then
        return '**' .. escape(value):gsub('\n', '&#10;') .. '**', 'bold'
    end
    return escape(value):gsub('\n', '  \n'), 'text'
end

--- 将纯文本或结构化说明渲染为客户端所需格式。
---@param value unknown
---@param plaintext? boolean
---@return string?
function M.render(value, plaintext)
    if type(value) == 'string' then
        if plaintext then
            return value
        end
        value = fragment('text', value)
    end
    local parts = documents[value]
    if not parts then
        return nil
    end
    local result = {}
    local previous
    for _, part in ipairs(parts) do
        local text, kind = renderPart(part, plaintext)
        if text ~= '' then
            if previous and (previous == 'block' or kind == 'block') then
                result[#result+1] = '\n\n'
            elseif kind == 'module' and previous == 'module' then
                result[#result+1] = '\n'
            elseif not plaintext and previous == kind and (kind == 'code' or kind == 'bold') then
                result[#result+1] = '&#8203;'
            end
            result[#result+1] = text
            previous = kind
        end
    end
    return table.concat(result)
end

--- 为宿主解析出的本地模块生成不可修改的链接片段。
---@param match { uri: Uri, path: string, searcher: string }
---@return table
function M.module(match)
    local searcher = match.searcher:gsub('^[/\\]+', '')
    local path = match.path
    local label = path:gsub('[^%w_./ %-]', function (char)
        return char:byte() < 128 and '&#' .. char:byte() .. ';' or char
    end)
    if match.uri:find('^file:///') and not match.uri:find('[%c%s<>%(%)\\]') then
        label = '[' .. label .. '](' .. match.uri .. ')'
    end
    local plain = path .. ' （搜索路径：' .. searcher .. '）'
    local formatted = renderPart { kind = 'code', value = searcher, extra = '' }
    return assert(fragment('module', plain, '* ' .. label .. ' （搜索路径：' .. formatted .. '）'))
end

local descriptions = setmetatable({}, { __mode = 'k' })

--- 记录原始片段，便于按客户端格式分别渲染。
---@param label string
---@param value unknown
---@return table?
function M.hover(label, value)
    local description = type(value) == 'string' and value or M.render(value)
    if not description or description == '' then return nil end
    local item = { label = label, description = description }
    descriptions[item] = value
    return item
end

--- 读取编辑器贡献的说明，普通宿主条目沿用原来的表示。
---@param item table
---@param plain? boolean
---@return string?
function M.description(item, plain)
    if descriptions[item] then return M.render(descriptions[item], plain) end
    if plain and item.plaintext then return item.plaintext end
    return item.description
end

return M
