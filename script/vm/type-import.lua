---@class VM
local VM = Class 'VM'

---@class VM.TypeImport
---@field library? string
---@field root? Uri
---@field file? Uri
---@field first? integer

---@param root Uri
---@param path string
---@return Uri?
local function relativeFile(root, path)
    if path == '' or path:find('^[/\\]') or path:find(':', 1, true) then return nil end
    local parts = { (ls.uri.decode(root):gsub('[/\\]+$', '')) }
    for part in path:gmatch('[^/\\]+') do
        if part == '..' then return nil end
        if part ~= '.' then parts[#parts+1] = part end
    end
    if not parts[2] then return nil end
    return ls.uri.encode(table.concat(parts, '/'))
end

--- 选择类型导入的命名库或唯一文件，库内路径不参与模块回退。
---@param uri Uri
---@param node integer
---@return VM.TypeImport
function VM:getTypeImport(uri, node)
    local ast = assert(self.files[uri])
    local child = ast.first[node]
    local library, root, file
    if ast.kind[child] == 'cat-import-library' then
        library = ast.data[child]
        root = self.typeLibraries?[library]?.uri
        child = ast.next[child]
    end
    if ast.kind[child] == 'cat-import-source' then
        local path = ast.data[child]
        if type(path) == 'string' and path ~= '' then
            if library then
                file = root and relativeFile(root, path)
                if file and self.resolveTypeRoot?(file)?.uri ~= root then file = nil end
                if file then self:observeFile(uri, file) end
            else
                file = self.resolveModule?(path, uri)
            end
        end
        child = ast.next[child]
        root = nil
    end
    return { first = child, library = library, root = root, file = file }
end

---@param vm VM
---@param source VM.TypeImport
---@param uri Uri
---@return boolean
local function matches(vm, source, uri)
    if source.file then return source.file == uri end
    return source.root ~= nil and vm.resolveTypeRoot?(uri)?.uri == source.root
end

--- 根据选定来源查找导入的原始类型声明。
---@async
---@param uri Uri
---@param source VM.TypeImport
---@param name string
---@param named boolean
---@return VM.TypeDeclaration[]
---@return boolean
function VM:getImportedDeclarations(uri, source, name, named)
    self:observeTypeName(uri, name)
    local classes, aliases = {}, {}
    local function append(target, file, node)
        target[#target+1] = {
            uri = file,
            node = node,
            filename = file:match('[^/\\]+$') or file,
            priority = self.resolveTypeRoot?(file)?.priority or 0,
            originalName = name,
        }
    end
    local private = named and source.file and self.fileDeclarations[source.file]?['local-type:' .. name]
    if private then
        local ast = assert(self.files[source.file])
        for _, node in ipairs(private) do
            append(ast.kind[node] == 'class' and classes or aliases, source.file, node)
        end
    elseif source.file or source.root then
        for _, key in ipairs { 'class:', 'alias:' } do
            for file, nodes in pairs(self:getDeclarations(key .. name) or {}) do
                if matches(self, source, file) then
                    for _, node in ipairs(nodes) do
                        append(key == 'class:' and classes or aliases, file, node)
                    end
                end
            end
            if #classes > 0 then break end
        end
    end
    local selected = #classes > 0 and classes or aliases
    table.sort(selected, function (left, right)
        if left.filename ~= right.filename then return left.filename < right.filename end
        if left.uri ~= right.uri then return left.uri < right.uri end
        return left.node < right.node
    end)
    return selected, #classes > 0
end

--- 按文件中的显式导入查类型。已指定的来源没有该名称时禁止回退到同名全局类型。
---@async
---@param uri Uri
---@param name string
---@return VM.TypeDeclaration[]?
---@return boolean?
function VM:findImportedType(uri, name)
    local ast = assert(self.files[uri])
    local stars
    for _, node in ipairs(self.fileDeclarations[uri]['type-import']) do
        local item = ast.first[node]
        while item do
            local kind = ast.kind[item]
            local original = ast.data[item]
            if kind == 'cat-import-name' and (ast.data[ast.first[item]] or original) == name then
                return self:getImportedDeclarations(uri, self:getTypeImport(uri, node), original, true)
            elseif kind == 'cat-import-namespace' and name:sub(1, #original + 1) == original .. '.' then
                return self:getImportedDeclarations(uri, self:getTypeImport(uri, node), name:sub(#original + 2), false)
            elseif kind == 'cat-import-star' then
                stars = stars or {}
                stars[#stars+1] = node
            end
            item = ast.next[item]
        end
    end
    for _, node in ipairs(stars or {}) do
        local selected, class = self:getImportedDeclarations(uri, self:getTypeImport(uri, node), name, false)
        if #selected > 0 then return selected, class end
    end
end

--- 找出导入项、别名或来源节点所属的导入。
---@param uri Uri
---@param node integer
---@return VM.TypeImport?
---@return integer? item
function VM:findTypeImportNode(uri, node)
    local ast = assert(self.files[uri])
    for _, id in ipairs(self.fileDeclarations[uri]?['type-import'] or {}) do
        local child = ast.first[id]
        while child do
            if child == node or ast.first[child] == node then
                return self:getTypeImport(uri, id), child
            end
            child = ast.next[child]
        end
    end
end

--- 列出来源可导入的类型，文件局部类型只参与逐项导入。
---@param source VM.TypeImport
---@param named boolean
---@return table<string, true>
function VM:getImportNames(source, named)
    local names = {}
    if source.file then
        for key in pairs(self.fileDeclarations[source.file] or {}) do
            local name = key:match('^class:(.*)') or key:match('^alias:(.*)')
                      or named and key:match('^local%-type:(.*)')
            if name then names[name] = true end
        end
    elseif source.root then
        for key, files in pairs(self.declarations) do
            local name = key:match('^class:(.*)') or key:match('^alias:(.*)')
            if name then
                for file in pairs(files) do
                    if matches(self, source, file) then
                        names[name] = true
                        break
                    end
                end
            end
        end
    end
    return names
end

--- 将当前文件可见的导入名称加入类型补全。
---@param uri Uri
---@param names table<string, true>
function VM:addImportNames(uri, names)
    local ast = assert(self.files[uri])
    for _, node in ipairs(self.fileDeclarations[uri]['type-import']) do
        local source = self:getTypeImport(uri, node)
        local item = source.first
        while item do
            local kind = ast.kind[item]
            if kind == 'cat-import-name' then
                names[ast.data[ast.first[item]] or ast.data[item]] = true
            elseif kind == 'cat-import-star' or kind == 'cat-import-namespace' then
                local prefix = kind == 'cat-import-star' and '' or ast.data[item] .. '.'
                if prefix ~= '' then
                    for name in pairs(names) do
                        if name:sub(1, #prefix) == prefix then names[name] = nil end
                    end
                end
                for name in pairs(self:getImportNames(source, false)) do
                    names[prefix .. name] = true
                end
            end
            item = ast.next[item]
        end
    end
end
