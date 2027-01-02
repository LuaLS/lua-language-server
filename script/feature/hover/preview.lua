local docs = require 'feature.documentation'
local classField = require 'vm.class-field'

---@class Feature.Hover.Preview
---@field level integer
---@field maxLevel integer
---@field fields integer
---@field types integer
local M = {}
M.__index = M

--- 为一次悬浮创建独立的预览状态。
---@param scope Scope
---@param uri Uri
---@param level? integer
---@return Feature.Hover.Preview
function M.create(scope, uri, level)
    return setmetatable({
        level = math.max(0, type(level) == 'number' and math.tointeger(level) or 1),
        maxLevel = 0,
        fields = scope.config:get(uri, 'Lua.hover.previewFields'),
        types = scope.config:get(uri, 'Lua.hover.maxTypes'),
    }, M)
end

local function visibleCount(count, limit, level)
    local last = limit < 0 and 1 or math.ceil(math.sqrt(count / limit))
    if level >= last then return count, last end
    if level <= 0 then return 0, last end
    return limit * level * level, last
end

--- 取得本级最多可见的字段数，不提前修改可展开的层级。
---@return integer
function M:fieldLimit()
    if self.fields == 0 then return 0 end
    return (visibleCount(math.maxinteger, self.fields, self.level))
end

--- 按详情级别计算展示数量，记录仍有内容可展开的最高级别。
---@param count integer
---@param limit integer
---@param offset? integer
---@return integer
function M:count(count, limit, offset)
    if count == 0 or limit == 0 then return 0 end
    offset = offset or 0
    local visible, last = visibleCount(count, limit, self.level - offset)
    self.maxLevel = math.max(self.maxLevel, last + offset)
    return visible
end

--- 按当前层级的显示文本去重，保留空值，遇到首个放不下的新成员后停止渲染。
---@async render
---@param union VM.Union
---@param render fun(member?: VM.Value): string
---@param offset? integer
---@return string
function M:union(union, render, offset)
    local max = self.types == 0 and 1 or self.types
    local visible = union.n
    if max > 0 and visible > max then
        visible = visibleCount(visible, max, math.max(1, self.level - (offset or 0)))
    end
    local names, seen = {}, {}
    local used, remaining = 0, 0
    local maybeNil = false
    for _, member in union:each() do
        if member == nil then
            names[#names+1] = 'nil'
        elseif union.speculative and ls.vm.isNilMember(member) then
            maybeNil = true
        elseif remaining > 0 then
            remaining = remaining + 1
        else
            local level = self.maxLevel
            local name = render(member)
            if not seen[name] and used == visible then
                self.maxLevel = level
                remaining = 1
            elseif not seen[name] then
                seen[name] = true
                used = used + 1
                names[#names+1] = name
            end
        end
    end
    if remaining > 0 then
        self:count(used + remaining, max, offset)
        names[#names+1] = '...(+{})' % { remaining }
    end
    if maybeNil then return ls.vm.viewMaybeOptional(union, names) end
    return table.concat(names, ' | ')
end

local tableKeyOrder = {
    number   = 1,
    string   = 2,
    boolean  = 3,
    ['function'] = 4,
    table    = 5,
}

local function fieldsText(entries, remaining, multiline)
    if remaining > 0 then entries[#entries+1] = '...(+{})' % { remaining } end
    if #entries == 0 then return '{}' end
    if multiline and #entries > 1 then
        return '{\n    ' .. table.concat(entries, ',\n    ') .. ',\n}'
    end
    return '{ ' .. table.concat(entries, ', ') .. ' }'
end

---@alias Feature.Hover.TableRead { context: VM.Evaluation, uri: Uri, node: integer, seen: table<table, true>, partial?: table }

--- 按字段结构展示普通表值；非普通表返回 nil。
---@async
---@param value? VM.Value
---@param preview Feature.Hover.Preview
---@param read? Feature.Hover.TableRead
---@param nested? boolean
---@return string?
local function viewTableStructure(value, preview, read, nested)
    if type(value) ~= 'table' or getmetatable(value) ~= nil then
        return nil
    end
    if preview.fields == 0 then return 'table' end
    local fields, optional
    if read then
        if read.seen[value] then return '{ ... }' end
        read.seen[value] = true
        fields, optional = ls.vm.tablePreviewFields(read.context, read.uri, read.node, value, value == read.partial)
        if not fields then return 'table' end
    else
        fields = value
    end
    local keys = {}
    for key in pairs(fields) do
        keys[#keys+1] = key
    end
    table.sort(keys, function (left, right)
        local leftKind = ls.vm.isFunctionSignature(left) and 'function' or type(left)
        local rightKind = ls.vm.isFunctionSignature(right) and 'function' or type(right)
        local leftRank, rightRank = tableKeyOrder[leftKind] or 6, tableKeyOrder[rightKind] or 6
        if leftRank ~= rightRank then
            return leftRank < rightRank
        end
        if type(left) == 'string' and type(right) == 'string' then
            if read then return ls.util.stringLess(left, right) end
            return left < right
        end
        if type(left) == 'number' and type(right) == 'number' then
            return left < right
        end
        if type(left) == 'boolean' and type(right) == 'boolean' then
            return not left and right
        end
        return false
    end)
    local count = preview:count(#keys, preview.fields)
    if #keys > 0 and count == 0 then return 'table' end
    local entries = {}
    for i = 1, count do
        local key = keys[i]
        local label = type(key) == 'string' and key:match('^[%a_][%w_]*$')
                   or '[' .. ls.vm.viewValue(key, true) .. ']'
        local member = fields[key]
        local text
        if read and not ls.vm.isFunctionSignature(member) then
            text = viewTableStructure(member, preview, read, true)
        elseif type(member) == 'table' and getmetatable(member) == nil and not next(member) then
            text = '{}'
        end
        entries[i] = '{}{}: {}' % { label, optional?[key] and '?' or '', text or preview:compact(member, true) }
    end
    return fieldsText(entries, #keys - count, not nested)
end

--- 只展开当前读点可见的普通表字段，独立处理无法完整求值的成员。
---@async
---@param vm VM
---@param uri Uri
---@param node integer
---@param value? VM.Value
---@param complete boolean
---@return string
function M:viewRead(vm, uri, node, value, complete)
    if complete and (type(value) ~= 'table' or getmetatable(value) ~= nil or ls.vm.isFunctionSignature(value)) then
        return self:view(value, true)
    end
    return vm:withEvaluation(function (context) ---@async
        if complete and type(value) == 'table' and not next(value) then
            local index = ls.vm.loopArray(context, uri, node, value)
                       or ls.vm.instanceIndex(context, uri, node, value)
            if index then return self:view(index, true) end
        end
        local partial = not complete and ls.vm.previewTableInitializer(context, uri, node) or nil
        if not complete and not partial then return 'any' end
        return viewTableStructure(partial or value, self, {
            context = context, uri = uri, node = node, seen = {}, partial = partial,
        }) or 'table'
    end)
end

---@async
---@param preview Feature.Hover.Preview
---@param abstract VM.Type
---@param seen table<table|string, true>
---@param multiline boolean
---@param singleQuoted? boolean
---@param offset? integer
---@return string
local function viewRecord(preview, abstract, seen, multiline, singleQuoted, offset)
    if seen[abstract] then return '{ ... }' end
    local fields = abstract.fields or {}
    local indexers = abstract.indexers or {}
    local tuple = abstract.tuple
    local size = #fields + #indexers + (abstract.indexer and 1 or 0) + (tuple?.n or 0)
    if size == 0 then return ls.vm.viewValue(abstract, singleQuoted) end
    local covered = #fields > 0 and not abstract.indexer and not abstract.indexers
    for _, field in ipairs(fields) do
        if not seen[field] then covered = false end
    end
    if covered then return '{ ... }' end
    local count = preview:count(size, preview.fields, offset)
    if count == 0 then return 'table' end
    seen[abstract] = true
    for _, field in ipairs(fields) do
        seen[field] = true
    end
    ---@async
    local function viewMember(member)
        return preview:compact(member, singleQuoted, offset, seen)
    end
    local entries = {}
    local indexer = abstract.indexer
    if indexer then
        entries[1] = '[{}]: {}' % { viewMember(indexer[1]), viewMember(indexer[2]) }
    end
    for _, field in ipairs(indexers) do
        if #entries >= count then break end
        entries[#entries+1] = '[{}]: {}' % { viewMember(field.key), viewMember(field.value) }
    end
    if tuple then
        for index = 1, math.min(count - #entries, tuple.n) do
            entries[#entries+1] = '[{}]: {}' % { index, viewMember(tuple[index]) }
        end
    end
    for _, field in ipairs(docs.orderedFields(fields)) do
        if #entries >= count then break end
        entries[#entries+1] = '{}{}: {}' % {
            ls.vm.viewFieldName(field.name, singleQuoted),
            field.optional and '?' or '',
            viewMember(field.value),
        }
    end
    return fieldsText(entries, size - count, multiline)
end

--- 在内联类型中沿用所在预览的层级和递归边界。
---@async
---@param value? VM.Value
---@param singleQuoted? boolean
---@param offset? integer
---@param seen? table<table|string, true>
---@return string
function M:compact(value, singleQuoted, offset, seen)
    if type(value) ~= 'table' then return ls.vm.viewValue(value, singleQuoted) end
    if ls.vm.isSpeculative(value) then
        if ls.vm.asType(value)?.type == 'any' then return 'any' end
        return self:compact(ls.vm.speculativeBase(value), singleQuoted, offset, seen) .. '~'
    end
    local abstract = ls.vm.asType(value)
    if abstract?.aliases and not seen?[abstract.type] then
        local displayed = ls.vm.displayValue(value)
        if not rawequal(displayed, value) then
            seen = seen or {}
            seen[abstract.type] = true
            local text = self:compact(displayed, singleQuoted, offset, seen)
            seen[abstract.type] = nil
            return text
        end
    end
    if abstract and abstract.type == 'table' and not abstract.arguments and not abstract.tuple
    and not abstract.array and (abstract.fields or abstract.indexer or abstract.indexers) then
        return viewRecord(self, abstract, seen or {}, false, singleQuoted, offset)
    end
    local union = ls.vm.asUnion(value)
    local array = abstract?.array
    local arguments = abstract?.arguments
    if not union and not array and not arguments then return ls.vm.viewValue(value, singleQuoted) end
    seen = seen or {}
    if seen[value] then return abstract?.type or 'table' end
    seen[value] = true
    ---@async
    local function render(member)
        return self:compact(member, singleQuoted, offset, seen)
    end
    local text
    if union then
        text = self:union(union, render, offset)
    elseif array then
        local element = render(array[1])
        text = ls.vm.viewArrayElement(array[1], element) .. '[]'
    elseif arguments and arguments.n > 0 then
        local entries = {}
        for i = 1, arguments.n do entries[i] = render(arguments[i]) end
        text = '{}<{}>' % { assert(abstract).type, table.concat(entries, ', ') }
    else
        text = ls.vm.viewValue(value, singleQuoted)
    end
    seen[value] = nil
    return text
end

--- 按当前悬浮级别展示变量的类型与字段。
---@async
---@param value? VM.Value
---@param complete boolean
---@param tableRead? boolean
---@return string
function M:view(value, complete, tableRead)
    if not complete then return 'any' end
    if ls.vm.isFunctionSignature(value) then return 'function' end
    if ls.vm.isSpeculative(value) then
        if ls.vm.asType(value)?.type == 'any' then return 'any' end
        return self:view(ls.vm.speculativeBase(value), true, tableRead) .. '~'
    end
    local union = ls.vm.asUnion(value)
    if union then
        return self:union(union, function (member) ---@async
            return self:view(member, true)
        end)
    end
    local structured = viewTableStructure(value, self)
    if structured then return structured end
    local abstract = ls.vm.asType(value)
    if abstract and abstract.type == 'table' and not abstract.arguments and not abstract.array
    and (not abstract.tuple or abstract.fields or tableRead) then
        return viewRecord(self, abstract, {}, true, true)
    end
    return self:compact(value, true)
end

--- 展示当前详情级别下的类字段。
---@async
---@param items Feature.Hover.Item[]
---@param name string
---@param fields { name: string, value?: VM.Value, view?: string, singleQuoted?: boolean }[]
function M:appendClass(items, name, fields)
    local count = self:count(#fields, self.fields)
    if count == 0 and #fields > 0 and #items > 0 then return end
    local lines = { '(class) ' .. name }
    if count > 0 then
        local sorted = docs.orderedFields(fields)
        lines[1] = lines[1] .. ' {'
        for i = 1, count do
            local field = sorted[i]
            local view = field.view or self:compact(field.value, field.singleQuoted)
            lines[#lines+1] = '    {}: {},' % { ls.vm.viewFieldName(field.name, true), view }
        end
        if count < #fields then lines[#lines+1] = '    ...(+{})' % { #fields - count } end
        lines[#lines+1] = '}'
    end
    items[#items+1] = { label = table.concat(lines, '\n') }
end

--- 追加类或别名的结构展示行。
---@async
---@param items Feature.Hover.Item[]
---@param vm VM
---@param uri Uri
---@param value? VM.Value
---@param instance? boolean
---@param title? string
function M:pushClassView(items, vm, uri, value, instance, title)
    if instance then value = ls.vm.accessValue(value) end
    local abstract = ls.vm.asType(value)
    if not abstract or not abstract.classes then
        return
    end
    local classes = abstract.classes
    local name = title or abstract.classIntersection and ls.vm.viewValue(abstract) or abstract.type
    if self.fields == 0 then
        if not instance then items[#items+1] = { label = '(class) ' .. name } end
        return
    end
    local fields
    if instance then
        fields = classField.previewInstance(vm, abstract, self:fieldLimit(), self.level == 1 and self.fields > 0)
    else
        fields = vm:getHoverClassFields(uri, classes, abstract.arguments)
    end
    self:appendClass(items, name, fields or {})
end

return M
