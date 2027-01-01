require 'filesystem'
local native = require 'luals.native'
local tmerger = require 'tools.text-merger'
local isBinary = require 'file.binary'

---@class File: Class.Base, GCHost
---@field binary? boolean
---@field serverText? string
---@field package serverContent? string|userdata
---@field clientText? string
---@field clientVersion integer
local M = Class 'File'

M.clientVersion = -1
M.clientSession = 0

Extends('File', 'GCHost')

if native.packColdData then
    ---@param self File
    ---@return string?
    M.__getter.serverText = function (self)
        local content = self.serverContent
        if type(content) == 'userdata' then
            local text = assert(native.openGraphData(content))
            self.serverContent = text
            return text
        end
        return content
    end

    ---@param self File
    ---@param text string?
    M.__setter.serverText = function (self, text)
        self.serverContent = text
    end
end

--- 后台分派优先用编辑器文本，未打开的文件可以直接借用压缩正文。
---@return string|userdata
function M:getTransferContent()
    if self.binary then return '' end
    return self.clientText or self.serverContent or self.serverText or ''
end

--- 切换同一版本正文的存储，客户端接管后保持原状。
---@param content string|userdata
function M:useSharedText(content)
    if self.binary or self:isOpenedByClient() then return end
    if type(content) == 'string' then
        self.serverText = content
    else
        self.serverContent = content
    end
end

--- 取得当前可见的正文，临时展开的字符串不留在文件上。
---@return string
function M:getTransferText()
    local content = self:getTransferContent()
    if type(content) == 'string' then return content end
    return assert(native.openGraphData(content))
end

--- 空闲时压缩未打开的服务端正文，首次读取再还原。
function M:compactServerText()
    local text = self.serverContent
    if self.clientText or type(text) ~= 'string' then return end
    local packed = native.packColdData(text)
    if packed then self.serverContent = packed end
end

---@param uri Uri
function M:__init(uri)
    self.uri = uri
    self.onDidChange = ls.sevent.create()

    ls.file.all[uri] = self
    ls.file.traceMap[self] = true
end

function M:__del()
    ls.file.all[self.uri] = nil
    ls.file.onDidRemove:fire(self.uri)
end

function M:__close()
    self:remove()
end

function M:isOpenedByClient()
    return self.clientText ~= nil
end

---@return string?
function M:getText()
    return self.clientText or self.serverText
end

---@param file File
---@param text string
---@param oldText? string
---@param change? LSP.TextDocumentContentChangeEvent
---@param encoding? Encoder.Encoding
local function changed(file, text, oldText, change, encoding)
    local wasBinary = file.binary
    file.binary = isBinary(text)
    if wasBinary or file.binary or not oldText then
        file.onDidChange:fire()
    else
        file.onDidChange:fire(oldText, change, encoding)
    end
end

---@param text string
function M:setServerText(text)
    if self.serverText == text then
        return
    end
    local oldText = self:getText()
    self.serverText = text
    if self:getText() == oldText then
        return
    end
    changed(self, text)
    ls.file.onDidChange:fire(self.uri)
end

---@param text string
---@param version integer
function M:setClientText(text, version)
    if version <= self.clientVersion then
        return
    end
    self.clientVersion = version
    self.merger = nil
    if self.clientText == text then
        return
    end
    local oldText = self:getText()
    self.clientText = text
    -- 同内容打开只通知依赖打开状态的订阅者，文档快照仍可复用。
    if self:getText() ~= oldText then
        changed(self, text)
    end
    ls.file.onDidChange:fire(self.uri)
end

---@param changes LSP.TextDocumentContentChangeEvent[]
---@param version integer
---@param encoding? Encoder.Encoding
function M:applyClientChanges(changes, version, encoding)
    if version <= self.clientVersion then
        return
    end
    self.clientVersion = version
    local merger = self.merger
    if not merger or merger:getText() ~= self.clientText then
        merger = tmerger.create(self.clientText, encoding or 'utf-16')
        self.merger = merger
    end
    merger:applyChanges(changes)
    local oldText = self:getText()
    self.clientText = merger:getText()
    if self:getText() == oldText then
        return
    end
    changed(self, self.clientText, oldText, #changes == 1 and changes[1] or nil, encoding)
    ls.file.onDidChange:fire(self.uri)
end

function M:removeByClient()
    local text = self.clientText
    if not text then
        return
    end
    self.clientText = nil
    self.clientSession = self.clientSession + 1
    self.clientVersion = -1
    self.merger = nil
    if not self.serverText then
        self:remove()
        return
    end
    if self.serverText ~= text then
        changed(self, self.serverText)
    end
    ls.file.onDidChange:fire(self.uri)
end

function M:removeByServer()
    self.serverText = nil
    if not self.clientText then
        self:remove()
    end
end

function M:remove()
    Delete(self)
end

---@type table<Uri, File>
ls.file.all = ls.fs.newMap()
ls.file.traceMap = ls.util.weakKTable()

ls.file.onDidRemove = ls.sevent.create()
ls.file.onDidChange = ls.sevent.create()

---@param uri Uri
---@return File
function ls.file.create(uri)
    return New 'File' (uri)
end

---@param uri Uri
---@return File?
function ls.file.get(uri)
    return ls.file.all[uri]
end

---@param uri Uri
---@return boolean
function ls.file.isOpenedByClient(uri)
    local file = ls.file.get(uri)
    if not file then
        return false
    end
    return file:isOpenedByClient()
end

---@param uri Uri
---@param text string
---@return File
function ls.file.setServerText(uri, text)
    local file = ls.file.get(uri)
            or   ls.file.create(uri)
    file:setServerText(text)
    return file
end

---@param uri Uri
---@param text string
---@param version integer
---@return File
function ls.file.setClientText(uri, text, version)
    local file = ls.file.get(uri)
            or   ls.file.create(uri)
    file:setClientText(text, version)
    return file
end

---@param uri Uri
---@param changes LSP.TextDocumentContentChangeEvent[]
---@param version integer
---@param encoding? Encoder.Encoding
---@return File
function ls.file.applyClientChanges(uri, changes, version, encoding)
    local file = ls.file.get(uri)
            or   ls.file.create(uri)
    file:applyClientChanges(changes, version, encoding)
    return file
end

---@param uri Uri
---@return File?
function ls.file.removeByServer(uri)
    local file = ls.file.get(uri)
    if file then
        file:removeByServer()
    end
    return file
end

---@param uri Uri
---@return File?
function ls.file.removeByClient(uri)
    local file = ls.file.get(uri)
    if file then
        file:removeByClient()
    end
    return file
end

---@param uri Uri
---@return Uri
function ls.file.getRealUri(uri)
    local file = ls.file.get(uri)
    if not file then
        return uri
    end
    return file.uri
end

return M
