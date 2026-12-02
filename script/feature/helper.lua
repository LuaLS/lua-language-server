local guide = require 'parser.guide'

---@class Feature.Helper
ls.feature.helper = {}

--- 取得文档当前版本的解析快照与作用域，版本不一致时返回 nil。
---@async
---@param uri Uri
---@return LuaParser.AstSnapshot? snapshot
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
---@param ast LuaParser.AstSnapshot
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
