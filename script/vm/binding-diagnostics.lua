local guide = require 'parser.guide'

---@class VM.BindingScope
---@field parent? VM.BindingScope
---@field labels table<string, VM.BindingLabel>
---@field gotos VM.BindingJump[]

---@alias VM.BindingLabel { node: integer, statement: integer, locals: integer[] }
---@alias VM.BindingJump { node: integer, name: string, scope: VM.BindingScope, locals: integer[] }
---@alias VM.GlobalDeclarations { names: table<string, true>, constants: table<string, true>, wildcard?: 'all'|'const', hasAny: boolean, implicit?: boolean }

---@class VM.Graph
local Graph = Class 'VM.Graph'

---@param source integer[]
---@return integer[]
local function copyArray(source)
    local result = {}
    for i, value in ipairs(source) do
        result[i] = value
    end
    return result
end

---@alias VM.LocalConstants table<integer, true|'const'>

---@param source VM.LocalConstants
---@return VM.LocalConstants
local function copyLocalSet(source)
    local result = {}
    for key, value in pairs(source) do
        result[key] = value
    end
    return result
end

---@param source table<string, true>
---@return table<string, true>
local function copyNameSet(source)
    local result = {}
    for key in pairs(source) do
        result[key] = true
    end
    return result
end

---@param source VM.GlobalDeclarations
---@return VM.GlobalDeclarations
local function copyGlobals(source)
    return {
        names = copyNameSet(source.names),
        constants = copyNameSet(source.constants),
        wildcard = source.wildcard,
        hasAny = source.hasAny,
        implicit = source.implicit,
    }
end

---@param parent table<string, integer|false>
---@return table<string, integer|false>
local function extendBindings(parent)
    return setmetatable({}, { __index = parent })
end

---@param ast LuaParser.Ast
---@param statement integer
---@return integer?
local function firstName(ast, statement)
    local first = ast.first[statement]
    return ast.kind[first] == 'prefix-attribute' and ast.next[first] or first
end

---@param ast LuaParser.Ast
---@param name integer
---@return boolean
local function hasConstAttribute(ast, name)
    local attribute = ast.first[name]
    return ast.kind[attribute] == 'attribute'
       and (ast.data[attribute] == 'const' or ast.data[attribute] == 'close')
end

---@param ast LuaParser.Ast
---@param name integer
---@return integer?
local function afterName(ast, name)
    return ast.next[name]
end

---@param scope VM.BindingScope?
---@return VM.BindingScope
local function newScope(scope)
    return {
        parent = scope,
        labels = {},
        gotos = scope and scope.gotos or {},
    }
end

---@param graph VM.Graph
---@param code string
---@param node integer
---@param relatedNode? integer
local function addDiagnostic(graph, code, node, relatedNode)
    graph.bindingDiagnostics[#graph.bindingDiagnostics+1] = {
        code = code,
        node = node,
        relatedNode = relatedNode,
    }
end

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param bindings table<string, integer|false>
---@param constants VM.LocalConstants
---@param node integer
local function declareLocal(ast, graph, bindings, constants, node)
    local name = ast.data[node]
    local previous = bindings[name]
    if previous and constants[previous] == 'const' then
        addDiagnostic(graph, 'DECLARE_CONST', node, previous)
    end
    bindings[name] = node
end

---@class VM.CaptureScope
---@field owner integer
---@field parent? VM.CaptureScope
---@field limit integer
---@field count integer
---@field [integer] true?

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param node? integer
---@param depth integer
---@return boolean
local function mayFold(ast, graph, node, depth)
    if not node or depth > 32 then return true end
    local kind = ast.kind[node]
    if kind == 'read' then return graph.constantLocals[graph.definitions[node]] == true end
    if kind == 'unary' or kind == 'paren' then return mayFold(ast, graph, ast.first[node], depth + 1) end
    if kind == 'binary' then
        local left = ast.first[node]
        local op = ast.data[node]
        if op == 'and' or op == 'or' then return true end
        return mayFold(ast, graph, left, depth + 1) and mayFold(ast, graph, ast.next[left], depth + 1)
    end
    return kind == 'integer' or kind == 'float' or kind == 'string' or kind == 'nil' or kind == 'boolean'
end

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param binding integer
---@return boolean
local function mayInlineConstant(ast, graph, binding)
    local value = graph.declaredInitializers[binding]
    if not value or ast.next[value] or ast.kind[ast.next[binding]] == 'name' then return false end
    return mayFold(ast, graph, value, 0)
end

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param scope VM.CaptureScope
---@param node integer
---@param binding? integer
local function capture(ast, graph, scope, node, binding)
    local receiver = graph.implicitMethodReads[node]
    if receiver then
        binding = receiver
    elseif not binding then
        if ast.jit or ast.version == 'Lua 5.1' then return end
        binding = graph.environmentBindings[node] or 0
    end
    local owner = receiver or graph.localOwners[binding]
    if not owner or owner == scope.owner or scope[binding] then return end
    if graph.constantLocals[binding] and mayInlineConstant(ast, graph, binding) then
        scope[binding] = true
        return
    end
    while scope.parent and scope.owner ~= owner and not scope[binding] do
        scope[binding] = true
        scope.count = scope.count + 1
        if scope.count == scope.limit + 1 then
            graph.bindingDiagnostics[#graph.bindingDiagnostics+1] = {
                code = 'UPVALUE_LIMIT',
                node = node,
                limit = scope.limit,
            }
        end
        scope = scope.parent
    end
end

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param functionNode? integer
---@param parentConstants VM.LocalConstants
---@param globals VM.GlobalDeclarations
---@param parentBindings table<string, integer|false>
---@param localReferences table<integer, integer[]>
---@param parentCaptures? VM.CaptureScope
local function walkFunction(ast, graph, functionNode, parentConstants, globals, parentBindings, localReferences, parentCaptures)
    if not functionNode then
        return
    end
    local versionMinor = tonumber(ast.version:match('^Lua 5%.(%d+)$')) or 4
    local isChunk = ast.kind[functionNode] == 'chunk'
    local parameters = not isChunk and ast.first[functionNode]
    local body = isChunk and functionNode or parameters and ast.next[parameters]
    if not body then
        return
    end

    ---@type VM.CaptureScope
    local captures = {
        owner = functionNode,
        parent = parentCaptures,
        limit = (versionMinor == 1 or ast.jit) and 60 or 255,
        count = 0,
    }
    local constants = copyLocalSet(parentConstants)
    local bindings = extendBindings(parentBindings)
    local activeLocals = {}
    local parameter = parameters and ast.first[parameters]
    while parameter do
        local name = ast.kind[parameter] == 'param' and parameter or ast.first[parameter]
        if name then
            activeLocals[#activeLocals+1] = name
            declareLocal(ast, graph, bindings, constants, name)
        end
        parameter = ast.next[parameter]
    end

    local root = newScope(nil)
    root.gotos = {}
    local walkBlock
    local walkExpression
    local checkAccess
    walkBlock = function (parent, scope, locals, localConstants, localGlobals, localBindings)
        local statement = ast.first[parent]
        while statement do
            local kind = ast.kind[statement]
            local child = ast.first[statement]
            if kind == 'label' and child then
                local nameNode = child
                assert(graph.labelTargets)[nameNode] = nameNode
                local name = ast.data[nameNode]
                local previous = scope.labels[name]
                if previous then
                    addDiagnostic(graph, 'REDEFINED_LABEL', nameNode, previous.node)
                elseif versionMinor >= 4 then
                    local ancestor = scope.parent
                    while ancestor do
                        previous = ancestor.labels[name]
                        if previous then
                            addDiagnostic(graph, 'REDEFINED_LABEL', nameNode, previous.node)
                            break
                        end
                        ancestor = ancestor.parent
                    end
                end
                scope.labels[name] = {
                    node = nameNode,
                    statement = statement,
                    locals = copyArray(locals),
                }
            elseif kind == 'goto' and child then
                scope.gotos[#scope.gotos+1] = {
                    node = statement,
                    name = ast.data[child],
                    scope = scope,
                    locals = copyArray(locals),
                }
            elseif kind == 'local' then
                local first = firstName(ast, statement)
                local prefixConst = ast.kind[ast.first[statement]] == 'prefix-attribute'
                    and ast.data[ast.first[statement]] == 'const'
                local name = first
                local names = {}
                while name and ast.kind[name] == 'name' do
                    names[#names+1] = name
                    name = afterName(ast, name)
                end
                while name do
                    walkExpression(name, localConstants, localGlobals, localBindings, localReferences)
                    name = ast.next[name]
                end
                for _, declaration in ipairs(names) do
                    locals[#locals+1] = declaration
                    declareLocal(ast, graph, localBindings, localConstants, declaration)
                    if prefixConst or hasConstAttribute(ast, declaration) then
                        localConstants[declaration] = ast.data[statement] == 'const' and 'const' or true
                    end
                end
            elseif kind == 'global' and versionMinor >= 5 then
                local first = firstName(ast, statement)
                local prefixConst = ast.kind[ast.first[statement]] == 'prefix-attribute'
                    and ast.data[ast.first[statement]] == 'const'
                local declarations = {}
                local wildcard = ast.kind[first] == 'global-wildcard'
                if wildcard then
                    child = ast.next[first]
                else
                    child = first
                    while child and ast.kind[child] == 'name' do
                        declarations[#declarations+1] = child
                        child = afterName(ast, child)
                    end
                end
                while child do
                    walkExpression(child, localConstants, localGlobals, localBindings, localReferences)
                    child = ast.next[child]
                end
                if not isChunk and not wildcard and declarations[1] and ast.next[declarations[#declarations]] then
                    capture(ast, graph, captures, declarations[1])
                end
                localGlobals.hasAny = true
                if wildcard then
                    localGlobals.wildcard = prefixConst and 'const' or 'all'
                    localGlobals.implicit = false
                else
                    if localGlobals.implicit then
                        localGlobals.wildcard = nil
                        localGlobals.implicit = false
                    end
                    for _, declaration in ipairs(declarations) do
                        local name = ast.data[declaration]
                        localGlobals.names[name] = true
                        localBindings[name] = false
                        localGlobals.constants[name] = nil
                        if prefixConst or hasConstAttribute(ast, declaration) then
                            localGlobals.constants[name] = true
                        end
                    end
                end
            elseif kind == 'local-function' then
                local functionNode = child and ast.next[child]
                if child then
                    locals[#locals+1] = child
                    declareLocal(ast, graph, localBindings, localConstants, child)
                    if ast.data[statement] == 'const' then
                        localConstants[child] = 'const'
                    end
                end
                walkFunction(ast, graph, functionNode, localConstants, copyGlobals(localGlobals), localBindings, localReferences, captures)
            elseif kind == 'function-declaration' then
                local functionNode = child and ast.next[child]
                if child then
                    checkAccess(child, localConstants, localGlobals, localBindings, localReferences, true)
                    if ast.kind[child] ~= 'read' then
                        local targetChild = ast.first[child]
                        while targetChild do
                            walkExpression(targetChild, localConstants, localGlobals, localBindings, localReferences)
                            targetChild = ast.next[targetChild]
                        end
                    end
                end
                walkFunction(ast, graph, functionNode, localConstants, copyGlobals(localGlobals), localBindings, localReferences, captures)
            elseif kind == 'global-function' then
                local functionNode = child and ast.next[child]
                if versionMinor >= 5 and child and ast.kind[child] == 'read' then
                    if not isChunk then capture(ast, graph, captures, child) end
                    local name = ast.data[child]
                    localGlobals.hasAny = true
                    if localGlobals.implicit then
                        localGlobals.wildcard = nil
                        localGlobals.implicit = false
                    end
                    localGlobals.names[name] = true
                    localGlobals.constants[name] = nil
                    localBindings[name] = false
                end
                walkFunction(ast, graph, functionNode, localConstants, copyGlobals(localGlobals), localBindings, localReferences, captures)
            elseif kind == 'assign' or kind == 'compound-assign' then
                if kind == 'compound-assign' then child = ast.next[child] end
                local count = ast.data[statement]
                local target = child
                for _ = 1, count do
                    if target then
                        checkAccess(target, localConstants, localGlobals, localBindings, localReferences, true)
                        local targetChild = ast.first[target]
                        while targetChild do
                            walkExpression(targetChild, localConstants, localGlobals, localBindings, localReferences)
                            targetChild = ast.next[targetChild]
                        end
                        target = ast.next[target]
                    end
                end
                for _ = 1, count do
                    if child then
                        child = ast.next[child]
                    end
                end
                while child do
                    walkExpression(child, localConstants, localGlobals, localBindings, localReferences)
                    child = ast.next[child]
                end
            elseif kind == 'do' then
                walkBlock(statement, newScope(scope), copyArray(locals), copyLocalSet(localConstants), copyGlobals(localGlobals), extendBindings(localBindings))
            elseif kind == 'if' then
                while child do
                    local branch = ast.first[child]
                    if branch and ast.kind[branch] ~= 'block' then
                        walkExpression(branch, localConstants, localGlobals, localBindings, localReferences)
                        branch = ast.next[branch]
                    end
                    if branch then
                        walkBlock(branch, newScope(scope), copyArray(locals), copyLocalSet(localConstants), copyGlobals(localGlobals), extendBindings(localBindings))
                    end
                    child = ast.next[child]
                end
            elseif kind == 'while' then
                if child and ast.kind[child] ~= 'block' then
                    walkExpression(child, localConstants, localGlobals, localBindings, localReferences)
                    child = ast.next[child]
                end
                if child then
                    walkBlock(child, newScope(scope), copyArray(locals), copyLocalSet(localConstants), copyGlobals(localGlobals), extendBindings(localBindings))
                end
            elseif kind == 'repeat' and child then
                local loopLocals = copyArray(locals)
                local loopConstants = copyLocalSet(localConstants)
                local loopGlobals = copyGlobals(localGlobals)
                local loopBindings = extendBindings(localBindings)
                walkBlock(child, newScope(scope), loopLocals, loopConstants, loopGlobals, loopBindings)
                child = ast.next[child]
                if child then
                    walkExpression(child, loopConstants, loopGlobals, loopBindings, localReferences)
                end
            elseif kind == 'for-numeric' or kind == 'for-in' then
                local loopLocals = copyArray(locals)
                local loopConstants = copyLocalSet(localConstants)
                local loopBindings = extendBindings(localBindings)
                local loopName = child
                local firstLoopName
                while loopName and ast.kind[loopName] == 'name' do
                    firstLoopName = firstLoopName or loopName
                    loopLocals[#loopLocals+1] = loopName
                    declareLocal(ast, graph, loopBindings, loopConstants, loopName)
                    loopName = ast.next[loopName]
                end
                while loopName and ast.kind[loopName] ~= 'block' do
                    walkExpression(loopName, localConstants, localGlobals, localBindings, localReferences)
                    loopName = ast.next[loopName]
                end
                if firstLoopName and versionMinor >= 5 then
                    loopConstants[firstLoopName] = true
                end
                if loopName then
                    walkBlock(loopName, newScope(scope), loopLocals, loopConstants, copyGlobals(localGlobals), loopBindings)
                end
            else
                while child do
                    walkExpression(child, localConstants, localGlobals, localBindings, localReferences)
                    child = ast.next[child]
                end
            end
            statement = ast.next[statement]
        end
    end

    walkExpression = function (node, localConstants, localGlobals, localBindings, references)
        if not node then
            return
        end
        if ast.kind[node] == 'function' then
            walkFunction(ast, graph, node, localConstants, copyGlobals(localGlobals), localBindings, references, captures)
            return
        end
        if ast.kind[node] == 'read' then
            checkAccess(node, localConstants, localGlobals, localBindings, references, false)
            return
        end
        local child = ast.first[node]
        while child do
            walkExpression(child, localConstants, localGlobals, localBindings, references)
            child = ast.next[child]
        end
    end

    checkAccess = function (node, localConstants, localGlobals, localBindings, references, isWrite)
        if ast.kind[node] ~= 'read' then
            return
        end
        local name = ast.data[node]
        local declaration = localBindings[name]
        if not isChunk then capture(ast, graph, captures, node, declaration or nil) end
        if declaration then
            local refs = references[declaration] or {}
            refs[#refs+1] = node
            references[declaration] = refs
            if isWrite and localConstants[declaration] then
                addDiagnostic(graph, 'SET_CONST', node, declaration)
            end
            return
        end
        if name == '_ENV' then
            return
        end
        if localGlobals.names[name] then
            if isWrite and localGlobals.constants[name] then
                addDiagnostic(graph, 'SET_CONST', node)
            end
        elseif localGlobals.wildcard == 'const' then
            if isWrite then
                addDiagnostic(graph, 'SET_CONST', node)
            end
        elseif not localGlobals.wildcard and localGlobals.hasAny then
            addDiagnostic(graph, 'GLOBAL_NOT_DECLARED', node)
        end
    end

    walkBlock(body, root, activeLocals, constants, copyGlobals(globals), bindings)
    for _, jump in ipairs(root.gotos) do
        local targetScope = jump.scope
        local label
        while targetScope do
            label = targetScope.labels[jump.name]
            if label then
                break
            end
            targetScope = targetScope.parent
        end
        if not label then
            local nameNode = assert(ast.first[jump.node])
            addDiagnostic(graph, 'NO_VISIBLE_LABEL', nameNode)
        else
            assert(graph.labelTargets)[ast.first[jump.node]] = label.node
            local _, labelFinish = guide.getRange(ast, label.statement)
            local jumpLocals = {}
            for _, localNode in ipairs(jump.locals) do
                jumpLocals[localNode] = true
            end
            local crossedLocal
            for _, localNode in ipairs(label.locals) do
                if not jumpLocals[localNode] then
                    for _, reference in ipairs(localReferences[localNode] or {}) do
                        local _, referenceFinish = guide.getRange(ast, reference)
                        if referenceFinish > labelFinish then
                            crossedLocal = localNode
                            break
                        end
                    end
                    if crossedLocal then
                        break
                    end
                end
            end
            if crossedLocal then
                addDiagnostic(graph, 'JUMP_LOCAL_SCOPE', jump.node, crossedLocal)
            end
        end
    end
end

--- 收集绑定阶段的标签、常量与显式全局诊断。
---@param ast LuaParser.Ast
function Graph:collectBindingDiagnostics(ast)
    if self.labelTargets then
        return
    end
    self.labelTargets = {}
    local globals = {
        names = {},
        constants = {},
        wildcard = 'all',
        hasAny = false,
        implicit = true,
    }
    walkFunction(ast, self, ast.root, {}, globals, {}, {})
    table.sort(self.bindingDiagnostics, function (left, right)
        local leftStart = guide.getRange(ast, left.node)
        local rightStart = guide.getRange(ast, right.node)
        return leftStart < rightStart
    end)
end
