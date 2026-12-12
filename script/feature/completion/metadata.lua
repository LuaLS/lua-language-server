local guide = require 'parser.guide'
local completionView = require 'scope.completion-view'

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
---@param text string
---@param node integer
---@return string?
local function getRawCommentBlock(ast, text, node)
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
        local gap = text:sub(lastFinish + 1, nodeStart)
        if not isAdjacentCommentGap(gap) and not isCommentBeforeFunction(gap) then
            return nil
        end
    end
    local firstIndex = lastIndex
    while firstIndex > 1 do
        local currentStart = guide.getRange(ast, comments[firstIndex])
        local _, previousFinish = guide.getRange(ast, comments[firstIndex - 1])
        if not isAdjacentCommentGap(text:sub(previousFinish + 1, currentStart)) then
            break
        end
        firstIndex = firstIndex - 1
    end
    local lines = {}
    for index = firstIndex, lastIndex do
        local start, finish = guide.getRange(ast, comments[index])
        local comment = text:sub(start + 1, finish)
        if not comment:match('^%-%-%-+%s*@diagnostic%f[%W]') then
            lines[#lines+1] = comment
        end
    end
    return #lines > 0 and table.concat(lines, '\n') or nil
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
        local ast = scope.vm.files[uri]
        local document = ls.scope.findDocument(uri)
        local stable = document and completionView.current(document)
        local text = document and document.ast == ast and document.text or stable and stable.text
        if ast and text then
            for _, node in ipairs(nodes) do
                local comment = getRawCommentBlock(ast, text, node)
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
local function getFieldCompletionMetadata(fields)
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
    return { values = values, sources = sources }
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
