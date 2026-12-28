local encode = require 'transport.encode'

---@class JSONRPC
local M = {}

---@param luaTable table
---@return string
function M.encode(luaTable)
    luaTable['jsonrpc'] = '2.0'
    local json = encode(luaTable)
    log.verb('jsonrpc encode:', json)
    local buf = {}
    buf[#buf+1] = "Content-Length: "
    buf[#buf+1] = #json
    buf[#buf+1] = "\r\n\r\n"
    buf[#buf+1] = json
    return table.concat(buf)
end

---@alias JSONRPC.Reader fun(len: integer | 'L'): string?

---@param reader JSONRPC.Reader
---@return table<string, string>?
local function decodeHead(reader)
    local head = {}
    local buf = ''
    while true do
        local char = reader('L')
        if char == nil then
            return nil
        end
        buf = buf .. char
        if buf == '\r\n' then
            break
        end
        if buf:sub(-2) ~= '\r\n' then
            goto continue
        end
        local k, v = buf:match '^([^:]+)%s*%:%s*(.+)\r\n$'
        if not k then
            return nil
        end
        head[k:lower()] = v
        buf = ''
        ::continue::
    end
    return head
end

--- 只读取一条消息的头和正文，stdio 线程只向主线程传递正文字符串。
---@param reader JSONRPC.Reader
---@return string?
function M.readContent(reader)
    local head = decodeHead(reader)
    if not head then
        return nil
    end
    local len = tonumber(head['content-length'])
    if math.type(len) ~= 'integer' or len <= 0 then
        return nil
    end
    local content = reader(len)
    if not content or #content ~= len then
        return nil
    end
    return content
end

---@param content? string
---@return table?
---@return table?
function M.decodeContent(content)
    if not content then
        return nil, nil
    end
    ---@type any
    local null = ls.json.null
    ls.json.null = nil
    local _ <close> = ls.util.defer(function ()
        ls.json.null = null
    end)
    log.verb('jsonrpc decode:', content)
    local ok, res = pcall(ls.json.decode, content)
    if not ok then
        return nil, { code = -32700, message = 'Parse error.' }
    end
    if type(res) ~= 'table' or type(res.method) ~= 'string' and not res.id then
        return nil, { code = -32600, message = 'Invalid request.' }
    end
    return res, nil
end

return M
