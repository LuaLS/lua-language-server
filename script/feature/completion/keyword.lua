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
    return snippets[word] ~= nil and snippetMode(param) ~= 'Disable'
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
