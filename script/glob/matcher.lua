local m = require 'lpeglabel'

local Slash  = m.S('/\\')^1
local Symbol = m.S',{}[]*?/\\'
local Char   = 1 - Symbol
local Path   = (1 - m.S[[\/*?"<>|]])^1 * Slash
local NoWord = #(m.P(-1) + Symbol)
local EntryChar = 1 - m.S('/\\')
local EntryPath = EntryChar ^ 1 * Slash
local function whatHappened()
    return m.Cmt(m.P(1)^1, function (...)
        print(...)
    end)
end

---@class glob.patternMatcher
---@field needDirectory? true
---@field state { neg?: true }
---@field matcher userdata
local mt = {}
mt.__index = mt
mt.__name = 'matcher'

function mt:exp(state, index, ending)
    local exp = state[index]
    if not exp then
        return
    end
    if exp.type == 'word' then
        return self:word(exp, state, index + 1, ending)
    elseif exp.type == 'char' then
        return self:char(exp, state, index + 1, ending)
    elseif exp.type == '**' then
        return self:anyPath(exp, state, index + 1, ending)
    elseif exp.type == '*' then
        return self:anyChar(exp, state, index + 1, ending)
    elseif exp.type == '?' then
        return self:oneChar(exp, state, index + 1, ending)
    elseif exp.type == '[]' then
        return self:range(exp, state, index + 1, ending)
    elseif exp.type == '/' then
        return self:slash(exp, state, index + 1, ending)
    end
end

function mt:word(exp, state, index, ending)
    local after = self:exp(state, index, ending)
    if after then
        local current = self:exp(exp.value, 1, ending and #Slash)
        return current * Slash * after
    else
        return self:exp(exp.value, 1, ending)
    end
end

function mt:char(exp, state, index, ending)
    local current = m.P(exp.value)
    local after = self:exp(state, index, ending)
    if after then
        return current * after * NoWord
    else
        return current * (ending or NoWord)
    end
end

function mt:anyPath(_, state, index, ending)
    local after = self:exp(state, index, ending)
    if after then
        return m.P {
            'Main',
            Main    = after
                    + (ending and EntryPath or Path) * m.V'Main'
        }
    elseif ending then
        return m.P(1) ^ 0 * ending
    else
        return Path^0
    end
end

function mt:anyChar(_, state, index, ending)
    local after = self:exp(state, index, ending)
    local char = ending and EntryChar or Char
    if after then
        return m.P {
            'Main',
            Main    = after
                    + char * m.V'Main'
        }
    else
        return char ^ 0 * (ending or m.P(true))
    end
end

function mt:oneChar(_, state, index, ending)
    local after = self:exp(state, index, ending)
    local char = ending and EntryChar or Char
    if after then
        return char * after
    else
        return char * (ending or m.P(true))
    end
end

function mt:range(exp, state, index, ending)
    local after = self:exp(state, index, ending)
    local ranges = {}
    local selects = {}
    for _, range in ipairs(exp.value) do
        if #range == 1 then
            selects[#selects+1] = range[1]
        elseif #range == 2 then
            ranges[#ranges+1] = range[1] .. range[2]
        end
    end
    local current = m.S(table.concat(selects)) + m.R(table.unpack(ranges))
    if after then
        return current * after
    else
        return current * (ending or m.P(true))
    end
end

function mt:slash(_, state, index, ending)
    local after = self:exp(state, index, ending)
    if after then
        return after
    else
        self.needDirectory = true
        return nil
    end
end

function mt:pattern(state)
    if not state[1] then
        return nil
    end
    -- gitignore checks each entry independently before descending into it.
    -- Keep the end assertion inside wildcard alternatives so they can try
    -- a later occurrence of a pattern rather than committing to a prefix.
    local ending = self.options and self.options.fullMatch and m.P(-1) or nil
    if state.root then
        local after = self:exp(state, 1, ending)
        if after then
            return m.C(after)
        else
            return nil
        end
    else
        return m.C(self:anyPath(nil, state, 1, ending))
    end
end

function mt:isNeedDirectory()
    return self.needDirectory == true
end

function mt:isNegative()
    return self.state.neg == true
end

function mt:__call(path)
    return m.match(self.matcher, path)
end

return function (state, options)
    local self = setmetatable({
        options = options,
        state   = state,
    }, mt)
    local matcher = self:pattern(state)
    if not matcher then
        return nil
    end
    self.matcher = matcher
    return self
end
