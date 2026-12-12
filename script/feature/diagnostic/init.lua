local define  = require 'feature.diagnostic.define'
local disable = require 'feature.diagnostic.disable'
local track = require 'feature.diagnostic.generation'

---@class Feature.Diagnostic.Related
---@field uri Uri
---@field start integer
---@field finish integer
---@field message string

---@class Feature.Diagnostic
---@field code string
---@field level integer
---@field start integer
---@field finish integer
---@field message string
---@field data? string
---@field tags? integer[]
---@field related? Feature.Diagnostic.Related[]

---@class Feature.Diagnostic.Param
---@field uri Uri
---@field scope Scope
---@field document Document
---@field ast LuaParser.Ast
---@field errors { code: string, start: integer, finish: integer, related?: { start: integer, finish: integer } }[]
---@field text string

---@alias Feature.Diagnostic.Provider async fun(param: Feature.Diagnostic.Param, callback: fun(diag: Feature.Diagnostic))

---@type { callback: Feature.Diagnostic.Provider, source: string }[]
local providers = {}

---@param callback Feature.Diagnostic.Provider
function ls.feature.provider.diagnostic(callback)
    providers[#providers+1] = {
        callback = callback,
        source = debug.getinfo(2, 'S').short_src,
    }
end

---@param scope Scope
---@param uri Uri
---@param diag Feature.Diagnostic
---@param opened boolean
---@return boolean
local function acceptSemantic(scope, uri, diag, opened)
    local status = define.getFileStatus(scope, uri, diag.code)
    if status == 'None' then
        return false
    end
    if status == 'Opened' and not opened then
        return false
    end
    diag.level = define.getSeverity(scope, uri, diag.code)
    return true
end

---@async
---@param uri Uri
---@param partialPush? fun(item: Feature.Diagnostic)
---@return Feature.Diagnostic[]
function ls.feature.diagnostic(uri, partialPush)
    local snapshot, document, scope = ls.feature.helper.awaitSnapshot(uri)
    if not snapshot or not document or not scope then
        return {}
    end
    if not scope.config:get(uri, 'Lua.diagnostics.enable') then
        return {}
    end
    local scheme = ls.uri.split(uri)
    local enableScheme = scope.config:get(uri, 'Lua.diagnostics.enableScheme')
    if not ls.util.arrayHas(enableScheme, scheme) then
        return {}
    end

    local opened = document.file:isOpenedByClient()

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
        return {}
    end
    if scope:isIgnored(uri) and isDisabledByFileStatus('Lua.diagnostics.ignoredFiles') then
        return {}
    end

    local text = document.text
    local disableRanges = disable.buildRanges(snapshot, text)

    local disables = ls.util.arrayToHash(scope.config:get(uri, 'Lua.diagnostics.disable') or {})
    local positionConverter = document.positionConverter

    ---@type Feature.Diagnostic.Param
    local param = {
        uri      = uri,
        scope    = scope,
        document = document,
        ast      = snapshot,
        errors   = snapshot.errors,
        text     = text,
    }

    local function isDisabled(diag, isSyntax)
        if disables[diag.code] then
            return true
        end
        local row = positionConverter:offsetToPosition(diag.start)
        return disable.isDisabled(disableRanges, row, diag.code, isSyntax)
    end

    local task = ls.task.getCurrentTask()
    if task then
        track(scope.vm, task)
    end
    local results = {}
    local accepted = {}
    local function accept(diag)
        local isSyntax = diag.data == 'syntax'
        if isDisabled(diag, isSyntax) then
            return
        end
        if not isSyntax then
            if not acceptSemantic(scope, uri, diag, opened) then
                return
            end
            local starts = accepted[diag.code]
            if not starts then
                starts = {}
                accepted[diag.code] = starts
            end
            if starts[diag.start] then
                return
            end
            starts[diag.start] = true
        end
        results[#results+1] = diag
        partialPush?(diag)
    end

    for _, provider in ipairs(providers) do
        task?:delay()
        local started = os.clock()
        provider.callback(param, accept)
        local elapsed = os.clock() - started
        if elapsed > 0.1 then
            log.warn('诊断耗时 {%.3f}s：{}，{}' % {
                elapsed,
                provider.source,
                uri,
            })
        end
    end

    return results
end

ls.file.onDidChange:on(function (uri)
    if ls.server?.pullDiagnostics then
        return
    end
    local scope = ls.scope.find(uri)
    if scope?.ready then
        ---@cast scope -?
        local document = scope:getDocument(uri)
        if document then
            local diagnostic = document.diagnostic
            if not diagnostic then
                diagnostic = New 'Feature.Diagnostic.File' (scope, uri)
                document.diagnostic = diagnostic
            end
            diagnostic:refreshThrottle(1)
        end
    end
end)

---@param scope Scope
ls.scope.onDidLoad:on(function (scope)
    if ls.server?.pullDiagnostics then
        return
    end
    if not scope.diagnostic then
        scope.diagnostic = New 'Feature.Diagnostic.Scope' (scope)
    end
    scope.diagnostic:refreshNow()
end)


require 'feature.diagnostic.file'
require 'feature.diagnostic.scope'

-- 已迁移到新 VM 快照入口的诊断
require 'feature.diagnostic.providers.syntax'
require 'feature.diagnostic.providers.binding'
require 'feature.diagnostic.providers.empty-block'
require 'feature.diagnostic.providers.trailing-space'
require 'feature.diagnostic.providers.redundant-return'
require 'feature.diagnostic.providers.code-after-break'
require 'feature.diagnostic.providers.unknown-diag-code'
require 'feature.diagnostic.providers.duplicate-doc-param'
require 'feature.diagnostic.providers.duplicate-doc-alias'
require 'feature.diagnostic.providers.duplicate-doc-field'
require 'feature.diagnostic.providers.unused-local'
require 'feature.diagnostic.providers.unused-function'
require 'feature.diagnostic.providers.unused-label'
require 'feature.diagnostic.providers.unused-vararg'
require 'feature.diagnostic.providers.redefined-local'
require 'feature.diagnostic.providers.duplicate-index'
require 'feature.diagnostic.providers.unknown-cast-variable'
require 'feature.diagnostic.providers.newline-call'
require 'feature.diagnostic.providers.newfield-call'
require 'feature.diagnostic.providers.undefined-doc-name'
require 'feature.diagnostic.providers.undefined-doc-class'
require 'feature.diagnostic.providers.undefined-doc-param'
require 'feature.diagnostic.providers.doc-field-no-class'
require 'feature.diagnostic.providers.circle-doc-class'
require 'feature.diagnostic.providers.incomplete-signature-doc'
require 'feature.diagnostic.providers.missing-global-doc'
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
require 'feature.diagnostic.providers.missing-parameter'
require 'feature.diagnostic.providers.redundant-parameter'
require 'feature.diagnostic.providers.missing-return'
require 'feature.diagnostic.providers.missing-return-value'
require 'feature.diagnostic.providers.redundant-return-value'
require 'feature.diagnostic.providers.undefined-field'
require 'feature.diagnostic.providers.need-check-nil'
require 'feature.diagnostic.providers.assign-type-mismatch'
require 'feature.diagnostic.providers.param-type-mismatch'
require 'feature.diagnostic.providers.return-type-mismatch'
require 'feature.diagnostic.providers.undefined-global'
