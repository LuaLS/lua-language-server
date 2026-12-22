local nonNilNames = {
    ['boolean'] = true, ['integer'] = true, ['number'] = true, ['string'] = true,
    ['table'] = true, ['function'] = true, ['thread'] = true, ['userdata'] = true,
}

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param source integer
---@return boolean
local function requiredParameter(ast, graph, source)
    local parameter = graph.parameters[source]
    local node = parameter?.typeNode
    if not node or parameter.grouped or graph.reassignedLocals[source] or graph.castTargets[source] then
        return false
    end
    while ast.kind[node] == 'cat-paren' or ast.kind[node] == 'cat-described' do
        node = ast.first[node]
    end
    local kind = ast.kind[node]
    if kind ~= 'cat-function' and kind ~= 'cat-array' and kind ~= 'cat-table'
    and kind ~= 'cat-tuple' and not (kind == 'cat-name' and nonNilNames[ast.data[node]]) then
        return false
    end
    local annotation = graph.signatures[parameter.functionNode]
    local group = ast.annotationGroups[annotation]
    local required = false
    while group and annotation and ast.annotationGroups[annotation] == group do
        if ast.kind[annotation] == 'cat-overload' then return false end
        if ast.kind[annotation] == 'cat-param' then
            local entry = ast.first[annotation]
            while entry do
                if ast.next[ast.first[entry]] == parameter.typeNode then
                    required = ast.data[entry] ~= 'optional'
                end
                entry = ast.next[entry]
            end
        end
        annotation = ast.next[annotation]
    end
    return required
end

---@param ast LuaParser.Ast
---@param graph VM.Graph
---@param target integer
---@return boolean|integer
local function nonNilWrite(ast, graph, target)
    local node = graph.declaredInitializers[target]
    if not node or (graph.declaredReturnSlots[target]?.index or 1) ~= 1 then return false end
    while ast.kind[node] == 'paren' do node = ast.first[node] end
    if ast.kind[node] == 'binary' and ast.data[node] == 'or' then
        local left = ast.first[node]
        if ast.kind[left] ~= 'read' or graph.definitions[left] ~= graph.definitions[target] then return false end
        node = ast.next[left]
        while ast.kind[node] == 'paren' do node = ast.first[node] end
    end
    local kind = ast.kind[node]
    if kind == 'call' and not ls.vm.hasSafeChain(ast, node) then return node end
    if kind == 'read' then
        local source = graph.definitions[node]
        return source ~= nil and requiredParameter(ast, graph, source)
    end
    return kind == 'function' or kind == 'table' or kind == 'string'
        or kind == 'integer' or kind == 'float' or kind == 'boolean'
end

---@alias VM.CapturedWrites table<integer, boolean|integer[]|nil>

--- 按函数记录捕获变量的写入。布尔值表示能否确定非空，调用来源留到读取时核实。
---@param ast LuaParser.Ast
---@param graph VM.Graph
---@return table<integer, VM.CapturedWrites>?
return function (ast, graph)
    if not next(graph.capturedWrites) then return nil end
    local writers = {}
    for target in pairs(graph.localWriteTargets) do
        local owner = graph.readOwners[target]
        local declaration = graph.definitions[target]
        if owner and declaration and graph.capturedWrites[declaration] then
            local writes = writers[owner] or {}
            writers[owner] = writes
            if writes[declaration] == false then goto continue end
            local proof = not graph.castTargets[declaration] and nonNilWrite(ast, graph, target)
            if type(proof) == 'number' then
                local sources = writes[declaration]
                if type(sources) ~= 'table' then sources = {} end
                if #sources >= 12 then
                    writes[declaration] = false
                else
                    sources[#sources+1] = proof
                    writes[declaration] = sources
                end
            elseif not proof or not writes[declaration] then
                writes[declaration] = proof
            end
        end
        ::continue::
    end
    return writers
end
