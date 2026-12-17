# 设计：快照 VM 接口命名与函数注解

`vm/init.lua` 声明 `ls.vm` 并统一加载同一个 `VM.Snapshot` 的实现文件。Scope 和测试入口先加载 VM，再通过 `ls.vm.createSnapshot()` 构造实例。AST 分析仍作为类贡献，流分析仍是内部模块。为非薄封装声明具体的参数和结果类型，无返回值的方法不添加虚构的返回类型。
