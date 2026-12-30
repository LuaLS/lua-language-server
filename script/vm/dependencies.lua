local diagnosticEdit = require 'vm.diagnostic-edit'
local VM = Class 'VM'

local function removeEdges(edges, reverse, uri)
    for name in pairs(edges[uri] or {}) do
        local files = reverse[name]
        files[uri] = nil
        if not next(files) then reverse[name] = nil end
    end
    edges[uri] = nil
end

local function record(edges, reverse, uri, name)
    local names = edges[uri]
    if not names then
        names = {}
        edges[uri] = names
    end
    if names[name] then return end
    names[name] = true
    local files = reverse[name] or {}
    files[uri] = true
    reverse[name] = files
end

--- 记录动态名称查询的文件来源，静态类型引用已由声明索引覆盖。
---@param uri? Uri
---@param name string
function VM:observeTypeName(uri, name)
    if not uri or not self.files[uri] or self.fileDeclarations[uri]?['type-use:' .. name] then return end
    record(self.typeQueries, self.typeReaders, uri, name)
end

--- 合并同一语义版本的动态名称查询，诊断线程已排除静态引用。
---@param uri Uri
---@param names table<string, true>
function VM:mergeTypeQueries(uri, names)
    if not self.files[uri] then return end
    for name in pairs(names) do
        record(self.typeQueries, self.typeReaders, uri, name)
    end
end

--- 记录模块解析产生的文件依赖。
---@param uri Uri
---@param target Uri
function VM:observeFile(uri, target)
    if uri ~= target and self.files[uri] then
        record(self.fileQueries, self.fileReaders, uri, target)
    end
end

--- 返回上一次可能影响该文件诊断的发布代次。
---@param uri Uri
---@return integer
function VM:diagnosticRevision(uri)
    return self.diagnosticVersions[uri] or self.diagnosticBase
end

--- 在替换索引前沿旧依赖和增删声明名传播失效。
---@param reset boolean
function VM:invalidateDiagnostics(reset)
    local version = self.generation + 1
    local queue, touched = {}, {}
    local function visit(uri)
        if touched[uri] then return end
        touched[uri] = true
        queue[#queue+1] = uri
    end
    local function readers(files)
        if files then
            for source in pairs(files) do visit(source) end
        end
    end
    local function inspect(uri, ast, declarations)
        for key, nodes in pairs(declarations or {}) do
            local kind, name = key:match('^([%w%-]+):(.+)$')
            if kind == 'class' or kind == 'alias' or kind == 'factory-call' then
                readers(self.declarations['type-use:' .. name])
                readers(self.typeReaders[name])
                readers(self.declarations['class:' .. name])
                readers(self.declarations['alias:' .. name])
            elseif kind == 'global' or kind == 'write-key' and self.declarations['writes:declaration'] then
                readers(self.declarations['name-use:' .. name])
                readers(self.declarations['global:' .. name])
                readers(self.declarations['write-key:' .. name])
            elseif kind == 'field-write' then
                if not ast or not diagnosticEdit.localFields(self, uri, ast, nodes) then
                    reset = true
                    return
                end
            elseif kind == 'writes' and name == 'declaration'
            or kind == 'nested-write' or kind == 'meta' or kind == 'restricted'
            or kind == 'factory' or kind == 'operator' then
                reset = true
            end
        end
    end
    for uri in pairs(self.meta?.files or {}) do
        if not self.trustedCustomSnapshots[self.files[uri]]
        and self.metaScope?:findRoot(uri)?.kind ~= 'builtin' then
            reset = true
            break
        end
    end
    for uri, change in pairs(self.pending) do
        if reset then break end
        local old = self.files[uri]
        if not old or not change.ast or old.metaBlocks or change.ast.metaBlocks
        or next(old.customSections) or next(change.ast.customSections) then
            reset = true
            break
        end
        local edit = change.request and self.parseRequests[uri] == change.request and self.parseStates[uri]?.edit
        if edit and diagnosticEdit.isolated(self, uri, old, change.ast, edit) then
            self.diagnosticVersions[uri] = version
            change.isolated = true
        else
            visit(uri)
            inspect(uri, change.ast, change.declarations)
        end
    end
    local i = 1
    while not reset and queue[i] do
        local uri = queue[i]
        readers(self.fileReaders[uri])
        inspect(uri, self.files[uri], self.fileDeclarations[uri])
        self.diagnosticVersions[uri] = version
        i = i + 1
    end
    for uri, change in pairs(self.pending) do
        -- 其他文件的报告仍依赖原先观察到的路径，下次上游变化时还须经过本文件。
        if reset or not change.isolated then
            removeEdges(self.typeQueries, self.typeReaders, uri)
            removeEdges(self.fileQueries, self.fileReaders, uri)
        end
        if not change.ast then
            self.diagnosticVersions[uri] = nil
            self.moduleConsumers[uri] = nil
        end
    end
    if reset then
        self.diagnosticBase = version
        self.diagnosticVersions = {}
    end
end
