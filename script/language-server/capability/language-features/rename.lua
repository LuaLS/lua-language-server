local class = require 'class'
local workspaceEdit = require 'language-server.workspace-edit'
ls.capability.registerCapability.renameProvider = { prepareProvider = true }

local function declarationKeys(scope, uri, offset)
    local vm = scope.vm
    local ast = vm:getCurrentSnapshot(uri)
    local doc = scope.documents[uri]
    local target = ast and doc and ls.feature.rename.target(scope, ast, doc.text, offset)
    if not target then return nil end
    local keys = {}
    if target.annotation then
        for _, source in ipairs(vm:getTypeDeclarations(uri, target.name)) do
            keys[source.uri .. '#' .. source.node] = true
        end
    else
        local node = target.node
        if target.field then
            for _, id in ipairs(ls.feature.helper.collectSources(ast, offset)) do
                local receiver = ast.first[id]
                if receiver and ast.next[receiver] == node then
                    node = id
                    break
                end
            end
        end
        for source, declarations in pairs(vm:getDefinitions(uri, node) or {}) do
            for _, id in ipairs(declarations) do
                keys[source .. '#' .. id] = true
            end
        end
    end
    return keys
end

---@async
local function rename(server, params, task)
    local uri = params.textDocument.uri
    ls.scope.waitReady(uri)
    local ast, document, scope = ls.feature.helper.awaitSnapshot(uri)
    if not ast or not document or not scope or scope:testUri(uri) ~= 'workspace' and scope:findRoot(uri)?.kind ~= 'shared' then
        return
    end
    local converter = document:makeLSPConverter(server.positionEncoding)
    local target = ls.feature.rename.target(scope, ast, document.text, converter:at(params.position))
    if not target then
        return
    end
    if task.context.method == 'textDocument/prepareRename' then
        task:resolve { range = converter:range(target.first, target.last), placeholder = target.name }
        return
    end
    if type(params.newName) ~= 'string' or params.newName == target.name then
        return
    end
    local generation = scope.vm.generation
    local locations = ls.feature.rename.locations(scope, uri, target, params.newName, task)
    if document.ast ~= ast or scope.vm.generation ~= generation then
        task:reject { code = ls.spec.ErrorCodes.ContentModified, message = 'Document changed during rename.' }
        return
    end
    if not locations or #locations == 0 then
        task:reject { code = ls.spec.ErrorCodes.InvalidParams, message = 'Invalid name, conflicting binding or unsupported target.' }
        return
    end
    local groups = { { scope = scope, locations = locations, generation = generation } }
    local visited = { [scope] = true }
    local sharedOrigin = scope:findRoot(uri)?.kind == 'shared'
    local conflict = false
    for _, group in ipairs(groups) do
        for _, loc in ipairs(group.locations) do
            if group.scope:findRoot(loc.uri)?.kind == 'shared' then
                for _, other in ipairs(server.scopes) do
                    if not visited[other] and other:findRoot(loc.uri)?.kind == 'shared' then
                        visited[other] = true
                        local otherAst = other:awaitSnapshot(loc.uri)
                        local otherDoc = other.documents[loc.uri]
                        local otherTarget = otherAst and otherDoc and ls.feature.rename.target(other, otherAst, otherDoc.text, loc.range[1])
                        local revision = other.vm.generation
                        local related = otherTarget and otherTarget.name == target.name
                                    and ls.feature.rename.locations(other, loc.uri, otherTarget, params.newName, task)
                        if not related or #related == 0 then
                            task:reject { code = ls.spec.ErrorCodes.InvalidParams, message = '无法核对共享引用，请分别在各工作区重命名。' }
                            return
                        end
                        if not sharedOrigin and not conflict then
                            local left = declarationKeys(group.scope, loc.uri, loc.range[1])
                            local right = declarationKeys(other, loc.uri, loc.range[1])
                            conflict = not left or not right or not ls.util.equal(left, right)
                        end
                        groups[#groups+1] = { scope = other, locations = related, generation = revision }
                    end
                end
            end
        end
    end
    local localOnly, currentOnly
    if conflict and not sharedOrigin then
        local one, both = '只改' .. scope.name, scope.name .. '与shared'
        local choice = server.client:awaitRequest('window/showMessageRequest', {
            type = 2,
            message = '共享引用在各工作区指向不同声明。只改当前项目会使本端共享引用失效，连同 shared 修改可能使其他项目的引用失效。',
            actions = { { title = one }, { title = both }, { title = '全部' } },
        })
        if choice?.title ~= one and choice?.title ~= both and choice?.title ~= '全部' then
            return
        end
        localOnly = choice.title == one
        currentOnly = choice.title ~= '全部'
    end
    local changes, seen = {}, {}
    for _, group in ipairs(groups) do
        local project = group.scope
        if not class.isValid(project) or project.vm.generation ~= group.generation then
            task:reject { code = ls.spec.ErrorCodes.ContentModified, message = 'Document changed during rename.' }
            return
        end
        if currentOnly and project ~= scope then
            goto continue
        end
        for _, location in ipairs(group.locations) do
            local doc = project.documents[location.uri]
            if not doc or doc.ast ~= project.vm:getCurrentSnapshot(location.uri) then
                task:reject { code = ls.spec.ErrorCodes.ContentModified, message = 'Document changed during rename.' }
                return
            end
            local key = location.uri .. '#' .. location.range[1]
            if not seen[key] and not (localOnly and project:findRoot(location.uri)?.kind == 'shared') then
                local edits = changes[location.uri] or {}
                edits[#edits+1] = { range = doc:makeLSPConverter(server.positionEncoding):range(location.range), newText = params.newName }
                changes[location.uri] = edits
                seen[key] = true
            end
        end
        ::continue::
    end
    task:resolve(workspaceEdit.make(server, changes))
end

ls.capability.register('textDocument/prepareRename', rename)
ls.capability.register('textDocument/rename', rename)
