-- 原型的方法通过显式接收者声明实例字段；同名类的另一处绑定不改变原型自身的字段。
-- 文件末尾保留同名类绑定不同字面量的对照。

---@class repro.builder
local builder = { switch_ast = 1 }

---@param self repro.builder.instance
function builder.getAsts(self)
    print(self.globalAsts)
end

---@param codes string
local function compile(codes)
    ---@class repro.builder.instance: repro.builder
    ---@field globalAsts table
    local b = setmetatable({ globalAsts = {}, cacheEnums = {} }, { __index = builder })
    print(b.globalAsts)
    print(b.cacheEnums)
end

---@class repro.D1
local d1 = { a = 1 }

---@class repro.D1
local d2 = { b = 2 }

return compile, builder, d1, d2
