local guide = require 'parser.guide'
local M = {}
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
    local prefix = gap:match('^[ \t]*\n[ \t]*(.-)$')
    if not prefix then return false end
    return prefix:match('^local%s+function%s+$') ~= nil
        or prefix:match('^function%s+[%w_%.:]*$') ~= nil
        or prefix:match('^local%s+[%w_]+%s*=%s*$') ~= nil
        or prefix:match('^[%w_%.]+%s*=%s*$') ~= nil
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

--- 按声明所属的语法快照取原始注释，连续补全期间使用同一版本的文本。
---@param scope Scope
---@param uri Uri
---@param node integer
---@return string?
function M.raw(scope, uri, node)
    local ast = scope.vm.files[uri]
    local document = ls.scope.findDocument(uri)
    if not ast or not document or not ast.kind[node] then return nil end
    if document.ast == ast then
        return getRawCommentBlock(ast, document.text, node)
    end
    local stable = completionView.current(document)
    if stable then
        return getRawCommentBlock(ast, stable.text, node)
    end
    return nil
end

---@param ast LuaParser.Ast
---@param node integer
---@return table<string, string>
local function parameters(ast, node)
    local result = {}
    local group = ast.annotationGroups[node]
    while group and node and ast.annotationGroups[node] == group do
        if ast.kind[node] == 'cat-param' then
            local entry = ast.first[node]
            local name = ast.first[entry]
            local value = ast.next[name]
            local tail = ast.next[entry]
            if ast.kind[name] == 'cat-entry-name' then
                if ast.kind[value] == 'cat-described' then
                    result[ast.data[name]] = ast.data[value]
                elseif ast.kind[tail] == 'cat-tail' then
                    result[ast.data[name]] = ast.data[tail]
                end
            end
        end
        node = ast.next[node]
    end
    return result
end

--- 提取签名所属声明的正文和参数说明，保留正文里的 Markdown 与手册链接。
---@param scope Scope
---@param signature VM.Signature
---@param withParameters? boolean
---@return string?
---@return table<string, string>?
function M.signature(scope, signature, withParameters)
    local uri, node = signature.uri, signature.node
    if not uri or not node then return nil end
    local ast = scope.vm.files[uri]
    if not ast then return nil end
    local annotation = scope.vm:getBindings(uri)?.signatures[node]
    local raw = M.raw(scope, uri, annotation or node)
    if not raw then return nil end
    local lines = {}
    for line in raw:gmatch('[^\r\n]+') do
        local body = line:match('^%-%-%-? ?(.*)$')
        if body and not body:find('^%s*[@|]') then
            lines[#lines+1] = body
        end
    end
    local text = table.concat(lines, '\n'):match('^%s*(.-)%s*$')
    local params = withParameters and annotation and parameters(ast, annotation) or nil
    text = require 'feature.symbol-link'.render(scope, uri, annotation or node, text)
    return text ~= '' and text or nil, params
end

return M
