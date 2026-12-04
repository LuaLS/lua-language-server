local guide = require 'parser.guide'
local lexer = require 'parser.lexer'.new()

---@class Feature.Helper
ls.feature.helper = {}

--- 取得文档当前版本的解析快照与作用域，版本不一致时返回 nil。
---@async
---@param uri Uri
---@return LuaParser.Ast? snapshot
---@return Document? document
---@return Scope? scope
function ls.feature.helper.awaitSnapshot(uri)
    local document, scope = ls.scope.findDocument(uri)
    if not document or not scope then
        return nil
    end
    local version = document.version
    local snapshot = scope:awaitSnapshot(uri)
    if not snapshot or snapshot ~= document.ast or version ~= document.version then
        return nil
    end
    return snapshot, document, scope
end

--- 收集覆盖指定位置的全部快照节点，内层在前。
---@param ast LuaParser.Ast
---@param offset integer
---@return integer[]
function ls.feature.helper.collectSources(ast, offset)
    local sources = {}
    for nodeId in ipairs(ast.kind) do
        local start, finish = guide.getRange(ast, nodeId)
        if start <= offset and offset <= finish then
            sources[#sources+1] = nodeId
        end
    end
    table.sort(sources, function (left, right)
        local leftStart, leftFinish = guide.getRange(ast, left)
        local rightStart, rightFinish = guide.getRange(ast, right)
        local leftSize = leftFinish - leftStart
        local rightSize = rightFinish - rightStart
        if leftSize == rightSize then
            return leftStart > rightStart
        end
        return leftSize < rightSize
    end)
    return sources
end

--- 获取光标处被声明为模块名的字符串实参。
---@param scope Scope
---@param uri Uri
---@param ast LuaParser.Ast
---@param sources integer[]
---@param offset integer
---@return integer? node
function ls.feature.helper.moduleNameArgument(scope, uri, ast, sources, offset)
    local node
    for _, source in ipairs(sources) do
        if ast.kind[source] == 'string' then
            local start, finish = guide.getRange(ast, source)
            if start < offset and offset <= finish then
                node = source
                break
            end
        end
    end
    if not node then
        return nil
    end
    for _, call in ipairs(sources) do
        if ls.vm.isCall(ast.kind[call]) then
            local callee = ast.first[call]
            local kind = ast.kind[callee]
            local index = (kind == 'method' or kind == 'safe-method') and 2 or 1
            local argument = ast.next[callee]
            while argument do
                local expression = argument
                while ast.kind[expression] == 'paren' do
                    expression = ast.first[expression]
                end
                if expression == node then
                    return scope.vm:withEvaluation(function (context)
                        local value, complete = ls.vm.evaluateNode(context, uri, callee)
                        if not complete then
                            return nil
                        end
                        if ls.vm.isSignature(value) then
                            ---@cast value VM.Signature
                            local name = value.parameters[index]?.name
                            return name and value.parameterHints?[name] == 'module' and node or nil
                        end
                        if ls.vm.isOverloadSet(value) then
                            ---@cast value VM.OverloadSet
                            local args = ls.vm.evaluateCallArguments(context, uri, ast, callee)
                            local signatures = args and ls.vm.selectOverloadSignatures(value.signatures, args.arguments)
                                                            or value.signatures
                            for _, signature in ipairs(signatures) do
                                local name = signature.parameters[index]?.name
                                if name and signature.parameterHints?[name] == 'module' then
                                    return node
                                end
                            end
                        end
                        return nil
                    end)
                end
                index = index + 1
                argument = ast.next[argument]
            end
        end
    end
end

--- 构造模块匹配路径及搜索模板的 Markdown。
---@param scope Scope
---@param uri Uri
---@param searcher string
---@return string
function ls.feature.helper.moduleNameDescription(scope, uri, searcher)
    local path = scope:getRelativePath(uri) or uri
    return '* [{}]({}) （搜索路径：`{}`）' % { path, uri, searcher:gsub('^[/\\]+', '') }
end

--- 取得字符串内容边界及光标前解码后的模块名前缀。
---@param ast LuaParser.Ast
---@param node integer
---@param text string
---@param offset integer
---@return integer? start
---@return integer? finish
---@return string? prefix
---@return string? quote
function ls.feature.helper.moduleNamePrefix(ast, node, text, offset)
    local start, finish = guide.getRange(ast, node)
    local quote = text:sub(start + 1, start + 1)
    if quote == '"' or quote == "'" then
        local minor = tonumber(ast.version:match('^Lua 5%.(%d+)$')) or 4
        local closed = true
        lexer:scanShortString(text, start, quote, minor, function (code)
            if code == 'unfinished-string' then
                closed = false
            end
        end)
        finish = closed and finish - 1 or finish
        if offset < start + 1 or offset > finish then
            return nil
        end
        local prefix = lexer:scanShortString(text:sub(1, offset), start, quote, minor, function () end)
        return start + 1, finish, prefix, quote
    end
    local equals = text:sub(start + 1, finish):match('^%[(=*)%[')
    if equals then
        local closing = ']' .. equals .. ']'
        start = start + #closing
        if text:sub(finish - #closing + 1, finish) == closing and finish - #closing >= start then
            finish = finish - #closing
        end
        if offset >= start and offset <= finish then
            return start, finish, (text:sub(start + 1, offset):gsub('^\r?\n', ''))
        end
    end
end

---@param results Location[]
---@return Location[]
function ls.feature.helper.organizeResultsByRange(results)
    table.sort(results, function (a, b)
        return a.range[1] < b.range[1]
    end)
    local organizedResults = {}

    -- 不同文件的结果互不影响去重（如全局变量在多个文件都有定义）
    local lastUri = nil
    local lastFinish = 0
    for _, result in ipairs(results) do
        local uri = result.uri
        if uri ~= lastUri then
            lastUri = uri
            lastFinish = -math.huge
        end
        local start = result.range[1]
        if start >= lastFinish then
            organizedResults[#organizedResults+1] = result
            lastFinish = result.range[2]
        else
            -- 如果有重叠的范围，取最小的范围
            if result.range[2] < lastFinish then
                organizedResults[#organizedResults] = result
                lastFinish = result.range[2]
            end
        end
    end

    return organizedResults
end

---@param loc Node.Location
---@param source? LuaParser.Node.Base
---@return Location
function ls.feature.helper.convertLocation(loc, source)
    local location = {
        uri = loc.uri,
        range = { loc.offset, loc.offset + loc.length },
    }
    if source then
        location.originRange = { source.start, source.finish }
        location.originUri = source.ast.source
    end
    return location
end

---@class Feature.Provider<P>
---@field queue PriorityQueue
---@field runner fun(param: P): any[]

---@class Feature.ProviderActions<R>
---@field push fun(item: R)
---@field skip fun(priority?: integer)
---@field has fun(predicate: fun(item: R): boolean): boolean
---@field hasLabel fun(label: string): boolean
---@field hasWord fun(word: string): boolean

---@return Feature.ProviderActions<any>
function ls.feature.helper.providers()
    local queue = ls.tools.pqueue.create()

    ---@param item any
    ---@return table<string, true>
    local function extractWords(item)
        local words = {}
        if type(item) ~= 'table' then
            return words
        end

        local function addFromString(s)
            if type(s) ~= 'string' then
                return
            end
            local w = s:match('^([%a_][%w_]*)')
            if w then
                words[w] = true
            end
        end

        addFromString(item.label)
        addFromString(item.insertText)
        if type(item.textEdit) == 'table' then
            addFromString(item.textEdit.newText)
        end
        return words
    end

    return {
        queue = queue,
        runner = function (param)
            local results = {}
            local skipPriorty = -1
            for provider, priority in queue:pairs() do
                if priority <= skipPriorty then
                    break
                end
                provider(param, {
                    push = function (loc)
                        results[#results+1] = loc
                    end,
                    skip = function (p)
                        p = p or priority
                        if skipPriorty < p then
                            skipPriorty = p
                        end
                    end,
                    has = function (predicate)
                        for _, item in ipairs(results) do
                            if predicate(item) then
                                return true
                            end
                        end
                        return false
                    end,
                    hasLabel = function (label)
                        for _, item in ipairs(results) do
                            if item.label == label then
                                return true
                            end
                        end
                        return false
                    end,
                    hasWord = function (word)
                        for _, item in ipairs(results) do
                            if extractWords(item)[word] then
                                return true
                            end
                        end
                        return false
                    end
                })
            end
            return results
        end,
    }
end
