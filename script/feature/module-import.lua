local guide = require 'parser.guide'
local identifier = require 'feature.identifier'
local fieldKey = require 'feature.completion.field-key'
local word = require 'feature.completion.word'
local metadata = require 'feature.completion.metadata'
local M = {}

---@class Feature.Import.Style
---@field offset integer
---@field line string
---@field loader string
---@field left string
---@field right string
---@field single boolean
---@field loaded table<string, true>

---@param name string
---@param version string
---@param unicode boolean
---@return boolean
local function valid(name, version, unicode)
    return identifier.valid(name, version, unicode) and utf8.len(name) ~= nil
end

---@param text string
---@param finish integer
---@param before integer
---@return integer?
---@return string?
local function nextLine(text, finish, before)
    local eol = text:find('\n', finish + 1, true)
    if not eol or eol > before then return nil end
    local tail = text:sub(finish + 1, eol - 1)
    if tail:match('^%s*;?%s*%-%-%[=*%[') then return nil end
    if not tail:match('^%s*;?%s*$') and not tail:match('^%s*;?%s*%-%-') then return nil end
    return eol, tail:match('^%s*;') and ';' or ''
end

---@param ast LuaParser.Ast
---@param node integer
---@param text string
---@param style Feature.Import.Style
---@param before integer
local function readImport(ast, node, text, style, before)
    local binding = ast.first[node]
    if ast.kind[binding] == 'prefix-attribute' then binding = ast.next[binding] end
    local call = ast.next[binding]
    if not call or ast.kind[call] ~= 'call' or ast.next[call] then return end
    local callee = ast.first[call]
    local arg = ast.next[callee]
    if not callee or not arg or ast.kind[arg] ~= 'string' or ast.next[arg] then return end
    local first, last = guide.getRange(ast, callee)
    if text:sub(first + 1, last) ~= style.loader then return end
    local path = ast.data[arg]
    if type(path) ~= 'string' then return end
    style.loaded[path] = true
    local _, finish = guide.getRange(ast, call)
    local eol, ending = nextLine(text, finish, before)
    if not eol or not ending then return end
    local start, stop = guide.getRange(ast, arg)
    local left, right = text:sub(last + 1, start), text:sub(stop + 1, finish)
    if not left:match('^[ \t]*%(?[ \t]*$') or not right:match('^[ \t]*%)?$') then return end
    if (left:find('(', 1, true) ~= nil) ~= (right:find(')', 1, true) ~= nil) then return end
    style.offset = eol
    style.left = left
    style.right = right .. ending
    style.single = text:sub(start + 1, start + 1) == "'"
end

---@param scope Scope
---@param document Document
---@param ast LuaParser.Ast
---@param before integer
---@return Feature.Import.Style?
local function layout(scope, document, ast, before)
    local uri, text = document.file.uri, document.text
    local loader = scope.config:get(uri, 'Lua.completion.requireFunction')
    local unicode = scope.config:get(uri, 'Lua.runtime.unicodeName')
    if type(loader) ~= 'string' then return nil end
    for part in (loader .. '.'):gmatch('([^%.]*)%.') do
        if not valid(part, ast.version, unicode) then return nil end
    end
    local start = text:match('^#![^\n]*\n()') or 1
    ---@type Feature.Import.Style
    local style = {
        offset = start - 1,
        line = text:find('\r\n', 1, true) and '\r\n' or '\n',
        loader = loader, left = '(', right = ')', single = false, loaded = {},
    }
    local root = assert(loader:match('^[^.]+'))
    local locals, statements = scope.vm:getVisibleLocals(uri, before)
    local binding = locals[root]
    local node = ast.first[ast.root]
    while node do
        local first, last = guide.getRange(ast, node)
        if first >= before then break end
        if binding and node == statements[root] then
            local offset = nextLine(text, last, before)
            if not offset then return nil end
            style.offset = offset
        elseif ast.kind[node] == 'local' then
            readImport(ast, node, text, style, before)
        end
        node = ast.next[node]
    end
    if binding and scope.vm:getVisibleLocals(uri, style.offset)[root] ~= binding then return nil end
    return style
end

---@param style Feature.Import.Style
---@param name string
---@param path string
---@param suffix? string
---@return string
local function statement(style, name, path, suffix)
    local quoted = style.single and fieldKey.quoted(path) or '{%q}' % { path }
    return 'local {} = {}{}{}{}{}{}' % { name, style.loader, style.left, quoted, style.right, suffix or '', style.line }
end

---@param scope Scope
---@param uri Uri
---@param target Uri
---@param paths {name: string, searcher: string}[]
---@param requested? string
---@return string?
local function modulePath(scope, uri, target, paths, requested)
    local searchers = scope.config:get(uri, 'Lua.runtime.path')
    local best, direct
    for _, path in ipairs(paths) do
        if requested and path.name ~= requested then goto continue end
        local exact = ls.util.arrayHas(searchers, path.searcher)
        if best and (direct and not exact or direct == exact and #best <= #path.name) then goto continue end
        local resolved = scope:searchFiles(path.name, uri)
        if resolved[1] == target and not resolved[2] then
            best, direct = path.name, exact
        end
        ::continue::
    end
    return best
end

--- 为显式导入命令生成插入位置和文本。
---@param scope Scope
---@param document Document
---@param data table
---@return integer?
---@return string?
function M.edit(scope, document, data)
    local uri, ast = document.file.uri, document.ast
    if not ast or type(data.name) ~= 'string' or type(data.target) ~= 'string'
    or not valid(data.name, ast.version, scope.config:get(uri, 'Lua.runtime.unicodeName'))
    or scope.vm:getVisibleLocals(uri, #document.text)[data.name] then
        return nil, nil
    end
    local suffix = data.fullKeyPath or ''
    if type(suffix) ~= 'string' or suffix:gsub('%.[%a_][%w_]*', '') ~= '' then return nil, nil end
    local style = layout(scope, document, ast, #document.text)
    if not style then return nil, nil end
    local path = modulePath(scope, uri, data.target, scope:getVisiblePath(data.target, uri), data.requireName)
    if not path or style.loaded[path] and suffix == '' then return nil, nil end
    return style.offset, statement(style, data.name, path, suffix)
end

---@alias Feature.Import.Candidate { name: string, path: string, offset: integer, text: string, loader: string }

---@alias Feature.Import.Match { name: string, target: Uri, nodes: integer[], paths: {name: string, searcher: string}[], rank: integer, class?: integer }

---@param vm VM
---@param item Feature.Import.Match
---@return boolean
local function exported(vm, item)
    local source = vm:getCurrentSnapshot(item.target)
    if not source then return false end
    local result = item.nodes[1]
    if source.kind[result] ~= 'read' then return true end
    local graph = vm:getBindings(item.target)
    local binding = graph and graph.definitions[result]
    if not binding or not graph then return false end
    if not item.class then return true end
    return not graph.reassignedLocals[binding] and not graph.capturedWrites[binding]
       and graph.classTypes[binding] == item.class
end

---@param name string
---@param prefix string
---@param exact boolean
---@return integer?
local function priority(name, prefix, exact)
    if name == prefix then return 1 end
    if exact then return nil end
    if name:sub(1, #prefix) == prefix then return 2 end
    if name:sub(1, #prefix):lower() == prefix:lower() then return 3 end
    if word.matchesWord(name, prefix) then return 4 end
end

---@async
---@param scope Scope
---@param document Document
---@param ast LuaParser.Ast
---@param start integer
---@param locals table<string, integer>
---@param prefix string
---@param completion? Feature.Completion.Param
---@return Feature.Import.Candidate[]?
local function candidates(scope, document, ast, start, locals, prefix, completion)
    local uri = document.file.uri
    local style = layout(scope, document, ast, start)
    if not style or style.offset > start then return {} end
    local vm = scope.vm
    local unicode = scope.config:get(uri, 'Lua.runtime.unicodeName')
    local allowed = ls.util.arrayToHash(scope.config:get(uri, 'Lua.diagnostics.globals') or {})
    local names = vm:getVisibleLocals(uri, #document.text)
    local checkpoint = completion?.checkpoint
    local onIncomplete = completion?.onIncomplete
    local count = 0
    ---@type Feature.Import.Match[]
    local matches = {}
    for target, nodes in pairs(vm:getDeclarations('module-exports') or {}) do
        count = count + 1
        if checkpoint and count % 64 == 0 and not checkpoint() then return nil end
        if uri == target then goto continue end
        local source = vm:getCurrentSnapshot(target)
        if not source or source.binary or source.errors[1] then goto continue end
        local paths = scope:getVisiblePath(target, uri)
        if not paths[1] then goto continue end
        for _, path in ipairs(paths) do
            if style.loaded[path.name] then goto continue end
        end
        local first = #matches + 1
        ---@param name? string
        ---@param class? integer
        local function add(name, class)
            if not name or locals[name] or names[name] or allowed[name]
            or name == '_ENV' or name == style.loader then return end
            local rank = priority(name, prefix, completion == nil)
            if not rank or not valid(name, ast.version, unicode) then return end
            for i = first, #matches do
                if matches[i].name == name then return end
            end
            matches[#matches+1] = {
                name = name, target = target, nodes = nodes, paths = paths,
                rank = rank, class = class,
            }
        end
        for _, path in ipairs(paths) do
            add(path.name:match('[^./\\]+$'))
        end
        for i = 2, #nodes do
            local name = source.data[nodes[i]]
            if type(name) == 'string' then add(name, nodes[i]) end
        end
        ::continue::
    end
    table.sort(matches, function (a, b)
        if a.rank ~= b.rank then return a.rank < b.rank end
        if a.name ~= b.name then return a.name < b.name end
        return a.target < b.target
    end)
    local unavailable = {}
    ---@type Feature.Import.Candidate[]
    local items = {}
    for i, item in ipairs(matches) do
        if onIncomplete and #items >= 128 then
            onIncomplete()
            break
        end
        if checkpoint and i % 32 == 0 and not checkpoint() then return nil end
        if not exported(vm, item) then goto continue end
        local name = item.name
        if unavailable[name] == nil then
            unavailable[name] = vm:hasSharedEnvironmentDeclaration(uri, name)
        end
        if unavailable[name] then goto continue end
        local path = modulePath(scope, uri, item.target, item.paths)
        if not path then goto continue end
        items[#items+1] = {
            name = name, path = path, loader = style.loader,
            offset = style.offset, text = statement(style, name, path),
        }
        ::continue::
    end
    return items
end

--- 按未定义的裸名列出可选的模块导入。
---@async
---@param scope Scope
---@param document Document
---@param ast LuaParser.Ast
---@param start integer
---@param finish integer
---@return Feature.Import.Candidate[]
function M.fixes(scope, document, ast, start, finish)
    local read = document:findSnapshotNode(start, 'read', ast)
    if not read then return {} end
    local first, last = guide.getRange(ast, read)
    if first ~= start or last ~= finish then return {} end
    local uri = document.file.uri
    local graph = scope.vm:getBindings(uri)
    if not graph or graph.definitions[read] or graph.globalWrites[read] then return {} end
    local locals = metadata.globalLocals(document, ast, start, finish)
    if not locals then return {} end
    return candidates(scope, document, ast, start, locals, ast.data[read]) or {}
end

--- 为裸名称补全提供显式标明模块来源的导入候选。
---@async
---@param param Feature.Completion.Param
---@param action Feature.ProviderActions<CompletionItem>
---@param locals table<string, integer>
---@param start integer
---@param finish integer
---@param prefix string
function M.complete(param, action, locals, start, finish, prefix)
    if prefix == '' or not param.scope.config:get(param.uri, 'Lua.completion.autoRequire') then return end
    if param.view and param.view.anchor == start then
        local left = param.lineLeft:sub(1, -#prefix - 1)
        if left:match('%f[%w_]local%s+$') or left:match('%f[%w_]function%s+$') then return end
    else
        local read = param.document:findSnapshotNode(start, 'read', param.snapshot)
        if not read or guide.getRange(param.snapshot, read) ~= start then return end
        if param.vm:getBindings(param.uri)?.globalWrites[read] then return end
    end
    local items = candidates(param.scope, param.document, param.snapshot, start, locals, prefix, param)
    if not items then
        param.interrupted = true
        action.skip()
        return
    end
    for _, item in ipairs(items) do
        local label = '{} ({} {%q})' % { item.name, item.loader, item.path }
        local merged = item.offset == start
        ---@type TextEdit[]?
        local extra
        if not merged then
            extra = { { start = item.offset, finish = item.offset, newText = item.text } }
        end
        action.push {
            label = label, filterText = item.name, sortText = '~' .. label,
            kind = ls.spec.CompletionItemKind.Module,
            detail = item.text:gsub('[\r\n]+$', ''),
            textEdit = { start = start, finish = finish, newText = merged and item.text .. item.name or item.name },
            additionalTextEdits = extra,
        }
    end
end

return M
