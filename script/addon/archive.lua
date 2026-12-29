local fs = require 'bee.filesystem'
local files = require 'addon.files'
local inflate = require 'addon.inflate'
local M = {}

local crcTable = {}
for i = 0, 255 do
    local v = i
    for _ = 1, 8 do
        v = (v >> 1) ~ ((v & 1) == 1 and 0xedb88320 or 0)
    end
    crcTable[i] = v
end

local function crc32(data)
    local crc = 0xffffffff
    for i = 1, #data do
        crc = (crc >> 8) ~ crcTable[(crc ~ data:byte(i)) & 0xff]
    end
    return crc ~ 0xffffffff
end

local function allowed(name)
    if name == 'config.json' then return true end
    if not files.member(name) then return false end
    local lower = name:lower()
    if not lower:find('/', 1, true) then
        return lower:match('^readme[.%w_%-]*$') or lower:match('^licen[cs]e[.%w_%-]*$')
            or lower:match('^notice[.%w_%-]*$') or lower:match('^copying[.%w_%-]*$')
    end
    return (lower:match('^library/') or lower:match('^features/')) and lower:match('%.lua$')
end

local function entries(data)
    local tail = #data - 21
    if tail < 1 or data:sub(tail, tail + 3) ~= 'PK\5\6' then return nil end
    local disk, startDisk, onDisk, count, length, offset, comment = string.unpack('<I2I2I2I2I4I4I2', data, tail + 4)
    if disk ~= 0 or startDisk ~= 0 or count ~= onDisk or count > 16384 or comment ~= 0
    or offset + length ~= tail - 1 then return nil end
    local pos, file, size = offset + 1, 1, 0
    local index, seen = {}, {}
    for i = 1, count do
        if pos + 46 > tail or data:sub(pos, pos + 3) ~= 'PK\1\2' then return nil end
        local flags, method, _, _, crc, packed, plain, namesize, extra, note, volume, _, attrs, address =
            string.unpack('<I2I2I2I2I4I4I4I2I2I2I2I2I4I4', data, pos + 8)
        size = size + plain
        if flags & ~0x800 ~= 0 or method ~= 0 and method ~= 8 or extra ~= 0 or note ~= 0
        or volume ~= 0 or address ~= file - 1 or (attrs >> 28) ~= 8
        or plain > 16 * 1024 * 1024 or size > 64 * 1024 * 1024 then return nil end
        local name = data:sub(pos + 46, pos + 45 + namesize)
        if not allowed(name) or seen[name:lower()] then return nil end
        seen[name:lower()] = true
        local first = file + 30 + namesize
        if first + packed > offset + 1 or data:sub(file, file + 3) ~= 'PK\3\4'
        or data:sub(file + 4, file + 29) ~= data:sub(pos + 6, pos + 31)
        or data:sub(file + 30, first - 1) ~= name then return nil end
        index[i] = { name = name, first = first, packed = packed, plain = plain, crc = crc, method = method }
        file = first + packed
        pos = pos + 46 + namesize
    end
    if pos ~= tail or file ~= offset + 1 or not seen['config.json'] then return nil end
    return index
end

--- 只展开官方打包器生成的声明 ZIP 到新建的暂存目录。
---@param data string
---@param root string
---@return boolean
---@return string?
function M.extract(data, root)
    local index = entries(data)
    if not index then return false, 'Invalid declaration archive.' end
    for _, item in ipairs(index) do
        local content = data:sub(item.first, item.first + item.packed - 1)
        if item.method == 8 then content = inflate.decode(content, item.plain) end
        if not content or #content ~= item.plain or crc32(content) ~= item.crc then
            return false, 'Invalid declaration file: ' .. item.name
        end
        local path = root .. '/' .. item.name
        local ready, err = files.mkdir(fs.path(path):parent_path():string())
        if not ready then return false, err end
        local saved, why = files.write(path, content)
        if not saved then return false, why end
    end
    return true
end

return M
