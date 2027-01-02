local guide = require 'parser.guide'
local metadata = require 'feature.completion.metadata'
local related = require 'feature.related-slots'
local constructorFields = require 'vm.constructor-fields'

---@param name string
---@param quote string
---@return string
local function escape(name, quote)
    local escaped = name:gsub('[%c\\' .. quote .. ']', function (char)
        if char == '\\' or char == quote then
            return '\\' .. char
        end
        return '\\{%03d}' % { char:byte() }
    end)
    return ls.util.escapeInvalidUtf8(escaped)
end

--- 为不能直接写作标识符的字段生成短字符串。
---@param name string
---@return string
local function quoted(name)
    return "'" .. escape(name, "'") .. "'"
end

--- 收集当前构造式仍可填写的键和可选标记。
---@async
---@param param Feature.Completion.Param
---@param sources integer[]
---@param tableNode integer
---@return table<string, true> names
---@return table<string, boolean> optional
---@return boolean recordOnly
local function constructorChoices(param, sources, tableNode)
    local ast = param.snapshot
    local expected, complete = ls.feature.helper.getTableAssignmentType(param.vm, param.uri, ast, sources, tableNode)
    local fields, recordOnly
    if complete then fields, recordOnly = constructorFields(param.vm, expected, param.uri, tableNode) end
    local names, optional
    if fields then
        names, optional, recordOnly = {}, {}, recordOnly == true and #fields > 0
        for _, field in ipairs(fields) do
            names[field.name] = true
            optional[field.name] = field.optional == true
        end
    else
        names, optional, recordOnly = param.vm:getTableArgumentCompletionFields(param.uri, tableNode, param.offset)
    end
    local field = ast.first[tableNode]
    while field do
        local fieldStart, fieldFinish = guide.getRange(ast, field)
        if not (fieldStart <= param.offset and param.offset <= fieldFinish) then
            if ast.kind[field] == 'table-name' then
                names[ast.data[field]] = nil
            elseif ast.kind[field] == 'table-index' then
                local key = ast.first[field]
                if ast.kind[key] == 'string' then
                    names[ast.data[key]] = nil
                end
            end
        end
        field = ast.next[field]
    end
    return names, optional, recordOnly
end

---@param ast LuaParser.Ast
---@param sources integer[]
---@return integer? key
---@return integer? receiver
---@return integer? tableNode
local function stringKey(ast, sources)
    local key, constructor
    for _, node in ipairs(sources) do
        local kind = ast.kind[node]
        if kind == 'string' then
            key = node
        elseif key then
            if kind == 'field' or kind == 'safe-field' then
                local receiver = ast.first[node]
                if receiver and ast.next[receiver] == key then return key, receiver end
                return nil
            elseif kind == 'table-index' then
                if ast.first[node] ~= key then return nil end
                constructor = true
            elseif kind == 'table' and constructor then
                return key, nil, node
            end
        end
    end
end

--- 只在方括号直接包含短字符串键时替换引号内的内容。
---@async
---@param param Feature.Completion.Param
---@param action Feature.ProviderActions<CompletionItem>
local function complete(param, action)
    if param.inComment then return end
    local ast, text = param.snapshot, param.document.text
    local key, receiver, tableNode = stringKey(ast, param.sourcesAtCursor)
    if not key then return end
    local first, last = guide.getRange(ast, key)
    local delimiter = text:sub(first + 1, first + 1)
    if delimiter ~= '"' and delimiter ~= "'" then return end
    local start, finish, prefix, quote = ls.feature.helper.moduleNamePrefix(ast, key, text, param.offset)
    if not start or not finish or not prefix or not quote then return end
    local names, records, branches
    if receiver then
        local owners
        names, records, owners = param.vm:getFieldCompletionList(param.uri, receiver)
        branches = related.fields(param.vm, param.uri, receiver, owners)
    elseif tableNode then
        names = constructorChoices(param, param.sourcesAtCursor, tableNode)
    else
        return
    end
    action.skip()
    local closed = finish < last
    local path
    if receiver then
        local from, to = guide.getRange(ast, receiver)
        path = text:sub(from + 1, to)
    end
    local raw = text:sub(start + 1, param.offset)
    local hasEscape = raw:find('\\', 1, true)
    for name in pairs(names) do
        local matches = name:sub(1, #prefix) == prefix
        if not matches and not hasEscape then goto nextName end
        local escaped = escape(name, quote)
        if not matches and escaped:sub(1, #raw) ~= raw then goto nextName end
        local info
        if records and path then
            info = metadata.getFieldCompletionMetadata(records[name], param.vm)
            info.memberName = name
            info.branch = branches?[name]
            info.symbol = '(field) ' .. path .. '[' .. quote .. escaped .. quote .. ']'
        end
        action.push {
            label = escaped ~= '' and escaped or quote .. quote,
            kind = receiver and ls.spec.CompletionItemKind.Field or ls.spec.CompletionItemKind.Property,
            textEdit = { start = start, finish = finish, newText = closed and escaped or escaped .. quote },
            metadata = info,
        }
        ::nextName::
    end
end

return {
    quoted = quoted,
    constructorChoices = constructorChoices,
    complete = complete,
}
