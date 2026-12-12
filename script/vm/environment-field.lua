local guide = require 'parser.guide'

--- 把基础表值已有的字段并入写入树；无法确定字段时报告不完整。
---@param tree table
---@param value? VM.Value
---@return boolean
local function seedFieldTree(tree, value)
    if value == nil then
        return true
    end
    if type(value) == 'table' and getmetatable(value) == nil then
        for key, fieldValue in pairs(value) do
            if type(key) ~= 'string' and type(key) ~= 'number' then
                return false
            end
            tree[key] = { value = fieldValue, leaf = true }
        end
        return true
    end
    local abstract = ls.vm.asType(value)
    if not abstract or abstract.type ~= 'table' or abstract.array or abstract.tuple then
        return false
    end
    if abstract.fields then
        for _, field in ipairs(abstract.fields) do
            tree[field.name] = { value = field.value, leaf = true }
        end
    end
    if abstract.indexers then
        for _, field in ipairs(abstract.indexers) do
            local key = field.key
            if type(key) == 'string' or type(key) == 'number' then
                tree[key] = { value = field.value, leaf = true }
            else
                return false
            end
        end
    elseif abstract.indexer then
        local key = abstract.indexer[1]
        if type(key) == 'string' or type(key) == 'number' then
            tree[key] = { value = abstract.indexer[2], leaf = true }
        else
            return false
        end
    end
    return true
end

--- 沿写入路径取下层节点；遇到基础表值的叶节点时展开为子节点。
---@param node table
---@param key string|number|boolean
---@return table?
local function descendFieldTree(node, key)
    local child = node[key]
    if not child then
        child = {}
        node[key] = child
        return child
    end
    if not child.leaf then
        return child
    end
    local value = child.value
    if type(value) ~= 'table' or getmetatable(value) ~= nil then
        return nil
    end
    local expanded = {}
    for innerKey, innerValue in pairs(value) do
        if type(innerKey) ~= 'string' and type(innerKey) ~= 'number' then
            return nil
        end
        expanded[innerKey] = { value = innerValue, leaf = true }
    end
    node[key] = expanded
    return expanded
end

---@param context VM.Evaluation
---@param uri Uri
---@param nodeId integer
---@param name string
---@param writes? table<Uri, integer> 各文件在该读取点可见的共享环境写入
---@param offset? integer
---@return VM.Value? value
---@return boolean complete
local function evaluateGlobalFieldTable(context, uri, nodeId, name, writes, offset)
    local vm = context.vm
    local ast = assert(vm.files[uri])
    offset = offset or guide.getRange(ast, nodeId)
    local declarations = vm:getDeclarations('global:' .. name) or {}
    local sources = {}
    for source in pairs(writes or { [uri] = true }) do
        sources[#sources+1] = source
    end
    table.sort(sources)
    local tree = {}
    local found = false
    for _, source in ipairs(sources) do
        local graph = vm:getBindings(source)
        local base, baseNode
        for _, node in ipairs(declarations[source] or {}) do
            local write = graph?.globalWrites?[node]
            if  write
            and not graph?.globalFieldWritesByNode?[node]
            and (source ~= uri or write.finish <= offset)
            and (not base or base.finish <= write.finish)
            then
                base, baseNode = write, node
            end
        end
        if base then
            local value
            local complete = true
            local declared = graph?.declaredTypes[baseNode]
            if declared then
                value, complete = ls.vm.evaluateType(vm, source, declared)
            elseif base.initializer == false then
                complete = false
            elseif type(base.initializer) == 'number' then
                local initializer = base.initializer
                ---@cast initializer integer
                value, complete = ls.vm.evaluateNode(context, source, initializer, base.returnIndex)
            end
            if not complete then
                return nil, false
            end
            if not seedFieldTree(tree, value) then
                return nil, false
            end
            if next(tree) then
                found = true
            end
        end
        local entries = graph?.globalFieldWrites
        for _, entry in ipairs(entries or {}) do
            if  entry.name == name
            and (source ~= uri or entry.finish <= offset)
            and (not base or base.finish < entry.finish)
            then
                local value
                local complete = true
                if entry.initializer == true then
                    value = nil
                elseif type(entry.initializer) == 'number' then
                    local initializer = entry.initializer
                    ---@cast initializer integer
                    value, complete = ls.vm.evaluateNode(context, source, initializer, entry.returnIndex)
                    if not complete then
                        return nil, false
                    end
                end
                local node = tree
                for index = 1, #entry.path - 1 do
                    local child = descendFieldTree(node, entry.path[index])
                    if not child then
                        return nil, false
                    end
                    node = child
                end
                node[entry.path[#entry.path]] = { value = value, leaf = true }
                found = true
            end
        end
    end
    if not found then
        return nil, true
    end
    local build
    ---@param child table
    ---@return VM.Value
    local function childValue(child)
        if child.leaf then
            return child.value
        end
        return build(child)
    end
    ---@param node table
    ---@return VM.Value
    function build(node)
        local names, indexes = {}, {}
        for key in pairs(node) do
            if type(key) == 'string' then
                names[#names+1] = key
            else
                indexes[#indexes+1] = key
            end
        end
        table.sort(names, ls.util.stringLess)
        table.sort(indexes)
        local fields = {}
        local indexers = {}
        for _, key in ipairs(indexes) do
            indexers[#indexers+1] = {
                key = key,
                value = childValue(node[key]),
            }
        end
        for _, key in ipairs(names) do
            fields[#fields+1] = {
                name = key,
                value = childValue(node[key]),
            }
        end
        if #indexers > 0 then
            local result = ls.vm.createMultiIndexTable(indexers)
            if #fields > 0 then
                result.fields = fields
            end
            return result
        end
        return ls.vm.createRecord(fields)
    end
    return build(tree), true
end

---@param context VM.Evaluation
---@param targetUri Uri
---@param target integer
---@return VM.Value? value
---@return boolean complete
local function evaluateGlobalWrite(context, targetUri, target)
    local vm = context.vm
    local graph = vm:getGraph(targetUri)
    local declared = graph?.declaredTypes?[target]
    if declared then
        return ls.vm.evaluateType(vm, targetUri, declared)
    end
    local write = graph?.globalWrites?[target] or graph?.fieldWritesByNode[target]
    if not write or write.initializer == false then
        return nil, false
    end
    if write.initializer == true then
        return nil, true
    end
    return ls.vm.evaluateNode(context, targetUri, write.initializer, write.returnIndex)
end

--- 读取共享环境中在该位置可见的字段值。
---@param context VM.Evaluation
---@param uri Uri
---@param nodeId integer
---@param name string
---@param offset? integer
---@return VM.Value? value
---@return boolean complete
function ls.vm.evaluateEnvironmentField(context, uri, nodeId, name, offset)
    local vm = context.vm
    local writes = vm:getSharedEnvironmentWrites(uri, nodeId, name, offset)
    if not writes then
        return evaluateGlobalFieldTable(context, uri, nodeId, name, nil, offset)
    end
    local ast = assert(vm.files[uri])
    offset = offset or guide.getRange(ast, nodeId)
    for source, target in pairs(writes) do
        local sourceGraph = vm:getBindings(source)
        local fieldWrite = sourceGraph?.globalFieldWritesByNode?[target]
        if fieldWrite and fieldWrite.name == name then
            return evaluateGlobalFieldTable(context, uri, nodeId, name, writes, offset)
        else
            local baseWrite = sourceGraph?.globalWrites?[target]
                or sourceGraph?.fieldWritesByNode?[target]
            local baseFinish = baseWrite?.finish
            for _, entry in ipairs(sourceGraph?.globalFieldWrites or {}) do
                if  entry.name == name
                and (source ~= uri or entry.finish <= offset)
                and (not baseFinish or baseFinish < entry.finish) then
                    return evaluateGlobalFieldTable(context, uri, nodeId, name, writes, offset)
                end
            end
        end
    end
    local target = writes[uri]
    if target then
        return evaluateGlobalWrite(context, uri, target)
    end
    -- 文件之间没有执行顺序。多个来源必须都恢复到同一个函数对象。
    local value, found
    for source, node in pairs(writes) do
        local candidate, complete = evaluateGlobalWrite(context, source, node)
        if not complete then
            return nil, false
        end
        if found and (not ls.vm.isFunctionSignature(candidate) or not rawequal(value, candidate)) then
            return nil, false
        end
        value, found = candidate, true
    end
    return value, true
end

---@param context VM.Evaluation
---@param uri Uri
---@param target integer
---@return boolean
local function mayUseSharedEnvironment(context, uri, target)
    local environment, complete = ls.vm.evaluateReadEnvironment(context, uri, target)
    if not complete then
        return false
    end
    if environment == context.vm.environment then
        return true
    end
    local members = ls.vm.asUnion(environment)
    if members then
        for _, member in members:each() do
            if member == context.vm.environment then
                return true
            end
        end
    end
    return false
end

--- 应用共享环境裸名读点可达的类型转换。
---@param context VM.Evaluation
---@param uri Uri
---@param ast LuaParser.Ast
---@param nodeId integer
---@param value? VM.Value
---@return VM.Value? value
---@return boolean complete
function ls.vm.applyEnvironmentCasts(context, uri, ast, nodeId, value)
    local graph = context.vm:getGraph(uri)
    local receiver = ast.first[nodeId]
    local name = ast.kind[nodeId] == 'read' and ast.data[nodeId]
              or receiver and ast.data[ast.next[receiver]]
    local casts = ls.vm.createUnion()
    local matched, coverage = {}, nil
    for _, entry in ipairs(graph?.fieldReadWrites[nodeId] or {}) do
        local write = entry.write
        local target = write.target
        local targetReceiver = ast.kind[target] == 'field' and ast.first[target]
        local targetName = targetReceiver and ast.data[ast.next[targetReceiver]] or ast.data[target]
        local shared = ast.kind[target] == 'read' and mayUseSharedEnvironment(context, uri, target)
        if targetReceiver then
            local receiverValue, complete = ls.vm.evaluateNode(context, uri, targetReceiver)
            shared = complete and receiverValue == context.vm.environment
        end
        if write.castActions and targetName == name and shared then
            local skip = false
            local conditionalWrite = false
            for _, other in ipairs(graph?.fieldReadWrites[nodeId] or {}) do
                local otherTarget = other.write.target
                local otherReceiver = ast.kind[otherTarget] == 'field' and ast.first[otherTarget]
                local otherName = otherReceiver and ast.data[ast.next[otherReceiver]] or ast.data[otherTarget]
                local otherShared = ast.kind[otherTarget] == 'read'
                                and mayUseSharedEnvironment(context, uri, otherTarget)
                if otherReceiver then
                    local otherValue, complete = ls.vm.evaluateNode(context, uri, otherReceiver)
                    otherShared = complete and otherValue == context.vm.environment
                end
                if other.write ~= write and not other.write.castActions
                and otherName == name and otherShared
                and other.write.finish > write.finish then
                    if other.conditional then
                        conditionalWrite = true
                    else
                        skip = true
                    end
                end
            end
            if skip then
                goto continue
            end
            local old, complete = ls.vm.evaluateNode(context, uri, write.target)
            if not complete then
                return nil, false
            end
            local cast
            cast, complete = ls.vm.applyCastSequence(context.vm, uri, ast, old, write.castActions)
            if not complete then
                return nil, false
            end
            if entry.conditional then
                casts:add(cast)
                matched[write] = true
                coverage = entry.coverage
            elseif conditionalWrite then
                local members = ls.vm.createUnion()
                members:add(value)
                members:add(cast)
                value = members:result()
            else
                value = cast
            end
        end
        ::continue::
    end
    if casts.n > 0 then
        local allCovered = coverage ~= nil
        for write in pairs(coverage or {}) do
            if not matched[write] then
                allCovered = false
                break
            end
        end
        if not allCovered then
            casts:add(value)
        end
        value = casts:result()
    end
    return value, true
end
