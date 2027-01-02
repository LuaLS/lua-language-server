local guide = require 'parser.guide'
local keywords = require 'feature.identifier'.keywords
local isIdentChar = require 'feature.completion.word'.isIdentChar
local M = {}

local function linePrefix(text, offset)
    local start = offset
    while start > 0 and text:byte(start) ~= 10 and text:byte(start) ~= 13 do
        start = start - 1
    end
    return text:sub(start + 1, offset)
end

local function indentation(text, offset)
    return linePrefix(text, offset):match('^[ \t]*')
end

local function closesOuterBlock(param, start, finish, indent, pending)
    local ast, text = param.snapshot, param.document.text
    local closingIndent = linePrefix(text, finish - #'end')
    if not closingIndent:match('^[ \t]*$') or #closingIndent >= #indent then
        return false
    end
    if pending then
        for _, source in ipairs(param.sources) do
            local first, last = guide.getRange(ast, source)
            if source ~= ast.root and first < start and last == finish and indentation(text, first) == closingIndent then
                return true
            end
        end
    end
    for _, err in ipairs(ast.errors) do
        local opening = err.related?.start
        if err.code == 'expected-end' and opening and opening < start and err.start >= finish
        and indentation(text, opening) == closingIndent then
            for _, source in ipairs(param.sources) do
                if guide.getRange(ast, source) == opening then
                    return true
                end
            end
        end
    end
    return false
end

---@param param Feature.Completion.Param
---@param finish integer
---@return string?
local function thenSnippet(param, finish)
    local ast, text = param.snapshot, param.document.text
    for _, source in ipairs(param.sources) do
        if ast.kind[source] == 'if' then
            local branch = ast.first[source]
            while branch do
                local condition = ast.first[branch]
                local body = condition and ast.next[condition]
                if body and guide.getRange(ast, body) == finish then
                    if ast.next[branch] or ast.first[body] then
                        return nil
                    end
                    local ifStart, ifFinish = guide.getRange(ast, source)
                    local branchStart, branchFinish = guide.getRange(ast, branch)
                    local indent = indentation(text, branchStart)
                    if ifFinish == branchFinish or closesOuterBlock(param, ifStart, ifFinish, indent) then
                        return 'then\n' .. indent .. '\t$0\n' .. indent .. 'end'
                    end
                    return nil
                end
                branch = ast.next[branch]
            end
        end
    end
end

local declarations = {
    ['function-declaration'] = true,
    ['local-function'] = true,
    ['global-function'] = true,
}

---@param param Feature.Completion.Param
---@param start integer
---@param finish integer
---@return string?
local function functionSnippet(param, start, finish)
    local ast, text = param.snapshot, param.document.text
    for _, source in ipairs(param.sources) do
        if ast.kind[source] == 'function' then
            local functionStart, functionFinish = guide.getRange(ast, source)
            if functionStart == start and functionFinish == finish then
                local indent = indentation(text, start)
                local header = 'function ($1)'
                for _, parent in ipairs(param.sources) do
                    if ast.first[parent] == source and declarations[ast.kind[parent]] then
                        header = 'function $1($2)'
                        break
                    end
                end
                return header .. '\n' .. indent .. '\t$0\n' .. indent .. 'end'
            end
        end
    end
end

local loops = { ['while'] = true, ['for-in'] = true, ['for-numeric'] = true }

---@param ast LuaParser.Ast
---@param text string
---@param start integer
---@return boolean
local function expectsDo(ast, text, start)
    local nextToken
    for _, err in ipairs(ast.errors) do
        if err.code == 'expected-do' and err.start >= start then
            nextToken = nextToken or (text:find('%S', start + 1) or #text + 1) - 1
            if err.start == nextToken then return true end
        end
    end
    return false
end

---@param param Feature.Completion.Param
---@param start integer
---@param finish integer
---@return integer? loop
---@return integer? body
local function loopHeader(param, start, finish)
    local ast, text = param.snapshot, param.document.text
    local sources = param.sources
    local anchor = start
    local complete = text:sub(start + 1, finish) == 'do'
    if not complete then
        if not expectsDo(ast, text, start) then return nil end
        while anchor > 0 and text:sub(anchor, anchor):match('%s') do
            anchor = anchor - 1
        end
        if anchor ~= param.sourceTextOffset then
            sources = ls.feature.helper.collectSources(ast, anchor)
        end
    end
    for _, node in ipairs(sources) do
        if loops[ast.kind[node]] then
            local last, body = nil, ast.first[node]
            while body and ast.kind[body] ~= 'block' do
                last, body = body, ast.next[body]
            end
            if not last or ast.kind[last] == 'name' then return nil end
            if complete then
                if not body or guide.getRange(ast, body) ~= finish then return nil end
            else
                local _, lastFinish = guide.getRange(ast, last)
                if body or lastFinish ~= anchor then return nil end
            end
            local opening = guide.getRange(ast, node)
            for _, err in ipairs(ast.errors) do
                if err.start >= opening and (err.start < start
                or err.start == start and err.code == 'expected-expression') then
                    return nil
                end
            end
            return node, body
        end
    end
end

---@param param Feature.Completion.Param
---@param start integer
---@param finish integer
---@param loop? integer
---@param body? integer
---@return string?
local function doSnippet(param, start, finish, loop, body)
    local ast, text = param.snapshot, param.document.text
    if not loop then
        local token = text:sub(start + 1, finish)
        if param.view or token ~= 'do' and (token ~= 'd' or not param.lineLeft:match('^[ \t]*d$')) then
            return nil
        end
        local statement
        for _, err in ipairs(ast.errors) do
            if err.start == start then
                if err.code ~= 'unsupported-statement' then return nil end
                statement = true
            end
        end
        for _, node in ipairs(param.sources) do
            if ast.kind[node] == 'do' and guide.getRange(ast, node) == start then
                body = node
                break
            end
        end
        if not body and not statement then return nil end
    end
    local opening = loop and guide.getRange(ast, loop) or start
    local indent = indentation(text, opening)
    if body then
        local _, closing = guide.getRange(ast, loop or body)
        if ast.first[body] or closing ~= finish and not closesOuterBlock(param, opening, closing, indent) then
            return nil
        end
    else
        local following = text:find('%S', finish + 1)
        if following and (not text:find('^end%f[%W]', following)
        or not closesOuterBlock(param, opening, following + 2, indent, true)) then
            return nil
        end
    end
    return 'do\n' .. indent .. '\t$0\n' .. indent .. 'end'
end

local snippets = {
    ['then'] = { label = 'then .. end', build = function (param, start, finish) return thenSnippet(param, finish) end },
    ['function'] = { label = 'function ()', build = functionSnippet },
    ['do'] = { label = 'do .. end', build = doSnippet },
}

local function continuePrefix(line, word)
    return word ~= '' and ('continue'):sub(1, #word) == word and line:find('%f[%w_]goto[ \t]+%w+$') ~= nil
end

---@param param Feature.Completion.Param
---@param start integer
---@param finish integer
---@return CompletionItem?
local function continueItem(param, start, finish)
    local ast, text = param.snapshot, param.document.text
    if param.view or ast.version == 'Lua 5.1'
    or ('continue'):sub(1, finish - start) ~= text:sub(start + 1, finish)
    or ls.util.arrayHas(param.scope.config:get(param.uri, 'Lua.runtime.nonstandardSymbol'), 'continue') then
        return nil
    end
    local jump, loop, body, label
    for _, node in ipairs(param.sourcesAtCursor) do
        local kind = ast.kind[node]
        if kind == 'function' then return nil end
        if kind == 'goto' then
            local name = ast.first[node]
            if name and guide.getRange(ast, name) == start then jump = node end
        elseif kind == 'block' then
            if label then return nil end
            body = node
            local statement = ast.first[body]
            while statement do
                if ast.kind[statement] == 'label' and ast.data[ast.first[statement]] == 'continue' then
                    if ast.next[statement] or guide.getRange(ast, statement) < finish then return nil end
                    label = statement
                end
                statement = ast.next[statement]
            end
        elseif loops[kind] or kind == 'repeat' then
            loop = node
            break
        end
    end
    if not jump or not loop or not body then return nil end
    ---@type CompletionItem
    local item = {
        label = 'goto continue ..',
        filterText = 'continue',
        kind = ls.spec.CompletionItemKind.Snippet,
        insertTextFormat = 2,
        textEdit = { start = start, finish = finish, newText = 'continue' },
    }
    local opening, closing = guide.getRange(ast, loop)
    local _, last = guide.getRange(ast, body)
    if ast.kind[loop] == 'repeat' then
        local at = text:find('%S', last + 1)
        if not at or at > closing or not text:find('^until%f[%W]', at) then return nil end
        closing = at - 1
    else
        closing = closing - #'end'
        if closing < last or text:sub(closing + 1, closing + 3) ~= 'end' then return nil end
    end
    local outer = linePrefix(text, closing)
    if outer ~= indentation(text, opening) then return nil end
    local inner
    local statement = ast.first[body]
    while statement do
        local first, stop = guide.getRange(ast, statement)
        local kind = ast.kind[statement]
        if kind == 'return' then return nil end
        if first <= start and finish <= stop then
            inner = linePrefix(text, first)
        elseif first > start and ast.kind[loop] == 'repeat'
        and (kind == 'local' or kind == 'local-function') then
            return nil
        end
        statement = ast.next[statement]
    end
    if label then return item end
    if not inner or not inner:match('^[ \t]+$') or #inner <= #outer or inner:sub(1, #outer) ~= outer then
        return nil
    end
    local pos = closing - #outer
    local newline = text:sub(pos - 1, pos) == '\r\n' and '\r\n' or '\n'
    item.additionalTextEdits = { { start = pos, finish = pos, newText = inner .. '::continue::' .. newline } }
    return item
end

---@param param Feature.Completion.Param
---@return string
local function snippetMode(param)
    return param.snippetSupport and ls.feature.helper.setting(param.scope, param.uri, 'Lua.completion.keywordSnippet') or 'Disable'
end

--- 判断连续编辑是否需要最新语法树确认循环头、块边界或函数声明。
---@param param Feature.Completion.Param
---@return boolean
function M.needsSnapshot(param)
    local view = param.view
    if not view or view.trigger then return false end
    local word = param.document.text:sub(view.start + 1, param.offset)
    if (word == 'd' or word == 'do') and expectsDo(view.snapshot, view.text, view.start) then
        return true
    end
    if word == 'd' and param.lineLeft:match('^[ \t]*d$') then word = 'do' end
    return (snippets[word] ~= nil or continuePrefix(param.lineLeft, word)) and snippetMode(param) ~= 'Disable'
end

--- 按语法位置和片段配置补全关键字，完整的循环头只接受 do。
---@param param Feature.Completion.Param
---@param action Feature.ProviderActions<CompletionItem>
function M.complete(param, action)
    if param.inComment or param.inString then return end
    local word, first = param.scanner:getWordBack()
    local start, finish = first - 1, param.offset
    local text = param.document.text
    while word ~= '' and isIdentChar(text:sub(finish + 1, finish + 1)) do
        finish = finish + 1
    end
    local loop, body
    if not param.view and (word == 'd' or word == 'do'
    or word == '' and text:sub(start, start):match('%s') and not text:sub(start + 1, start + 1):match('%S')) then
        loop, body = loopHeader(param, start, finish)
        if loop then action.skip() end
    end
    if not loop and (word == '' or param.scanner:getFieldTriggerBack()) then return end
    local mode = snippetMode(param)
    if mode ~= 'Disable' and continuePrefix(param.lineLeft, word) then
        local item = continueItem(param, start, finish)
        if item then action.push(item) end
    end
    for _, keyword in ipairs(keywords) do
        if (not loop or keyword == 'do') and keyword:sub(1, #word) == word then
            local rule = snippets[keyword]
            if rule and mode ~= 'Disable' and (keyword == 'do' or text:sub(first, finish) == keyword) then
                local snippet = rule.build(param, start, finish, loop, body)
                if snippet and not action.hasLabel(rule.label) then
                    action.push {
                        label = rule.label,
                        kind = ls.spec.CompletionItemKind.Snippet,
                        insertTextFormat = 2,
                        textEdit = { start = start, finish = finish, newText = snippet },
                    }
                    if mode == 'Replace' then goto continueKeyword end
                end
            end
            action.push {
                label = keyword,
                kind = ls.spec.CompletionItemKind.Keyword,
                textEdit = { start = start, finish = finish, newText = keyword },
            }
        end
        ::continueKeyword::
    end
end

return M
