local guide = require 'parser.guide'

local function linePrefix(text, offset)
    return text:sub(1, offset):match('[^\r\n]*$') or ''
end

local function indentation(text, offset)
    return linePrefix(text, offset):match('^[ \t]*')
end

local function closesOuterBlock(param, ifStart, ifFinish, indent)
    local ast, text = param.snapshot, param.document.text
    local closingIndent = linePrefix(text, ifFinish - #'end')
    if not closingIndent:match('^[ \t]*$') or #closingIndent >= #indent then
        return false
    end
    for _, err in ipairs(ast.errors) do
        local opening = err.related?.start
        if err.code == 'expected-end' and opening and opening < ifStart and err.start >= ifFinish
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

--- 生成当前关键字位置的语句或表达式片段。
---@param param Feature.Completion.Param
---@param keyword string
---@param start integer
---@param finish integer
---@return string? label
---@return string? snippet
return function (param, keyword, start, finish)
    if keyword ~= param.document.text:sub(start + 1, finish) then
        return nil
    end
    if keyword == 'then' then
        local snippet = thenSnippet(param, finish)
        if snippet then
            return 'then .. end', snippet
        end
    elseif keyword == 'function' then
        local snippet = functionSnippet(param, start, finish)
        if snippet then
            return 'function ()', snippet
        end
    end
    return nil
end
