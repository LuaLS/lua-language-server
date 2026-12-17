# LuaLS V4 配置指南

[4.0.0 迁移表](README.md) · [类型系统](type-system.md)

## 从一份目录配置开始

在编辑器打开的项目根目录创建 `.luarc.json`。需要注释时使用 `.luarc.jsonc`。同一目录两者都存在时优先读前者。下例使用 Lua 5.4，将外部声明作为依赖加载，只在生成目录里关闭未使用局部变量的提示。

```json
{
  "runtime.version": "Lua 5.4",
  "workspace.library": ["./vendor/api"],
  "[./generated]": {
    "diagnostics.disable": ["unused-local"]
  }
}
```

VS Code 设置使用 `Lua.runtime.version` 等全名，作用于整个窗口。目录配置可以省略 `Lua.` 前缀。建议把项目需要的设置随项目提交，把个人偏好留给编辑器。

## 服务端和客户端一起开发

假设编辑器打开的目录含有 `server`、`client`、`shared` 和 `assets`。希望前两者各有独立的全局变量、标准库和类型，同时都能看到业务公共代码。

```json
{
  "workspace.folders": ["./server", "./client"],
  "workspace.shared": ["./shared"],
  "runtime.version": "Lua 5.4",
  "[./server]": {
    "runtime.version": "Lua 5.5"
  }
}
```

- `workspace.folders` 只写在最外层根配置。列出项目后，没有额外的根项目接收 `assets`。清单里有嵌套目录时，父项目自动排除独立子项目。
- `workspace.shared` 挂载要随各项目一起分析的源码。`shared` 在两个项目中分别求值，使用对应项目的 Lua 版本。对外部 API 声明或依赖库使用 `workspace.library`。
- 本例中 `server` 使用 Lua 5.5，`client` 继承 Lua 5.4。普通子目录或文件规则不能单独更改 Lua 版本。可以在 `server/.luarc.json` 中继续调整本项目的其他设置。
- 库和共享源码的挂载列表可以写在最外层根或项目根的普通配置中。相对路径从声明该项的配置文件所在目录起算。继承到子项目后，路径的基准保持不变。

## 配置顺序

1. 读取客户端设置。对同一个配置项，`--config-path` 指定的 JSON 或 JSONC 值整体覆盖客户端值。
2. 应用从外到内的普通目录配置。标量取后值，映射逐键合并，数组按下节合并。映射中的 `null` 可撤销继承项。
3. 最后处理命中目标的路径规则。**外层文件中的规则优先于内层文件中的规则**。同一份配置内依次应用宽目录、窄目录、精确文件。JSON 键的书写顺序无关。
4. 尚未设置的选项使用默认值。

例如，根配置的 `[./server]` 能覆盖 `server/.luarc.json` 里的普通设置。若要区分单文件，可写 `[./server/legacy.lua]`，其中只放允许按文件改变的选项，例如 `diagnostics.enable`。

## 数组继承

假设上层 `diagnostics.disable` 为 `["unused-local", "unused-function"]`。

| 下层填写的数组 | 生效的禁用列表 |
| --- | --- |
| `[]` | `unused-local`、`unused-function` |
| `["unused-label"]` | `unused-local`、`unused-function`、`unused-label` |
| `["- unused-local"]` | `unused-function` |
| `["unused-label", "..."]` | `unused-label`、`unused-local`、`unused-function` |
| `["- ...", "unused-label"]` | 只有 `unused-label` |
| `["- ..."]` | 空列表 |

`...` 指定继承的位置，`- ...` 屏蔽上层。`+ ` 和 `- ` 后面要有一个空格，分别添加和移除一项。`+ ...` 会添加字面量 `...`。重复项只保留第一次添加的位置。

## 诊断

```json
{
  "diagnostics.severity": {
    "type-param-mismatch": "Warning"
  },
  "[./vendor]": {
    "diagnostics.disable": ["unused-*"]
  }
}
```

`diagnostics.severity` 和 `diagnostics.neededFileStatus` 可以逐个 ID 覆盖。`diagnostics.disable` 和源码抑制注解支持 `*`。普通的无参数抑制不会隐藏编译期错误。确实需要抑制某个语法错误时，写出带 `syntax-` 前缀的 ID。旧名见[迁移表](README.md#普通诊断-id-对照)。

## Addon

**已经有声明文件时**，把含有声明的实际目录加入项目配置即可。下面的做法也适用于没有 Addon 管理器的编辑器和 CI。

```json
{
  "workspace.library": ["./vendor/love2d/library"],
  "runtime.libraryVersions": { "love": "11.4" }
}
```

**由编辑器管理安装目录时**，可以把绝对路径留在本机，在项目中只提交相对名称。

```json
{
  "workspace.library": ["${addons}/love2d/library"]
}
```

服务端按下列顺序查找 `${addons}` 的根目录。

1. 客户端初始化时提供的 `initializationOptions.addonsPath`。
2. 启动配置或客户端设置中的 `Lua.addonRepositoryPath`。项目的 `.luarc.json` 不能指定这个根。
3. 客户端提供的 `initializationOptions.storagePath` 下的 `addonManager/addons`。

以上都没有时，该占位路径会被跳过。占位符应放在库路径开头，后缀不能包含父目录段。若第一次加载时目录尚不存在，安装完成后重载项目，再从代码跳转到库声明核对路径。

`runtime.libraryVersions` 只参与版本检查，不会下载库或启用 Addon。服务端不按关键词扫描候选包，也不执行旧插件。Addon 附带的项目设置需要由编辑器或项目配置显式应用。

## 生成设置和 Schema

在空目录执行 `luals --build-config`，输出在 `tmp/config/`。其中 `luarc.schema.json` 和 `luarc.zh-cn.schema.json` 可用于校验目录配置。更新现有扩展清单前请阅读[工具说明](../../tools/README.md)。Schema 为兼容旧项目会接受部分已经停用的设置，具体变化见[迁移表](README.md)。
