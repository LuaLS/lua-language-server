local guide = require 'parser.guide'
local lexer = require 'parser.lexer'.new()
local assignment = require 'feature.diagnostic.assignment'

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

--- 查询赋值目标为表构造提供的声明类型。
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param sources integer[]
---@param tableNode integer
---@return VM.Value? value
---@return boolean complete
function ls.feature.helper.getTableAssignmentType(vm, uri, ast, sources, tableNode)
    local current = tableNode
    local path = {}
    for _, source in ipairs(sources) do
        if ast.kind[source] == 'paren' and ast.first[source] == current then
            current = source
        elseif ast.kind[source] == 'table' and source ~= current then
            local sequence = 0
            local field = ast.first[source]
            while field do
                local kind = ast.kind[field]
                local key, value
                if kind == 'table-item' then
                    sequence = sequence + 1
                    key, value = sequence, ast.first[field]
                elseif kind == 'table-name' then
                    key, value = ast.data[field], ast.first[field]
                elseif kind == 'table-index' then
                    local index = ast.first[field]
                    if ast.kind[index] == 'string' or ast.kind[index] == 'integer'
                    or ast.kind[index] == 'float' or ast.kind[index] == 'boolean' then
                        key, value = ast.data[index], ast.next[index]
                    end
                end
                if value == current and key ~= nil then
                    table.insert(path, 1, key)
                    current = source
                    break
                end
                field = ast.next[field]
            end
        elseif ast.kind[source] == 'local' or ast.kind[source] == 'assign' or ast.kind[source] == 'global' then
            local targets, values = assignment.split(ast, source)
            for index, value in ipairs(values) do
                if value == current then
                    local target = targets[index]
                    local graph = vm:getGraph(uri)
                    local declaration = target and (graph?.definitions[target] or target)
                    local annotation = declaration and graph?.declaredTypes[declaration]
                    local expected, complete
                    if annotation then
                        expected, complete = ls.vm.evaluateType(vm, uri, annotation)
                    elseif ast.kind[target] == 'field' or ast.kind[target] == 'index' then
                        expected, complete = ls.vm.getFieldExpectedValue(vm, uri, target)
                    end
                    for _, key in ipairs(path) do
                        if not complete then
                            break
                        end
                        expected, complete = ls.vm.evaluateTypeField(vm, expected, key, uri)
                    end
                    return expected, complete == true
                end
            end
            break
        end
    end
    return nil, false
end

---@alias Feature.CustomModule { uri: Uri, path: string, searcher: string, name?: string }
---@class Feature.CustomContext
---@field text string
---@field prefix? string
---@field findModules fun(name: string): Feature.CustomModule[]
---@field completeModules fun(prefix: string): Feature.CustomModule[]
---@alias Feature.CustomCallback fun(context: Feature.CustomContext): any
---@class Feature.CustomAlias
---@field definition? Feature.CustomCallback
---@field hover? Feature.CustomCallback
---@field completion? Feature.CustomCallback
local CustomAlias = {}
CustomAlias.__index = CustomAlias

---@param callback Feature.CustomCallback
---@return Feature.CustomAlias
function CustomAlias:onDefinition(callback)
    self.definition = callback
    return self
end

---@param callback Feature.CustomCallback
---@return Feature.CustomAlias
function CustomAlias:onHover(callback)
    self.hover = callback
    return self
end

---@param callback Feature.CustomCallback
---@return Feature.CustomAlias
function CustomAlias:onCompletion(callback)
    self.completion = callback
    return self
end

---@type table<LuaParser.Ast, table<integer, Feature.CustomAlias>>
local customAliases = setmetatable({}, { __mode = 'k' })

--- 为指定快照中的别名声明注册可信宿主回调。
---@param ast LuaParser.Ast
---@param declaration integer
---@return Feature.CustomAlias
function ls.feature.helper.customAlias(ast, declaration)
    assert(ast.kind[declaration] == 'cat-alias')
    local entries = customAliases[ast] or {}
    customAliases[ast] = entries
    local entry = entries[declaration] or setmetatable({}, CustomAlias)
    entries[declaration] = entry
    return entry
end

---@param body string
---@param event 'hover'|'completion'
---@return Feature.CustomCallback?
local function customEditor(body, event)
    local chunk = load('local c = ...\n' .. body, '=custom ' .. event, 't', {})
    if not chunk then
        return nil
    end
    return function (context)
        if event == 'hover' then
            local ok, result = pcall(chunk, { text = context.text, findModules = context.findModules })
            if ok and type(result) == 'table' and type(result.label) == 'string'
            and type(result.description) == 'string' and result.description ~= '' then
                return { label = result.label, description = result.description }
            end
            return nil
        end
        local kind = {}
        for name, id in pairs(ls.spec.CompletionItemKind) do
            kind[name] = id
        end
        local ok, result = pcall(chunk, {
            text = context.text,
            prefix = context.prefix,
            completeModules = context.completeModules,
            kind = kind,
        })
        if not ok or type(result) ~= 'table' then
            return nil
        end
        local items = {}
        local count, length = 0, #result
        for index, item in pairs(result) do
            if  math.type(index) ~= 'integer' or index < 1 or index > length
            or  type(item) ~= 'table' or type(item.label) ~= 'string'
            or (item.kind ~= nil and math.type(item.kind) ~= 'integer')
            or (item.detail ~= nil and type(item.detail) ~= 'string') then
                return nil
            end
            local documentation = item.documentation
            if documentation ~= nil then
                if  type(documentation) ~= 'table' or documentation.kind ~= 'markdown'
                or  type(documentation.value) ~= 'string' then
                    return nil
                end
                documentation = { kind = 'markdown', value = documentation.value }
            end
            items[index] = { label = item.label, kind = item.kind, detail = item.detail, documentation = documentation }
            count = count + 1
        end
        if count == length and length > 0 then
            return items
        end
    end
end

---@param body string
---@return Feature.CustomCallback?
local function customDefinition(body)
    local chunk = load('local c = ...\n' .. body, '=custom definition', 't', {})
    if not chunk then
        return nil
    end
    return function (context)
        local modules, locations = {}, {}
        local ok, result = pcall(chunk, {
            text = context.text,
            findModules = function (name)
                local matches = context.findModules(name)
                local candidates = {}
                for i, match in ipairs(matches) do
                    local candidate = {}
                    modules[candidate] = match.uri
                    candidates[i] = candidate
                end
                return {
                    map = function (_, callback)
                        local mapped = {}
                        for i, candidate in ipairs(candidates) do
                            mapped[i] = assert(callback(candidate))
                        end
                        return mapped
                    end,
                }
            end,
            definition = function (candidate)
                local location = {}
                locations[location] = { uri = assert(modules[candidate]), range = { 0, 0 } }
                return location
            end,
        })
        if not ok or type(result) ~= 'table' then
            return nil
        end
        local targets = {}
        local count, length = 0, #result
        for index, handle in pairs(result) do
            local target = locations[handle]
            if not target or math.type(index) ~= 'integer' or index < 1 or index > length then
                return nil
            end
            targets[index] = target
            count = count + 1
        end
        if count == length then
            return targets
        end
    end
end

---@param vm VM
---@param signature VM.Signature
---@param index integer
---@param event 'definition'|'hover'|'completion'
---@return Feature.CustomCallback?
local function argumentCallback(vm, signature, index, event)
    local slot = signature.parameters[index]
    local uri = signature.uri
    if not slot or not uri then
        return nil
    end
    local value = slot.value
    if slot.generic then
        local constraint = signature.generics[slot.type]
        if type(constraint) ~= 'number' then
            return nil
        end
        value = ls.vm.evaluateType(vm, uri, constraint)
    end
    local alias = ls.vm.asType(value)
    for _, declaration in ipairs(alias?.aliases or {}) do
        local ast = vm:getCurrentSnapshot(declaration.uri)
        if ast then
            local body = ast.customSections[declaration.node]?[event]
            if body then
                if vm.enableCustomAliases or vm.trustedCustomSnapshots[ast] then
                    if event == 'definition' then
                        return customDefinition(body)
                    end
                    return customEditor(body, event == 'hover' and 'hover' or 'completion')
                end
                return nil
            end
            local callback = customAliases[ast]?[declaration.node]?[event]
            if callback then
                return callback
            end
        end
    end
end

--- 获取光标处字符串实参对应的可信别名回调。
---@param scope Scope
---@param uri Uri
---@param ast LuaParser.Ast
---@param sources integer[]
---@param offset integer
---@param event 'definition'|'hover'|'completion'
---@return integer? node
---@return Feature.CustomCallback? callback
function ls.feature.helper.customArgument(scope, uri, ast, sources, offset, event)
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
                            local callback = argumentCallback(scope.vm, value, index, event)
                            return callback and node or nil, callback
                        end
                        if ls.vm.isOverloadSet(value) then
                            ---@cast value VM.OverloadSet
                            local args = ls.vm.evaluateCallArguments(context, uri, ast, callee)
                            local signatures = args and ls.vm.selectCallOverloadSignatures(
                                context, uri, ast, callee, value.signatures, args
                            )
                                            or value.signatures
                            for _, signature in ipairs(signatures) do
                                local callback = argumentCallback(scope.vm, signature, index, event)
                                if callback then
                                    return node, callback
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

--- 构造别名回调所需的文本和只读模块查询。
---@param scope Scope
---@param uri Uri
---@param text string
---@param prefix? string
---@return Feature.CustomContext
function ls.feature.helper.customArgumentContext(scope, uri, text, prefix)
    return {
        text = text,
        prefix = prefix,
        findModules = function (name)
            local uris, searchers = scope:searchFiles(name, uri)
            local results = {}
            for i, target in ipairs(uris) do
                results[i] = { uri = target, path = scope:getRelativePath(target) or target, searcher = searchers[i] }
            end
            return results
        end,
        completeModules = function (partial)
            local results = {}
            for i, match in ipairs(scope:searchFilesByPartial(partial, uri)) do
                results[i] = {
                    uri = match.uri, path = scope:getRelativePath(match.uri) or match.uri,
                    searcher = match.searcher, name = match.name,
                }
            end
            return results
        end,
    }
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
