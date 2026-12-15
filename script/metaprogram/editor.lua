local registry = require 'metaprogram.registry'
local guide = require 'parser.guide'
local parser = require 'parser'
local M = {}

local common = {
    cache = 'table', scriptDir = 'string', document = 'Document', workspace = 'Workspace',
    path = 'Path', markdown = 'Markdown', string = 'table', math = 'table', table = 'table',
    utf8 = 'table', assert = 'function', error = 'function', pairs = 'function', ipairs = 'function',
    type = 'function', next = 'function', select = 'function', tonumber = 'function', tostring = 'function',
}
local inputs = {
    diagnostic = {
        push = 'fun(range: Range, message: string): Diagnostic',
        callsWithTag = 'fun(name: string): fun(): Call, Tag',
        callsWithType = 'fun(name: string): fun(): Call, integer',
        functionsWithTag = 'fun(name: string): fun(): Node, Tag',
        moduleReturns = 'fun(): fun(): Node',
    },
    hover = { offset = 'integer', node = 'Node?', push = 'fun(value: string|Markdown, range?: Range)' },
    definition = { offset = 'integer', node = 'Node?', push = 'fun(target: Range, origin?: Range)' },
}
local fields = {
    workspace = {
        readServerText = 'fun(path: string): string?',
        readDiskBytes = 'fun(path: string): string?',
    },
    document = { dir = 'string', text = 'string', range = 'fun(start: integer, finish: integer): Range?' },
    node = {
        viewLiteral = 'fun(): string|number|boolean|nil', viewCode = 'fun(): string?', range = 'fun(): Range',
        codeRange = 'fun(first: integer, last: integer): Range?', literalRange = 'fun(first: integer, last: integer): Range?',
        literalSource = 'fun(): Node?', asString = 'fun(): Node?', each = 'fun(): fun(): Node', every = 'function',
    },
    markdown = {
        text = 'function', bold = 'function', code = 'function', block = 'function',
        concat = 'function', link = 'function', links = 'table',
    },
    path = { join = 'function', normalize = 'function', dirname = 'function', basename = 'function',
        isAbsolute = 'function', extname = 'function' },
}
local call = { arg = 'fun(key: integer|string): Node?, integer?', argCount = 'fun(): integer, number' }
local callTip = '无法确定上界时，max 为 math.huge，请勿直接用作 for 循环上限。'

local aliasInputs = {
    value = {
        args = 'table', value = 'function', moduleReturn = 'function', type = 'function',
        member = 'function', signature = 'function', array = 'function', fields = 'function',
        optional = 'function', record = 'function',
    },
    hover = { node = 'Node', text = 'string', findModules = 'function' },
    completion = { node = 'Node', text = 'string', prefix = 'string', completeModules = 'function', kind = 'table' },
    definition = { node = 'Node', text = 'string', findModules = 'function', definition = 'function' },
}
local aliasEditors = setmetatable({}, { __mode = 'k' })

local function active(vm, uri, offset)
    for _, entry in ipairs(vm.meta?.files[uri] or {}) do
        local block = entry.block
        if not block.problem and block.finish <= offset and offset <= block.bodyStart + #block.body then
            return entry
        end
    end
    local ast = vm.files[uri]
    if not ast or not ast.customOffsets then return nil end
    for id, sections in pairs(ast.customOffsets) do
        for event, start in pairs(sections) do
            local body = event == 'value' and ast.data[id] or ast.customSections[id]?[event]
            if body and start <= offset and offset <= start + #body then
                local editors = aliasEditors[ast] or {}
                aliasEditors[ast] = editors
                editors[start] = editors[start] or { uri = uri, block = {
                    kind = 'alias', event = event, finish = start, bodyStart = start, body = body,
                } }
                return editors[start]
            end
        end
    end
    return nil
end

local function context(entry)
    if not entry.editor then
        local vm = ls.vm.create(false)
        local ast = parser.parse(entry.block.body)
        vm:publish(entry.uri, ast)
        entry.editor = vm
    end
    return entry.editor
end

local function addParameters(block, result)
    local signature = block.signature
    if not signature then return end
    local cursor = 1
    for _, name in ipairs(block.parameters) do
        local start, finish = signature:find(name, cursor, true)
        if start and finish then
            local declared = signature:match('^%s*%??:%s*([^,]+)', finish+1)
            local pos = block.finish + 1 + start - 1
            result[name] = { label = name .. ': ' .. (declared or 'any'), start = pos, finish = pos+#name }
            cursor = finish+1
        end
    end
end

local function visible(vm, entry, offset, receiver)
    local block, uri = entry.block, entry.uri
    local bodyOffset = offset - block.bodyStart
    local options = bodyOffset < 0
    local result = {}
    local function api(values)
        for name, signature in pairs(values or {}) do
            result[name] = { label = name .. ': ' .. signature, detail = name == 'argCount' and callTip or nil }
        end
    end
    if receiver then
        if not options and block.kind ~= 'const' then
            if block.event and receiver == 'c' then
                api(aliasInputs[block.event])
            elseif fields[receiver] then
                api(fields[receiver])
            else
                api(fields.node)
                if block.kind == 'diagnostic' then api(call) end
            end
        end
        return result
    end
    if block.kind ~= 'const' then
        local all = registry.get(vm)
        if not options then
            api(common)
            api(inputs[block.kind])
            if block.event then
                api { c = 'table' }
                if block.event == 'value' then
                    api { args = 'table', value = 'function', moduleReturn = 'function' }
                end
            end
        end
        local function collect(group)
            for name in pairs(group) do
                local def = registry.lookup(vm, uri, name)
                if def and def.exports then
                    local start = def.block.body:find('%f[%w_]' .. name .. '%f[^%w_]%s*=')
                    local pos = def.block.bodyStart + (start or 1) - 1
                    result[name] = { label = name .. ': ' .. type(def.exports[name]),
                        uri = def.uri, start = pos, finish = pos + #name }
                elseif def and not options then
                    result[name] = { label = 'function ' .. name .. '(' .. def.block.signature .. ')',
                        uri = def.uri, start = def.block.start, finish = def.block.finish, callable = true }
                end
            end
        end
        if all then
            collect(all.constants)
            if not options then collect(all.functions) end
        end
    end
    if not options then
        addParameters(block, result)
        local inner = context(entry)
        local ast = inner.files[uri]
        if block.kind == 'const' then
            for name in pairs(entry.exports or {}) do
                local start = block.body:find('%f[%w_]' .. name .. '%f[^%w_]%s*=')
                if start and start <= bodyOffset then
                    local pos = block.bodyStart + start - 1
                    result[name] = { label = name, start = pos, finish = pos+#name }
                end
            end
        end
        for name, id in pairs(inner:getVisibleLocals(uri, bodyOffset)) do
            local start, finish = guide.getRange(ast, id)
            local value, complete = inner:evaluateDeclaration(uri, id)
            local label = complete and ls.vm.viewBoundValue(value) or 'unknown?'
            result[name] = { label = 'local ' .. name .. ': ' .. label,
                start = block.bodyStart + start, finish = block.bodyStart + finish }
        end
    end
    return result
end

local function target(param)
    local offset = param.offset
    local entry = active(param.vm, param.uri, offset)
    if not entry then return end
    local text = param.document.text
    local left = text:sub(entry.block.finish + 1, offset)
    local prefix = left:match('[%w_]*$') or ''
    local first = offset - #prefix
    local last = text:match('^[%w_]*()', offset+1) - 1
    local receiver = left:sub(1, #left-#prefix):match('([%a_][%w_]*)[.:]$')
    return visible(param.vm, entry, offset, receiver), first, last, prefix
end

--- 在块内仅补全该入口可见的元编程名字。
---@param param Feature.Completion.Param
---@param action table
function M.complete(param, action)
    local symbols, first, last, prefix = target(param)
    if not symbols then return end
    for name, info in pairs(symbols) do
        if name:sub(1, #prefix) == prefix then
            action.push {
                label = name, detail = info.label, documentation = info.detail,
                kind = info.callable and ls.spec.CompletionItemKind.Function or ls.spec.CompletionItemKind.Variable,
                textEdit = { start = first, finish = last, newText = name },
            }
        end
    end
end

--- 返回当前元编程名字的签名及其在原始文档中的范围。
---@param param table
---@return table?
---@return integer?
---@return integer?
function M.symbol(param)
    local symbols, first, last = target(param)
    if not symbols then return nil end
    return symbols[param.document.text:sub(first+1, last)], first, last
end

return M
