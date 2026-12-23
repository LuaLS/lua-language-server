local guide = require 'parser.guide'

---@async
---@param param Feature.Hover.Param
---@param binding integer
---@return VM.Value?
local function linkedValue(param, binding)
    local value, complete = param.vm:evaluateDeclaration(param.uri, binding)
    if not complete then return nil end
    local narrowed, matches = ls.vm.filterTruth(value, true)
    if matches and not rawequal(narrowed, value) then return narrowed end
    return nil
end

---@param param Feature.Hover.Param
---@param source integer
---@return string
local function sourceText(param, source)
    local ast = param.snapshot
    if ast.kind[source] == 'read' then
        local offset = guide.getRange(ast, source)
        local row = param.document.positionConverter:offsetToPosition(offset)
        return ~'Narrowed by the check of `{}` on line {}.' % { ast.data[source], row + 1 }
    end
    return ~'Narrowed by the check of `{}`.' % { ast.data[source] }
end

---@async
---@param param Feature.Hover.Param
---@param fact VM.FlowCallComparison
---@return integer? binding
---@return string? text
local function tagValue(param, fact)
    local binding, before, after = ls.vm.previewTagComparison(param.vm, param.uri, fact)
    if not binding then return nil end
    local text = param.preview:view(ls.vm.displayValue(after), true)
    if text == param.preview:view(ls.vm.displayValue(before), true) then return nil end
    return binding, text
end

---@async
---@param param Feature.Hover.Param
---@param facts VM.FlowCallComparison[]
---@return integer?
local function tagSource(param, facts)
    local source
    for _, fact in ipairs(facts) do
        if fact.tag and tagValue(param, fact) then
            if source then
                local graph = assert(param.vm:getGraph(param.uri))
                local first = graph.definitions[source] or source
                local other = graph.definitions[fact.tag] or fact.tag
                if first ~= other then return nil end
                source = first
            else
                source = fact.tag
            end
        end
    end
    return source
end

--- 说明局部条件影响的绑定，或当前读点所依赖的判断。
---@param param Feature.Hover.Param
---@param read VM.FlowRead
---@param name string
---@return string?
return function (param, read, name) ---@async
    local ast = param.snapshot
    local lines = {}
    local source = read.impliedBy
    if source and read.root and linkedValue(param, read.root) then
        lines[1] = sourceText(param, source)
    elseif read.callComparisons then
        local tag = tagSource(param, read.callComparisons)
        if tag then lines[1] = sourceText(param, tag) end
    end
    local test = read.tagTest
    if test then
        local binding, text = tagValue(param, test)
        if binding then
            local target = ast.data[binding]
            local visible = param.vm:getVisibleLocals(param.uri, param.offset)
            if visible[target] == binding then
                local message = test.equal and ~'When `{}` equals `{}`, `{}` narrows to `{}`.'
                             or ~'When `{}` differs from `{}`, `{}` narrows to `{}`.'
                lines[#lines+1] = message % { name, param.preview:view(test.value, true), target, text }
            end
        end
    end
    if read.implies then
        local visible = param.vm:getVisibleLocals(param.uri, param.offset)
        for _, binding in ipairs(read.implies) do
            local target = ast.data[binding]
            local narrowed = visible[target] == binding and linkedValue(param, binding)
            if narrowed then
                local text = param.preview:view(ls.vm.displayValue(narrowed), true)
                lines[#lines+1] = ~'When `{}` is truthy, `{}` narrows to `{}`.' % { name, target, text }
            end
        end
    end
    if #lines > 0 then return table.concat(lines, '\n\n') end
end
