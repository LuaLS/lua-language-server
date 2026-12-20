---@alias VM.MemberPermissions table<integer, LuaParser.Visibility>
---@alias VM.MemberMatcher fun(name: string): LuaParser.Visibility?
---@type table<table, table<string, VM.MemberMatcher>>
local matchers = setmetatable({}, { __mode = 'k' })

local function compile(patterns, engine)
    if #patterns == 0 then return nil end
    if engine == 'glob' then
        local matcher = ls.glob.glob(patterns)
        return function (name)
            return matcher:check(name)
        end
    end
    return function (name)
        for _, pattern in ipairs(patterns) do
            local ok, start = pcall(string.find, name, pattern)
            if ok and start then return true end
        end
        return false
    end
end

local function newMatcher(engine, private, protected, packageNames)
    local isPrivate = compile(private, engine)
    local isProtected = compile(protected, engine)
    local isPackage = compile(packageNames, engine)
    local cache, count = {}, 0
    return function (name)
        local cached = cache[name]
        if cached ~= nil then return cached or nil end
        local permission = isPrivate?(name) and 'private'
                        or isProtected?(name) and 'protected'
                        or isPackage?(name) and 'package'
        if count < 2048 then
            cache[name] = permission or false
            count = count + 1
        end
        return permission or nil
    end
end

--- 按声明位置取得名称匹配器，缓存随有效配置失效。
---@param config? Config
---@param uri Uri
---@return VM.MemberMatcher?
---@return string? patterns
local function forFile(config, uri)
    if not config then return nil end
    local private = config:get(uri, 'Lua.doc.privateName')
    local protected = config:get(uri, 'Lua.doc.protectedName')
    local packageNames = config:get(uri, 'Lua.doc.packageName')
    if not private or #private == 0 and #protected == 0 and #packageNames == 0 then return nil end
    local engine = config:get(uri, 'Lua.doc.regengine')
    local key = ls.json.encode { engine, private, protected, packageNames }
    local active = matchers[config.effective]
    if not active then
        active = {}
        matchers[config.effective] = active
    end
    if not active[key] then
        active[key] = newMatcher(engine, private, protected, packageNames)
    end
    return active[key], key
end

local lastPatterns
local lastMatcher

--- 解析线程只保留最近一次使用的命名规则，不持有配置或作用域。
---@param patterns? string
---@return VM.MemberMatcher?
local function forWorker(patterns)
    if not patterns then return nil end
    if lastPatterns ~= patterns then
        local rules = ls.json.decode(patterns)
        lastMatcher = newMatcher(rules[1], rules[2], rules[3], rules[4])
        lastPatterns = patterns
    end
    return lastMatcher
end

--- 取字段条目和显式可见性，单独的读写修饰不指定权限。
---@param ast LuaParser.Ast
---@param annotation integer
---@return integer?
---@return LuaParser.Visibility?
local function field(ast, annotation)
    local modifier = ast.first[annotation]
    if ast.kind[modifier] ~= 'cat-visibility' then return modifier end
    local entry = ast.next[modifier]
    local visibility = ast.data[modifier]
    if visibility == 'public' and ast.first[modifier] then
        local child = ast.first[modifier]
        while child do
            if ast.data[child] == 'public' then return entry, 'public' end
            child = ast.next[child]
        end
        return entry
    end
    return entry, visibility
end

return {
    forFile = forFile,
    forWorker = forWorker,
    field = field,
}
