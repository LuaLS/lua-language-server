local docs = require 'feature.documentation'
local guide = require 'parser.guide'
local word = require 'feature.completion.word'
local related = require 'feature.related-slots'
local context = require 'feature.completion.context'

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
---@field symbol? string
---@field globalName? string
---@field localName? string
---@field memberName? string
---@field branch? string
---@field classDeclaration? VM.CompletionClass
---@field preview? VM.Value
---@field contextLines? integer
---@field definition? VM.Signature

---@param value VM.Value
---@return string?
local function shortType(value)
    if ls.vm.isFunctionSignature(value) then return 'function' end
    if type(value) == 'table' and not getmetatable(value) then return 'table' end
    if type(value) == 'string' then return 'string' end
    local text = ls.vm.viewBoundValue(value)
    if #text <= 64 and not text:find('[\r\n]') then return text end
    local name = ls.vm.asType(value)?.type
    if name and #name <= 64 and not name:find('[\r\n]') then return name end
    if ls.vm.asUnion(value) and not text:find('[\r\n]') and utf8.len(text) then
        local limit = utf8.offset(text, 61)
        return limit and text:sub(1, limit - 1) .. '…' or text
    end
    return nil
end

--- 合并同一名称的可见来源，普通候选和片段共用预览。
---@param info Feature.Completion.Metadata
---@return VM.Value?
local function previewValue(info)
    if #info.values <= 1 and not info.branch then return info.values[1] end
    local union = ls.vm.createUnion()
    for _, value in ipairs(info.values) do union:add(value) end
    if info.branch then union:add(nil) end
    return union:result()
end

--- 首次返回时只展示简短类型，签名正文留到选中候选时再生成。
---@param info Feature.Completion.Metadata
---@return string?
local function labelDescription(info)
    if info.branch then
        local value = previewValue(info)
        local label = value ~= nil and shortType(value)
        return label and label .. ' · ' .. info.branch or info.branch
    end
    local first = info.values[1]
    if first == nil then return nil end
    local description = shortType(first)
    for i = 2, #info.values do
        if description ~= shortType(info.values[i]) then
            local value = previewValue(info)
            if value ~= nil then return shortType(value) end
            return nil
        end
    end
    return description
end

---@async
---@param scope Scope
---@param values VM.Value[]
---@param branch? string
---@return string?
local function formatDetail(scope, values, branch)
    local detailSet = {}
    for _, value in ipairs(values) do
        local union = (branch or #values > 1) and ls.vm.asUnion(value)
        if union then
            for _, member in union:each() do
                detailSet[ls.vm.viewValue(member)] = true
            end
        elseif ls.vm.isOverloadSet(value) then
            for _, signature in ipairs(value.signatures) do
                detailSet[ls.vm.viewSignatureHead(signature, nil, docs.signatureTypeView(scope, signature))] = true
            end
        elseif ls.vm.isSignature(value) then
            detailSet[ls.vm.viewSignatureHead(value, nil, docs.signatureTypeView(scope, value))] = true
        else
            detailSet[ls.vm.viewValue(value)] = true
        end
    end
    if branch then detailSet['nil'] = nil end
    local details = {}
    for detail in pairs(detailSet) do
        details[#details+1] = detail
    end
    table.sort(details)
    if branch then
        details[#details+1] = 'nil'
        return table.concat(details, ' | ') .. ' · ' .. branch
    end
    return #details > 0 and table.concat(details, ' | ') or nil
end

---@param scope Scope
---@param sources VM.Declarations
---@param markdown? boolean
---@return string?
---@async
local function formatDocumentation(scope, sources, markdown)
    local documentationSet = {}
    for uri, nodes in pairs(sources) do
        local runs = markdown and #nodes > 1 and {} or nil
        for _, node in ipairs(nodes) do
            local comment
            if markdown then
                comment = docs.markdown(scope, uri, node, runs)
            else
                comment = docs.raw(scope, uri, node)
            end
            if comment then
                documentationSet[comment] = true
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

---@async
---@param vm VM
---@param value? VM.Value
---@return VM.Value?
local function resolveFunction(vm, value)
    if ls.vm.isSignature(value) then
        if value.completionWrite then
            local resolved, complete = vm:evaluateFieldWrite(assert(value.uri), value.completionWrite)
            if complete and resolved ~= nil then return resolved end
            return ls.vm.typeValue('function')
        end
    end
    return value
end

--- 同一名称的普通候选和片段共享来源。消费后释放值或位置，空结果也不重复求取。
---@async
---@param scope Scope
---@param info Feature.Completion.Metadata
---@param detail boolean
---@param documentation boolean
---@param markdown? boolean
---@param uri? Uri
local function resolve(scope, info, detail, documentation, markdown, uri)
    if not detail and not documentation then return end
    if #info.values == 1 then
        local value = resolveFunction(scope.vm, info.values[1])
        info.values[1] = value
        if info.preview ~= nil then info.preview = value end
    end
    if info.contextLines and not info.definition then
        for _, value in ipairs(info.values) do
            if ls.vm.isSignature(value) then
                info.definition = context.definition(scope, value)
            elseif ls.vm.isOverloadSet(value) then
                for _, signature in ipairs(value.signatures) do
                    info.definition = context.definition(scope, signature)
                    if info.definition then break end
                end
            end
            if info.definition then break end
        end
        if not info.definition then info.contextLines = nil end
    end
    if detail and #info.values > 0 then
        info.detail = formatDetail(scope, info.values, info.branch)
        info.values = {}
    end
    if documentation and (info.preview ~= nil or next(info.sources)) then
        info.documentation = formatDocumentation(scope, info.sources, markdown)
        if info.branch then
            info.documentation = info.documentation and info.branch .. '\n\n' .. info.documentation or info.branch
        end
        if uri and info.symbol and info.preview ~= nil then
            info.documentation = ls.feature.helper.completionHover(scope, uri, info, info.documentation)
        end
        info.sources = {}
        if info.definition and info.contextLines then
            local code = context.read(scope, info.definition, info.contextLines)
            if code then
                if markdown then code = ls.tools.markdown.create():append('lua', code):string() end
                info.documentation = info.documentation and info.documentation .. '\n\n' .. code or code
            end
            info.definition = nil
            info.contextLines = nil
        end
        info.preview = nil
    end
end

---@param text string
---@param snapshot LuaParser.Ast
---@param pos integer
---@return integer
local function receiverEnd(text, snapshot, pos)
    local last = text:sub(pos, pos)
    if last ~= '\n' and last ~= '\r' and last ~= ']' then return pos end
    local index = #snapshot.comments
    while pos > 0 do
        while pos > 0 and text:sub(pos, pos):match('%s') do
            pos = pos - 1
        end
        if index == 0 or pos == 0 then break end
        local start, finish = guide.getRange(snapshot, snapshot.comments[index])
        if finish < pos then break end
        if start < pos then pos = start end
        index = index - 1
    end
    return pos
end

--- 在指定快照中查找点号或冒号前的接收者。
---@param document Document
---@param snapshot LuaParser.Ast
---@param objEnd integer
---@return integer?
local function receiver(document, snapshot, objEnd)
    objEnd = receiverEnd(document.text, snapshot, objEnd)
    if objEnd == 0 then return nil end
    local last = document.text:sub(objEnd, objEnd)
    if last == '?' then
        objEnd = objEnd - 1
        last = document.text:sub(objEnd, objEnd)
    end
    if last == ')' or last == '}' or last == ']' or last == '"' or last == "'" or last == '`' then
        for node in guide.eachKind(snapshot, 'call', 'safe-call', 'paren') do
            local _, finish = guide.getRange(snapshot, node)
            if finish == objEnd then return node end
        end
    end
    local receiverId
    for delta = 0, 2 do
        if receiverId then
            break
        end
        local receiverOffset = objEnd - 1 - delta
        local read = document:findSnapshotNode(receiverOffset, 'read', snapshot)
        local field = document:findSnapshotNode(receiverOffset, 'field', snapshot)
        if field then
            local _, fieldFinish = guide.getRange(snapshot, field)
            if fieldFinish > objEnd then
                field = nil
            end
        end
        receiverId = field
                  or document:findSnapshotNode(receiverOffset, 'index', snapshot)
                  or read
                  or document:findSnapshotNode(receiverOffset, 'method', snapshot)
                  or document:findSnapshotNode(receiverOffset, 'safe-field', snapshot)
                  or document:findSnapshotNode(receiverOffset, 'safe-method', snapshot)
        if not receiverId then
            local parenthesized = document:findSnapshotNode(receiverOffset, 'paren', snapshot)
            if parenthesized then
                local _, finish = guide.getRange(snapshot, parenthesized)
                if finish == objEnd then
                    receiverId = parenthesized
                end
            end
        end
    end
    return receiverId
end

--- 光标位于已有字段的赋值左侧时，使用该处悬浮所见的写入值。
---@async
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param sources integer[]
---@param receiver integer
---@return string?
---@return VM.RecordField[]?
local function fieldWrite(vm, uri, ast, sources, receiver)
    local key = ast.next[receiver]
    if not key or ast.kind[key] ~= 'field-name' then return end
    for _, node in ipairs(sources) do
        if ast.kind[node] == 'field' and ast.first[node] == receiver then
            local value, complete = vm:evaluateFieldWrite(uri, node)
            if complete and value ~= nil then
                local name = ast.data[key]
                return name, { { name = name, value = value, sources = { [uri] = { node } } } }
            end
            break
        end
    end
end

---@param sources VM.Declarations
---@param field VM.RecordField
local function addFieldSources(sources, field)
    for uri, nodes in pairs(ls.vm.fieldSources(field) or {}) do
        for _, node in ipairs(nodes) do
            addCompletionSource(sources, uri, node)
        end
    end
end

--- 汇总字段候选的类型与文档。
---@async
---@param fields VM.RecordField[]?
---@param vm VM
---@return Feature.Completion.Metadata
---@return VM.Signature[]
local function getFieldCompletionMetadata(fields, vm)
    if fields and #fields == 1 then
        local field = fields[1]
        local signature = field.value
        if ls.vm.isSignature(signature) then
            if signature.completionWrite then
                local sources = { [assert(signature.uri)] = { assert(signature.node) } }
                addFieldSources(sources, field)
                return { values = { signature }, sources = sources }, { signature }
            end
        end
    end
    local values, sources = {}, {}
    local signatures, seen = {}, {}
    ---@async
    ---@param signature VM.Signature
    local function addSignature(signature)
        if seen[signature] then return end
        seen[signature] = true
        local uri, node = signature.uri, signature.node
        if uri and node and seen[node] then
            for _, previous in ipairs(signatures) do
                if  node == previous.node and uri == previous.uri
                and ls.vm.viewSignature(signature) == ls.vm.viewSignature(previous) then
                    return
                end
            end
        end
        signatures[#signatures+1] = signature
        if uri and node then
            seen[node] = true
            addCompletionSource(sources, uri, node)
        end
    end
    fields = fields or {}
    for _, field in ipairs(fields) do
        if field.value ~= nil then
            local value = ls.vm.displayValue(field.value)
            if #fields > 1 then value = resolveFunction(vm, value) end
            if ls.vm.asType(value)?.aliases then
                local expanded, complete = ls.vm.expandAliases(value)
                if complete and ls.vm.isFunctionSignature(expanded) then
                    value = expanded
                end
            end
            values[#values+1] = value
            if ls.vm.isSignature(value) then
                addSignature(value)
            elseif ls.vm.isOverloadSet(value) then
                for _, signature in ipairs(value.signatures) do
                    addSignature(signature)
                end
            end
        end
        addFieldSources(sources, field)
    end
    return { values = values, sources = sources }, signatures
end

--- 在共享环境中返回遮蔽全局候选的局部名，私有环境返回空值。
---@async
---@param document Document
---@param snapshot LuaParser.Ast
---@param start integer
---@param offset integer
---@param anchor? integer
---@return table<string, integer>?
---@return table<string, integer>? shadowed
---@return VM.Value? environment
local function globalLocals(document, snapshot, start, offset, anchor)
    local vm = assert(document.scope).vm
    local uri = document.file.uri
    local locals = vm:getVisibleLocals(uri, anchor or offset)
    local bindings = vm:getBindings(uri)
    if bindings and not locals._ENV and not snapshot.environment
    and not next(bindings.implicitEnvironmentWrites) and not next(bindings.environmentBindings) then
        return locals
    end
    local read = document:findSnapshotNode(start, 'read', snapshot)
    local graph = vm:getGraph(uri)
    if read then
        local readStart, readFinish = guide.getRange(snapshot, read)
        if graph?.definitions[read] or readStart ~= start or readFinish < offset
        or locals._ENV and graph?.environmentBindings[read] ~= locals._ENV
        or not locals._ENV and next(graph?.implicitEnvironmentWrites or {})
        and graph?.implicitEnvironmentReads[read] == nil then
            read = nil
        end
    end
    local environment, environmentComplete
    if read then
        environment, environmentComplete = vm:withEvaluation(ls.vm.evaluateReadEnvironment, uri, read)
    elseif not locals._ENV then
        local binding = snapshot.environment
        if binding then
            if not graph?.reassignedLocals[binding] and not graph?.capturedWrites[binding] then
                environment, environmentComplete = vm:evaluate(uri, assert(snapshot.first[binding]))
            end
        elseif not next(graph?.implicitEnvironmentWrites or {}) then
            environment, environmentComplete = vm.environment, true
        end
    end
    if environmentComplete and environment == vm.environment then
        return locals
    end
    if environmentComplete and snapshot.environment and not locals._ENV then
        return nil, locals, environment
    end
    return nil
end

--- 汇总全局候选的类型与文档。
---@async
---@param candidates VM.GlobalCompletionCandidate[]
---@param name? string
---@return Feature.Completion.Metadata
local function getGlobalCompletionMetadata(candidates, name)
    local values = {}
    local sources = {}
    for _, candidate in ipairs(candidates) do
        if candidate.value ~= nil then
            values[#values+1] = ls.vm.displayValue(candidate.value)
        end
        addCompletionSource(sources, candidate.uri, candidate.node)
    end
    return {
        values = values,
        sources = sources,
        globalName = name,
        symbol = name and 'global ' .. name or nil,
        classDeclaration = #candidates == 1 and candidates[1].class or nil,
    }
end

--- 连续输入期间发布新快照后，只重新查询选中的全局名。
---@async
---@param document Document
---@param snapshot LuaParser.Ast
---@param start integer
---@param offset integer
---@param name string
---@param anchor? integer
---@return Feature.Completion.Metadata?
local function refreshGlobal(document, snapshot, start, offset, name, anchor)
    if not word.matchesWord(name, document.text:sub(start + 1, offset)) then return nil end
    local locals = globalLocals(document, snapshot, start, offset, anchor)
    if not locals or locals[name] then return nil end
    local scope = assert(document.scope)
    local uri = document.file.uri
    local candidates = scope.vm:getGlobalCompletionInfo(uri, offset, name)
    if #candidates == 0 then return nil end
    return getGlobalCompletionMetadata(candidates, name)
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
    ---@param value? VM.Value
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

--- 从当前声明构造局部候选及其调用签名。
---@async
---@param vm VM
---@param uri Uri
---@param name string
---@param declaration integer
---@param statement? integer
---@return Feature.Completion.Metadata
---@return VM.Signature[]?
local function localInfo(vm, uri, name, declaration, statement)
    local graph = vm:getGraph(uri)
    local value, complete
    local class = graph?.classTypes[declaration]
    if class then
        value, complete = ls.vm.evaluateType(vm, uri, class)
    else
        value, complete = vm:evaluateDeclaration(uri, declaration)
    end
    local signatures = ls.vm.isOverloadSet(value) and value?.signatures
                    or ls.vm.isSignature(value) and { value }
                    or nil
    local values = {}
    if complete and value ~= nil then
        local displayed = ls.vm.displayValue(value)
        if displayed ~= nil then values[1] = displayed end
    end
    local info = getLocalCompletionMetadata(uri, statement or declaration, values)
    info.symbol = (graph?.parameters[declaration] and '(parameter) ' or 'local ') .. name
    if class then
        info.classDeclaration = { uri = uri, node = class, binding = declaration }
    end
    info.localName = name
    if complete then return info, signatures end
    return info, nil
end

---@class Feature.Completion.Refresh
---@field version integer
---@field generation integer
---@field epoch integer
---@field records? table<string, VM.RecordField[]>
---@field branches? table<string, string>
---@field items table<Feature.Completion.Metadata, Feature.Completion.Metadata>

---@async
---@param cache Feature.Completion.Refresh
---@param document Document
---@param snapshot LuaParser.Ast
---@param offset integer
---@param name string
---@param single boolean
---@return Feature.Completion.Metadata?
local function refreshMember(cache, document, snapshot, offset, name, single)
    local vm = assert(document.scope).vm
    local records, branches = cache.records, cache.branches
    if not records then
        local scanner = New 'Feature.TextScanner' (document.text, offset)
        local trigger, objEnd = scanner:getFieldTriggerBack()
        if not trigger then return nil end
        local id = receiver(document, snapshot, objEnd)
        if not id then return nil end
        local uri = document.file.uri
        local _, fields, owners = vm:getFieldCompletionList(uri, id, nil, single and name or nil)
        branches = related.fields(vm, uri, id, owners)
        local written, value = fieldWrite(vm, uri, snapshot, ls.feature.helper.collectSources(snapshot, offset), id)
        if written then fields[written] = value end
        if not single then cache.records, cache.branches = fields, branches end
        records = fields
    end
    if not records[name] then return nil end
    local info = getFieldCompletionMetadata(records[name], vm)
    info.branch = branches?[name]
    return info
end

--- 快照更新后按原候选的名称重查当前值。同一批次共享字段来源和已生成的详情。
---@async
---@param cache Feature.Completion.Refresh
---@param document Document
---@param snapshot LuaParser.Ast
---@param start integer
---@param offset integer
---@param previous Feature.Completion.Metadata
---@param anchor? integer
---@return Feature.Completion.Metadata?
local function refresh(cache, document, snapshot, start, offset, previous, anchor)
    local info = cache.items[previous]
    if info then return info end
    local scope = assert(document.scope)
    local uri = document.file.uri
    if previous.memberName then
        local value = previous.values[1]
        local single = ls.vm.isSignature(value) and value.completionWrite ~= nil
        info = refreshMember(cache, document, snapshot, offset, previous.memberName, single)
    elseif previous.localName then
        local name = previous.localName
        if not word.matchesWord(name, document.text:sub(start + 1, offset)) then return nil end
        local locals, statements = scope.vm:getVisibleLocals(uri, anchor or offset)
        local declaration = locals[name]
        if declaration then info = localInfo(scope.vm, uri, name, declaration, statements[name]) end
    elseif previous.globalName then
        info = refreshGlobal(document, snapshot, start, offset, previous.globalName, anchor)
    end
    if not info then return nil end
    info.symbol = previous.symbol
    local lines = ls.feature.helper.setting(scope, uri, 'Lua.completion.displayContext')
    if lines > 0 then info.contextLines = lines end
    cache.items[previous] = info
    return info
end

return {
    labelDescription = labelDescription,
    previewValue = previewValue,
    resolve = resolve,
    fieldWrite = fieldWrite,
    getFieldCompletionMetadata = getFieldCompletionMetadata,
    globalLocals = globalLocals,
    refresh = refresh,
    receiver = receiver,
    getGlobalCompletionMetadata = getGlobalCompletionMetadata,
    localInfo = localInfo,
}
