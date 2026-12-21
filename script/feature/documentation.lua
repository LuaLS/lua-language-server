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
---@return integer?
---@return integer?
local function commentRange(ast, text, node)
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
    return firstIndex, lastIndex
end

--- 判断声明前是否有独占一行的 LuaDoc 正文。
---@param ast LuaParser.Ast
---@param text string
---@param node integer
---@return boolean
function M.hasDescription(ast, text, node)
    local first, last = commentRange(ast, text, node)
    if not first or not last then return false end
    for index = first, last do
        local start, finish = guide.getRange(ast, ast.comments[index])
        if text:sub(start + 1, finish):find('^%-%-%-+%s*[^%s@|%-]') then
            while start > 0 and (text:byte(start) == 32 or text:byte(start) == 9) do
                start = start - 1
            end
            if start == 0 or text:byte(start) == 10 or text:byte(start) == 13 then
                return true
            end
        end
    end
    return false
end

---@param ast LuaParser.Ast
---@param text string
---@param node integer
---@return string?
local function getRawCommentBlock(ast, text, node)
    local firstIndex, lastIndex = commentRange(ast, text, node)
    if not firstIndex or not lastIndex then return nil end
    local comments = ast.comments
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
    local document = scope.documents[uri] or ls.scope.findDocument(uri)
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

--- 去掉注释前缀和注解行，按来源位置渲染正文中的符号链接。
---@param scope Scope
---@param uri Uri
---@param node integer
---@param raw string
---@return string?
function M.description(scope, uri, node, raw)
    local lines = {}
    for line in raw:gmatch('[^\r\n]+') do
        local body = line:match('^%-%-%-? ?(.*)$')
        if body and not body:find('^%s*[@|]') then
            lines[#lines+1] = body
        end
    end
    local text = table.concat(lines, '\n'):match('^%s*(.-)%s*$')
    if text == '' then return nil end
    return require 'feature.symbol-link'.render(scope, uri, node, text)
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
    local params = withParameters and annotation and parameters(ast, annotation) or nil
    return M.description(scope, uri, annotation or node, raw), params
end

---@param left { name: string }
---@param right { name: string }
---@return boolean
local function fieldLess(left, right)
    return ls.util.stringLess(left.name, right.name)
end

--- 按字段名称排序，不改变原有字段的顺序。
---@generic T
---@param fields T[]
---@return T[]
function M.orderedFields(fields)
    for i = 2, #fields do
        if fieldLess(fields[i], fields[i-1]) then
            local sorted = table.move(fields, 1, #fields, 1, {})
            table.sort(sorted, fieldLess)
            return sorted
        end
    end
    return fields
end

--- 渲染类结构展示行。
---@param name string
---@param views? { name: string, view: string }[]
---@return string
function M.classView(name, views)
    if not views or #views == 0 then
        return '(class) ' .. name
    end
    local lines = { '(class) ' .. name .. ' {' }
    for _, field in ipairs(M.orderedFields(views)) do
        lines[#lines+1] = '    {}: {},' % { ls.vm.viewFieldName(field.name, true), field.view }
    end
    lines[#lines+1] = '}'
    return table.concat(lines, '\n')
end

return M
