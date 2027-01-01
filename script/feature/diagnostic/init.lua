local valueCache = require 'vm.value-cache'
local define  = require 'feature.diagnostic.define'
local compatibility = require 'config.compatibility'
local disable = require 'feature.diagnostic.disable'
local track = require 'feature.diagnostic.generation'
local reachability = require 'feature.diagnostic.reachability'

---@class Feature.Diagnostic.Related
---@field uri Uri
---@field start integer
---@field finish integer
---@field message string

---@class Feature.Diagnostic
---@field code string
---@field level 0 | LSP.DiagnosticSeverity # 0 只用于汇总前的占位
---@field start integer
---@field finish integer
---@field message string
---@field data? string
---@field moduleTarget? Uri # 工作区诊断汇总前的候选目标
---@field fromParser? true
---@field signatureExports? integer[] # 签名缺项共用位置去重，已报告时无需再提示相应导出缺文档
---@field tags? LSP.DiagnosticTag[]
---@field related? Feature.Diagnostic.Related[]
---@field linkedStart? integer # 同一诊断的另一处位置，任意一处抑制时两处一起隐藏

---@class Feature.Diagnostic.Param
---@field moduleFiles? Feature.ModuleFiles
---@field comparisons? table
---@field unusedNameFilter? Glob
---@field uri Uri
---@field scope Scope
---@field document Document
---@field ast LuaParser.Ast
---@field nodes Feature.Diagnostic.Nodes
---@field positionConverter PositionConverter
---@field annotations? Feature.Diagnostic.AnnotationScope
---@field getCallable async fun(node: integer): VM.Value?
---@field unresolvedCallees? table<integer, VM.Value>
---@field parameterOverloads? table<integer, { selected: VM.OverloadSet, original?: VM.OverloadSet, beforeLiterals?: VM.OverloadSet }>
---@field blocks? Feature.Diagnostic.BlockScope
---@field unreachable? table<integer, boolean>
---@field globals? Feature.Diagnostic.GlobalScope
---@field builtinChecks? Feature.Diagnostic.BuiltinChecks
---@field errors { code: string, start: integer, finish: integer, related?: { start: integer, finish: integer } }[]
---@field text string

---@alias Feature.Diagnostic.Provider async fun(param: Feature.Diagnostic.Param, callback: fun(diag: Feature.Diagnostic))

---@type { callback: Feature.Diagnostic.Provider, source: string, code?: string }[]
local providers = {}

---@param callback Feature.Diagnostic.Provider
---@param code? string
function ls.feature.provider.diagnostic(callback, code)
    providers[#providers+1] = {
        callback = callback,
        code = code,
        source = debug.getinfo(2, 'S')?.short_src or '?',
    }
end

---@param scope Scope
---@param uri Uri
---@param code string
---@param opened boolean
---@return boolean
local function acceptsFile(scope, uri, code, opened)
    local status = define.getFileStatus(scope, uri, code)
    return status ~= 'None' and (opened or status ~= 'Opened')
end

---@param scope Scope
---@param uri Uri
---@param opened boolean
---@return boolean
---@async
local function enabled(scope, uri, opened)
    if not scope.config:get(uri, 'Lua.diagnostics.enable') then
        return false
    end
    local scheme = ls.uri.split(uri)
    local enableScheme = scope.config:get(uri, 'Lua.diagnostics.enableScheme')
    if not ls.util.arrayHas(enableScheme, scheme) then
        return false
    end

    ---@param option string
    ---@return boolean
    local function isDisabledByFileStatus(option)
        local status = scope.config:get(uri, option)
        if status == 'Disable' then
            return true
        end
        if status == 'Opened' and not opened then
            return true
        end
        return false
    end

    local root = scope:findRoot(uri)
    if root and root.kind == 'library' and isDisabledByFileStatus('Lua.diagnostics.libraryFiles') then
        return false
    end
    if scope:isIgnored(uri) and isDisabledByFileStatus('Lua.diagnostics.ignoredFiles') then
        return false
    end

    return true
end

---@param document Document
---@param scope Scope
---@param uri Uri
---@param snapshot LuaParser.Ast
---@return fun(diag: Feature.Diagnostic, isSyntax: boolean, inBlock?: boolean): boolean
local function makeFilter(document, scope, uri, snapshot)
    local positionConverter = document.positionConverter
    local disableRanges = disable.buildRanges(snapshot, positionConverter)

    local disables = {}
    for _, code in ipairs(scope.config:get(uri, 'Lua.diagnostics.disable') or {}) do
        disables[define.canonicalName(code)] = true
    end

    return function (diag, isSyntax, inBlock)
        if inBlock then return false end
        if define.matchesAny(disables, diag.code) then
            return true
        end
        if diag.linkedStart then
            local linked = positionConverter:offsetToPosition(diag.linkedStart)
            if disable.isDisabled(disableRanges, linked, diag.code, isSyntax) then
                return true
            end
        end
        local row = positionConverter:offsetToPosition(diag.start)
        return disable.isDisabled(disableRanges, row, diag.code, isSyntax)
    end
end

local function comparisons(config, uri)
    return {
        strictInteger = config:get(uri, 'Lua.type.castNumberToInteger') == false,
        structuralClasses = not config:get(uri, 'Lua.type.strictClassCheck'),
        weakUnion = config:get(uri, 'Lua.type.weakUnionCheck'),
        weakNil = config:get(uri, 'Lua.type.weakNilCheck'),
    }
end

---@class Feature.Diagnostic.Nodes
---@field [string] integer[]
---@field calls integer[]
---@field assignments integer[]
---@field accesses integer[]
---@field declarations integer[]
---@field annotations integer[]
---@field bindings integer[]

local nodeGroups = {
    ['field'] = 'accesses',
    ['method'] = 'accesses',
    ['index'] = 'accesses',
    ['safe-field'] = 'accesses',
    ['safe-method'] = 'accesses',
    ['safe-index'] = 'accesses',
    ['call'] = 'accesses',
    ['chunk'] = 'declarations',
    ['block'] = 'declarations',
    ['do'] = 'declarations',
    ['function'] = 'declarations',
    ['for-numeric'] = 'declarations',
    ['for-in'] = 'declarations',
    ['while'] = 'declarations',
    ['repeat'] = 'declarations',
    ['if'] = 'declarations',
    ['function-declaration'] = 'declarations',
    ['global-function'] = 'declarations',
    ['cat-async-params'] = 'declarations',
    ['class'] = 'annotations',
    ['cat-declareclass'] = 'annotations',
    ['cat-cast'] = 'annotations',
    ['annotated-expression'] = 'annotations',
    ['cat-alias'] = 'annotations',
    ['cat-generics'] = 'annotations',
    ['cat-generic'] = 'annotations',
    ['cat-field'] = 'annotations',
    ['cat-subtract'] = 'annotations',
    ['cat-call'] = 'annotations',
    ['cat-operator'] = 'annotations',
    ['name'] = 'bindings',
    ['param'] = 'bindings',
}

---@async
---@param ast LuaParser.Ast
---@return Feature.Diagnostic.Nodes
local function indexNodes(ast)
    local calls, assignments = {}, {}
    local nodes = {
        calls = calls,
        assignments = assignments,
        accesses = {},
        declarations = {},
        annotations = {},
        bindings = {},
    }
    local checkpoint = ls.await.step(500)
    for node, kind in ipairs(ast.kind) do
        checkpoint()
        local group = nodes[kind]
        if not group then
            group = {}
            nodes[kind] = group
        end
        group[#group+1] = node
        local name = nodeGroups[kind]
        if name then
            local related = nodes[name]
            related[#related+1] = node
        end
        if kind == 'call' or kind == 'safe-call' then
            calls[#calls+1] = node
        elseif kind == 'local' or kind == 'global' or kind == 'assign' then
            assignments[#assignments+1] = node
        end
    end
    return nodes
end

local metaChecks = compatibility.canonicalize(compatibility.codes, {
    ['assign-type-mismatch'] = true, ['param-type-mismatch'] = true,
    ['return-type-mismatch'] = true, ['missing-parameter'] = true,
    ['redundant-parameter'] = true, ['missing-return'] = true,
    ['missing-return-value'] = true, ['redundant-return-value'] = true,
})

---@async
---@param param Feature.Diagnostic.Param
---@param accept fun(diag: Feature.Diagnostic, inBlock?: boolean)
---@param opened boolean
---@param inner VM
---@param base integer
---@param body? string
local function checkContext(param, accept, opened, inner, base, body)
    local vm, uri = param.scope.vm, param.uri
    local entries = vm.meta?.files[uri] or {}
    local guard <close> = valueCache.beginDiagnostic(inner)
    local ast = inner.files[uri]
    if not ast then return end
    local converter = body and require 'tools.position-converter'.parse(body) or param.positionConverter
    ---@type Feature.Diagnostic.Param
    local checks = {
        scope = {
            vm = inner, config = param.scope.config,
            findRoot = function (_, source) return param.scope:findRoot(source) end,
        },
        comparisons = comparisons(param.scope.config, uri),
        uri = uri, document = param.document, text = body or param.text,
        ast = ast, nodes = indexNodes(ast), errors = ast.errors, positionConverter = converter,
        getCallable = function (node) ---@async
            local value = inner:evaluate(uri, node)
            if ls.vm.isSpeculative(value) then return nil end
            return ls.vm.resolveCallSite(inner, uri, node, value)
        end,
    }
    local report, flush = reachability.reporter(checks, function (diag)
        if body then
            diag.start, diag.finish = diag.start + base, diag.finish + base
            if diag.linkedStart then diag.linkedStart = diag.linkedStart + base end
            for _, related in ipairs(diag.related or {}) do
                if related.uri == uri then
                    related.start, related.finish = related.start + base, related.finish + base
                end
            end
        end
        accept(diag, true)
    end)
    local ranges = disable.buildRanges(ast, converter)
    local function emit(diag)
        diag.code = define.canonicalName(diag.code)
        local row = converter:offsetToPosition(diag.start)
        if body then
            if not disable.isDisabled(ranges, row, diag.code, define.isSyntax(diag.code)) then report(diag) end
            return
        end
        for _, entry in ipairs(entries) do
            local b = entry.block
            if diag.start >= b.start and diag.start <= b.bodyStart + #b.body then
                if not disable.isDisabled(ranges, row, diag.code, define.isSyntax(diag.code), b.bodyStart) then
                    report(diag)
                end
                return
            end
        end
    end
    if not body then
        require('metaprogram.host').checkNames(vm, inner, uri, entries, emit)
        require('metaprogram.capabilities')(vm, inner, entries, emit)
        flush()
    end
    for _, provider in ipairs(providers) do
        local name = provider.code
        if name and metaChecks[define.canonicalName(name)] and acceptsFile(param.scope, uri, name, opened) then
            provider.callback(checks, emit)
            flush()
        end
    end
end

---@async
---@param param Feature.Diagnostic.Param
---@param accept fun(diag: Feature.Diagnostic, inBlock?: boolean)
---@param opened boolean
local function checkBlocks(param, accept, opened)
    local vm, uri = param.scope.vm, param.uri
    if not vm.meta?.files[uri] and not param.ast.customOffsets then return end
    if not vm.enableCustomAliases and not vm.trustedCustomSnapshots[param.ast] then return end
    require 'metaprogram.editor'.eachContext(vm, uri, 0, #param.text, function (inner, base, body) ---@async
        checkContext(param, accept, opened, inner, base, body)
    end)
end

---@async
---@param uri Uri
---@param partialPush? fun(item: Feature.Diagnostic)
---@param moduleFiles? Feature.ModuleFiles
---@return Feature.Diagnostic[]
local function diagnose(uri, partialPush, moduleFiles)
    local file <close> = ls.watch.begin('diagnose', uri)
    file?:stage('snapshot')
    local snapshot, document, scope = ls.feature.helper.awaitSnapshot(uri)
    if not snapshot or not document or not scope then
        file?:finish('no-snapshot')
        return {}
    end
    if snapshot.binary then
        file?:finish('binary')
        return {}
    end
    local opened = scope.checkAllFiles or document.file:isOpenedByClient()
    if not enabled(scope, uri, opened) then
        file?:finish('disabled')
        return {}
    end
    local guard <close> = valueCache.beginDiagnostic(scope.vm)
    local isDisabled = makeFilter(document, scope, uri, snapshot)
    local text = document.text
    local positionConverter = document.positionConverter

    -- 多条规则查询同一个调用。未解析出签名也只在本轮文件诊断内复用。
    local callees, unresolvedCallees = {}, {}
    local beforeQuery = ls.await.step(1)
    ---@async
    ---@param node integer
    ---@return VM.Value?
    local function getCallable(node)
        local cached = callees[node]
        if cached ~= nil then
            return cached or nil
        end
        beforeQuery()
        local value, complete = scope.vm:evaluate(uri, node)
        if ls.vm.isSpeculative(value) then
            callees[node] = false
            return nil
        end
        local callable = ls.vm.resolveCallSite(scope.vm, uri, node, value)
        callable = ls.vm.callSiteParameters(scope.vm, uri, snapshot, node, callable)
        if complete and not callable then unresolvedCallees[node] = value end
        callees[node] = callable or false
        return callable
    end

    local task = ls.task.getCurrentTask()
    if task then
        track(scope.vm, task)
    end
    ---@type Feature.Diagnostic.Param
    local param = {
        uri      = uri,
        scope    = scope,
        document = document,
        ast      = snapshot,
        nodes    = indexNodes(snapshot),
        comparisons = comparisons(scope.config, uri),
        getCallable = getCallable,
        unresolvedCallees = unresolvedCallees,
        moduleFiles = moduleFiles,
        positionConverter = positionConverter,
        errors   = snapshot.errors,
        text     = text,
    }

    local results = {}
    local accepted = {}
    local function push(diag)
        results[#results+1] = diag
        partialPush?(diag)
    end
    local report, flush = reachability.reporter(param, push)
    local function accept(diag, inBlock)
        diag.code = define.canonicalName(diag.code)
        local isSyntax = diag.data == 'syntax' and define.isSyntax(diag.code)
        if isDisabled(diag, isSyntax, inBlock) then
            return
        end
        if not isSyntax then
            if not acceptsFile(scope, uri, diag.code, opened) then
                return
            end
            diag.level = define.getSeverity(scope, uri, diag.code)
            local exports = diag.signatureExports
            diag.signatureExports = nil
            local key = exports and 'cats-incomplete-signature' or diag.code
            local starts = accepted[key]
            if not starts then
                starts = {}
                accepted[key] = starts
            end
            if exports and #exports > 0 then
                local covered = accepted['cats-missing-local-export'] or {}
                for _, start in ipairs(exports) do
                    covered[start] = true
                end
                accepted['cats-missing-local-export'] = covered
            end
            if starts[diag.start] then
                return
            end
            starts[diag.start] = true
        end
        if inBlock then
            push(diag)
        else
            report(diag)
        end
    end

    for _, provider in ipairs(providers) do
        -- 只让就绪的前台任务先运行，避免补全等待解析时阻塞整个后台队列。
        task?:delay()
        local zone <close> = ls.tracy and ls.tracy.zone(provider.source)
        local started = os.clock()
        if not provider.code or acceptsFile(scope, uri, provider.code, opened) then
            file?:stage(provider.code or provider.source)
            provider.callback(param, accept)
            flush()
        end
        local elapsed = os.clock() - started
        if elapsed > 0.1 then
            log.debug('诊断累计耗时（含让出） {%.3f}s：{}，{}' % {
                elapsed,
                provider.source,
                uri,
            })
        end
    end

    file?:stage('metaprogram')
    checkBlocks(param, accept, opened)
    require 'metaprogram.providers'.diagnostic(param, accept, function (name)
        name = define.canonicalName(name)
        return (not define.diagnosticDatas[name] or define.metaRules[name]) and acceptsFile(scope, uri, name, opened)
    end)
    flush()
    file?:finish(#results)
    return results
end

--- 立即取得当前文件包含跨文件检查的完整诊断。
---@async
---@param uri Uri
---@param partialPush? fun(item: Feature.Diagnostic)
---@return Feature.Diagnostic[]
function ls.feature.diagnostic(uri, partialPush)
    return diagnose(uri, partialPush)
end

--- 在工作区遍历中收集文件报告，模块候选留待本批结束时核对。
---@async
---@param uri Uri
---@param files Feature.ModuleFiles
---@return Feature.Diagnostic[]
local function collect(uri, files)
    return diagnose(uri, nil, files)
end

local syntax = require 'feature.diagnostic.providers.syntax'

---@async
---@param document Document
---@param diagnostic Feature.Diagnostic.File
local function previewSyntax(document, diagnostic)
    local scope = diagnostic.scope
    local uri = document.file.uri
    if not enabled(scope, uri, true) then
        return
    end
    local snapshot = scope:awaitSyntaxSnapshot(uri)
    if not snapshot or not document.file:isOpenedByClient() or document.diagnostic ~= diagnostic then
        return
    end
    local results = {}
    if #snapshot.errors > 0 then
        local isDisabled = makeFilter(document, scope, uri, snapshot)
        syntax.collect(uri, snapshot, function (diag)
            if not isDisabled(diag, true) then
                results[#results+1] = diag
            end
        end)
    end
    diagnostic:pushPartial(results)
end

ls.file.onDidChange:on(function (uri)
    local scope = ls.scope.find(uri)
    if scope?.ready then
        local document = scope:getDocument(uri)
        if document then
            local diagnostic = document.diagnostic
            if not diagnostic then
                diagnostic = New 'Feature.Diagnostic.File' (scope, uri)
                document.diagnostic = diagnostic
            end
            local opened = document.file:isOpenedByClient()
            diagnostic:refreshAfter(opened and 0.35 or 1)
            scope.diagnostic?:schedule(opened and 'OnChange' or 'OnSave')
            if opened then
                ---@async
                ls.await.call(function ()
                    previewSyntax(document, diagnostic)
                end)
            end
        end
    end
end)

ls.file.onDidRemove:on(function (uri)
    ls.scope.find(uri)?.diagnostic?:schedule('OnSave')
end)

---@param scope Scope
ls.scope.onDidLoad:on(function (scope)
    if not scope.diagnostic then
        scope.diagnostic = New 'Feature.Diagnostic.Scope' (scope)
    end
    if scope.config:get(scope.uri, 'Lua.diagnostics.workspaceDelay') >= 0 then
        local workspace = scope.diagnostic
        if not workspace.task or workspace.task.resolved or workspace.runningRevision ~= scope.configRevision then
            workspace:refreshAfter(0.05)
        end
    else
        for _, document in pairs(scope.documents) do
            if document.file:isOpenedByClient() then
                ls.file.onDidChange:fire(document.file.uri)
            end
        end
    end
end)


require 'feature.diagnostic.file'
require 'feature.diagnostic.scope'

-- 已迁移到新 VM 快照入口的诊断
require 'feature.diagnostic.providers.binding'
require 'feature.diagnostic.providers.empty-block'
require 'feature.diagnostic.providers.trailing-space'
require 'feature.diagnostic.providers.unreachable-code'
require 'feature.diagnostic.providers.unknown-diag-code'
require 'feature.diagnostic.providers.operator'
require 'feature.diagnostic.providers.duplicate-doc-param'
require 'feature.diagnostic.providers.duplicate-doc-alias'
require 'feature.diagnostic.providers.duplicate-doc-field'
require 'feature.diagnostic.providers.unused-local'
require 'feature.diagnostic.providers.unused-function'
require 'feature.diagnostic.providers.unused-label'
require 'feature.diagnostic.providers.unused-vararg'
require 'feature.diagnostic.providers.redefined-local'
require 'feature.diagnostic.providers.duplicate-index'
require 'feature.diagnostic.providers.duplicate-set-field'
require 'feature.diagnostic.providers.unknown-cast-variable'
require 'feature.diagnostic.providers.cast-type-mismatch'
require 'feature.diagnostic.providers.cannot-infer-type'
require 'feature.diagnostic.providers.ambiguity-1'
local modules = require 'feature.diagnostic.providers.different-requires'
require 'feature.diagnostic.providers.newline-call'
require 'feature.diagnostic.providers.newfield-call'
require 'feature.diagnostic.providers.undefined-doc-name'
require 'feature.diagnostic.providers.undefined-doc-class'
require 'feature.diagnostic.providers.undefined-doc-param'
require 'feature.diagnostic.providers.doc-field-no-class'
require 'feature.diagnostic.providers.circle-doc-class'
require 'feature.diagnostic.providers.incomplete-signature-doc'
require 'feature.diagnostic.providers.missing-global-doc'
require 'feature.diagnostic.providers.strict-signature-doc'
require 'feature.diagnostic.providers.unbalanced-assignments'
require 'feature.diagnostic.providers.redundant-value'
require 'feature.diagnostic.providers.lowercase-global'
require 'feature.diagnostic.providers.global-element'
require 'feature.diagnostic.providers.count-down-loop'
require 'feature.diagnostic.providers.close-non-object'
require 'feature.diagnostic.providers.discard-returns'
require 'feature.diagnostic.providers.await-in-sync'
require 'feature.diagnostic.providers.global-in-nil-env'
require 'feature.diagnostic.providers.deprecated'
require 'feature.diagnostic.providers.version-mismatch'
require 'feature.diagnostic.providers.missing-parameter'
require 'feature.diagnostic.providers.redundant-parameter'
require 'feature.diagnostic.providers.missing-fields'
require 'feature.diagnostic.providers.missing-return'
require 'feature.diagnostic.providers.missing-return-value'
require 'feature.diagnostic.providers.redundant-return-value'
require 'feature.diagnostic.providers.undefined-field'
require 'feature.diagnostic.providers.invisible'
require 'feature.diagnostic.providers.inject-field'
require 'feature.diagnostic.providers.need-check-nil'
require 'feature.diagnostic.providers.not-indexable'
require 'feature.diagnostic.providers.operations'
require 'feature.diagnostic.providers.assign-type-mismatch'
require 'feature.diagnostic.providers.param-type-mismatch'
require 'feature.diagnostic.providers.return-type-mismatch'
require 'feature.diagnostic.providers.undefined-global'

--- 收集文件报告，允许编辑器在补查跨文件冲突期间展示已完成的结果。
---@async
---@param scope Scope
---@param uri Uri
---@param partialPush fun(item: Feature.Diagnostic)
---@param pending fun(items: Feature.Diagnostic[])
---@return Feature.Diagnostic[]?
local function collectDocument(scope, uri, partialPush, pending)
    local files = {}
    local items = diagnose(uri, function (item)
        if not item.moduleTarget then partialPush(item) end
    end, files)
    if not files[uri] or #files[uri] == 0 then return items end
    local scan <close> = ls.watch.begin('module-scan', uri)
    local results = modules.resolveFile(scope, items, pending)
    scan?:finish()
    return results
end

return { collect = collect, collectDocument = collectDocument, finish = modules.finish, modules = modules }
