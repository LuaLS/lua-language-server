local fs = require 'bee.filesystem'
local project = require 'cli.project'
local guide = require 'parser.guide'
local enumKeys = require 'vm.enum-keys'
local M = {}

---@class (shape) CLI.Doc.Section
---@field name string
---@field type string
---@field desc? string
---@field defines table[]
---@field fields table[]
---@field operators? table[]
---@field DOC? string
---@field DOC_FILTER? string

local function sourceOptions(dir)
    local text = ls.util.loadFile((fs.path(dir) / 'doc.json'):string())
    if not text then
        return nil
    end
    local ok, data = pcall(ls.json.decode, text)
    if ok and type(data) == 'table' then
        for _, entry in ipairs(data) do
            if type(entry) == 'table' and entry.type == 'luals.config' and type(entry.DOC) == 'string' then
                return entry.DOC, entry.DOC_FILTER
            end
        end
    end
    return nil
end

---@param entries VM.SignatureEntry[]
---@return { name?: string, type: string, view: string, optional?: boolean }[]
local function signatureEntries(entries)
    local result = {}
    for i, entry in ipairs(entries) do
        result[i] = { name = entry.name, type = 'type', view = entry.type, optional = entry.optional }
    end
    return result
end

---@async
local function describe(value, view)
    if ls.vm.isSignature(value) then
        return {
            type = 'function', view = ls.vm.viewSignature(value), async = value.async,
            args = signatureEntries(value.parameters), returns = signatureEntries(value.returns),
        }
    end
    return { type = 'type', view = view or ls.vm.viewValue(value, true) }
end

---@param raw? string
---@return string? desc
---@return string? raw
local function splitComment(raw)
    if not raw then
        return nil
    end
    local lines = {}
    for line in ls.util.eachLine(raw) do
        local text = line:gsub('^%-%-+%s?', '')
        if text:sub(1, 1) ~= '@' then
            lines[#lines+1] = text
        end
    end
    return #lines > 0 and table.concat(lines, '\n') or nil, raw
end

---@async
local function description(scope, uri, node)
    local completion = require 'feature.completion.metadata'
    local metadata = completion.getGlobalCompletionMetadata { { uri = uri, node = node } }
    completion.resolve(scope, metadata, false, true)
    return splitComment(metadata.documentation)
end

---@async
---@param vm VM
---@param uri Uri
---@param node integer
---@return boolean
local function deprecated(vm, uri, node)
    local marks = vm.declarations.deprecated?[uri]
    if not marks then return false end
    local fieldKey = require 'vm.field-key'
    local deprecation = require 'feature.deprecation'
    local ast = vm.files[uri]
    if not ast then return false end
    if ast.kind[node] == 'field' or ast.kind[node] == 'method' or ast.kind[node] == 'index' then
        node = fieldKey.writeName(ast, node) or node
    end
    local index = deprecation.cached(ast) or deprecation.declarations(ast, marks, ls.await.step(500))
    return index.globals[node] ~= nil or index.fields[node] ~= nil or index.assignments[node] ~= nil
end

---@async
---@param vm VM
---@param uri Uri
---@param node integer
---@return { name: string, text: string }[]?
local function functionTags(vm, uri, node)
    local ast = vm.files[uri]
    local graph = vm:getBindings(uri)
    if not ast or not graph or not next(graph.functionTags) then return nil end
    local fn = graph.globalWrites?[node]?.initializer or graph.fieldWritesByNode[node]?.initializer
    if type(fn) ~= 'number' then return nil end
    while ast.kind[fn] == 'paren' do fn = ast.first[fn] end
    local annotations = graph.functionTags[fn]
    if not annotations then return nil end
    local tags = {}
    for i, annotation in ipairs(annotations) do
        local payload = ast.next[ast.first[annotation]]
        tags[i] = { name = ast.data[annotation], text = ast.data[payload] or '' }
    end
    return tags
end

---@async
local function addFields(section, views, scope)
    local names = {}
    for _, field in ipairs(section.fields) do
        names[field.name] = true
    end
    for _, field in ipairs(views or {}) do
        if not names[field.name] then
            local entry = { type = 'doc.field', name = field.name }
            if scope then
                entry.extends = describe(nil, field.view or ls.vm.viewValue(field.value))
                local owner = field.owner
                if owner then
                    local name = scope.vm.files[owner.uri]?.data[owner.node]
                    if type(name) == 'string' then entry.className = name end
                end
                if field.source and field.node then
                    entry.deprecated = deprecated(scope.vm, field.source, field.node)
                    if field.writeNode then entry.tags = functionTags(scope.vm, field.source, field.writeNode) end
                    if ls.vm.isFunctionSignature(field.value) then
                        entry.desc, entry.rawdesc = description(scope, field.source, field.node)
                    end
                end
            else
                entry.extends = describe(field.value, field.view)
            end
            section.fields[#section.fields+1] = entry
            names[field.name] = true
        end
    end
end

local function position(document, offset)
    local line, column = document.positionConverter:offsetToPosition(offset)
    return { line, column }
end

---@param ast LuaParser.Ast
---@param document Document
---@param field integer
---@param previous integer
---@return string? desc
---@return string? raw
local function enumComment(ast, document, field, previous)
    local first, last = guide.getRange(ast, field)
    local text = document.text
    local trailing = text:match('^[ \t]*[,;]?[ \t]*(%-%-[^\r\n]*)', last + 1)
    if trailing then return splitComment(trailing) end
    local gap = text:sub(previous + 1, first):gsub('\r\n?', '\n')
    local lines = {}
    for line in gap:gsub('^[^\n]*\n', ''):gmatch('([^\n]*)\n') do
        local comment = line:match('^[ \t]*(%-%-.*)')
        if comment then
            lines[#lines+1] = comment
        else
            lines = {}
        end
    end
    return splitComment(#lines > 0 and table.concat(lines, '\n') or nil)
end

---@async
---@param section CLI.Doc.Section
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param document Document
---@param file string
---@param body integer
local function addEnumFields(section, vm, uri, ast, document, file, body)
    local constructor = ast.data[body]
    if not constructor then return end
    local value, complete = vm:evaluate(uri, constructor)
    if not complete or type(value) ~= 'table' then return end
    local source = vm.tableSources[value]
    if not source then return end
    local keys = {}
    for _, key in ipairs(enumKeys(value, source) or {}) do
        keys[source.fields[key]] = key
    end
    local previous = guide.getRange(ast, constructor)
    local field = ast.first[constructor]
    while field do
        local origin = ast.kind[field] == 'table-index' and ast.first[field] or field
        local key = keys[origin]
        local first, last = guide.getRange(ast, field)
        if key ~= nil then
            local member = value[key]
            if ast.kind[body] == 'cat-enum-keys' then member = key end
            local desc, raw = enumComment(ast, document, field, previous)
            section.fields[#section.fields+1] = {
                name = type(key) == 'string' and key or '[' .. tostring(key) .. ']',
                type = 'doc.field', file = file, start = position(document, first), finish = position(document, last),
                desc = desc, rawdesc = raw, extends = describe(member),
            }
        end
        previous = last
        field = ast.next[field]
    end
end

---@async
---@param section CLI.Doc.Section
---@param vm VM
---@param uri Uri
---@param ast LuaParser.Ast
---@param document Document
---@param file string
---@param class integer
local function addOperators(section, vm, uri, ast, document, file, class)
    local group = ast.annotationGroups[class]
    local node = ast.next[class]
    while group and node and ast.annotationGroups[node] == group and ast.kind[node] ~= 'class' do
        if ast.kind[node] == 'cat-operator' and ast.data[node] then
            local info = ls.vm.operatorInfo(ast, node)
            local first, last = guide.getRange(ast, node)
            local start, finish = guide.getRange(ast, ast.annotationComments[node] or node)
            local signature = ls.vm.evaluateFunctionType(vm, uri, info.signature)
            local operators = section.operators or {}
            section.operators = operators
            operators[#operators+1] = {
                name = info.name, type = 'doc.operator', file = file,
                start = position(document, first), finish = position(document, last),
                rawdesc = document.text:sub(start + 1, math.max(last, finish)),
                extends = describe(signature),
            }
        end
        node = ast.next[node]
    end
end

---@param name string
---@param filter? string
---@return boolean
local function matches(name, filter)
    return not filter or name == filter or name:sub(1, #filter + 1) == filter .. '.'
end

---@async
---@param sections table<string, CLI.Doc.Section>
---@param root Uri
---@param scope Scope
---@param uri Uri
---@param document Document
---@param filter? string
local function collect(sections, root, scope, uri, document, filter)
    local classField = require 'vm.class-field'
    local vm = scope.vm
    local ast = vm.files[uri]
    local graph = vm:getBindings(uri)
    if not ast or not graph then return end
    local file = ls.uri.relativePath(uri, root) or ls.uri.decode(uri)
    local function sectionFor(kind, name)
        local key = kind .. ':' .. name
        if not sections[key] then
            sections[key] = { name = name, type = kind, fields = {}, defines = {} }
        end
        return sections[key]
    end
    for key, nodes in pairs(vm.fileDeclarations[uri] or {}) do
        local kind, name = key:match('^([^:]+):(.+)$')
        if kind ~= 'global' and kind ~= 'alias' and kind ~= 'class' and kind ~= 'field-write' then
            goto CONTINUE
        end
        if kind ~= 'field-write' and not matches(name, filter) then
            goto CONTINUE
        end
        for _, node in ipairs(nodes) do
            local section, value, view, category
            if kind == 'class' or kind == 'alias' then
                category = 'doc.' .. kind
                section = sectionFor('global.type', name)
                if kind == 'class' then
                    view = name
                    addOperators(section, vm, uri, ast, document, file, node)
                    local classes = vm:getBoundClasses(uri, uri, node)
                    addFields(section, classField.documentFields(vm, classes), scope)
                else
                    value = ls.vm.evaluateNamedType(vm, uri, name)
                    local expanded, complete = ls.vm.expandAliases(value)
                    if complete then value = expanded end
                end
            elseif kind == 'global' then
                if ast.kind[node] ~= 'name' and not graph.globalWrites?[node] then
                    goto NEXT_NODE
                end
                category = 'setglobal'
                section = sectionFor('global.variable', name)
                value = vm:evaluateDeclaration(uri, node)
                addFields(section, ls.vm.getNamedRecordFields(vm, value))
            else
                local base, path = ls.vm.fieldPathRoot(ast, node)
                if not base or not path or #path ~= 1 or graph.environments[base] ~= true
                or not matches(ast.data[base], filter) then
                    goto NEXT_NODE
                end
                category = ast.kind[node] == 'method' and 'setmethod' or 'setfield'
                section = sectionFor('global.variable', ast.data[base])
                value = vm:evaluateFieldWrite(uri, node)
            end
            local first, last = guide.getRange(ast, node)
            local desc, raw = description(scope, uri, node)
            if kind == 'alias' then
                local alias = require 'vm.generic'.declarationBody(ast, node)
                local body = alias and ast.next[alias]
                if alias and body and (ast.kind[body] == 'cat-enum-keys' or ast.kind[body] == 'cat-enum-values') then
                    first, last = guide.getRange(ast, alias)
                    local target = ast.next[node]
                    if ast.data[body] and target and not ast.annotationGroups[target] then
                        local extra, block = description(scope, uri, target)
                        if extra then desc, raw = extra, block end
                    end
                    addEnumFields(section, vm, uri, ast, document, file, body)
                end
            end
            local entry = {
                name = name, type = category, file = file,
                start = position(document, first), finish = position(document, last),
                desc = desc, rawdesc = raw, extends = describe(value, view),
            }
            if kind == 'field-write' or kind == 'global' then
                entry.deprecated = deprecated(vm, uri, node)
                entry.tags = functionTags(vm, uri, node)
            end
            if kind == 'field-write' then
                section.fields[#section.fields+1] = entry
            else
                section.defines[#section.defines+1] = entry
                section.desc = section.desc or desc
            end
            ::NEXT_NODE::
        end
        ::CONTINUE::
    end
end

---@param sections table<string, CLI.Doc.Section>
---@param path string
---@param filter? string
---@return string
---@return string
local function render(sections, path, filter)
    local docs, lines = {}, {}
    for _, key in ipairs(ls.util.getTableKeys(sections, true)) do
        local section = sections[key]
        docs[#docs+1] = section
        lines[#lines+1] = '# ' .. section.name
        if section.desc then
            lines[#lines+1] = section.desc
        end
        local views = {}
        local function signature(entry)
            local view = entry.extends.view
            if not views[view] then
                lines[#lines+1] = '```lua\n' .. view .. '\n```'
                views[view] = true
            end
        end
        for _, entry in ipairs(section.defines) do
            signature(entry)
        end
        if section.operators then
            local annotations = {}
            for i, operator in ipairs(section.operators) do
                annotations[i] = operator.rawdesc
            end
            lines[#lines+1] = '```lua\n' .. table.concat(annotations, '\n') .. '\n```'
        end
        table.sort(section.fields, function (a, b)
            if a.name == b.name then return a.extends.view < b.extends.view end
            return a.name < b.name
        end)
        local lastName
        for _, field in ipairs(section.fields) do
            if field.name ~= lastName then
                lines[#lines+1] = '## ' .. field.name
                lastName, views = field.name, {}
            end
            signature(field)
            if field.desc and not views[field.desc] then
                lines[#lines+1] = field.desc
                views[field.desc] = true
            end
        end
    end
    docs[#docs+1] = { type = 'luals.config', name = 'LuaLS', DOC = path, DOC_FILTER = filter, defines = {}, fields = {} }
    local markdown = table.concat(lines, '\n\n'):gsub('\r?\n', '\r\n')
    return ls.json.beautify(docs, { newline = '\r\n' }) .. '\r\n', markdown .. '\r\n'
end

--- 导出项目声明和字段，或根据 doc.json 中记录的项目路径更新文档。
---@return integer
---@return string?
function M.run()
    local path, output = ls.args.DOC, ls.args.DOC_OUT_PATH or '.'
    local update, filter = ls.args.DOC_UPDATE, ls.args.DOC_FILTER
    if update ~= nil then
        output = update == true and '.' or update
        if type(output) ~= 'string' then
            return 2, 'Expected a directory for --doc-update'
        end
        local saved
        path, saved = sourceOptions(output)
        if filter == nil then filter = saved end
        if not path then
            return 2, 'Missing or invalid doc.json in ' .. output
        end
    end
    if type(output) ~= 'string' or output == '' or type(path) ~= 'string' or path == '' or not fs.is_directory(fs.path(path)) then
        return 2, 'Expected a project directory and a document output directory'
    end
    if filter ~= nil and (type(filter) ~= 'string' or filter == '' or filter:find('%s')
    or filter:sub(1, 1) == '.' or filter:sub(-1) == '.' or filter:find('..', 1, true)) then
        return 2, 'Expected a namespace such as App.Tools for --doc-filter'
    end
    path = fs.canonical(fs.path(path)):string()
    local root = ls.uri.encode(path)
    local sections = {}
    local ok, err = project.each(path, function (scope, uri, document) ---@async
        collect(sections, root, scope, uri, document, filter)
    end)
    if not ok then return 2, err end
    local dir = fs.path(output)
    if not pcall(fs.create_directories, dir) or not fs.is_directory(dir) then
        return 2, 'Cannot create ' .. output
    end
    local json, markdown = render(sections, path, filter)
    for name, text in pairs { ['doc.json'] = json, ['doc.md'] = markdown } do
        local file = (dir / name):string()
        local saved, reason = ls.util.saveFile(file, text)
        if not saved then return 2, reason end
        if not ls.args.QUIET then print(file) end
    end
    return 0
end

return M
