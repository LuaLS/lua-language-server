local guide = require 'parser.guide'
local diagnostic = require 'feature.diagnostic.define'
local word = require 'feature.completion.word'
local isIdentChar = word.isIdentChar
local matchesWord = word.matchesWord
local metadata = require 'feature.completion.metadata'

ls.feature.provider.completion(require 'metaprogram.editor'.complete)
ls.feature.provider.completion(require 'feature.symbol-link'.completion)
ls.feature.provider.completion((require 'feature.completion.type-import'))

local blockHeads = { 'alias', 'const', 'definition', 'diagnostic', 'function', 'hover' }

ls.feature.provider.completion(function (param, action)
    if not param.inComment then
        return
    end
    local ast = param.snapshot
    local text = param.document.text
    for _, source in ipairs(param.sources) do
        if ast.kind[source] == 'comment' and ast.data[source] == 'long' then
            local start = guide.getRange(ast, source)
            local marker, nameStart, after = text:match('^%-%-%[=*%[()@@?@?[ \t]*()[%w_]*()', start + 1)
            if not marker or param.offset < marker or param.offset >= after then
                return
            end
            local prefix = text:sub(nameStart, param.offset)
            for _, name in ipairs(blockHeads) do
                if name:sub(1, #prefix) == prefix then
                    local label = '@@@' .. name
                    action.push {
                        label = label,
                        kind = ls.spec.CompletionItemKind.Event,
                        filterText = text:sub(marker, nameStart - 1) .. name,
                        textEdit = { start = marker - 1, finish = after - 1, newText = label },
                    }
                end
            end
            return
        end
    end
end)

ls.feature.provider.completion(function (param, action)
    if not param.inComment or param.inLuaDoc then
        return
    end
    local line = param.lineLeft
    local prefix = line:match('^%s*%-%-([#%a]*)$')
    if not prefix then
        return
    end
    local lineComment
    for _, source in ipairs(param.sources) do
        if param.snapshot.kind[source] == 'comment' and param.snapshot.data[source] == 'line' then
            lineComment = true
            break
        end
    end
    if not lineComment then
        return
    end
    local finish = param.offset
    while param.document.text:sub(finish + 1, finish + 1):match('[#%a]') do
        finish = finish + 1
    end
    for _, marker in ipairs { '#region', '#endregion' } do
        if marker:sub(1, #prefix) == prefix then
            action.push {
                label = marker,
                kind = ls.spec.CompletionItemKind.Snippet,
                textEdit = { start = param.offset - #prefix, finish = finish, newText = marker },
            }
        end
    end
end)

ls.feature.provider.completion(function (param, action)
    if not param.inLuaDoc then
        return
    end
    local line = param.lineLeft
    local prefix = line:match('^%s*%-%-%-@([%a%-]*)$')
    if not prefix then
        return
    end
    local finish = param.offset
    while param.document.text:sub(finish + 1, finish + 1):match('[%a%-]') do
        finish = finish + 1
    end
    local tags = {
        'alias', 'as', 'async', 'cast', 'class', 'declareclass', 'deprecated', 'diagnostic',
        'enum', 'field', 'generic', 'import', 'meta', 'nodiscard',
        'operator', 'overload', 'param', 'return', 'see', 'tag', 'type', 'vararg', 'version',
    }
    for _, tag in ipairs(tags) do
        if tag:sub(1, #prefix) == prefix then
            action.push {
                label = tag,
                kind = ls.spec.CompletionItemKind.Event,
                textEdit = {
                    start = param.offset - #prefix,
                    finish = finish,
                    newText = tag,
                },
            }
        end
    end
end)

---@param param Feature.Completion.Param
---@param head integer
---@return integer? index
---@return integer? start
---@return integer? finish
local function argumentSlot(param, head)
    local ast, offset = param.snapshot, param.offset
    local _, previous = guide.getRange(ast, head)
    if offset <= previous then return end
    local index, node = 1, ast.next[head]
    local start, finish = offset, offset
    while node do
        local first, last = guide.getRange(ast, node)
        if offset < first then break end
        if offset <= last then
            local kind = ast.kind[node]
            if kind ~= 'cat-name' and kind ~= 'cat-string' and kind ~= 'cat-integer' and kind ~= 'cat-float' and kind ~= 'cat-boolean' then
                return
            end
            start, finish = first, last
            break
        end
        previous = last
        index = index + 1
        node = ast.next[node]
    end
    local separator = param.document.text:sub(previous + 1, start)
    if separator:match(index == 1 and '^%s*<%s*$' or '^%s*,%s*$') then
        return index, start, finish
    end
end

local function pushTypeLiterals(param, action, constraints, start, finish)
    local prefix = param.document.text:sub(start + 1, param.offset)
    local quote = prefix:match("^(['\"])")
    local literals = true
    local function push(label)
        if not label or label:sub(1, #prefix) ~= prefix then return end
        action.push {
            label = label,
            kind = ls.spec.CompletionItemKind.EnumMember,
            textEdit = { start = start, finish = finish, newText = label },
        }
    end
    for _, value in constraints:each() do
        if ls.vm.asType(value)?.type == 'boolean' then
            push('false')
            push('true')
        elseif type(value) == 'string' then
            push(ls.util.viewString(value, quote or "'"))
        elseif type(value) ~= 'table' then
            push(ls.util.viewLiteral(value))
        else
            literals = false
        end
    end
    return literals
end

---@async
local function completeTypeArgument(param, action)
    if not param.lineLeft:find('<', 1, true) then return false end
    local ast = param.snapshot
    for _, node in ipairs(param.sources) do
        local head = ast.first[node]
        if ast.kind[node] ~= 'cat-generic' or not head or ast.kind[head] ~= 'cat-name' then goto continue end
        local index, start, finish = argumentSlot(param, head)
        if not index or not start or not finish then goto continue end
        local constraints = ls.vm.aliasArgumentConstraints(param.vm, param.uri, head, index)
        if constraints then
            return pushTypeLiterals(param, action, constraints, start, finish)
        end
        ::continue::
    end
    return false
end

--- 补全 LuaDoc 中的类名和别名。
ls.feature.provider.completion(function (param, action) ---@async
    if not param.inLuaDoc then
        return
    end
    if completeTypeArgument(param, action) then return end
    local line = param.lineLeft
    local owner, expression = line:match('^%s*%-%-%-@class%s+([%w_%.]+)%s*:%s*(.*)$')
    local seeExpression = line:match('^%s*%-%-%-@see%s+([%w_%.]*)$')
    expression = expression or line:match('^%s*%-%-%-@return%s+(.*)$')
                            or line:match('^%s*%-%-%-@alias%s+[%w_%.]+%s+(.*)$')
                            or line:match('^%s*%-%-%-@field%s+[%w_%.]+%??%s+(.*)$')
    if not expression then
        expression = line:match('^%s*%-%-%-@type%s+(.*)$')
                  or line:match('^%s*%-%-%-@declareclass%s+[%w_]+%s*:%s*([%w_%.]*)$')
                  or line:match('^%s*%-%-%-@param%s+[%w_%.]+%??%s+(.*)$')
                  or seeExpression
    end
    if not expression or expression:find('#', 1, true) then
        return
    end
    local lastSegment = expression:match('([^|,<>]*)$') or expression
    local prefix = not lastSegment:find('[\'"`]') and lastSegment:match('([%w_%.]*)$')
    if not prefix then
        return
    end
    local finish = param.offset
    while isIdentChar(param.document.text:sub(finish + 1, finish + 1)) do
        finish = finish + 1
    end
    local typeNames = param.vm:getTypeCompletionNames(param.uri)
    for name in pairs(typeNames) do
        if name ~= owner and name:sub(1, #prefix) == prefix then
            action.push {
                label = name,
                kind = ls.spec.CompletionItemKind.Class,
                textEdit = { start = param.offset - #prefix, finish = finish, newText = name },
            }
        end
    end
    if seeExpression then
        local typeName, fieldPrefix = seeExpression:match('^(.*)%.([%w_]*)$')
        if typeName and typeNames[typeName] then
            local value, complete = ls.vm.evaluateNamedType(param.vm, param.uri, typeName)
            if complete then
                for name in pairs(ls.vm.getTypeFieldCompletionNames(param.vm, value, param.uri)) do
                    if name:sub(1, #fieldPrefix) == fieldPrefix then
                        action.push {
                            label = name,
                            kind = ls.spec.CompletionItemKind.Field,
                            textEdit = {
                                start = param.offset - #fieldPrefix,
                                finish = finish,
                                newText = name,
                            },
                        }
                    end
                end
            end
        end
    end
end)

--- 补全 cast 注解的变量与字段目标。
ls.feature.provider.completion(function (param, action) ---@async
    if not param.inLuaDoc then
        return
    end
    local line = param.lineLeft
    local indexedReceiver, indexedPrefix = line:match("^%s*%-%-%-@cast%s+(.+)%[['\"]([%w_]*)$")
    if indexedReceiver then
        local receiverOffset = param.offset - #indexedPrefix - 3
        local receiverId
        for node, kind in ipairs(param.snapshot.kind) do
            if kind == 'read' or kind == 'field' or kind == 'index' then
                local _, nodeFinish = guide.getRange(param.snapshot, node)
                if nodeFinish == receiverOffset + 1 then
                    receiverId = node
                end
            end
        end
        local finish = param.offset
        while isIdentChar(param.document.text:sub(finish + 1, finish + 1)) do
            finish = finish + 1
        end
        if receiverId then
            local names, records = param.vm:getFieldCompletionNames(param.uri, receiverId)
            for name in pairs(names) do
                if name:sub(1, #indexedPrefix) == indexedPrefix then
                    local info = metadata.getFieldCompletionMetadata(records[name], param.vm)
                    action.push {
                        label = name,
                        kind = ls.spec.CompletionItemKind.Field,
                        textEdit = { start = param.offset - #indexedPrefix, finish = finish, newText = name },
                        metadata = info,
                    }
                end
            end
        end
        return
    end
    local target = line:match('^%s*%-%-%-@cast%s+(.-)$')
    if not target then
        return
    end
    local finish = param.offset
    while isIdentChar(param.document.text:sub(finish + 1, finish + 1)) do
        finish = finish + 1
    end
    local receiver, prefix = target:match('^(.*)%.([%w_]*)$')
    if receiver then
        local receiverOffset = param.offset - #prefix - 1
        local receiverId = param.document:findSnapshotNode(receiverOffset, 'field')
                        or param.document:findSnapshotNode(receiverOffset, 'index')
                        or param.document:findSnapshotNode(receiverOffset, 'read')
        if receiverId then
            local names, records = param.vm:getFieldCompletionNames(param.uri, receiverId)
            for name in pairs(names) do
                if name:sub(1, #prefix) == prefix then
                    local info = metadata.getFieldCompletionMetadata(records[name], param.vm)
                    action.push {
                        label = name,
                        kind = ls.spec.CompletionItemKind.Field,
                        textEdit = { start = param.offset - #prefix, finish = finish, newText = name },
                        metadata = info,
                    }
                end
            end
        end
        return
    end
    local locals = param.vm:getVisibleLocals(param.uri, param.offset)
    for name in pairs(locals) do
        if matchesWord(name, target) then
            action.push {
                label = name,
                kind = ls.spec.CompletionItemKind.Variable,
                textEdit = { start = param.offset - #target, finish = finish, newText = name },
            }
        end
    end
    local globalNames
    if locals._ENV then
        local value, complete = param.vm:evaluateDeclaration(param.uri, locals._ENV)
        globalNames = {}
        if complete and type(value) == 'table' and getmetatable(value) == nil then
            for name in pairs(value) do
                if type(name) == 'string' then
                    globalNames[name] = true
                end
            end
        end
        if complete then
            for name in pairs(ls.vm.getTypeFieldCompletionNames(param.vm, value, param.uri)) do
                globalNames[name] = true
            end
            local graph = param.vm:getGraph(param.uri)
            for _, write in ipairs(graph?.fieldWrites or {}) do
                if param.snapshot.kind[write.target] == 'read'
                and graph?.environmentBindings[write.target] == locals._ENV
                and write.finish <= param.offset then
                    local environment = graph?.environments[write.target]
                    if type(environment) == 'number' then
                        local writtenBase, resolved = param.vm:evaluate(param.uri, environment)
                        if resolved and rawequal(writtenBase, value) then
                            globalNames[param.snapshot.data[write.target]] = true
                        end
                    end
                end
            end
        end
    else
        globalNames = param.vm:getGlobalCompletionNames()
    end
    for name in pairs(globalNames) do
        if not locals[name] and matchesWord(name, target) then
            local candidates = param.vm:getGlobalCompletionInfo(param.uri, param.offset, name)
            local info = metadata.getGlobalCompletionMetadata(candidates)
            action.push {
                label = name,
                kind = ls.spec.CompletionItemKind.Variable,
                textEdit = { start = param.offset - #target, finish = finish, newText = name },
                metadata = info,
            }
        end
    end
end)

--- 补全 LuaDoc 参数名。
ls.feature.provider.completion(function (param, action)
    if not param.inLuaDoc then
        return
    end
    local line = param.lineLeft
    local prefix = line:match('^%s*%-%-%-@param%s+([%w_%.]*)$')
    if not prefix then
        return
    end
    local annotation
    for node, kind in ipairs(param.snapshot.kind) do
        if kind == 'cat-param' then
            local start, finish = guide.getRange(param.snapshot, node)
            if start <= param.offset and finish <= param.offset
            and param.document.text:sub(finish + 1, param.offset):match('^%s*$') then
                annotation = node
            elseif start <= param.offset and param.offset <= finish then
                annotation = node
            end
        end
    end
    if not annotation then
        return
    end
    local finish = param.offset
    while isIdentChar(param.document.text:sub(finish + 1, finish + 1)) do
        finish = finish + 1
    end
    local names, hasSelf = param.vm:getAnnotationParameterNames(param.uri, annotation)
    if hasSelf and ('self'):sub(1, #prefix) == prefix then
        action.push {
            label = 'self',
            kind = ls.spec.CompletionItemKind.Interface,
            textEdit = { start = param.offset - #prefix, finish = finish, newText = 'self' },
        }
    end
    if prefix == '' and #names > 0 then
        local lines = {}
        for index, name in ipairs(names) do
            lines[index] = name .. ' ${' .. index .. ':any}'
            if index > 1 then
                lines[index] = '---@param ' .. lines[index]
            end
        end
        action.push {
            label = table.concat(names, ', '),
            kind = ls.spec.CompletionItemKind.Snippet,
            insertText = table.concat(lines, '\n'),
            insertTextFormat = 2,
        }
    end
    for _, name in ipairs(names) do
        if name:sub(1, #prefix) == prefix then
            action.push {
                label = name,
                kind = ls.spec.CompletionItemKind.Interface,
                textEdit = { start = param.offset - #prefix, finish = finish, newText = name },
            }
        end
    end
end)

ls.feature.provider.completion(function (param, action)
    if not param.inLuaDoc then
        return
    end
    local codes = param.lineLeft:match('^%s*%-%-%-@diagnostic%s+[%a%-]+%s*:%s*([%w_%,%s%-%*]*)$')
    if not codes then
        return
    end
    local prefix = codes:match('([%w_%-%*]*)$')
    local finish = param.offset
    local text = param.document.text
    while text:sub(finish + 1, finish + 1):match('[%w_%-%*]') do
        finish = finish + 1
    end
    local used = {}
    for code in codes:gmatch('([%w_%-%*]+)%s*,') do
        used[diagnostic.canonicalName(code)] = true
    end
    local function push(code)
        code = diagnostic.canonicalName(code)
        if code:sub(1, #prefix) == prefix and not diagnostic.matchesAny(used, code) then
            used[code] = true
            action.push {
                label = code,
                kind = ls.spec.CompletionItemKind.Value,
                textEdit = { start = param.offset - #prefix, finish = finish, newText = code },
            }
        end
    end
    for code in pairs(diagnostic.diagnosticDatas) do
        push(code)
    end
    for code in pairs(require 'feature.diagnostic.syntax-codes') do
        push(code)
    end
    local names = require 'metaprogram.registry'.diagnosticNames(param.vm)
    for code in pairs(names) do
        push(code)
    end
end)
