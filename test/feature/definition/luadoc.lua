-- 活动回归已迁入同目录的定义套件；本文件保留未启用的历史探针。

-- [MIGRATED] 继承字段的覆盖、回退和独立读取见 field.lua。

-- [MIGRATED] 递归类字段的独立读取见 field.lua。

-- [MIGRATED] 函数类型字段返回字段名和类型节点两处，见 field.lua。

-- [MIGRATED] 点号后误接方括号保持无定义目标，合法继承索引返回键，见 field.lua。

-- [MIGRATED] 继承的字符串字面量索引只跳到匹配的键，见 field.lua。

-- [MIGRATED] 紧贴方法的类注解不绑定接收者，继承读取无目标，见 field.lua。

-- [MIGRATED] 类数组元素的具名字段跳转见 field.lua。

-- [MIGRATED] 泛型数组元素的独立字段读取见 types.lua。

-- [MIGRATED] 局部读取的继承与覆盖方法来源见 field.lua，方法范围不含 function 关键字。
-- [MIGRATED] 局部裸表绑定类后的独立字段读取见 field.lua。
-- [MIGRATED] @see 的绑定类方法跳转见 types.lua。
-- [MIGRATED] 全局绑定的递归类方法跳转见 field.lua。

--TODO 得扩展 simple 的信息才能识别这种情况了
--TEST [[
-----@class Foo
--local Foo = {}
--function Foo:bar1() end
--
-----@class Foo2
--local Foo2 = {}
--function Foo2:<!bar1!>() end
--
-----@type Foo2<number, Foo>
--local v1
--print(v1.<?bar1?>)
--]]

-- [MIGRATED] 泛型函数类型使用内联 fun<T>；直接返回及经返回函数再次调用见 types.lua。
-- [MIGRATED] 数组与数字索引表的泛型值、泛型键与键域差异见 types.lua。
-- [MIGRATED] 返回泛型数组读取函数后的局部定义及类字段来源见 types.lua。
-- [MIGRATED] 泛型 class/alias 记录的双来源见 record-alias.lua。
-- [MIGRATED] 单泛型、双泛型索引基类的迭代器值来源见 types.lua。

-- [MIGRATED] 泛型迭代器的数字索引值、泛型表键和值及内层表元素共五例，见 types.lua 的显式类原型版本。

-- [MIGRATED] 双层索引表元素的类方法跳转见 types.lua。

-- [MIGRATED] 首个父类无该字段时跳转到次父类字段见 field.lua。

-- [MIGRATED] 可选类索引和记录索引的值来源见 types.lua：局部读取返回局部声明和匿名值类型。
-- [MIGRATED] 直接点击可选类索引和记录索引只返回匹配的键，见 field.lua。

-- [MIGRATED] 独立局部名称仍可跳转到声明，见 local.lua。

-- [MIGRATED] 局部和全局类绑定的 nil 构造字段见 types.lua。

-- TEST [[
-- local <!x!>

-- ---@cast <?x?> integer
-- ]]

-- TEST [[
-- local function f()
--     local <!x!>

--     ---@cast <?x?> integer
-- end
-- ]]

-- [MIGRATED] 带 @type 的表构造键跳转见 types.lua。

-- [MIGRATED] 子类 __index 写入位置跳转不混入父类来源，见 field.lua。

-- [MIGRATED] 一层、两层嵌套类绑定方法见 types.lua。
