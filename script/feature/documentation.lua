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

---@alias Feature.CommentRuns table<LuaParser.Ast, table<integer, integer>> # 注释序号到最近正文的映射，0 表示当前块只有注解

---@param ast LuaParser.Ast
---@param text string
---@param index integer
---@return boolean
local function adjacent(ast, text, index)
    if index <= 1 then return false end
    local start = guide.getRange(ast, ast.comments[index])
    local _, finish = guide.getRange(ast, ast.comments[index - 1])
    return isAdjacentCommentGap(text:sub(finish + 1, start))
end

---@param line string
---@return string?
local function seeText(line)
    return line:match('^%-%-%-%s*@see%s+(%S.-)%s*$')
end

---@param ast LuaParser.Ast
---@param text string
---@param last integer
---@param runs Feature.CommentRuns
---@return integer
local function descriptionEnd(ast, text, last, runs)
    local cache = runs[ast] or {}
    runs[ast] = cache
    local index = last
    while not cache[index] do
        local start, finish = guide.getRange(ast, ast.comments[index])
        local line = text:sub(start + 1, finish)
        if not line:find('^%-%-%-?%s*[@|]') or line:find('[\r\n]') or seeText(line) then
            cache[index] = index
            break
        end
        if not adjacent(ast, text, index) then
            cache[index] = 0
            break
        end
        index = index - 1
    end
    local body = cache[index]
    for i = index + 1, last do
        cache[i] = body
    end
    return body
end

---@param ast LuaParser.Ast
---@param nodeStart integer
---@return integer
local function previousComment(ast, nodeStart)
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
    return low - 1
end

--- 只取续行候选自身的说明，首行的行尾说明属于整个参数或返回值。
---@param scope Scope
---@param uri Uri
---@param node integer
---@return string?
function M.candidateNote(scope, uri, node)
    local ast = scope.vm.files[uri]
    local document = scope.documents[uri]
    if not ast or not document or document.ast ~= ast then return nil end
    local position = guide.getRange(ast, node)
    local comment = ast.comments[previousComment(ast, position)]
    if not comment then return nil end
    local start = guide.getRange(ast, comment)
    if document.text:find('^%-%-%-[ \t]*|', start + 1) then return ast.data[node] end
end

---@param text string
---@param start integer
---@return boolean
local function startsLine(text, start)
    while start > 0 and (text:byte(start) == 32 or text:byte(start) == 9) do
        start = start - 1
    end
    return start == 0 or text:byte(start) == 10 or text:byte(start) == 13
end

---@param ast LuaParser.Ast
---@param text string
---@param node integer
---@param runs? Feature.CommentRuns
---@return integer?
---@return integer?
local function commentRange(ast, text, node, runs)
    local nodeStart = guide.getRange(ast, node)
    local comments = ast.comments
    local lastIndex = previousComment(ast, nodeStart)
    if lastIndex == 0 then
        return nil
    end
    local _, lastFinish = guide.getRange(ast, comments[lastIndex])
    local indexed
    if lastFinish <= nodeStart then
        local gap = text:sub(lastFinish + 1, nodeStart)
        indexed = gap:find('^[ \t]*\r?\n[ \t]*%[[ \t]*$')
              and type(require 'vm.field-key'.literalOf(ast, node)) == 'number'
        if not indexed and not isAdjacentCommentGap(gap) and not isCommentBeforeFunction(gap) then
            return nil
        end
    end
    if runs then
        lastIndex = descriptionEnd(ast, text, lastIndex, runs)
    end
    local firstIndex = lastIndex
    while adjacent(ast, text, firstIndex) do
        firstIndex = firstIndex - 1
    end
    if indexed and firstIndex > 0 then
        local start = guide.getRange(ast, comments[firstIndex])
        if not startsLine(text, start) then
            firstIndex = firstIndex + 1
            if firstIndex > lastIndex then return nil end
        end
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
            if startsLine(text, start) then
                return true
            end
        end
    end
    return false
end

---@param ast LuaParser.Ast
---@param text string
---@param node integer
---@param runs? Feature.CommentRuns
---@return string?
local function getRawCommentBlock(ast, text, node, runs)
    local firstIndex, lastIndex = commentRange(ast, text, node, runs)
    if not firstIndex or not lastIndex then return nil end
    if lastIndex == 0 then return '' end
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

---@param scope Scope
---@param uri Uri
---@param node integer
---@param runs? Feature.CommentRuns
---@return string? raw
---@return string? text
local function readComments(scope, uri, node, runs)
    local ast = scope.vm.files[uri]
    local document = scope.documents[uri] or ls.scope.findDocument(uri)
    if not ast or not document or not ast.kind[node] then return nil end
    if document.ast == ast then
        return getRawCommentBlock(ast, document.text, node, runs), document.text
    end
    local stable = completionView.current(document)
    if stable then
        return getRawCommentBlock(ast, stable.text, node, runs), stable.text
    end
    return nil
end

--- 按声明所属的语法快照取原始注释，连续补全期间使用同一版本的文本。
---@param scope Scope
---@param uri Uri
---@param node integer
---@return string?
function M.raw(scope, uri, node)
    local raw = readComments(scope, uri, node)
    return raw
end

---@param ast LuaParser.Ast
---@param node integer
---@param value? integer
---@param tail? integer
---@return string?
local function parameterNote(ast, node, value, tail)
    if ast.kind[tail] == 'cat-tail' and ast.kind[value] ~= 'cat-described' then
        return ast.data[tail]
    end
    if not value then return nil end
    local _, headerEnd = guide.getRange(ast, ast.annotationComments[node] or node)
    local start, finish = guide.getRange(ast, value)
    if start >= headerEnd then return nil end
    if ast.kind[value] == 'cat-described' then return ast.data[value] end
    local edge = math.min(finish, headerEnd)
    local child = ast.first[value]
    while child do
        local left, right = guide.getRange(ast, child)
        if left >= edge then return nil end
        if right < edge then
            child = ast.next[child]
        elseif right == edge and ast.kind[child] == 'cat-described' then
            return ast.data[child]
        else
            child = ast.first[child]
        end
    end
    return nil
end

--- 按字段名节点收集声明中的行尾说明。
---@param ast LuaParser.Ast
---@return table<integer, string>
function M.fieldNotes(ast)
    local notes = {}
    for node, kind in ipairs(ast.kind) do
        if kind == 'cat-field' then
            local entry = ast.first[node]
            if ast.kind[entry] == 'cat-visibility' then entry = ast.next[entry] end
            local name = ast.first[entry]
            if ast.kind[name] == 'cat-entry-name' then
                notes[name] = parameterNote(ast, node, ast.next[name], ast.next[entry])
            end
        end
    end
    return notes
end

---@param ast LuaParser.Ast
---@param text string
---@param node integer
---@param first? string
---@return string?
local function parameterLines(ast, text, node, first)
    local _, finish = guide.getRange(ast, node)
    local index = previousComment(ast, finish) + 1
    local lines
    while ast.comments[index] and adjacent(ast, text, index) do
        local start, last = guide.getRange(ast, ast.comments[index])
        local line = text:sub(start + 1, last):match('^%-%-%- ?(.*)$')
        if not line or line:find('^%s*[@|]') then break end
        if not lines then lines = { first } end
        if #lines > 0 or line:find('%S') then lines[#lines+1] = line end
        index = index + 1
    end
    if not lines then return first end
    while #lines > 0 and not lines[#lines]:find('%S') do lines[#lines] = nil end
    return #lines > 0 and table.concat(lines, '\n') or nil
end

--- 按字段名节点读取所属字段的行尾和续行说明。
---@async
---@param scope Scope
---@param uri Uri
---@param name integer
---@return string?
function M.fieldDescription(scope, uri, name)
    local ast = scope.vm.files[uri]
    local doc = scope.documents[uri]
    if not ast or not doc or doc.ast ~= ast then return nil end
    local comment = ast.comments[previousComment(ast, guide.getRange(ast, name))]
    if not comment then return nil end
    for node = comment + 1, name - 1 do
        if ast.kind[node] == 'cat-field' and ast.annotationComments[node] == comment then
            local entry = ast.first[node]
            if ast.kind[entry] == 'cat-visibility' then entry = ast.next[entry] end
            if ast.first[entry] ~= name then return nil end
            local first = parameterNote(ast, node, ast.next[name], ast.next[entry])
            local text = parameterLines(ast, doc.text, node, first)
            if text then return require 'feature.symbol-link'.render(scope, uri, name, text) end
            return nil
        end
    end
end

---@param ast LuaParser.Ast
---@param text string
---@param node integer
---@return table<string, string>
local function parameters(ast, text, node)
    local result = {}
    local group = ast.annotationGroups[node]
    while group and node and ast.annotationGroups[node] == group do
        if ast.kind[node] == 'cat-param' then
            local entry = ast.first[node]
            local name = ast.first[entry]
            local value = ast.next[name]
            local tail = ast.next[entry]
            if ast.kind[name] == 'cat-entry-name' then
                local first = parameterNote(ast, node, value, tail)
                result[ast.data[name]] = parameterLines(ast, text, node, first)
            end
        end
        node = ast.next[node]
    end
    return result
end

---@param body string
---@return string
local function paragraph(body)
    if not body:find('\n', 1, true) or body:find('\n\n', 1, true) then return body end
    for line in body:gmatch('[^\n]+') do
        if line:find('^%s*[#>`~%-%*+|<]') or line:find('^%s*%d+[.)]%s')
        or line:find('  $') or line:find('\\$') or line:find('|', 1, true) then
            return body
        end
    end
    return (body:gsub('\n[ \t]*', ' '))
end

--- 按返回槽读取本行说明和续文，同一行的尾注只属于最后一项。
---@async
---@param scope Scope
---@param uri Uri
---@param annotation integer
---@param entry integer
---@param value? integer
---@return string?
function M.returnHover(scope, uri, annotation, entry, value)
    local ast = scope.vm.files[uri]
    local document = scope.documents[uri] or ls.scope.findDocument(uri)
    if not ast or not document or document.ast ~= ast then return nil end
    local tail = ast.next[entry]
    if ast.kind[tail] == 'cat-return-entry' then return nil end
    local first = parameterNote(ast, annotation, value, tail)
    local body = parameterLines(ast, document.text, annotation, first)
    if not body then return nil end
    return require 'feature.symbol-link'.render(scope, uri, annotation, paragraph(body))
end

--- 在悬浮中按声明位置渲染形参说明，普通折行合并为一段。
---@async
---@param scope Scope
---@param uri Uri
---@param node integer
---@param name string
---@param comments? table<string, string>
---@return string?
function M.parameterHover(scope, uri, node, name, comments)
    if not comments then
        local ast = scope.vm.files[uri]
        if not ast then return nil end
        local _, text = readComments(scope, uri, node)
        if not text then return nil end
        comments = parameters(ast, text, node)
    end
    local body = comments[name]
    if not body then return nil end
    return require 'feature.symbol-link'.render(scope, uri, node, paragraph(body))
end

--- 按来源位置渲染正文中的符号链接，依次附上交叉引用。
---@param scope Scope
---@param uri Uri
---@param node integer
---@param raw string
---@return string?
---@async
function M.description(scope, uri, node, raw)
    local links = require 'feature.symbol-link'
    local lines = {}
    local references
    for line in raw:gmatch('[^\r\n]+') do
        local body = line:match('^%-%-%-? ?(.*)$')
        if body and not body:find('^%s*[@|]') then
            lines[#lines+1] = body
        else
            local reference = seeText(line)
            if reference then
                references = references or {}
                references[#references+1] = '- @see ' .. links.reference(scope, uri, node, reference)
            end
        end
    end
    local text = table.concat(lines, '\n'):match('^%s*(.-)%s*$')
    if references then
        text = (text ~= '' and text .. '\n\n' or '') .. table.concat(references, '\n')
    end
    if text == '' then return nil end
    return links.render(scope, uri, node, text)
end

--- 只读取别名声明首行的说明，续行候选保留各自的说明。
---@async
---@param scope Scope
---@param uri Uri
---@param node integer
---@return string?
function M.aliasNote(scope, uri, node)
    local ast = scope.vm.files[uri]
    if not ast or scope.documents[uri]?.ast ~= ast or ast.kind[node] ~= 'cat-alias' then return nil end
    local _, body = require 'vm.generic'.genericAliasBody(ast, node)
    if not body then return nil end
    local text = parameterNote(ast, node, body, ast.next[body])
    if not text or text == '' then return nil end
    return require 'feature.symbol-link'.render(scope, uri, node, text)
end

--- 读取紧邻类型声明的说明，排除别名的元编程正文和前一个类型的注解。
---@param scope Scope
---@param uri Uri
---@param node integer
---@return string?
---@async
function M.typeDescription(scope, uri, node)
    local ast = scope.vm.files[uri]
    local doc = scope.documents[uri]
    if not ast or not doc or doc.ast ~= ast then return nil end
    local first, last = commentRange(ast, doc.text, node)
    if not first or not last or ast.comments[last] ~= ast.annotationComments[node] then return nil end
    local start, finish
    for index = last - 1, first, -1 do
        local from, to = guide.getRange(ast, ast.comments[index])
        local line = doc.text:sub(from + 1, to)
        if not line:find('^%-%-%-') then break end
        if line:find('^%-%-%-%s*@') and not line:find('^%-%-%-%s*@see%f[%W]') then break end
        if line:find('^%-%-%-#') then
            local key = line:match("^%-%-%-#DES[ (]*'([^']+)'")
            if key then return ls.locale.get(key) end
            break
        end
        start, finish = from, finish or to
    end
    if not start then return nil end
    return M.description(scope, uri, node, doc.text:sub(start + 1, finish))
end

--- 按声明位置渲染补全说明，同一批候选可复用连续注解的范围。
---@param scope Scope
---@param uri Uri
---@param node integer
---@param runs? Feature.CommentRuns
---@return string?
---@async
function M.markdown(scope, uri, node, runs)
    local raw = readComments(scope, uri, node, runs)
    if not raw or raw == '' then return nil end
    return M.description(scope, uri, node, raw)
end

---@param ast LuaParser.Ast
---@param text string
---@param node integer
---@param parts string[]
---@param bindings? table<string, string>
local function appendTypeText(ast, text, node, parts, bindings)
    local first = ast.first[node]
    local kind = ast.kind[node]
    if bindings and kind == 'cat-name' then
        local replacement = bindings[ast.data[node]]
        if replacement then
            parts[#parts+1] = replacement
            return
        end
    elseif bindings and kind == 'cat-function' and ast.kind[first] == 'cat-generics' then
        bindings = ls.util.tableMerge({}, bindings)
        local entry = ast.first[first]
        while entry do
            bindings[ast.data[ast.first[entry]]] = nil
            entry = ast.next[entry]
        end
    end
    if first and kind == 'cat-described' then
        appendTypeText(ast, text, first, parts, bindings)
        return
    end
    local right = first and ast.next[first]
    if first and right and kind == 'cat-union' then
        appendTypeText(ast, text, first, parts, bindings)
        parts[#parts+1] = ' | '
        appendTypeText(ast, text, right, parts, bindings)
        return
    end
    local cursor, finish = guide.getRange(ast, node)
    local child = first
    while child do
        local start, last = guide.getRange(ast, child)
        local base = child == first and (kind == 'cat-generic' or kind == 'cat-call')
        if not base and start >= cursor and last <= finish then
            if start > cursor then parts[#parts+1] = text:sub(cursor + 1, start) end
            appendTypeText(ast, text, child, parts, bindings)
            cursor = last
        end
        child = ast.next[child]
    end
    if finish > cursor then parts[#parts+1] = text:sub(cursor + 1, finish) end
end

---@param ast LuaParser.Ast
---@param text string
---@param node integer
---@param bindings? table<string, string>
---@return string
local function signatureTypeText(ast, text, node, bindings)
    local parts = {}
    appendTypeText(ast, text, node, parts, bindings)
    local result = table.concat(parts)
    return (result:gsub('[ \t]*[\r\n]+[ \t]*%-%-%-[ \t]*', ' '))
end

--- 从签名所属的当前快照读取尚未实例化的泛型表达式与约束。
---@param scope Scope
---@param signature VM.Signature
---@return (fun(node: integer): string?)?
function M.signatureTypeView(scope, signature)
    local uri = signature.uri
    if not uri or not next(signature.generics) then return nil end
    local document = scope:getDocument(uri)
    local ast = document?.ast
    if not document or not ast or ast ~= scope.vm.files[uri] then return nil end
    local genericPacks = {}
    for _, entry in ipairs(signature.parameters) do
        if entry.genericPack then genericPacks[entry.type] = true end
    end
    return function (node)
        while ast.kind[node] == 'cat-described' do node = ast.first[node] end
        if not ast.kind[node] then return nil end
        if ast.kind[node] == 'cat-intersection' then
            local regular, packs = {}, {}
            local member = ast.first[node]
            while member do
                local text = signatureTypeText(ast, document.text, member, signature.displayBindings)
                if ast.kind[member] == 'cat-name' and genericPacks[ast.data[member]] then
                    packs[#packs+1] = text
                else
                    regular[#regular+1] = text
                end
                member = ast.next[member]
            end
            if #regular > 0 and #packs > 0 then
                for _, pack in ipairs(packs) do
                    regular[#regular+1] = pack
                end
                return table.concat(regular, ' & ')
            end
        end
        return signatureTypeText(ast, document.text, node, signature.displayBindings)
    end
end

--- 提取签名所属声明的正文和参数说明，保留正文里的 Markdown 与手册链接。
---@param scope Scope
---@param signature VM.Signature
---@param withParameters? boolean
---@param runs? Feature.CommentRuns
---@return string?
---@return table<string, string>?
---@async
function M.signature(scope, signature, withParameters, runs)
    local uri, node = signature.uri, signature.node
    if not uri or not node then return nil end
    local ast = scope.vm.files[uri]
    if not ast then return nil end
    local annotation = scope.vm:getBindings(uri)?.signatures[node]
    local raw, text = readComments(scope, uri, annotation or node, runs)
    if not raw or not text then return nil end
    local params = withParameters and annotation and parameters(ast, text, annotation) or nil
    if raw == '' then return nil, params end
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

--- 显示区分重载的字面量，其他类型由签名预览处理。
---@async
---@param value? VM.Value
---@return string?
function M.overloadLiteral(value)
    if value ~= nil and type(value) ~= 'table' then
        return ls.vm.viewValue(value, true)
    end
    return nil
end

return M
