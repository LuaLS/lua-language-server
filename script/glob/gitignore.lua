local m = require 'lpeglabel'
local matcher = require 'glob.matcher'

local function prop(name, pat)
    return m.Cg(m.Cc(true), name) * pat
end

local function object(type, pat)
    return m.Ct(
        m.Cg(m.Cc(type), 'type') *
        m.Cg(pat, 'value')
    )
end

local function expect(p, err)
    return p + m.T(err)
end

local grammar = {
    'Main',
    ['Sp']          = m.S(' \t')^0,
    ['Slash']       = m.S('/')^1,
    ['Main']        = m.Ct(m.V'Sp' * m.P'{' * m.V'Pattern' * (',' * expect(m.V'Pattern', 'Miss exp after ","'))^0 * m.P'}')
                    + m.Ct(m.V'Pattern')
                    + m.T'Main Failed'
                    ,
    ['Pattern']     = m.Ct(m.V'Sp' * prop('neg', m.P'!') * expect(m.V'Unit', 'Miss exp after "!"'))
                    + m.Ct(m.V'Unit')
                    ,
    ['NeedRoot']    = prop('root', (m.P'.' * m.V'Slash' + m.V'Slash')),
    ['Unit']        = m.V'Sp' * m.V'NeedRoot'^-1 * expect(m.V'Exp', 'Miss exp') * m.V'Sp',
    ['Exp']         = m.V'Sp' * (m.V'FSymbol' + object('/', m.V'Slash') + m.V'Word')^0 * m.V'Sp',
    ['Word']        = object('word', m.Ct((m.V'CSymbol' + m.V'Char' - m.V'FSymbol')^1)),
    ['CSymbol']     = object('*',    m.P'*')
                    + object('?',    m.P'?')
                    + object('[]',   m.V'Range')
                    ,
    ['SimpleChar']  = m.P(1) - m.S',{}[]*?/',
    ['EscChar']     = m.P'\\' / '' * m.P(1),
    ['Char']        = object('char', m.Cs((m.V'EscChar' + m.V'SimpleChar')^1)),
    ['FSymbol']     = object('**', m.P'**'),
    ['Range']       = m.P'[' * m.Ct(m.V'RangeUnit'^0) * m.P']'^-1,
    ['RangeUnit']   = m.Ct(- m.P']' * m.C(m.P(1)) * (m.P'-' * - m.P']' * m.C(m.P(1)))^-1),
}

local groupedParser = m.P(grammar)
-- A standalone pattern can contain literal commas and braces. Only the
-- explicit brace-group syntax uses them as delimiters between patterns.
grammar.Main = m.Ct(m.V'Pattern') + m.T'Main Failed'
grammar.SimpleChar = m.P(1) - m.S'[]*?/'
local parser = m.P(grammar)

---@class gitignore
---@field pattern string[]
---@field options table
---@field errors table[]
---@field matcher table
---@field interface function[]
---@field data table
local mt = {}
mt.__index = mt
mt.__name = 'gitignore'

function mt:addPattern(pat)
    if type(pat) ~= 'string' then
        return
    end
    self.pattern[#self.pattern+1] = pat
    if self.options.ignoreCase then
        pat = pat:lower()
    end
    local selectedParser = pat:match('^[ \t]*{') and groupedParser or parser
    local states, err = selectedParser:match(pat)
    if not states then
        self.errors[#self.errors+1] = {
            pattern = pat,
            message = err
        }
        return
    end
    for _, state in ipairs(states) do
        self.matcher[#self.matcher+1] = matcher(state, { fullMatch = true })
    end
end

function mt:setOption(op, val)
    if val == nil then
        val = true
    end
    self.options[op] = val
end

---@param key string | 'type' | 'list'
---@param func function | "function (path) end"
function mt:setInterface(key, func)
    if type(func) ~= 'function' then
        return
    end
    self.interface[key] = func
end

function mt:callInterface(name, params)
    local func = self.interface[name]
    return func(params, self.data)
end

function mt:hasInterface(name)
    return self.interface[name] ~= nil
end

function mt:checkDirectory(path, matcher0)
    if not self:hasInterface 'type' then
        return true
    end
    if not matcher0:isNeedDirectory() then
        return true
    end
    return self:callInterface('type', path) == 'directory'
end

function mt:matchPath(relative, path)
    -- Patterns describe entries within the root, not the root itself.
    if relative == '' then
        return nil
    end
    if self.options.ignoreCase then
        relative = relative:lower()
    end
    for i = #self.matcher, 1, -1 do
        local matcher0 = self.matcher[i]
        if matcher0(relative) and self:checkDirectory(path, matcher0) then
            if matcher0:isNegative() then
                return false
            else
                return true
            end
        end
    end
    return nil
end

function mt:simpleMatch(path)
    return self:matchPath(self:getRelativePath(path), path)
end

function mt:finishMatch(path)
    local paths = {}
    for filename in path:gmatch '[^/\\]+' do
        paths[#paths+1] = filename
    end
    for i = 1, #paths do
        local newPath = table.concat(paths, '/', 1, i)
        local root = self.options.root
        local fullPath = root and root:gsub('[/\\]+$', '') .. '/' .. newPath or newPath
        local passed = self:matchPath(newPath, fullPath)
        if passed == true then
            return true
        end
    end
    return false
end

function mt:getRelativePath(path)
    local root = self.options.root or ''
    path = path:gsub('^[/\\]+', ''):gsub('[/\\]+', '/'):gsub('/$', '')
    root = root:gsub('^[/\\]+', ''):gsub('[/\\]+', '/'):gsub('/$', '')
    local comparedPath, comparedRoot = path, root
    if self.options.ignoreCase then
        comparedPath = path:lower()
        comparedRoot = root:lower()
    end
    if comparedPath == comparedRoot then
        return ''
    end
    if comparedPath:sub(1, #root + 1) == comparedRoot .. '/' then
        return path:sub(#root + 2)
    end
    return path
end

---@param callback async fun(path: string)
---@param hook? async fun(ev: string, ...)
---@async
function mt:scan(path, callback, hook)
    local files = {}
    local list = {}

    ---@async
    local function check(current)
        local fileType = self:callInterface('type', current)
        if fileType == 'file' then
            if callback then
                callback(current)
            end
            files[#files+1] = current
        elseif fileType == 'directory' then
            local result = self:callInterface('list', current)
            if type(result) == 'table' then
                for _, path0 in ipairs(result) do
                    local filename = path0:match '([^/\\]+)[/\\]*$'
                    if  filename
                    and filename ~= '.'
                    and filename ~= '..' then
                        list[#list+1] = path0
                    end
                end
            end
        end
    end
    if not self(path) then
        check(path)
    end
    while #list > 0 do
        local current = list[#list]
        if not current then
            break
        end
        list[#list] = nil
        if hook then
            hook('scan', current)
        end
        if not self:simpleMatch(current) then
            check(current)
        end
    end
    return files
end

function mt:__call(path)
    path = self:getRelativePath(path)
    return self:finishMatch(path)
end

return function (pattern, options, interface)
    local self = setmetatable({
        pattern   = {},
        options   = {},
        matcher   = {},
        errors    = {},
        interface = {},
        data      = {},
    }, mt)

    if type(options) == 'table' then
        for op, val in pairs(options) do
            self:setOption(op, val)
        end
    end

    if type(pattern) == 'table' then
        for _, pat in ipairs(pattern) do
            self:addPattern(pat)
        end
    else
        self:addPattern(pattern)
    end

    if type(interface) == 'table' then
        for key, func in pairs(interface) do
            self:setInterface(key, func)
        end
    end

    return self
end
