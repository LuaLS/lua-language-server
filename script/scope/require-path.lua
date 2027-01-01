--- 按 Lua 的 require 解析规则查找文件
--- 规则读取用户配置：Lua.runtime.path / Lua.runtime.pathStrict / Lua.completion.requireSeparator

---@class Scope
local Scope = Class 'Scope'

--- 计算目标文件到当前文件的目录距离（越小越近）
---@param suri Uri 当前文件
---@param uri Uri 目标文件
---@return number
local function getDistance(suri, uri)
    local dir = ls.fs.parent(suri)
    local rel = ls.uri.relativePath(uri, dir)
    if rel then
        -- 在当前目录（或子目录）下
        local depth = 1
        for _ in rel:gmatch('/') do
            depth = depth + 1
        end
        return depth
    end
    -- 不在当前目录下，向上寻找公共目录
    local up = 0
    local cur = dir
    while cur do
        local r = ls.uri.relativePath(uri, cur)
        if r then
            local depth = 1
            for _ in r:gmatch('/') do
                depth = depth + 1
            end
            return up + depth
        end
        local parent = ls.fs.parent(cur)
        if parent == cur then
            break
        end
        cur = parent
        up = up + 1
    end
    return math.huge
end

---@param suri? Uri
---@param left Uri
---@param right Uri
---@param leftPriority? integer
---@param rightPriority? integer
---@return boolean
local function comesFirst(suri, left, right, leftPriority, rightPriority)
    if leftPriority and rightPriority and leftPriority ~= rightPriority then
        return leftPriority < rightPriority
    end
    if suri then
        local a, b = getDistance(suri, left), getDistance(suri, right)
        if a ~= b then return a < b end
    end
    return left < right
end

---@param searcher string
---@param escaped string
---@return string
local function expandSearcher(searcher, escaped)
    local path = searcher:gsub('%?', escaped)
    return (path:gsub('\\', '/'))
end

---@param cache Scope.VisiblePathCache
---@param root Scope.Root
---@param tail string
---@return Uri[]?
local function candidatesBySuffix(cache, root, tail)
    local pattern = '/[^/]+/[^/]*$'
    local suffix = tail:match(pattern)
    local key = suffix and 'byFolder' or 'byFile'
    local indexes = cache[key]
    if not indexes then
        indexes = {}
        cache[key] = indexes
    end
    local index = indexes[root]
    if not index then
        index = {}
        local match = suffix and pattern or '/[^/]*$'
        for uri in pairs(root.uriSet) do
            local part = uri:match(match)
            if part then
                local hits = index[part] or {}
                hits[#hits+1] = uri
                index[part] = hits
            end
        end
        indexes[root] = index
    end
    return index[suffix or tail:match('/[^/]*$')]
end

---@param self Scope
---@param path string
---@param searchers string[]
---@param strict boolean
---@param metaNames table<Uri, string>
---@return {uris: Uri[], searchers: string[]}
local function collectCandidates(self, path, searchers, strict, metaNames)
    local results      = {}
    local hitSearchers = {}
    local seen         = {}
    local escaped = path:gsub('%%', '%%%%')
    for _, searcher in ipairs(searchers) do
        local fspath = expandSearcher(searcher, escaped)
        local tail = '/' .. ls.uri.encode(fspath):gsub('^file:[/]*', '')
        for _, root in ipairs(self.roots) do
            local group = candidatesBySuffix(self.visiblePathCache, root, tail)
            for _, uri in ipairs(group or {}) do
                if not seen[uri] and not metaNames[uri]
                and ls.util.stringEndWith(uri, tail) then
                    local relative = uri:sub(#root.uri + 1):sub(1, -#tail)
                    if not strict
                    or relative == '/'
                    or relative == '' then
                        results[#results+1] = uri
                        hitSearchers[#hitSearchers+1] = searcher
                        seen[uri] = true
                    end
                end
            end
        end
    end

    return { uris = results, searchers = hitSearchers }
end

---@param self Scope
---@param searchers string[]
---@param strict boolean
---@param separator string
---@return Scope.VisiblePathCache
local function pathCache(self, searchers, strict, separator)
    local cache = self.visiblePathCache
    local fingerprint = table.concat(searchers, '\0') .. '\0' .. tostring(strict) .. '\0' .. separator
    if cache.fingerprint ~= fingerprint then
        cache.fingerprint = fingerprint
        cache.data = {}
        cache.modules = nil
        cache.misses = nil
    end
    if cache.moduleGeneration ~= self.vm.moduleGeneration then
        cache.moduleGeneration = self.vm.moduleGeneration
        cache.byFolder = nil
        cache.byFile = nil
        cache.modules = nil
        for uri in pairs(cache.metaNames) do
            cache.data[uri] = nil
        end
        cache.metaNames = {}
        cache.metaModules = {}
        for uri, nodes in pairs(self.vm:getDeclarations('meta:module') or {}) do
            if self:findRoot(uri)?.uriSet[uri] then
                local payload = self.vm.files[uri].data[nodes[1]]
                local name = payload:match('^%s*([^%s#]+)')
                if name then
                    cache.metaNames[uri] = name
                    cache.data[uri] = nil
                    if name ~= '_' then
                        local module = cache.metaModules[name] or { uris = {}, searchers = {} }
                        module.uris[#module.uris+1] = uri
                        module.searchers[#module.searchers+1] = '[[meta]]'
                        cache.metaModules[name] = module
                    end
                end
            end
        end
        for _, module in pairs(cache.metaModules) do
            table.sort(module.uris)
        end
    end
    return cache
end

--- 缓存与调用位置无关的候选，文件集变化时由 invalidateVisiblePaths 清除。
---@param modname string
---@param suri? Uri 当前文件 uri，用于排除自身并按距离排序
---@return Uri[] uris
---@return string[] hitSearchers 每个 uri 命中的搜索器模板，与 uris 一一对应
function Scope:searchFiles(modname, suri)
    if type(modname) ~= 'string' then
        return {}, {}
    end
    local configUri = suri or self.uri or ''
    local searchers = self.config:get(configUri, 'Lua.runtime.path')
    local strict    = self.config:get(configUri, 'Lua.runtime.pathStrict')
    local separator = self.config:get(configUri, 'Lua.completion.requireSeparator')
    local cache = pathCache(self, searchers, strict, separator)
    local modules = cache.modules
    if not modules then
        modules = {}
        cache.modules = modules
    end
    if cache.missGeneration ~= self.vm.generation then
        cache.missGeneration = self.vm.generation
        cache.misses = nil
    end
    if cache.misses?[modname] then
        return {}, {}
    end
    local candidates = cache.metaModules[modname] or modules[modname]
    if not candidates then
        local path = modname:gsub('%' .. separator, '/')
        candidates = collectCandidates(self, path, searchers, strict, cache.metaNames)
        if #candidates.uris == 0 then
            cache.misses = cache.misses or {}
            cache.misses[modname] = true
            return {}, {}
        end
        modules[modname] = candidates
    end
    ---@type Uri[], string[]
    local results, hitSearchers = {}, {}
    for i, uri in ipairs(candidates.uris) do
        if uri ~= suri then
            results[#results+1] = uri
            hitSearchers[#results] = candidates.searchers[i]
        end
    end
    if #results > 1 then
        local priority = {}
        for index, searcher in ipairs(searchers) do
            priority[searcher] = priority[searcher] or index
        end
        local order = {}
        for i = 1, #results do
            order[i] = i
        end
        table.sort(order, function (a, b)
            return comesFirst(suri, results[a], results[b], priority[hitSearchers[a]], priority[hitSearchers[b]])
        end)
        local sortedResults  = {}
        local sortedSearchers = {}
        for i, idx in ipairs(order) do
            sortedResults[i]  = results[idx]
            sortedSearchers[i] = hitSearchers[idx]
        end
        return sortedResults, sortedSearchers
    end

    return results, hitSearchers
end

--- 从文件路径 + 搜索器反向推导可能的 require 名称
---@param path string 文件路径（已解码，相对 workspace root）
---@param searcher string 搜索器模板（如 `?.lua`、`?/init.lua`）
---@param configUri? Uri 读取配置的 uri
---@param stemSearcher? string 预计算的 stemSearcher（调用方批量预计算可省重复 gsub）
---@return string? name
function Scope:getRequireNameByPath(path, searcher, configUri, stemSearcher)
    local separator = self.config:get(configUri or self.uri or '', 'Lua.completion.requireSeparator')
    local stemPath = path
        : gsub('%.[^%.]+$', '')          -- 去掉扩展名
        : gsub('[/\\%.]+', separator)  -- 路径/点 转分隔符
    stemSearcher = stemSearcher or (searcher
        : gsub('%.[^%.]+$', '')          -- 去掉扩展名
        : gsub('[/\\]+', separator))   -- 路径 转分隔符
    local start = stemSearcher:match '()%?' or 1
    if stemPath:sub(1, start - 1) ~= stemSearcher:sub(1, start - 1) then
        return nil
    end
    for pos = #stemPath, start, -1 do
        local word = stemPath:sub(start, pos)
        local newSearcher = stemSearcher:gsub('%?', (word:gsub('%%', '%%%%')))
        if newSearcher == stemPath then
            return word
        end
    end
    return nil
end

---@param scope Scope
---@param uri Uri
---@return string
local function modulePath(scope, uri)
    local relative = scope:getRelativePath(uri)
    local path = relative and ls.uri.decodeComponent(relative) or ls.uri.decode(uri)
    return (path:gsub('\\', '/'))
end

--- 纯计算：从文件 uri 反向推导它可能被 require 的名称及命中搜索器。
--- pathStrict=false 时在相对 root 路径上多级尝试，返回所有可能的 require 名。
---@param uri Uri 文件 uri
---@param configUri Uri 读取配置的 uri
---@param searchers string[]
---@param strict boolean
---@param separator string
---@param stemSearchers? string[] 预计算的 stemSearcher，缺省时内部计算
---@return {name: string, searcher: string}[] results
function Scope:computeVisiblePath(uri, configUri, searchers, strict, separator, stemSearchers)
    local metaName = self.visiblePathCache.metaNames[uri]
    if metaName then
        if metaName == '_' then
            return {}
        end
        return { { name = metaName, searcher = '[[meta]]' } }
    end
    local path = modulePath(self, uri)

    if not stemSearchers then
        stemSearchers = {}
        for i, searcher in ipairs(searchers) do
            stemSearchers[i] = searcher
                : gsub('%.[^%.]+$', '')
                : gsub('[/\\]+', separator)
        end
    end

    local results = {}
    local seen    = {}

    for i, searcher in ipairs(searchers) do
        local pos = 1
        repeat
            local cutedPath = path:sub(pos)
            local head      = path:sub(1, pos - 1)
            pos = path:match('[/\\]+()', pos)
            local name = self:getRequireNameByPath(cutedPath, searcher, configUri, stemSearchers[i])
            if name then
                local mySearcher = searcher
                if head ~= '' then
                    mySearcher = head .. searcher
                end
                if not seen[name] then
                    seen[name] = true
                    results[#results+1] = {
                        name     = name,
                        searcher = mySearcher,
                    }
                end
            end
        until not pos or strict
    end

    return results
end

--- 从文件 uri 反向推导它可能被 require 的名称及命中搜索器。
--- 结果按 uri 缓存；配置指纹变化或 flushCache（文件集变更）时自动重建
---@param uri Uri 文件 uri
---@param suri? Uri 当前文件 uri，用于读取配置
---@return {name: string, searcher: string}[] results
function Scope:getVisiblePath(uri, suri)
    local configUri = suri or self.uri or ''

    local searchers = self.config:get(configUri, 'Lua.runtime.path')
    local strict    = self.config:get(configUri, 'Lua.runtime.pathStrict')
    local separator = self.config:get(configUri, 'Lua.completion.requireSeparator')

    local cache = pathCache(self, searchers, strict, separator)
    local data = cache.data
    local cached = data[uri]
    if cached then
        return cached
    end

    local stemSearchers = {}
    for i, searcher in ipairs(searchers) do
        stemSearchers[i] = searcher
            : gsub('%.[^%.]+$', '')
            : gsub('[/\\]+', separator)
    end

    local results = self:computeVisiblePath(uri, configUri, searchers, strict, separator, stemSearchers)
    data[uri] = results
    return results
end

--- 清除可见模块路径的缓存，使下次查询重新构建。
function Scope:invalidateVisiblePaths()
    self.visiblePathCache = nil
end

--- 根据已输入的部分 require 名，找出所有匹配的文件路径及命中搜索器。
--- 遍历所有文件，反向推导其可能的 require 名称，再做前缀匹配（大小写不敏感）。
--- 配置读取与指纹计算仅做一次，逐文件直接查 getVisiblePath 缓存。
---@param partial string 已输入的 require 名（部分）
---@param suri? Uri 当前文件 uri，用于排除自身并读取配置
---@return {name: string, uri: Uri, searcher: string}[] results
function Scope:searchFilesByPartial(partial, suri)
    if type(partial) ~= 'string' then
        return {}
    end

    local configUri = suri or self.uri or ''
    local searchers = self.config:get(configUri, 'Lua.runtime.path')
    local strict    = self.config:get(configUri, 'Lua.runtime.pathStrict')
    local separator = self.config:get(configUri, 'Lua.completion.requireSeparator')
    local cache = pathCache(self, searchers, strict, separator)
    local data = cache.data

    local stemSearchers = {}
    for i, searcher in ipairs(searchers) do
        stemSearchers[i] = searcher
            : gsub('%.[^%.]+$', '')
            : gsub('[/\\]+', separator)
    end

    ---@param uri Uri
    ---@param escaped string
    ---@param fallback string
    ---@return integer, string
    local function matchTemplate(uri, escaped, fallback)
        if cache.metaNames[uri] then return 0, fallback end
        local path = modulePath(self, uri)
        for i, template in ipairs(searchers) do
            local file = expandSearcher(template, escaped)
            if path == file then
                return i, template
            end
            if not strict and ls.util.stringEndWith(path, '/' .. file) then
                return i, path:sub(1, -#file - 1) .. template
            end
        end
        return #searchers + 1, fallback
    end

    local lowerPartial = partial:lower()
    local results = {}
    ---@type table<string, {name: string, uri: Uri, searcher: string}>
    local seen    = {}

    for _, root in ipairs(self.roots) do
        for uri in pairs(root.uriSet) do
            if uri ~= suri then
                local infos = data[uri]
                if not infos then
                    infos = self:computeVisiblePath(uri, configUri, searchers, strict, separator, stemSearchers)
                    data[uri] = infos
                end
                for _, info in ipairs(infos) do
                    if info.name:lower():sub(1, #lowerPartial) == lowerPartial then
                        local named = cache.metaModules[info.name]
                        if not named or cache.metaNames[uri] then
                            local best = seen[info.name]
                            if not best then
                                best = { name = info.name, uri = uri, searcher = info.searcher }
                                seen[info.name] = best
                                results[#results+1] = best
                            else
                                local escaped = info.name:gsub('%' .. separator, '/'):gsub('%%', '%%%%')
                                local left, current = matchTemplate(uri, escaped, info.searcher)
                                local right, previous = matchTemplate(best.uri, escaped, best.searcher)
                                if comesFirst(suri, uri, best.uri, left, right) then
                                    best.uri = uri
                                    best.searcher = current
                                else
                                    best.searcher = previous
                                end
                            end
                        end
                    end
                end
            end
        end
    end

    table.sort(results, function (a, b)
        return a.name < b.name
    end)

    return results
end
