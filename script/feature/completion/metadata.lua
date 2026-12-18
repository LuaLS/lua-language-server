local docs = require 'feature.documentation'

---@param sources VM.Declarations
---@param uri Uri
---@param node integer
local function addCompletionSource(sources, uri, node)
    local nodes = sources[uri]
    if not nodes then
        nodes = {}
        sources[uri] = nodes
    end
    nodes[#nodes+1] = node
end

---@class Feature.Completion.Metadata
---@field values VM.Value[]
---@field sources VM.Declarations
---@field detail? string
---@field documentation? string

---@param values VM.Value[]
---@return string?
local function formatDetail(values)
    local detailSet = {}
    for _, value in ipairs(values) do
        local union = #values > 1 and ls.vm.asUnion(value)
        if union then
            for _, member in union:each() do
                detailSet[ls.vm.viewValue(member)] = true
            end
        elseif ls.vm.isOverloadSet(value) then
            ---@cast value VM.OverloadSet
            for _, signature in ipairs(value.signatures) do
                detailSet[ls.vm.viewSignature(signature)] = true
            end
        elseif ls.vm.isSignature(value) then
            ---@cast value VM.Signature
            detailSet[ls.vm.viewSignature(value)] = true
        else
            detailSet[ls.vm.viewValue(value)] = true
        end
    end
    local details = {}
    for detail in pairs(detailSet) do
        details[#details+1] = detail
    end
    table.sort(details)

    return #details > 0 and table.concat(details, ' | ') or nil
end

---@param scope Scope
---@param sources VM.Declarations
---@return string?
local function formatDocumentation(scope, sources)
    local documentationSet = {}
    for uri, nodes in pairs(sources) do
        for _, node in ipairs(nodes) do
            local comment = docs.raw(scope, uri, node)
            if comment then
                documentationSet[comment] = true
            end
        end
    end
    local documentation = {}
    for comment in pairs(documentationSet) do
        documentation[#documentation+1] = comment
    end
    table.sort(documentation)
    return #documentation > 0 and table.concat(documentation, '\n\n') or nil
end

--- 同一名称的普通候选和片段共享来源。消费后释放值或位置，空结果也不重复求取。
---@param scope Scope
---@param info Feature.Completion.Metadata
---@param detail boolean
---@param documentation boolean
local function resolve(scope, info, detail, documentation)
    if detail and #info.values > 0 then
        info.detail = formatDetail(info.values)
        info.values = {}
    end
    if documentation and next(info.sources) then
        info.documentation = formatDocumentation(scope, info.sources)
        info.sources = {}
    end
end

--- 汇总字段候选的类型与文档。
---@param fields VM.RecordField[]?
---@return Feature.Completion.Metadata
---@return VM.Signature[]
local function getFieldCompletionMetadata(fields)
    local values, sources = {}, {}
    local signatures, seen = {}, {}
    ---@param signature VM.Signature
    local function addSignature(signature)
        if seen[signature] then return end
        seen[signature] = true
        signatures[#signatures+1] = signature
        if signature.uri and signature.node then
            addCompletionSource(sources, signature.uri, signature.node)
        end
    end
    for _, field in ipairs(fields or {}) do
        if field.value ~= nil then
            values[#values+1] = field.value
            if ls.vm.isSignature(field.value) then
                addSignature(field.value)
            elseif ls.vm.isOverloadSet(field.value) then
                for _, signature in ipairs(field.value.signatures) do
                    addSignature(signature)
                end
            end
        end
        for uri, nodes in pairs(field.sources or {}) do
            for _, node in ipairs(nodes) do
                addCompletionSource(sources, uri, node)
            end
        end
    end
    return { values = values, sources = sources }, signatures
end

--- 汇总全局候选的类型与文档。
---@param candidates { uri: Uri, node: integer, value?: VM.Value }[]
---@return Feature.Completion.Metadata
local function getGlobalCompletionMetadata(candidates)
    local values = {}
    local sources = {}
    for _, candidate in ipairs(candidates) do
        if candidate.value ~= nil then
            values[#values+1] = candidate.value
        end
        addCompletionSource(sources, candidate.uri, candidate.node)
    end
    return { values = values, sources = sources }
end

--- 汇总局部候选的类型与文档。
---@param uri Uri
---@param sourceStatement integer
---@param values VM.Value[]
---@return Feature.Completion.Metadata
local function getLocalCompletionMetadata(uri, sourceStatement, values)
    local sources = {}
    addCompletionSource(sources, uri, sourceStatement)
    local seen = {}
    ---@param value VM.Value
    local function collectTypeSources(value)
        if type(value) ~= 'table' or seen[value] then
            return
        end
        seen[value] = true
        local union = ls.vm.asUnion(value)
        if union then
            for _, member in union:each() do
                collectTypeSources(member)
            end
            return
        end
        local abstract = ls.vm.asType(value)
        if not abstract then
            return
        end
        for _, source in ipairs(abstract.classes or {}) do
            addCompletionSource(sources, source.uri, source.node)
        end
        for _, source in ipairs(abstract.aliases or {}) do
            addCompletionSource(sources, source.uri, source.node)
        end
        for sourceUri, nodes in pairs(abstract.typeSources or {}) do
            for _, node in ipairs(nodes) do
                addCompletionSource(sources, sourceUri, node)
            end
        end
    end
    for _, value in ipairs(values) do
        collectTypeSources(value)
    end
    return { values = values, sources = sources }
end

return {
    resolve = resolve,
    getFieldCompletionMetadata = getFieldCompletionMetadata,
    getGlobalCompletionMetadata = getGlobalCompletionMetadata,
    getLocalCompletionMetadata = getLocalCompletionMetadata,
}
