local class = require 'class'

---@class Scope
---@field preloaded? integer
---@field preloadExcluded? table<Uri, 'count' | 'size'>
local Scope = Class 'Scope'

---@class Scope.Root
local Root = Class 'Scope.Root'

--- 开始一次项目扫描，项目源码和共享源码共用额度。
function Scope:beginPreload()
    self.preloaded = 0
    self.preloadExcluded = nil
end

--- 只在客户端打开期间让超限文件参与模块路径查找。
---@param uri Uri
---@param opened boolean
function Scope:trackPreloadOpen(uri, opened)
    if not self.preloadExcluded?[uri] then return end
    local root = self:findRoot(uri)
    if not root or root.uriSet[uri] == (opened or nil) then return end
    root.uriSet[uri] = opened or nil
    self:invalidateVisiblePaths()
end

--- 判断目录是否受服务端自主扫描上限约束。
---@return boolean
function Root:limitPreload()
    return not self.scope.checkAllFiles and (self.kind == 'workspace' or self.kind == 'shared')
end

--- 判断磁盘文件大小是否超过预加载范围。
---@param uri Uri
---@param bytes integer
---@return boolean
function Root:tooLarge(uri, bytes)
    return bytes >= self.config:get(uri, 'Lua.workspace.preloadFileSize') * 1000
end

--- 判断项目的预加载额度是否已经用完。
---@return boolean
function Root:preloadFull()
    return (self.scope.preloaded or 0) >= self.config:get(self.scope.uri, 'Lua.workspace.maxPreload')
end

--- 按稳定的路径顺序选取本轮预加载文件。
---@async
---@param candidates Uri[]
---@param accept fun(uri: Uri)
function Root:selectPreload(candidates, accept)
    if not self:limitPreload() then
        for _, uri in ipairs(candidates) do accept(uri) end
        return
    end
    table.sort(candidates)
    local scope = self.scope
    local limit = self.config:get(scope.uri, 'Lua.workspace.maxPreload')
    local roots, revision = scope.roots, scope.configRevision
    local function stale()
        return not class.isValid(scope) or scope.loadCancelled or scope.roots ~= roots or scope.configRevision ~= revision
    end
    local skipped, large = 0, 0
    for start = 1, #candidates, 256 do
        if stale() then return end
        local batch = {}
        for i = start, math.min(start + 255, #candidates) do
            batch[#batch+1] = candidates[i]
        end
        local sizes
        if (scope.preloaded or 0) < limit then
            sizes = self.fs.fileSizes?(batch)
            if stale() then return end
        end
        for i, uri in ipairs(batch) do
            local full = (scope.preloaded or 0) >= limit
            local bytes = sizes?[i]
            if not full and not sizes then
                local content = self.fs.read(uri)
                if stale() then return end
                bytes = content and #content
            end
            if full or bytes and self:tooLarge(uri, bytes) then
                scope.preloadExcluded = scope.preloadExcluded or ls.fs.newMap()
                scope.preloadExcluded[uri] = full and 'count' or 'size'
                if full then skipped = skipped + 1 else large = large + 1 end
            else
                scope.preloaded = (scope.preloaded or 0) + 1
                accept(uri)
            end
        end
    end
    if skipped + large > 0 then
        log.info('[Scope] Preload skipped {} files by count and {} by size in {}' % { skipped, large, self.uri })
    end
end
