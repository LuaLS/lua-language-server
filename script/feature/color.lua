local M = {}

---@alias Feature.ColorFormat 'hex' | 'hash' | 'argb' | 'hashAlpha' | 'rgb' | 'rgba'

local channels = '%s*(%d+)%s*,%s*(%d+)%s*,%s*(%d+)%s*'
local rgb = '^[rR][gG][bB]%(' .. channels .. '%)$'
local rgba = '^[rR][gG][bB][aA]%(' .. channels .. ',%s*([%d.]+)%s*%)$'

---@param text string
---@return LSP.Color?, Feature.ColorFormat?
local function parse(text)
    local prefix, hex = text:match('^(#?)(%x%x%x%x%x%x%x?%x?)$')
    if hex then
        local function channel(i)
            return tonumber(hex:sub(i, i + 1), 16) / 255
        end
        if #hex == 6 then
            return { red = channel(1), green = channel(3), blue = channel(5), alpha = 1 }, prefix == '#' and 'hash' or 'hex'
        elseif #hex == 8 then
            if prefix == '#' then
                return { red = channel(1), green = channel(3), blue = channel(5), alpha = channel(7) }, 'hashAlpha'
            end
            return { red = channel(3), green = channel(5), blue = channel(7), alpha = channel(1) }, 'argb'
        end
        return nil
    end
    local r, g, b, alpha = text:match(rgba)
    if not r then r, g, b = text:match(rgb) end
    if not r then return nil end
    local red, green, blue = tonumber(r), tonumber(g), tonumber(b)
    if not red or not green or not blue or red > 255 or green > 255 or blue > 255 then return nil end
    local opacity = tonumber(alpha or '1')
    if not opacity or opacity > 1 then return nil end
    local color = { red = red / 255, green = green / 255, blue = blue / 255, alpha = opacity }
    return color, alpha and 'rgba' or 'rgb'
end

--- 识别字符串中的十六进制或函数式颜色。
---@param text string
---@return LSP.Color?
function M.color(text)
    return (parse(text))
end

local formats = { 'hash', 'hashAlpha', 'hex', 'argb', 'rgb', 'rgba' }
---@type table<string, Feature.ColorFormat>
local withAlpha = { hash = 'hashAlpha', hex = 'argb', rgb = 'rgba' }

---@param value number
---@return integer
local function byte(value)
    return math.floor(math.min(1, math.max(0, value)) * 255 + 0.5)
end

--- 将原格式排在首位，透明颜色只提供带透明度的写法。
---@param text string
---@param color LSP.Color
---@return string[]?
function M.presentations(text, color)
    local _, first = parse(text)
    if not first then return nil end
    local r, g, b = byte(color.red), byte(color.green), byte(color.blue)
    local opacity = math.min(1, math.max(0, color.alpha))
    local hex = '{%02X}{%02X}{%02X}' % { r, g, b }
    local a = '{%02X}' % { byte(opacity) }
    local fraction = ('{%.6f}' % { opacity }):gsub('0+$', ''):gsub('%.$', '')
    ---@type table<string, string>
    local labels = {
        argb = a .. hex,
        hashAlpha = '#' .. hex .. a,
        rgba = 'rgba({}, {}, {}, {})' % { r, g, b, fraction },
    }
    if opacity == 1 then
        labels.hex = hex
        labels.hash = '#' .. hex
        labels.rgb = 'rgb({}, {}, {})' % { r, g, b }
    else
        first = withAlpha[first] or first
    end
    local result = { labels[first] }
    for _, name in ipairs(formats) do
        if name ~= first and labels[name] then
            result[#result+1] = labels[name]
        end
    end
    return result
end

return M
