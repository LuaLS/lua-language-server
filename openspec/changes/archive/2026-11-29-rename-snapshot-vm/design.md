# 设计：新 VM 命名

`require 'vm'` 仍加载 `script/vm/init.lua`，声明 `ls.vm` 后加载主类 `VM` 和各贡献模块。`ls.vm.create()` 构造新引擎实例；类型和流分析接口仍注册在同一张表上。不提供旧命名的兼容别名，不迁移已停用的测试。
