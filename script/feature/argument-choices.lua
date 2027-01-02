local signatureOverload = require 'vm.signature-overload'
local M = {}

---@class Feature.ArgumentChoice
---@field spelling? string
---@field preferred? boolean
---@field append? boolean
---@field notes? table<string, true>

---@class Feature.ArgumentChoices
---@field hasDefault? boolean
---@field numeric? boolean
---@field literals table<string|number|boolean, Feature.ArgumentChoice>
---@field codes table<string, Feature.ArgumentChoice>

---@param choices Feature.ArgumentChoices
---@param ast LuaParser.Ast
---@param node integer
---@param note? string
local function collectChoices(choices, ast, node, note)
    local kind = ast.kind[node]
    if kind == 'cat-union' or kind == 'cat-intersection' or kind == 'cat-subtract'
    or kind == 'cat-optional' or kind == 'cat-maybe' or kind == 'cat-paren' or kind == 'cat-described' then
        if kind == 'cat-described' then note = ast.data[node] end
        local child = ast.first[node]
        while child do
            collectChoices(choices, ast, child, note)
            child = ast.next[child]
        end
        return
    end
    local marker = ast.candidateMarkers?[node]
    local numeric = kind == 'cat-integer' or kind == 'cat-float'
    local spelling = ast.numberSpellings?[node]
    if spelling or kind == 'cat-float' then choices.numeric = true end
    if not note and not marker and not spelling then return end
    local options = choices.literals
    local key = ast.data[node]
    if kind == 'cat-name' and type(key) == 'string' then
        options = choices.codes
        key = key:match('^`([^`]+)`$')
    elseif kind ~= 'cat-string' and not numeric and kind ~= 'cat-boolean' then
        return
    end
    if key == nil then return end
    local choice = options[key] or {}
    options[key] = choice
    choice.spelling = choice.spelling or spelling
    if marker == '>' then
        choices.hasDefault = true
        choice.preferred = true
    end
    if marker == '+' and kind == 'cat-string' then choice.append = true end
    if note then
        choice.notes = choice.notes or {}
        choice.notes[note] = true
    end
end

--- 汇总同一候选在匹配声明中的说明。
---@param choice? Feature.ArgumentChoice
---@return string?
function M.notes(choice)
    if not choice?.notes then return nil end
    return table.concat(ls.util.getTableKeys(choice.notes, ls.util.stringLess), '\n\n')
end

--- 按参数位置和其他实参收集可选值，编辑时忽略当前实参的类型。
---@async
---@param param Feature.Completion.Param|Feature.Hover.Param
---@param call integer
---@param index integer
---@param editing boolean
---@param path? (string|number|boolean)[]
---@return VM.ValuePack?
---@return Feature.ArgumentChoices?
---@return boolean?
function M.atCall(param, call, index, editing, path)
    local ast = param.snapshot
    local callee = ast.first[call]
    if not callee then return nil end
    ---@type Feature.ArgumentChoices
    local choices = { literals = {}, codes = {} }
    local function onSource(source, node)
        collectChoices(choices, source, node)
    end
    local values, complete = param.vm:withEvaluation(
        signatureOverload.evaluateCallParameterValues, param.uri, ast, call, index, editing and index or nil, nil, onSource
    )
    local callable, callableComplete = param.vm:evaluate(param.uri, callee)
    local fromFieldOverload = index >= 2
        and (ast.kind[callee] == 'field' or ast.kind[callee] == 'method'
          or ast.kind[callee] == 'safe-field' or ast.kind[callee] == 'safe-method')
        and ls.vm.isOverloadSet(callable)
    if (not callableComplete or not ls.vm.isFunctionSignature(callable))
    and (not complete or values?.n == 0)
    and (ast.kind[callee] == 'field' or ast.kind[callee] == 'method'
      or ast.kind[callee] == 'safe-field' or ast.kind[callee] == 'safe-method') then
        local receiver = ast.first[callee]
        local key = receiver and ast.next[receiver]
        local classUri, classNode
        if receiver then
            classUri, classNode = param.vm:getClassTypeDeclaration(param.uri, receiver)
        end
        if classUri and classNode and ast.kind[key] == 'field-name' then
            local classValue = ls.vm.createType('class', { {
                uri = classUri,
                node = classNode,
                filename = classUri:match('[^/\\]+$') or classUri,
            } })
            local fieldCallable, resolved = ls.vm.evaluateTypeField(param.vm, classValue, ast.data[key], param.uri)
            if resolved then
                fromFieldOverload = fromFieldOverload or index >= 2
                    and ls.vm.isOverloadSet(fieldCallable)
                values, complete = param.vm:withEvaluation(
                    signatureOverload.evaluateCallParameterValues,
                    param.uri, ast, call, index, editing and index or nil, fieldCallable, onSource
                )
            end
        end
    end
    if not complete or not values then return nil end
    path = path or {}
    for position = 1, values.n do
        local value, resolved = values[position], true
        for _, key in ipairs(path) do
            value, resolved = ls.vm.evaluateTypeField(param.vm, value, key, param.uri)
            if not resolved then break end
        end
        if resolved then
            values[position] = ls.vm.expandArgumentAliases(value, onSource)
        else
            values[position] = nil
        end
    end
    return values, choices, fromFieldOverload
end

return M
