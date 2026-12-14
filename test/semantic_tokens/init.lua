local core      = require 'core.semantic-tokens'
local files     = require 'files'
local catch     = require 'catch'
local define    = require 'proto.define'
local guide     = require 'parser.guide'
local converter = require 'proto.converter'
local util      = require 'utility'

rawset(_G, 'TEST', true)

local TokenTypeNames = util.revertMap(define.TokenTypes)

---@param script string
---@param rawTokens integer[]
---@return table[]
local function decodeTokens(script, rawTokens)
    local state = files.getState(TESTURI)
    assert(state)
    local tokens = {}
    local line = 0
    local char = 0
    for i = 1, #rawTokens, 5 do
        local deltaLine = rawTokens[i]
        local deltaChar = rawTokens[i + 1]
        local length    = rawTokens[i + 2]
        local tokenType = rawTokens[i + 3]
        local tokenMod  = rawTokens[i + 4]
        if deltaLine == 0 then
            char = char + deltaChar
        else
            line = line + deltaLine
            char = deltaChar
        end
        local startPos  = converter.unpackPosition(state, converter.position(line, char))
        local finishPos = converter.unpackPosition(state, converter.position(line, char + length))
        local startOff  = guide.positionToOffset(state, startPos) + 1
        local finishOff = guide.positionToOffset(state, finishPos)
        tokens[#tokens+1] = {
            line      = line,
            char      = char,
            length    = length,
            text      = script:sub(startOff, finishOff),
            type      = TokenTypeNames[tokenType] or tokenType,
            modifiers = tokenMod,
        }
    end
    return tokens
end

local function matchToken(tok, spec)
    for k, v in pairs(spec) do
        if tok[k] ~= v then
            return false
        end
    end
    return true
end

---@diagnostic disable: await-in-sync
---@param script string
function TEST(script)
    return function (expect)
        local newScript, catched = catch(script, '?')
        local range = catched['?'][1]
        local startPos  = range and range[1] or 0
        local finishPos = range and range[2] or math.huge
        files.setText(TESTURI, newScript)
        local _ <close> = function ()
            files.remove(TESTURI)
        end
        local raw = core(TESTURI, startPos, finishPos) or {}
        local tokens = decodeTokens(newScript, raw)
        if type(expect) == 'function' then
            expect(tokens)
            return
        end
        for _, exp in ipairs(expect) do
            local found = false
            for _, tok in ipairs(tokens) do
                if matchToken(tok, exp) then
                    found = true
                    break
                end
            end
            if not found then
                error(('Expected semantic token not found:\n%s\nActual tokens:\n%s'):format(
                    util.dump(exp),
                    util.dump(tokens)
                ))
            end
        end
        if expect.excludes then
            for _, bad in ipairs(expect.excludes) do
                for _, tok in ipairs(tokens) do
                    if matchToken(tok, bad) then
                        error(('Unexpected semantic token found:\n%s\nMatched:\n%s'):format(
                            util.dump(bad),
                            util.dump(tok)
                        ))
                    end
                end
            end
        end
    end
end

require 'semantic_tokens.doc_default'
