# 设计：快照抽象类型对象

参考旧 `Node.Type` 的命名类和构造方式，在快照 VM 内使用一个 `VM.Snapshot.Type`。基本类型、命名类和联合类型仍分别携带原有的 `type`、`classes` 或 `members` 数据；`any` 仍共享实例，`nil` 仍是 Lua 的 `nil`。普通 Lua 表和签名数据不包装成类型对象。类型身份检查由类型模块统一提供，流分析不接收 metatable。
