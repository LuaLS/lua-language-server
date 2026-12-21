---@class Scope.WordIndex
local M = Class 'Scope.WordIndex'

---@param scope Scope
function M:__init(scope)
    self.scope = scope
    self.prefix = ''
    ---@type table<string, integer>
    self.matches = {}
    ---@type table<Uri, string[]>
    self.contributions = {}
    ---@type table<Uri, integer>
    self.versions = {}
    ---@type table<Uri, true>
    self.pending = {}
end

---@param uri Uri
function M:_removeContribution(uri)
    local words = self.contributions[uri]
    if not words then
        return
    end
    self.contributions[uri] = nil
    self.versions[uri] = nil
    for _, word in ipairs(words) do
        local count = self.matches[word]
        self.matches[word] = count > 1 and count - 1 or nil
    end
end

---@param uri Uri
function M:_collect(uri)
    self:_removeContribution(uri)
    local doc = self.scope:getDocument(uri)
    if not doc then
        return
    end
    local text = doc.text
    local lower = text:lower()
    local seen, words = {}, {}
    local pos = 1
    while true do
        local first, last = lower:find(self.prefix, pos, true)
        if not first then break end
        pos = last + 1
        if first == 1 or not text:sub(first - 1, first - 1):match('[%w_]') then
            local word = text:match('^[%a_][%w_]*', first)
            if word and #word >= 2 and not seen[word] then
                seen[word] = true
                words[#words+1] = word
                self.matches[word] = (self.matches[word] or 0) + 1
            end
        end
    end
    self.contributions[uri] = words
    self.versions[uri] = doc.version
end

---@param uri Uri
function M:markDirty(uri)
    self:_removeContribution(uri)
    self.pending[uri] = true
end

---@param uri Uri
function M:markRemoved(uri)
    self.pending[uri] = nil
    self:_removeContribution(uri)
end

function M:_ensurePendingAllDocuments()
    if self.scope.uris then
        for _, uri in ipairs(self.scope.uris) do
            if not self.contributions[uri] and not self.pending[uri] then
                self.pending[uri] = true
            end
        end
    end
    for uri in pairs(self.scope.documents) do
        if not self.contributions[uri] and not self.pending[uri] then
            self.pending[uri] = true
        end
    end

    for uri, doc in pairs(self.scope.documents) do
        if self.versions[uri] and self.versions[uri] ~= doc.version then
            self.pending[uri] = true
            self:_removeContribution(uri)
        end
    end
end

function M:_flushPending()
    self:_ensurePendingAllDocuments()
    ---@type Uri[]
    local uris = {}
    for uri in pairs(self.pending) do
        uris[#uris+1] = uri
    end
    for _, uri in ipairs(uris) do
        self.pending[uri] = nil
        self:_collect(uri)
    end
end

--- 只索引本次输入的前缀，后续追加字符时复用同一批候选。
---@param prefix string
---@return string[]
function M:match(prefix)
    if prefix == '' then return {} end
    local lower = prefix:lower()
    if self.prefix == '' or lower:sub(1, #self.prefix) ~= self.prefix then
        self.prefix = lower
        self.contributions = {}
        self.versions = {}
        self.matches = {}
    end
    self:_flushPending()
    ---@type string[]
    local results = {}
    for word in pairs(self.matches) do
        if word:sub(1, #prefix):lower() == lower then
            results[#results+1] = word
        end
    end
    table.sort(results, ls.util.stringLess)
    return results
end
