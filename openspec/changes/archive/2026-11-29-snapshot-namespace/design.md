# 设计：快照入口与命名空间

`vm.snapshot` 解析到 `script/vm/snapshot/init.lua`。它先声明 `ls.snapshot`，再依次加载主类、类型、流分析、AST 绑定和求值实现。`require 'vm'` 继续作为外层入口；快照贡献文件不再互相加载。调用方通过 `ls.snapshot.create()` 创建独立快照 VM，通过 `ls.snapshot.createType()` 创建抽象类型。
