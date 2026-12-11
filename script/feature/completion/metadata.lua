local guide = require 'parser.guide'

---@param gap string
---@return boolean
local function isAdjacentCommentGap(gap)
    return gap:gsub('\r\n', '\n'):match('^[ \t]*\n[ \t]*$') ~= nil
end

---@param gap string
---@return boolean
local function isCommentBeforeFunction(gap)
    gap = gap:gsub('\r\n', '\n')
    return gap:match('^[ \t]*\n[ \t]*function[ \t]+$') ~= nil
end

---@param ast LuaParser.Ast
---@param document Document
---@param node integer
---@return string?
local function getRawCommentBlock(ast, document, node)
    local nodeStart = guide.getRange(ast, node)
    local comments = ast.comments
    local low, high = 1, #comments + 1
    while low < high do
        local middle = (low + high) // 2
        local commentStart = guide.getRange(ast, comments[middle])
        if commentStart <= nodeStart then
            low = middle + 1
        else
            high = middle
        end
    end
    local lastIndex = low - 1
    if lastIndex == 0 then
        return nil
    end
    local _, lastFinish = guide.getRange(ast, comments[lastIndex])
    if lastFinish <= nodeStart then
        local gap = document.text:sub(lastFinish + 1, nodeStart)
        if not isAdjacentCommentGap(gap) and not isCommentBeforeFunction(gap) then
            return nil
        end
    end
    local firstIndex = lastIndex
    while firstIndex > 1 do
        local currentStart = guide.getRange(ast, comments[firstIndex])
        local _, previousFinish = guide.getRange(ast, comments[firstIndex - 1])
        if not isAdjacentCommentGap(document.text:sub(previousFinish + 1, currentStart)) then
            break
        end
        firstIndex = firstIndex - 1
    end
    local commentStart = guide.getRange(ast, comments[firstIndex])
    local _, commentFinish = guide.getRange(ast, comments[lastIndex])
    return document.text:sub(commentStart + 1, commentFinish)
end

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

---@param scope Scope
---@param values VM.Value[]
---@param sources VM.Declarations
---@return string? detail
---@return string? documentation
local function getCompletionMetadata(scope, values, sources)
    local detailSet = {}
    for _, value in ipairs(values) do
        if ls.vm.isOverloadSet(value) then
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

    local documentationSet = {}
    for uri, nodes in pairs(sources) do
        local ast = scope.vm.files[uri]
        local document = ls.scope.findDocument(uri)
        if ast and document then
            for _, node in ipairs(nodes) do
                local comment = getRawCommentBlock(ast, document, node)
                if comment then
                    documentationSet[comment] = true
                end
            end
        end
    end
    local documentation = {}
    for comment in pairs(documentationSet) do
        documentation[#documentation+1] = comment
    end
    table.sort(documentation)
    return #details > 0 and table.concat(details, ' | ') or nil,
        #documentation > 0 and table.concat(documentation, '\n\n') or nil
end

--- 汇总字段候选的类型与文档。
---@param scope Scope
---@param fields VM.RecordField[]?
---@return string? detail
---@return string? documentation
local function getFieldCompletionMetadata(scope, fields)
    local values = {}
    local sources = {}
    for _, field in ipairs(fields or {}) do
        if field.value ~= nil then
            values[#values+1] = field.value
        end
        for uri, nodes in pairs(field.sources or {}) do
            for _, node in ipairs(nodes) do
                addCompletionSource(sources, uri, node)
            end
        end
    end
    return getCompletionMetadata(scope, values, sources)
end

--- 汇总全局候选的类型与文档。
---@param scope Scope
---@param candidates { uri: Uri, node: integer, value?: VM.Value }[]
---@return string? detail
---@return string? documentation
local function getGlobalCompletionMetadata(scope, candidates)
    local values = {}
    local sources = {}
    for _, candidate in ipairs(candidates) do
        if candidate.value ~= nil then
            values[#values+1] = candidate.value
        end
        addCompletionSource(sources, candidate.uri, candidate.node)
    end
    return getCompletionMetadata(scope, values, sources)
end

--- 汇总局部候选的类型与文档。
---@param scope Scope
---@param uri Uri
---@param sourceStatement integer
---@param values VM.Value[]
---@return string? detail
---@return string? documentation
local function getLocalCompletionMetadata(scope, uri, sourceStatement, values)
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
    return getCompletionMetadata(scope, values, sources)
end

return {
    getFieldCompletionMetadata = getFieldCompletionMetadata,
    getGlobalCompletionMetadata = getGlobalCompletionMetadata,
    getLocalCompletionMetadata = getLocalCompletionMetadata,
}
