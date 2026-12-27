local rawset = rawset
local rawget = rawget

local tablecreatef = setmetatable({}, { __index = function (t, k)
    local buf = {}
    buf[#buf+1] = 'return function () return {'
    for i = 1, k do
        buf[#buf+1] = 'x' .. i .. ' = nil,'
    end
    buf[#buf+1] = '} end'
    local content = table.concat(buf, '')
    local f = assert(load(content, content))()
    t[k] = f
    return f
end })

local tablecreate = table.create or function (_, nrec)
    return tablecreatef[nrec]()
end

---@class Class
local M = {}

---@private
---@type table<string, Class.Base>
M._classes = {}

---@private
---@type table<string, function>
M._alias = {}

---@private
---@type table<string, Class.Config>
M._classConfig = {}

---@private
M._errorHandler = error

---@class Class.Base: Class.Object
---@field public  __init?  fun(self: any, ...)
---@field public  __del?   fun(self: any)
---@field public  __alloc? fun(self: any)

---@class Class.Object
---@field package __call   fun(self: any, ...)
---@field(protected, package) __name string
---@field(protected, package) __getter table
---@field(protected, package) __setter table
---@field package __getterKeys? any[]
---@field package __preset__?  table<any, true>
---@field package __keyMap?    table<any, integer|false>
---@field package __keyMapRev? table<integer, string>
---@field package __buildKeyMap? fun()
---@field public  __super  Class.Base
---@field package __config Class.Config
---@field package __class__? string

---@class Class.Config
---@field package name         string
---@field package extendsMap   table<string, boolean>
---@field package extendsList  Class.ExtendsInfo[]
---@field package extendsRev   table<string, boolean>
---@field private superCache   table<string, fun(...)>
---@field package superClass?  Class.Base
---@field package inited?      boolean
---@field package extendsKeys? table<string, boolean>
---@field package initCalls?   fun(obj: Class.Base, ...)[]
---@field package compress     string[]
---@field package presize?     integer
---@field package resetTrap    fun()
---@field private initOrder?  Class.Config[]
---@field private mergedCompress? string[]
local Config = {}

---@param name string | Class.Object
---@return Class.Config
function M.getConfig(name)
    local className = type(name) == 'string' and name or name.__name
    local config = M._classConfig[className]
    if not config then
        config = setmetatable({
            name         = className,
            extendsMap   = {},
            extendsList  = {},
            extendsRev   = {},
            superCache   = {},
            compress     = {},
        }, { __index = Config })
        M._classConfig[className] = config
    end
    return config
end

--- 取字段的实际存储键（压缩字段为整数槽位）
---@param class Class.Base
---@param key any
---@return any
local function storageKey(class, key)
    local config = class.__config
    if #config:getCompress() == 0 then
        return key
    end
    if class.__buildKeyMap then
        class.__buildKeyMap()
    end
    return class.__keyMap and class.__keyMap[key] or key
end

--- 取（并缓存）类上所有 getter 字段的存储键
---@param class Class.Base
---@return any[]
local function getterKeys(class)
    local keys = class.__getterKeys
    if keys then
        return keys
    end
    keys = {}
    for k in pairs(class.__getter) do
        keys[#keys+1] = storageKey(class, k)
    end
    class.__getterKeys = keys
    return keys
end

-- 定义一个类
---@generic T, Super
---@declareclass T: Class.Object
---@field(protected, package) __getter { [any]: fun(self: T): (any, boolean?) }
---@param name `T`
---@param super? `Super`
---@param superInit? fun(self: T, super: fun(...), ...)
---@return T
---@return Class.Config
function M.declare(name, super, superInit)
    local config = M.getConfig(name)
    local existing = M._classes[name]
    if existing then
        config:reset()
        return existing, config
    end
    local class  = {}
    local getter = {}
    local setter = {}
    local keyMap
    local keyMapRev -- integer slot -> 原始 key，仅用于 __pairs
    class.__name        = name
    class.__getter      = getter
    class.__setter      = setter
    class.__config      = config

    local function buildKeyMap()
        if keyMap then
            return
        end
        keyMap = {}
        keyMapRev = {}
        for i, k in ipairs(config:getCompress()) do
            keyMap[k] = i
            keyMapRev[i] = k
        end
        setmetatable(keyMap, { __index = function (t, k)
            t[k] = false
            return false
        end })
        class.__keyMap    = keyMap
        class.__keyMapRev = keyMapRev
    end
    class.__buildKeyMap = buildKeyMap

    -- __getter[k] 函数返回值约定：
    --   res       : 计算得到的值
    --   needCache : 是否把结果缓存到实例
    -- 任何写入实例的值（getter 缓存、外部赋值）都可被 flush 清理；
    -- 只有 class.preset 写入的值与类默认值不会被清理。

    ---to AI: Lua 的 __index 功能已经保证字段只有在非nil时才会调用到getter
    ---@param self any
    ---@param k any
    ---@return any
    local function getterFuncWithCompress(self, k)
        local ik = keyMap and keyMap[k]
        if ik then
            local v = rawget(self, ik)
            if v ~= nil then
                return v
            end
        end
        local r = class[k]
        if r ~= nil then
            return r
        end
        local f = getter[k]
        if not f then
            return nil
        end
        local wk = ik or k
        local res, needCache = f(self)
        if needCache then
            rawset(self, wk, res)
        end
        return res
    end

    ---to AI: Lua 的 __index 功能已经保证字段只有在非nil时才会调用到getter
    ---@param self any
    ---@param k any
    ---@return any
    local function getterFunc(self, k)
        local r = class[k]
        if r ~= nil then
            return r
        end
        local f = getter[k]
        if not f then
            return nil
        end
        local res, needCache = f(self)
        if needCache then
            rawset(self, k, res)
        end
        return res
    end

    ---@param self any
    ---@param k any
    ---@param v any
    ---@return any
    local function setterFuncWithCompress(self, k, v)
        local ik = keyMap and keyMap[k]
        if ik then
            if rawget(self, ik) ~= nil then
                rawset(self, ik, v)
                return
            end
        end
        local f = setter[k]
        if f then
            local res = f(self, v)
            if res ~= nil then
                rawset(self, ik or k, res)
            end
        else
            rawset(self, ik or k, v)
        end
    end

    ---@param self any
    ---@param k any
    ---@param v any
    ---@return any
    local function setterFunc(self, k, v)
        local f = setter[k]
        if f then
            local res = f(self, v)
            if res ~= nil then
                rawset(self, k, res)
            end
        else
            rawset(self, k, v)
        end
    end

    local mt = {
        __call = function (self, ...)
            if not self.__alloc then
                error(('class %q can not be instantiated'):format(name))
                return self
            end
            return self:__alloc(...)
        end,
    }

    config.resetTrap = function ()
        keyMap = nil
        keyMapRev = nil
        class.__keyMap    = nil
        class.__keyMapRev = nil
        class.__getterKeys = nil

        function mt:__index(k)
            config:init()
            mt.__index = nil
            return rawget(self, k)
        end

        function class:__index(k)
            config:init()
            local compress = config:getCompress()
            if next(class.__getter) or #compress > 0 then
                if #compress > 0 then
                    buildKeyMap()
                    class.__index = getterFuncWithCompress
                    return getterFuncWithCompress(self, k)
                else
                    class.__index = getterFunc
                    return getterFunc(self, k)
                end
            else
                class.__index = class
                return class[k]
            end
        end

        function class:__newindex(k, v)
            config:init()
            local compress = config:getCompress()
            if next(class.__setter) or #compress > 0 then
                if #compress > 0 then
                    buildKeyMap()
                    class.__newindex = setterFuncWithCompress
                    return setterFuncWithCompress(self, k, v)
                else
                    class.__newindex = setterFunc
                    setterFunc(self, k, v)
                end
            else
                class.__newindex = nil
                rawset(self, k, v)
            end
        end

        function class:__pairs()
            if #config:getCompress() == 0 then
                class.__pairs = nil
                return next, self, nil
            end
            buildKeyMap()
            return function (_, k)
                local ik
                if k == nil then
                    ik = nil
                elseif type(k) == 'string' and keyMap and keyMap[k] then
                    -- 上一次返回的是原始压缩 key，需要换回 integer slot
                    ik = keyMap[k]
                else
                    ik = k
                end
                local nk, nv = next(self, ik)
                if type(nk) == 'number' and keyMapRev and keyMapRev[nk] then
                    return keyMapRev[nk], nv
                end
                return nk, nv
            end, self, nil
        end
    end
    config.resetTrap()

    function class:__encode()
        return self
    end

    function class:__decode(value)
        return M.new(name, value)
    end

    function class:__call(...)
        config:runInit(self, ...)
        return self
    end

    M._classes[name] = class

    setmetatable(class, mt)

    local superClass = M._classes[super]
    if superClass then
        if class == superClass then
            M._errorHandler(('class %q can not inherit itself'):format(name))
        else
            class.__super = superClass
            config.superClass = superClass
            config:extends(super, superInit)
        end

    end

    return class, config
end

-- 获取一个类
---@generic T
---@param name `T`
---@return T?
function M.get(name)
    return M._classes[name]
end

---为一个已有的构造函数创建类型别名
---@param name string
---@param creator function
function M.alias(name, creator)
    M._alias[name] = creator
end

--[[@@@ alias(transparent) Class.Resolve<T: string | table>
    local name = T:valueType()
    if name == 'string' then return lua.type(T) end
    if name == 'table' then return T end
    return lua.type(name) or T
]]
---@alias(transparent) Class.Instance<T: table> T & Lua.Constructor<T, '__init', fun(): T>

-- 实例化一个类
---@generic T: string | table
---@param name T
---@param tbl? table
---@return Class.Instance<Class.Resolve<T>>
function M.new(name, tbl)
    local class = M._classes[name]
    if not class then
        local aliasCreator = M._alias[name]
        if aliasCreator then
            return function (...)
                local instance = aliasCreator(...)
                instance.__class__ = name
                return instance
            end
        elseif type(name) == 'table' then
            class = name
            name = class.__name
        else
            M._errorHandler(('class %q not found'):format(tostring(name)))
            return nil
        end
    end

    local config = class.__config
    if not config.inited then
        config:init()
    end

    if not tbl then
        local presize = config.presize
        if presize then
            tbl = tablecreate(0, presize + 2)
        else
            tbl = tablecreate(0, 2)
        end
    end
    tbl.__class__ = class.__name

    local instance = setmetatable(tbl, class)

    return instance
end

-- 析构一个实例
---@param obj table
function M.delete(obj)
    if obj.__deleted__ then
        return
    end
    obj.__deleted__ = true
    local name = obj.__class__
    if not name then
        M._errorHandler('can not delete undeclared class : ' .. tostring(obj))
        return
    end

    local config = M.getConfig(name)
    config:runDel(obj)
end

-- 获取类的名称
---@param obj any
---@return string?
function M.type(obj)
    if type(obj) ~= 'table' then
        return nil
    end
    return obj.__class__
end

-- 判断一个实例是否有效
---@param obj table
---@return boolean
function M.isValid(obj)
    return obj.__class__ ~= nil
       and not obj.__deleted__
end

--推荐使用“扩展语义”而不是“继承”语义 。
--因此不适合使用`super`了。
---@deprecated
---@param name string
---@return fun(...)
function M.super(name)
    local config = M.getConfig(name)
    return config:super(name)
end

---@class Class.ExtendsInfo
---@field name string
---@field init? fun(self: any, super: fun(...), ...)

---@generic T, Parent
---@param name `T` | table
---@param extendsName `Parent`
---@param init? fun(self: T, super: fun(...), ...Slice<ParamsOf<T['__init']>, 2>)
---@declareclass T: Parent
function M.extends(name, extendsName, init)
    local config = M.getConfig(name)
    config:extends(extendsName, init)
end

---@param errorHandler fun(msg: string)
function M.setErrorHandler(errorHandler)
    M._errorHandler = errorHandler
end

---@param name string
---@return fun(...)
function Config:super(name)
    if not self.superCache[name] then
        local class = M._classes[name]
        if not class then
            M._errorHandler(('class %q not found'):format(name))
            return function () end
        end
        local super = self.superClass
        if not super then
            M._errorHandler(('class %q not inherit from any class'):format(name))
            return function () end
        end
        self.superCache[name] = function (...)
            local k, obj = debug.getlocal(2, 1)
            if k ~= 'self' then
                M._errorHandler(('`%s()` must be called by the class'):format(name))
                return
            end
            super.__call(obj,...)
        end
    end
    return self.superCache[name]
end

---@generic Extends
---@param extendsName `Extends`
---@param init? fun(self: any, super: fun(...), ...)
function Config:extends(extendsName, init)
    if type(init) ~= 'nil' and type(init) ~= 'function' then
        M._errorHandler('init must be nil or function')
        return
    end
    if self.extendsMap[extendsName] then
        return
    end
    self.extendsMap[extendsName] = true
    M.getConfig(extendsName).extendsRev[self.name] = true

    self.extendsList[#self.extendsList+1] = {
        name = extendsName,
        init = init,
    }

    self:reset()
end

---返回包含所有父类（按 init 顺序）合并后的 compress 列表
---@package
---@return string[]
function Config:getCompress()
    local merged = self.mergedCompress
    if merged then
        return merged
    end
    merged = {}
    self.mergedCompress = merged
    for _, cfg in ipairs(self:getInitOrder()) do
        for _, k in ipairs(cfg.compress) do
            merged[#merged+1] = k
        end
    end
    return merged
end

---构建 init 调用计划。一次 DFS 完成：
---  * initCalls：扁平化的可调用列表（每个元素 = function(obj, ...) end），按调用顺序排列
---  * initOrder：菱形去重后的 Class.Config 顺序，供 runDel 反序使用
---菱形继承在构建期就被去重；显式 init 钩子的 super 也提前打包好对应的子步骤
---@private
function Config:buildInitPlan()
    if self.initCalls then
        return
    end

    local initCalls = {}
    local initOrder = {}
    self.initCalls = initCalls
    self.initOrder = initOrder

    local visited = {}      -- name -> true，菱形去重
    local inProgress = {}   -- name -> true，循环继承检测
    local selfName = self.name

    local function pushSelfCall(cfg)
        initOrder[#initOrder+1] = cfg
        local cfgName = cfg.name
        initCalls[#initCalls+1] = function (obj, ...)
            local class = M._classes[cfgName]
            if class and class.__init then
                class.__init(obj, ...)
            end
        end
    end

    local expand

    -- 处理 cfg 的 extendsList[i]：若带 init 钩子，把对应父类链折叠成 super() 闭包
    local function handleExtends(info)
        local pcfg = M.getConfig(info.name)
        if not pcfg then
            M._errorHandler(('class %q not found'):format(info.name))
            return
        end
        if not info.init then
            expand(pcfg)
            return
        end

        -- 显式 init 钩子：先尝试展开父类链到 initCalls 末尾
        local userInit = info.init
        local parentName = info.name
        local subStart = #initCalls + 1
        expand(pcfg)
        local subEnd = #initCalls

        if subStart > subEnd then
            -- 父类链整条都被去重了（菱形）→ super() 必报错
            initCalls[#initCalls+1] = function (obj, ...)
                local superCount = 0
                local function super()
                    superCount = superCount + 1
                    if superCount > 1 then
                        M._errorHandler(('super can only be called once in extends of class %q'):format(selfName))
                        return
                    end
                    M._errorHandler(('diamond inheritance: class %q already initialized, cannot call super explicitly in %q'):format(parentName, selfName))
                end
                userInit(obj, super, ...)
                if superCount == 0 then
                    M._errorHandler(('super must be called in extends of class %q'):format(selfName))
                end
            end
            return
        end

        -- 把 subStart..subEnd 抽出来，由 super() 触发
        local subCalls = {}
        for i = subStart, subEnd do
            subCalls[#subCalls+1] = initCalls[i]
        end
        for i = subEnd, subStart, -1 do
            initCalls[i] = nil
        end
        local subN = #subCalls
        initCalls[#initCalls+1] = function (obj, ...)
            local superCount = 0
            local function super(...)
                superCount = superCount + 1
                if superCount > 1 then
                    M._errorHandler(('super can only be called once in extends of class %q'):format(selfName))
                    return
                end
                for i = 1, subN do
                    subCalls[i](obj, ...)
                end
            end
            userInit(obj, super, ...)
            if superCount == 0 then
                M._errorHandler(('super must be called in extends of class %q'):format(selfName))
            end
        end
    end

    expand = function (cfg)
        local cfgName = cfg.name
        if visited[cfgName] then
            return
        end
        if inProgress[cfgName] then
            M._errorHandler(('class %q has circular inheritance'):format(selfName))
            return
        end
        inProgress[cfgName] = true

        for _, info in ipairs(cfg.extendsList) do
            handleExtends(info)
        end

        inProgress[cfgName] = nil
        visited[cfgName] = true
        pushSelfCall(cfg)
    end

    expand(self)
end

---返回扁平的 init 调用列表
---@private
---@return (fun(obj: any, ...))[]
function Config:getInitCalls()
    self:buildInitPlan()
    ---@cast self.initCalls -nil
    return self.initCalls
end

---返回 __init 的执行顺序（菱形已去重），供 runDel 反序使用
---@private
---@return Class.Config[]
function Config:getInitOrder()
    self:buildInitPlan()
    ---@cast self.initOrder -nil
    return self.initOrder
end

---@package
function Config:init()
    if self.inited then
        return
    end
    self.inited = true
    self:getInitOrder() -- 触发循环继承检查并构建 initOrder 缓存
    local extendsKeys = {}
    self.extendsKeys = extendsKeys

    local class = M._classes[self.name]
    for _, info in ipairs(self.extendsList) do
        local extendsName = info.name
        local extends = M._classes[extendsName]
        if not extends then
            M._errorHandler(('class %q not found'):format(extendsName))
            goto continue
        end
        local extendsConfig = extends.__config
        extendsConfig:init()

        --复制父类的字段与 getter 和 setter
        for k, v in pairs(extends) do
            if not class[k] and not k:match '^__' then
                extendsKeys[k] = true
                class[k] = v
            end
        end
        for k, v in pairs(extends.__getter) do
            if not class.__getter[k] then
                extendsKeys[k] = true
                class.__getter[k] = v
            end
        end
        for k, v in pairs(extends.__setter) do
            if not class.__setter[k] then
                extendsKeys[k] = true
                class.__setter[k] = v
            end
        end
        ::continue::
    end
end

---@package
---@param obj table
---@param ... any
function Config:runInit(obj, ...)
    local initCalls = self:getInitCalls()
    for i = 1, #initCalls do
        initCalls[i](obj, ...)
    end
end

---@package
---@param obj table
function Config:runDel(obj)
    -- 析构顺序：按 init 顺序的逆序执行
    local order = self:getInitOrder()
    for i = #order, 1, -1 do
        local extClass = M._classes[order[i].name]
        if extClass and extClass.__del then
            extClass.__del(obj)
        end
    end
end

---重置缓存，用于支持重载
---@package
---@param visited? table
function Config:reset(visited)
    self.initOrder = nil
    self.initCalls = nil
    self.mergedCompress = nil

    if self.inited then
        self.inited = nil
        self:resetTrap()

        --清除从父类复制过来的字段，子类可能重新定义自己的字段
        local class = M._classes[self.name]
        if class and self.extendsKeys then
            for k in pairs(self.extendsKeys) do
                class[k] = nil
                class.__getter[k] = nil
                class.__setter[k] = nil
            end
            self.extendsKeys = nil
        end
    end

    --无论本类是否 init 过，都要把缓存失效传播给已 init 的子类
    visited = visited or {}
    visited[self.name] = true
    for child in pairs(self.extendsRev) do
        if not visited[child] then
            M.getConfig(child):reset(visited)
        end
    end
end

local isInstanceMap = setmetatable({}, { __index = function (isInstanceMap, myName)
    local map = {
        [myName] = true,
    }
    isInstanceMap[myName] = map

    local config = M.getConfig(myName)
    setmetatable(map, { __index = function (_, targetName)
        local superName = config.superClass and config.superClass.__name
        if superName then
            if isInstanceMap[superName][targetName] then
                map[targetName] = true
                return true
            end
        end
        for parentName in pairs(config.extendsMap) do
            if isInstanceMap[parentName][targetName] then
                map[targetName] = true
                return true
            end
        end
        map[targetName] = false
        return false
    end })
    return map
end })

---检查一个对象是否是某个类的实例
---@generic T, C = any
---@param obj T
---@param targetName `C`
---@return Is<T, C>
function M.isInstanceOf(obj, targetName)
    local myName = M.type(obj)
    if not myName then
        return false
    end

    return isInstanceMap[myName][targetName]
end

--- 清理一个对象的临时缓存。
--- 所有 getter 字段上的值都会被清空，下次访问时重新计算。
--- `class.preset` 写入的值与类默认值不会被清理。
---@param obj Class.Object
function M.flush(obj)
    local class = getmetatable(obj)
    if not class or not class.__getter then
        return
    end
    local keys = getterKeys(class)
    local presets = rawget(obj, '__preset__')
    if presets then
        for i = 1, #keys do
            local wk = keys[i]
            if not presets[wk] then
                rawset(obj, wk, nil)
            end
        end
    else
        for i = 1, #keys do
            rawset(obj, keys[i], nil)
        end
    end
end

--- 写入一个固定值：该字段不会被 `flush` 清理，getter 也不会再被调用。
--- 用于给个别实例预置答案（如常量节点的固定推导结果）。
---@param obj Class.Object
---@param key any # 字段名
---@param value any
function M.preset(obj, key, value)
    obj[key] = value
    local class = getmetatable(obj)
    if not class or not class.__getter then
        return
    end
    local presets = rawget(obj, '__preset__')
    if not presets then
        presets = {}
        rawset(obj, '__preset__', presets)
    end
    presets[storageKey(class, key)] = true
end

--- 为类启用字段压缩：将指定的 string key 映射到整数槽位，
--- 减小实例 hash 部分的开销。
---
--- **注意**：启用压缩后，该类实例不能再以正整数作为 key 写入
--- （会与压缩槽位冲突，覆盖或读到错误数据）。
---@param name string | table
---@param keys string[]
function M.compressKeys(name, keys)
    local config = M.getConfig(name)
    config.compress = keys
    config:reset()
end

---@param name string | table
---@param nreq integer
function M.presize(name, nreq)
    local config = M.getConfig(name)
    config.presize = nreq
end

return M
