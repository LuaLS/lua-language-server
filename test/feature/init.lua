require 'config'
require 'scope'
require 'feature'

local root = test.rootUri / 'feature'
local scope <close> = ls.scope.create('feature-test', root)
local caseIndex = 0

---@async
---@param script string
---@return { items: Feature.Hover.Item[], value: string }?
---@return string? errorMessage
local function openHover(script)
    local text, catched = test.catch(script, '!?')
    caseIndex = caseIndex + 1
    local uri = root / ('case{}.lua' % { caseIndex })
    local file <close> = ls.file.setServerText(uri, text)
    local include <close>, includeError = test.checkInclude(text, scope)
    if includeError then
        return nil, includeError
    end
    if include then
        assert(scope:awaitSnapshot(include.uri), '解析 include 失败')
    end
    assert(scope:awaitSnapshot(uri), '解析失败')
    local mark = catched['?']?[1]?[1]
    if not mark then
        scope.vm:publish(uri, nil)
        scope.vm:flushPublications()
        return nil
    end
    local hover = ls.feature.hover(uri, mark)
    scope.vm:publish(uri, nil)
    scope.vm:flushPublications()
    return hover
end

---@async
---@param script string
---@param expects string|string[]|fun(hover: { items: Feature.Hover.Item[], value: string }?)
---@return boolean success
---@return string? errorMessage
function TEST_HOVER(script, expects)
    local hover, includeError = openHover(script:gsub('\n$', ''))
    if includeError then
        return false, includeError
    end
    if type(expects) == 'function' then
        expects(hover)
        return true
    end
    local labels = {}
    for index, item in ipairs(hover?.items or {}) do
        labels[index] = item.label
    end
    if type(expects) == 'string' then
        lt.assertEquals(labels[1], expects, script)
        return true
    end
    lt.assertEquals(#labels, #expects, script)
    for index, label in ipairs(expects) do
        lt.assertEquals(labels[index], label, script)
    end
    return true
end

---@async
---@param script string
---@param callback async fun(catched: table, uri: Uri, scope: Scope): any
---@param config? table<string, any>
---@return any
---@return table|string
function TEST_FRAME(script, callback, config)
    local text, catched = test.catch(script, '!?')
    caseIndex = caseIndex + 1
    local uri = root / ('case{}.lua' % { caseIndex })
    local file <close> = ls.file.setServerText(uri, text)
    local include <close>, includeError = test.checkInclude(text, scope)
    if includeError then
        return nil, includeError
    end
    if config then
        for option, value in pairs(config) do
            scope.config:set(scope.uri, option, value)
        end
    end
    if include then
        assert(scope:awaitSnapshot(include.uri), '解析 include 失败')
    end
    assert(scope:awaitSnapshot(uri), '解析失败')
    local result = callback(catched, uri, scope)
    if config then
        for option in pairs(config) do
            scope.config:set(scope.uri, option, nil)
        end
    end
    scope.vm:publish(uri, nil)
    scope.vm:flushPublications()
    return result, catched
end

test.require 'test.feature.source-node'
test.require 'test.feature.selection'
test.require 'test.feature.hover'
test.require 'test.feature.hover.flow'
test.require 'test.feature.hover.choices'
test.require 'test.feature.hover.package'
test.require 'test.feature.hover.class-call'
test.require 'test.feature.hover.constructor-callback'
test.require 'test.feature.definition'
test.require 'test.feature.file-path'
test.require 'test.feature.symbol-link'
test.require 'test.feature.constructor'
test.require 'test.feature.constructor-fields'
test.require 'test.feature.global-declaration'
test.require 'test.feature.type-guard'
test.require 'test.feature.union-fields'
test.require 'test.feature.optional-call'
test.require 'test.feature.type-hint-length'
test.require 'test.feature.binary'
test.require 'test.feature.environment'
test.require 'test.feature.unpack'
test.require 'test.feature.long-annotations'
test.require 'test.feature.signature-arity'
test.require 'test.feature.parameter-default'
test.require 'test.feature.partial-signature'
test.require 'test.feature.forwarded-signature'
test.require 'test.feature.meta-overload'
test.require 'test.feature.class-factory'
test.require 'test.feature.class-index'
test.require 'test.feature.instance-index'
test.require 'test.feature.diagnostic-hints'
test.require 'test.feature.module-class'
test.require 'test.feature.type-import'
test.require 'test.feature.module-index'
test.require 'test.feature.module-name'
test.require 'test.feature.global-class-alias'
test.require 'test.feature.generic-class-call'
test.require 'test.feature.record-input'
test.require 'test.feature.callback-subclass'
test.require 'test.feature.module-import'
test.require 'test.feature.completion-vm'
test.require 'test.feature.completion-trigger'
test.require 'test.feature.completion-key'
test.require 'test.feature.completion-forward'
test.require 'test.feature.completion-flags'
test.require 'test.feature.completion-postfix'
test.require 'test.feature.references'
test.require 'test.feature.rename'
test.require 'test.feature.implementation'
test.require 'test.feature.diagnostic.deprecated-meta'
test.require 'test.feature.diagnostic.discard-returns'
test.require 'test.feature.diagnostic-vm'
test.require 'test.feature.diagnostic-composite-types'
test.require 'test.feature.diagnostic.pull'
test.require 'test.feature.meta-calls'
test.require 'test.feature.metaprogram'
test.require 'test.feature.meta-format'
test.require 'test.feature.meta-editor'
test.require 'test.feature.meta-resources'
test.require 'test.feature.meta-exports'
test.require 'test.feature.signature-doc'
test.require 'test.feature.diagnostic.different-requires'
test.require 'test.feature.diagnostic.push'
test.require 'test.feature.diagnostic.parallel'

test.require 'test.feature.diagnostic.compatibility'
test.require 'test.feature.diagnostic.member-names'

test.require 'test.feature.diagnostic.closed-table'
test.require 'test.feature.diagnostic.intersection-input'
test.require 'test.feature.diagnostic.class-return'
test.require 'test.feature.diagnostic.flow-sources'
test.require 'test.feature.diagnostic.speculative'
test.require 'test.feature.diagnostic.consistency'
test.require 'test.feature.speculative-module'
test.require 'test.feature.speculative-factory'
test.require 'test.feature.speculative-field'
test.require 'test.feature.speculative-member'
test.require 'test.feature.speculative-default'
test.require 'test.feature.integer-counter'
test.require 'test.feature.speculative-method-result'
test.require 'test.feature.speculative-chain'
test.require 'test.feature.speculative-nullable'
test.require 'test.feature.speculative-registry'
test.require 'test.feature.speculative-index'
test.require 'test.feature.speculative-callback-call'
test.require 'test.feature.instance-array'
test.require 'test.feature.instance-bucket'
test.require 'test.feature.instance-call-array'
test.require 'test.feature.dynamic-index-guard'
test.require 'test.feature.empty-default'
test.require 'test.feature.loop-array'
test.require 'test.feature.speculative-argument'
test.require 'test.feature.speculative-assignment'
test.require 'test.feature.argument-signature'
test.require 'test.feature.diagnostic.nil-field'
test.require 'test.feature.diagnostic.not-indexable'
test.require 'test.feature.diagnostic.operations'
test.require 'test.feature.diagnostic.unreachable'
test.require 'test.feature.diagnostic.signature-pack'
test.require 'test.feature.diagnostic.nil-signature'
test.require 'test.feature.diagnostic.forwarded-callback'
test.require 'test.feature.diagnostic.forwarded-async'
test.require 'test.feature.diagnostic.version'
test.require 'test.feature.stdlib'
test.require 'test.feature.captured-list'
test.require 'test.feature.stdlib-io'
test.require 'test.feature.stdlib-text'
