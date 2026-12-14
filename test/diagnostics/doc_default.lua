local diagProvider = require 'provider.diagnostic'
local diagProto    = require 'proto.diagnostic'
local define       = require 'proto.define'
local files        = require 'files'
local lang         = require 'language'
local compare      = require 'compare'

local function getSyntaxDiags(script)
    files.setText(TESTURI, script)
    files.open(TESTURI)
    local _ <close> = function ()
        files.remove(TESTURI)
    end
    local state = files.getState(TESTURI)
    assert(state)
    return diagProvider.syntaxErrors(TESTURI, state) or {}
end

do
    local nameMap = diagProto.getDiagAndErrNameMap()
    assert(nameMap['luadoc-miss-default-value'], 'missing luadoc-miss-default-value in diag name map')
    assert(nameMap['luadoc-vararg-default'], 'missing luadoc-vararg-default in diag name map')
end

do
    local originLang = lang.id
    local _ <close> = function ()
        lang(originLang)
    end
    local locales = { 'en-us', 'zh-cn', 'zh-tw', 'ja-jp', 'es-419', 'pt-br' }
    for _, localeId in ipairs(locales) do
        lang(localeId)
        local missMsg = lang.script.PARSER_LUADOC_MISS_DEFAULT_VALUE
        local varMsg  = lang.script.PARSER_LUADOC_VARARG_DEFAULT
        assert(missMsg ~= 'PARSER_LUADOC_MISS_DEFAULT_VALUE',
            ('missing PARSER_LUADOC_MISS_DEFAULT_VALUE in locale %s'):format(localeId))
        assert(varMsg ~= 'PARSER_LUADOC_VARARG_DEFAULT',
            ('missing PARSER_LUADOC_VARARG_DEFAULT in locale %s'):format(localeId))

        local diags = getSyntaxDiags [[
---@param a number =
---@param ... number = 18
function f(a, ...) end
]]
        assert(#diags == 2, ('expected 2 syntax diagnostics in %s, got %d'):format(localeId, #diags))

        assert(diags[1].code == 'luadoc-miss-default-value', diags[1].code)
        assert(diags[1].severity == define.DiagnosticSeverity.Warning, tostring(diags[1].severity))
        assert(diags[1].message == missMsg, ('unexpected message in %s: %s'):format(localeId, diags[1].message))
        assert(diags[1].range.start.line == 0 and diags[1].range['end'].line == 0)

        assert(diags[2].code == 'luadoc-vararg-default', diags[2].code)
        assert(diags[2].severity == define.DiagnosticSeverity.Warning, tostring(diags[2].severity))
        assert(diags[2].message == varMsg, ('unexpected message in %s: %s'):format(localeId, diags[2].message))
        assert(diags[2].range.start.line == 1 and diags[2].range['end'].line == 1)
        assert(diags[2].range.start.character < diags[2].range['end'].character)
    end

    -- Verify exact en-us text
    lang('en-us')
    assert(lang.script.PARSER_LUADOC_MISS_DEFAULT_VALUE == '<default value> expected.')
    assert(lang.script.PARSER_LUADOC_VARARG_DEFAULT == 'Vararg parameter cannot have a default value.')
end

do
    local diags = getSyntaxDiags [[
---@param a? number = 18
---@param b string = "hi"
---@param c table = {}
---@param d number = math.huge
---@param e table = `{ x = 1 }`
function valid(a, b, c, d, e) end
]]
    assert(#diags == 0, ('expected 0 syntax diagnostics, got %d'):format(#diags))
end

do
    local diags = getSyntaxDiags [[
---@class C
---@field x number =
---@type fun(a: number = 1.2.3, ...: number = 1)
---@type { k: number = , v: string = 1.2.3 }
---@param s string = "unclosed
local t
]]
    local codes = {}
    for i, diag in ipairs(diags) do
        codes[i] = diag.code
    end
    assert(compare.eq(codes, {
        'luadoc-miss-default-value',
        'luadoc-miss-default-value',
        'luadoc-vararg-default',
        'luadoc-miss-default-value',
        'luadoc-miss-default-value',
        'luadoc-miss-default-value',
    }))
end

do
    local diags = getSyntaxDiags [[
---@diagnostic disable-next-line: luadoc-miss-default-value
---@param a number =
---@diagnostic disable-next-line: luadoc-vararg-default
---@param ... number = 18
function suppressed(a, ...) end
]]
    assert(#diags == 0, ('expected 0 diagnostics when suppressed, got %d'):format(#diags))
end
