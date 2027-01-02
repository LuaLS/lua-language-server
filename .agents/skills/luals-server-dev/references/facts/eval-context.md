# 事实台账：求值上下文与失效时机（`script/node/runtime.lua` / `node.lua`）

格式：断言 / 证据 / 代码 / 状态。

## 恢复已打开的标准库声明（2026-12-31）

- 断言：当前项目忽略标准库的生成目录时，恢复已打开的生成文件仍保留该项目的内置声明。源模板与未挂载版本不进入项目。
- 反例：旧行为下，恢复生成的 `package.lua` 后，主项目的 `require` 悬浮为 `any` 且没有定义，状态栏将生成文件列为独立文件。只省去这个标签页时不复现。
- 证据：`test/project/ignore.lua`。Windows 自举副本用四个工作线程、中文原生文档链接，启动时依次打开 `script/master.lua`、`script/luals.lua`、生成的 `package.lua` 和 `script/metaprogram/editor.lua`。修复前 779 份报告有 2,647 条警告，其中 1,897 条为 `require` 未定义。修复后跳转恢复，诊断与省去该标签页时的 57 条提示逐项相同。
- 证据：同时恢复生成版和模板版的 `basic.lua` 与 `package.lua` 时，只有两份模板在独立文件分类下，781 份报告仍只有相同的 57 条提示。实际 Insiders 自举窗口保持生成的 `package.lua` 打开，重启后其编辑上下文只有 `server`，全局诊断完成后面板的 2,647 条警告全部消失。
- 代码：`script/scope/load.lua` 的 `Scope:buildRoots` 在标准库编译完成后按本次生成清单清除临时忽略标记，保留 `Scope:isIgnored` 对诊断范围的判断。
- 状态：成立。

## 部分可用的记录与调用（2026-12-31）

- 同一局部记录只有部分字段未知时，追加到局部或实例列表后，排序、泛型调用和遍历仍能读出推测的已知字段。别名改写、捕获传参和撤回写入签名会撤回提示。显式只读的调用保留提示。追加签名同时声明改写记录或允许修改该实参时，不能沿用构造式。
- 独立实参确定的回调类型在普通单值实参缺失时仍可提供提示。遗漏泛型输入、多个候选和末尾多值未知时没有这项提示。查询前后诊断一致。
- 默认环境别名写入的实例在追加字段后仍可查方法。改绑为空表后旧方法消失，恢复原声明后重新可见。同一类的其他实例不带新增字段。
- 带可空值的字典在原文和带标记的测试中都保留空值。未配对的结束标记按原文计入后续偏移。
- 证据：`test/vm/loop-array.lua`、`test/feature/loop-array.lua`、`test/feature/instance-call-array.lua`、`test/feature/speculative-callback-call.lua`、`test/vm/global-instance.lua`、`test/tools/catch.lua`。
- 实现见 `script/vm/instance-record.lua`、`script/vm/array-builder.lua`、`script/vm/signature-context.lua`、`script/vm/environment-field.lua` 和 `test/catch.lua`。

## 跨文件诊断一致性（2026-12-31）

- 断言：同一类字段分别声明为整数和字符串时，两份调用文件只有确定的错误随声明变化。推测读取的悬浮随之改变，补全保留字段。交换文件顺序、提前悬浮和补全、重置求值缓存、修改和撤销声明后，按 URI 比较的完整报告均与相应状态的全新工作区一致。
- 对照：另一个独立的赋值错误仅出现在其中一个文件，用位置断言区别两份报告。支持共享快照的宿主还核对真实诊断线程回传的结果。
- 证据：`test/feature/diagnostic/consistency.lua`。
- 代码：`script/feature/diagnostic/init.lua`、`script/feature/diagnostic/parallel.lua`、`script/vm/value-cache.lua`。

## 共享表同值常量（2026-12-30）

- 断言：重复的固定字段赋值可保留相同整数、字符串和布尔假值。紧随其后的整数反查不覆盖字段名。直接读取与稳定别名保留全部定义。
- 反例：整数和同值浮点数、条件写入、未知键或指向该字段名的反查不可合并。显式字段类型优先。
- 证据：`test/vm/shared-field.lua`。DM44 客户端 55 个同值整数字段的 255 处抽样悬浮原为 `any`，修复后逐一匹配声明整数，定义位置集合与修复前一致。

## 遍历读点的无关写入（2026-12-30）

- `test/feature/instance-index.lua` 以 160 条独立表写入或无关函数写入覆盖大文件场景。悬浮与迭代仍显示推测字典、键和值，调用可跳到来源文件。重发来源文件撤掉登记后，旧值类型同步消失。
- 同文件读点前后的确定写入分别生效。通过别名确定覆盖时取新值，经条件改写或候选全指向当前表且超限时不推测。


## 同名方法的共同返回类（2026-12-30）

- 断言：至少两个公开类的实例方法接受同一组实参且显式返回同一类时，宽泛接收者保留原类型，调用结果采用共同返回类的推测类型。可空候选保留推测空值。
- 反例：未定义全局、显式未知、无归属写入、矛盾的声明、非候选已知分支、参数形状不符、递归调用、泛型、重载、多返回、安全调用以及 33 处同名写入均不建立这份证据。
- 证据：`test/vm/speculative.lua`、`test/feature/speculative-method-result.lua`。两线程 LSP 对 DM44 客户端同一批 148 处子控件读取的回放中，带推测类型的读取从 2 处增加至 115 处。原有明确类型没有退化。初次查询 `AchievementFormUI.lua` 受保护的子控件与再次查询都得到 `UI~`。
- 代码：`script/vm/speculative-method-result.lua`、`script/vm/speculative-candidates.lua`、`script/vm/signature.lua`。
- 状态：成立。

## 实例悬浮推迟方法求值（2026-12-30）

- 断言：单字段预览跳过私有成员，显示首个可见字段和剩余数量。截断的方法尚未缓存签名，展开后可见且签名可复用。
- 反例：关闭展示不追加字段，取消上限仍可见全部公开字段。已展开过的悬浮收起后保持原文。
- 证据：`test/lsp/hover.lua` 的 `DeferredPreview`。DM44 客户端 890 处首屏和展开、另一组 148 处子控件首屏的响应文本逐项相同。
- 代码：`script/vm/class-field.lua`、`script/feature/hover/preview.lua`、`script/feature/hover/providers.lua`。

## 不同版本共用生成目录（2026-12-30）

- 断言：相同配置在不同 LuaLS 版本下使用独立的生成目录和清单。同一版本和配置仍复用结果。
- 反例：只区分 Lua 运行时版本、语言和链接模式会让运行中的旧服务读到新语法。4.0.7 使用自身模板时，Y3 的事件注册在检查并初始化后读到 `EventManager`，换用 4.0.8 的模板就读到 `EventManager | nil`。
- 证据：`test/config/init.lua`。两个独立进程依次向临时目录生成相同配置，修复前旧版的 `basic.lua` 被替换，修复后两个版本的读取声明都保留。
- 代码：`script/scope/meta-builder.lua`。
- 状态：成立。

## 局部别名登记与部分记录（2026-12-30）

- 断言：通过未重绑的局部别名给实例表按键登记或追加后，其他方法可按键推测元素。局部记录含未知字段时，原有固定字段与通过唯一别名补写的字段仍可跳转。条件写入保留分支。
- 反例：接收者被替换、别名来自其他对象或跨作用域写入时，不能合并登记。记录存在动态覆盖、闭包改写或同一写入点存在不同原表时，不能返回改写前的固定值。推测空值不触发判空，函数本身未返回值的路径仍触发。 同一方法在重新建表之前的写入不能影响新表的悬浮或遍历。
- 证据：`test/vm/field-key.lua`、`test/feature/instance-index.lua`。DM44 服务端 37 个配置容器的跨文件样例中，能取得元素信息的从 2 个增加到 30 个，包含仍只有宽泛索引的表。物品记录的 `id` 定位到 `ConfigManager.lua` 第 1952 行。


## 泛型工厂接收原类表（2026-12-30）

- 断言：从类表记录的来源取回声明，交集两侧顺序不影响调用。原表及同一透明别名对应的返回值恢复实例名，原类不附加工厂签名。无初始化方法时沿用默认签名。
- 反例：同形但另一来源的记录、普通别名、无关返回槽和可空分支不能被替换。匿名空表与函数签名求交仍为 `never`。
- 证据：`test/vm/callable-instance.lua`、`test/feature/constructor.lua`。DM44 和 ZL1 客户端加载实际工具库，原生类表的工厂由 `never` 恢复为带整数形参的类，实例字段由 `any` 恢复为 `string`，错误的字符串实参恢复诊断。
- 代码：`script/vm/annotation.lua`、`script/vm/callable-class.lua`。
- 状态：成立。

## 整数循环变量与局部空表（2026-12-30）

- 断言：按未重赋值的整数循环变量写入局部空表时，泛型函数、排序回调和迭代器可以得到推测元素。记录保留声明位置。数字循环的起点和步长须为正整数。
- 反例：未知、非整数或重赋值的循环键，捕获或别名写入，读点前的可变实参、未知调用、递归和第 33 条写入均不参与。读点后的写入不能改变先前的候选。
- 证据：`test/vm/loop-array.lua`、`test/feature/loop-array.lua`。基线的泛型返回和回调形参均为 `any`。utility 的差异合并排序可将起始位置跳回记录构造，ZL1 客户端的聊天记录排序可区分索引和可空序号，DM44 客户端技能排序两侧均能看到实例 ID 与技能对象。
- 代码：`script/vm/flow-append.lua`、`script/vm/array-builder.lua`、`script/vm/signature.lua`、`script/vm/table.lua`。
- 状态：成立。

## 自定义加载后经全局表访问模块（2026-12-30）

- 断言：顶层唯一静态字段加载路径字面量时，使用文件内的具名调用能核对模块。别名、回调和结果保留推测标记，定义落在导出函数。单独读字段的文件不继承调用方的结论。
- 反例：重名路径、私有或可选成员、动态父表改写、再次赋值、局部遮蔽、非首返回项、缺失成员或仅有宽泛索引均不构成证据。改动目标模块或启动赋值可撤回推测。
- 证据：`test/feature/speculative-module.lua`。双线程 LSP 回放中，DM44 客户端的命令参数从 `any` 恢复为 `Develop.Command.ExecuteParam~`，玩家经守卫后为 `Player~`。ZL1 客户端可从资源浏览器跳到命令执行函数。

## 宽泛接收者与局部字段别名（2026-12-30）

- 断言：从宽泛参数提取静态字段后，变量本身和子字段上的方法用法可以提供唯一候选。其他变量重新读取原字段不会继承该结果。判型分支内沿用具体收窄，移除竞争声明后可以恢复推测。
- 反例：显式标注、未知接收者、未定义全局、明确缺失字段、重绑、动态键、可见别名写入、递归和方法非首返回位不参与。存在同名方法冲突时仍保留宽泛结果。
- 证据：`test/feature/speculative-member.lua`、`test/feature/speculative-method-result.lua`、`test/feature/diagnostic/speculative.lua`。最小例中同一组子字段方法能推断未标注参数，却因成员初始化未决而无法推断局部别名。

## 同键初始化后的缓存记录（2026-12-30）

- 断言：宽泛表在同键缺项时初始化具名记录并紧接着读取，能推测出数字、布尔、字符串和空子表字段。使用局部变量接收再返回时仍保留来源，跨文件编辑构造字段或改换写入键会更新结果。
- 反例：已声明的字典按原声明读取。遮蔽键、别名写入、捕获改写、分支内多条语句、重复或动态字段、调用产生的初值和中间调用不提供记录。推测字段不约束后续赋值。
- 证据：`test/feature/speculative-default.lua`。

## 形参向已声明字段的直接赋值（2026-12-30）

- 断言：未标注的稳定形参同时写入一个必填类字段与一个未声明字段时，可以推测出形参、立即读回的值和第二个字段的类型。更新父类的声明能切换或撤回推测，正常调用仍用原签名检查。
- 反例：显式标注、已有的方法证据或重绑结果优先。可选字段、只读或带访问器的字段、宽泛索引、重复声明来源、条件写入、捕获写入与子类独立写入不传播本项推测。
- 证据：`test/feature/speculative-assignment.lua`。

## 数字键与构造点的写入筛选（2026-12-30）

- 断言：读取数字字面量、整数键或构造点的简单记录时，前面无关的具名写入不会让其下标接收者进入求值缓存。整数与相同文本的字符串可分别读取。长序列倒序读取时，早期读点仍能拿到固定下标的值，后期读点保留同键改写。
- 反例：整数与字符串的联合键仍可读到固定字符串写入。新记录嵌入先前的表时，后者保留经局部别名写入的字段。
- 证据：`test/vm/cache.lua`、`test/vm/field-key.lua`、`test/vm/signature-writes.lua`。

## 共享表的子表分别补默认值（2026-12-30）

- 断言：两个文件分别为同一父表的不同子表补默认值时，父表原有成员、子表原有值、扩展成员及它们的声明位置均可查询。先查子表后查接收者、清缓存后换序查询、修改及撤回一份声明时结果随当前来源变化。
- 反例：数字键与同文字符串键不能混用。已有假值仍取默认值，同文件已有真值优先。没有显式父表时保留共同祖先。两个不同路径相互取值时保持未完成。
- 证据：`test/vm/global-default.lua`。

## 回调筛选后的严格匹配（2026-12-30）

- 断言：两个重载的第二个参数分别接收整数和字符串，第一个参数都要求回调。传入假值和整数时，忽略第一个参数能选中整数重载，严格检查整组实参时没有匹配。
- 反例：重构前先查询回调再复用同一份实参做严格匹配，残留的位置让后一次查询仍命中一条。该反例在 VM 接口复现，未据此推断编辑器一定会按此顺序复用实参。
- 证据：`test/vm/callback-overload.lua`。
- 代码：`script/vm/call-arguments.lua`、`script/vm/signature-callback.lua`、`script/vm/overload-selection.lua`。
- 状态：成立。

## 多层返回表的字段来源（2026-12-30）

- 断言：两个文件中的工厂依次向同一张表写入不同字段，调用方再增加一个字段。先查定义、先补全和先读取三种顺序都能取到三个值，各字段补全记录指向与跳转相同的写入文件和字段名节点。
- 反例：修改内层工厂的构造式并改变第一个字段值，重发后不得使用旧值或旧节点号。原表跨过返回点后仍须保留外层和调用方的写入。
- 证据：`test/vm/return-fields.lua`。
- 代码：`script/vm/field-receiver.lua`、`script/vm/raw-field.lua`、`script/vm/field-navigation.lua`、`script/vm/field-completion.lua`。
- 状态：成立。

## 递归填充的实例字段（2026-12-30）

- 断言：局部表挂接到类字段后继续填充，写入时调用的方法也读取该表。先读实例字段或先读方法内的局部别名，已知整数和方法返回值都为 7。预热后，从实例或跨文件返回的原表都能读到回调数组中的函数。
- 反例：在共享缓存里放入临时的 `any`，重入的字段读取会把它当作完成值。只隔离这个占位，包含未完成写入的父表仍会把回调数组显示为 `any`。展开期间暂停或取消协程，其他协程也必须能独立完成读取。
- 断言：只有字段自身循环引用时，循环项保留 `any`，相邻的已知字段仍写入本次查询所选的节点缓存。若一律放弃父表缓存，相邻字段的值仍为 7，但重复读取会反复展开整表。
- 证据：`test/vm/class-table.lua`。utility 的 `sandbox.lua` 第 174 行两处悬浮及同文件其他环境表读取，先查看第 150 行的接收者或先做工作区诊断，均与直接查询一致。
- 代码：`script/vm/class-table.lua`、`script/vm/class-field.lua`、`script/vm/field.lua`、`script/vm/semantic.lua`、`script/vm/vm.lua`。
- 状态：成立。

## 诊断与自动推测的隔离（2026-12-30）

- 断言：同一份源码中，自动补出的接收者和元素类型只能影响编辑器查询。先查悬浮和先查诊断均保留缺少必填返回槽的报告。明确清空的元素与明确可空的接收者仍需判空。
- 反例：只在最后跳过带推测标记的值不足以保证一致。推测的字符串会让方法调用走进不完整的求值路径，曾遮蔽同一返回元组的缺槽。跨文件联合键的一条分支只知外部可能填充时，不可把缺少证据当作确定空值。
- 证据：`test/feature/diagnostic-hints.lua`、`test/feature/instance-index.lua`、`test/feature/class-index.lua`、`test/vm/diagnostic-cache.lua`。
- 代码：`script/vm/value-cache.lua`、`script/vm/semantic.lua`、`script/vm/field.lua`、`script/feature/diagnostic/init.lua`。

## 签名写入与工厂选择的查询顺序（2026-12-30）

- 断言：只有编辑器能从调用用法推测接收者时，诊断不承认经该方法写入的全局名。已有普通定义时，先诊断也不能使编辑器丢掉另一个可见来源。两处同名类初始化的相容性取决于本次查询能否确定工厂返回值。
- 反例：共用写入确认代次时，悬浮后未定义全局诊断消失。共用最近全局写入时，先诊断后编辑漏掉第二个写入。共用工厂选择时，推测的布尔返回会令诊断丢失已声明的类方法，漏报独立的返回类型错误。
- 证据：`test/vm/diagnostic-cache.lua`、`test/feature/diagnostic-hints.lua`、`test/vm/signature-writes.lua`。
- 代码：`script/vm/value-cache.lua`、`script/vm/signature-writes.lua`、`script/vm/ast.lua`、`script/vm/global-preference.lua`、`script/vm/environment-field.lua`。

## 文件诊断与跨文件模块补查（2026-12-30）

- 断言：普通结果可以早于跨文件补查展示。已确认的冲突可以直接报告，待确认的候选不得发给客户端。空的普通结果能撤回已经修复的类型错误。
- 反例：只后移模块冲突规则，旧报告中的类型错误仍保留到整个补查完成。按函数名筛选会漏掉别名、用户声明和参数转发。
- 证据：`test/feature/diagnostic/different-requires.lua`、`test/feature/diagnostic/push.lua`、`test/feature/diagnostic/parallel.lua`。
- 代码：`script/feature/diagnostic/file.lua`、`script/feature/diagnostic/init.lua`、`script/feature/diagnostic/providers/different-requires.lua`。

## 诊断与编辑器的缓存生命周期（2026-12-30）

- 断言：活动求值阻止释放节点值。不同协程可交错求值，嵌套查询沿用所属请求的缓存。修改末尾局部读取后，两侧分别保留稳定前缀中值为 `false` 的节点和短路步骤，撤回变更位置的旧值。
- 反例：在通知元编程资源等待者之前就完成整代重置，等待者同步求出的临时值会留在新缓存里。仅将跨文件写入索引的失效推迟到通知后，也会让等待者继续访问旧索引。
- 证据：`test/vm/diagnostic-cache.lua`、`test/vm/worker.lua`、`test/feature/meta-resources.lua`、`test/vm/signature-writes.lua`。
- 代码：`script/vm/value-cache.lua`、`script/vm/vm.lua`、`script/vm/optional-chain.lua`、`script/metaprogram/resources.lua`。


## 整表枚举与两级共享成员（2026-12-30）

- 断言：交错写入两个子表，缓存只确认前几个接收者时仍保留后续全部位置。确认范围扩大后再缩短读点，筛选结果保留别名和原有顺序。换到空缓存时不能沿用旧身份。
- 断言：跨文件读取 40 个写入中的一个，不需要给整组成员排序。随后展开父表得到初始化的假值和 40 个子字段，跳转仍落到原文件。重新发布可更新目标值，冲突撤回后恢复原值。
- 反例：只阻止局部结果写回缓存时，环境别名检查仍会重新构造整表。当前文件写入兄弟字段或非表成员还有子路径时，完整读取仍须保留当前文件的结果或报告无法判定。
- 证据：`test/vm/field-key.lua`、`test/vm/shared-field.lua`、`test/vm/cache.lua`。
- 代码：`script/vm/field-write-index.lua`、`script/vm/field-key.lua`、`script/vm/environment-field.lua`、`script/vm/field.lua`、`script/vm/semantic.lua`。


## 跨文件实例与字典的读取（2026-12-30）

- 断言：启动和重载各自创建相同公开类的实例，第三个文件可读取共同类成员。沿唯一原表跨文件读取时，直接下标、别名、泛型函数和迭代器保留推测键值。记录有部分未知字段时，已知字段仍能跳到写入处。
- 反例：泛型实参不同、同名局部类、冲突或未确定的入口不合并。调用方的实际覆盖优先。数值与常量组成的联合键不应将推测缺失改成严格空值。没有具体登记证据时，宽泛结果不应覆盖原先的空值分支。
- 证据：`test/vm/global-preference.lua`、`test/vm/class-table.lua`、`test/feature/instance-index.lua`。DM44 服务端的 `CSEquipElementData.lua` 中，两个羁绊字段均推测为数值数组，定义为 `ConfigManager.lua` 第 4625、4626 行。以该工程回放的泛型取值、`pairs`、`next` 均保留记录成员。

## 全局表函数的跨文件重写（2026-12-30）

- 断言：运行时代码与另一个文件向同一全局表字段写入不同函数时，直接访问、稳定局部别名和保存的函数均沿用唯一相容的显式签名，包括重写返回未知时。仅标注参数且均无返回值的实现保留形参约束。原样返回输入时按声明的输入类型核对目标返回槽。明确冲突、多个显式签名或重载集合仍独立匹配，再合并调用结果。定义指向各处字段名。
- 反例：非函数和无法确定的来源不能被丢弃。仅有元数据声明时仍需满足原有重载合并条件。同文件写入先后、相邻字段和撤回后的缓存结果保持独立。
- 证据：`test/vm/meta-member.lua`、`test/vm/meta-extension.lua`、`test/vm/shared-field.lua`、`test/vm/cache.lua`、`test/feature/definition/global-table.lua`。DM44 服务端在 `main.lua` 中保存并条件替换 `os.time`，`ClientManager.lua` 中直接调用与经表别名调用均推得 `integer`，定义分别指向项目赋值和标准库。悬浮可见可选日期参数，`test/feature/stdlib.lua` 覆盖六种运行时的本地和 UTC 日期表回传及错误参数。

## 实例字典的推测键值（2026-12-30）

- 断言：回调把对象按已知整数键登记到实例空表后，字段及别名可显示推测字典。遍历获得推测整数和对象，单独读某一项仍可能为空。
- 反例：清空不算登记，重新建表、显式类型、读点覆盖及未知键不能被推测取代，遍历所得推测对象不用于强制检查方法参数。
- 证据：`test/feature/instance-index.lua`、`test/feature/stdlib.lua`。DM44 服务端 `ClientManager.lua` 中 `m_hClients` 的写入来自登记回调，另有移除和按编号查询。

## 局部接收者的公开字段证据（2026-12-30）

- 断言：多个类都有相同方法时，稳定局部变量上另一次公开字段读取可限定到唯一声明类。已判真的布尔字段保留真值收窄与推测标记。
- 反例：仅有字段、键名动态、声明冲突、私有字段、别名写入、显式类型或其他独立读取无法匹配时都不能据此猜测。
- 证据：`test/feature/speculative-member.lua`、`test/vm/worker.lua`。DM44 客户端怪物控制器工厂的施法者参数声明为 `CBaseUnit`。该类声明了 `IsAlive` 并继承 `IsValid`，仅有同名方法的物品类不能提供这个字段。

## 公开字段的方法与外层接收者（2026-12-30）

- 断言：未标注的稳定形参或局部变量在固定字段上调用方法，唯一可见类的声明和实际用途相容时，外层对象、字段及方法返回值保留推测标记。
- 反例：同名的第二个公开声明、私有方法、别名改写或候选缺少另一处独立读取的字段时，不能靠该用途确定外层类。显式标成 `any` 的形参也不替换。
- 证据：`test/feature/speculative-member.lua`。自举中的服务宿主除了服务字段还读取活动状态和时间戳，只检查内部方法会误推成服务对象本身。

## 推测返回表参与索引与解包（2026-12-30）

- 断言：推测调用返回原表时，泛型索引和计算别名仍可按读点取得记录或元组，各位置保留推测来源。
- 反例：给同一原表的别名写入首项后，新读点不能沿用初值。另一调用的结果不受影响。明确的不相容实参继续报错。
- 证据：`test/feature/diagnostic/speculative.lua`。DM44 服务端 `AbilityManager.lua` 的升级请求在推测出接收者后曾将解包结果判假为确定的假值或空值。核对所有返回表，首项只可能为布尔值。逐分支还原结构后，该误报消失。
- 代码：`script/vm/field.lua`、`script/vm/signature-overload.lua`。
- 状态：成立。

## 回调与成员调用实参的形参推测（2026-12-30）

- 断言：回调的外部签名只给出 `any` 时，方法用法仍可提供推测。没有具体入口类型的稳定形参也能从同一函数内唯一的具名成员调用位置推测接收类，支持点号与冒号投影、补全、定义跳转和跨文件签名更新。
- 反例：自己标注 `any`、具体的调用实参、未完成的成员名、重赋值、重复传入、判型保护、闭包内转交、可选位置、泛型、重载或不可见的文件局部类不使用这一补充。
- 证据：`test/feature/speculative-argument.lua`。分别断言纯推测写入实例字段、与确定的同类字段合流和对外调用约束。
- 代码：`script/vm/signature-context.lua`、`script/vm/speculative-use.lua`。
- 状态：定向测试通过。

## 实例字段的方法用法与继承（2026-12-30）

- 断言：类的不同方法和只读闭包可给同一隐式接收者字段提供互补的调用证据。唯一初始化调用的接收者本身类型宽泛时可恢复字段推测。继承同一写入的子类可以使用可见的推测类。
- 反例：显式字段、写入注解、重写、动态键、重绑、判型分支、递归、同名冲突和不可见的文件局部类均不采用。子类自行初始化后不复用父类字段推测。
- 证据：`test/feature/speculative-field.lua` 和 `test/feature/diagnostic/speculative.lua`。DM44 客户端 3336 个字段和局部别名样本中，583 个宽泛结果获得具体提示。新增的 542 个方法跳转均能在目标行找到对应名称。
- 代码：`script/vm/speculative-use.lua`、`script/vm/semantic.lua`、`script/vm/class-field.lua`。
- 状态：定向测试通过。

## 字面量键与工厂返回值（2026-12-30）

- 断言：同一登记表按不同的字面量键调用可得到不同的推测类。先按同一键读缓存、遇空构造并写回的写法保留相同结果。工厂返回的透明别名可展开，修改声明后查询会重新取值。
- 反例：重复键、动态键、不同类同名字段、改写键、缺值分支写入其他路径、泛型和额外返回值均不采用。其他文件改写工厂项时撤回，移除改写后恢复。
- 证据：`test/feature/speculative-factory.lua`。DM44 服务端按登记表核对的 825 组局部接收者中，匹配实际工厂返回类的从 398 组增至 697 组，另有一处显式 `table` 保持不变。
- 代码：`script/vm/speculative-factory.lua`、`script/vm/declarations.lua`、`script/vm/signature.lua`。
- 状态：定向测试通过。

## 模块路径和具名调用的交叉验证（2026-12-30）

- 断言：带路径的字符串字面量和导出函数调用共同确定唯一模块时，首项局部绑定可以获得推测成员。成员值、回调和读取来自模块声明。动态键写入只影响内部子表时，导出仍可保留相邻函数。
- 反例：仅复制函数、改写别名或模块成员、调用未导出的名字、缺参、非首项、显式声明、路径变量和两个同名模块均不成立。
- 证据：`test/feature/speculative-module.lua` 和 `test/vm/module-table.lua`。DM44 服务端 LSP 定点回放中，89 个模块局部绑定和 187 个先前宽泛的注册回调形参获得推测。后者均为 `CSBaseClient~`。
- 代码：`script/vm/speculative-module.lua`、`script/vm/signature-context.lua`、`script/vm/field.lua`。
- 状态：定向测试通过。

## 稳定局部变量的接收者推测（2026-12-30）

- 推测方法返回普通表后，静态键读取、联合键读取和后续嵌套读取仍保留推测来源。查值时字段状态未知不等同于值未算完，见 `test/feature/diagnostic/speculative.lua` 的 `Store` 用例。
- 断言：稳定局部变量和迭代变量缺少具体类型时，同一绑定上直接调用的公开方法可提供推测。冒号调用需要至少一个能接收对象的签名。已有收窄优先，判型分支中的专有用法不能约束分支外的读取。
- 证据：`test/vm/speculative-class.lua` 覆盖词法绑定、只读捕获、写入撤回、同名类、首参、重载和多返回。`test/feature/diagnostic/speculative.lua` 核对悬浮、补全、跳转、引用、改名和诊断。
- 反例：未绑定的泛型返回槽不按使用处的方法推测，见 `test/feature/definition/types.lua`。仅推测到的类不能约束字段写入或确定跨实例引用。推测调用的短返回分支补出的空值保留推测标记。已知接收者的字段和实参仍按声明检查。
- 实测：以 `c03610cec` 为基线，DM44 服务端 `login.lua` 第 19 行的 `cheatData` 由 `any` 变为 `CSCheatData~`。在两个 DM44 工程、两个 ZL1 工程、utility 和 LuaLS 的 2,882 个定向悬浮位置中，479 处由宽泛结果恢复出具体候选。能与工厂表按键对照的 264 处全部吻合。utility 两个解析器的 `decode` 调用未被误认成要求字符串首参的序列化函数。
- 代码：`script/vm/speculative-use.lua`、`script/vm/speculative-candidates.lua`、`script/vm/signature-context.lua`、`script/vm/semantic.lua`、`script/vm/method-references.lua`。
- 状态：已验证。

## 从实例表的动态写入推测元素类型（2026-12-29）

- 断言：唯一建表后，捕获隐式接收者的回调与其他方法按动态键登记对象，取值方法的动态读取合并匹配类型。元素和空值都是推测。显式声明、已知读点写入及键相交的构造期填充优先。
- 证据：`test/vm/field-key.lua` 覆盖不同类的同名字段、键类型、重绑、布尔假值、多个候选、重复发布、来源撤回、递归和 17 处写入时的回退。`test/feature/class-index.lua` 验证方法的调用结果可补全，字段与方法跳到各自声明，推测接收者不触发实参类型错误。
- 反例：同一方法的后续写入不能决定旧值。当前方法重建空表、清空或覆盖元素后读取，结果依次是空值、空值和覆盖值。构造时写入字符串字段不排除其他方法对整数键提供推测。
- 实测：DM44 服务端 `login.lua` 第 17 行从 `any` 变为 `(CSBaseClient?)~`。第 18 行的 `m_hPlayerData` 为 `ClientData~`，可补全并跳转到 `CSBaseClient.lua` 第 19 行。第 19 行的 `cheatData` 仍为 `any`。
- 对照：以 `d76061d3a` 为基线，两个解析线程、2 GiB 限制，同一份 433 个项目文件和 14 个标准库文件各跑一次快照首诊。诊断墙钟 20.641 → 20.826 秒，进程峰值工作集 300.84 → 300.96 MiB。CLI 全量对比保留原有 121 条 Hint，新增两条 `type-undefined-field`。物品查询除缓存外还直接构造并返回实例，`CSCharacterAttribute.lua` 第 143 行和 `AntiCheatAttrManager.lua` 第 560 行均读取未声明的 `m_bIsRemoved`。
- 代码：`script/vm/class-table.lua`、`script/vm/field.lua`。

## 普通别名、可见类与局部字段查询（2026-12-29）

- 工厂候选：`test/vm/class-factory.lua` 以同一调用的两个字符串为例。声明在单个文件且类名模板位置一致时，首次查询非类名位置的字符串，独立调用与局部初始化都不求值被调函数。可复用非类名位置的空列表，也能通过实际类名读到声明。同文件和分文件的两个工厂位置不同时，两个位置都能找到各自声明。换位重发、撤回工厂，原结果随之失效。记录第一个字段解析工厂失败、第二个字段成功时，后续查询能重新得到两个字段的完整类声明。
- 共享表：`test/vm/cache.lua` 在两个文件分别写入 1 和 2，交替读取仍保留各自结果。回到第一份计划时复用其完整缓存。释放后不再复用旧对象。额外的同名字段写入仍会阻止普通结果共享。70 个键的有序列表可以筛出 68 个键的子集，值来自当前表。相同数量的键替换一个后须重新排序。
- 单个别名：`test/vm/cache.lua` 验证 `nil` 和 `false` 均完整返回。向一次展开得到的联合中添加成员，下一次仍只得到原有两个成员。
- 代码：`script/vm/class-factory.lua`、`script/vm/signature.lua`、`script/vm/type-visibility.lua`、`script/vm/annotation.lua`、`script/vm/environment-field.lua`。

- 断言：同代两个读点展开普通递归记录时共享直接声明体。释放求值结果后旧别名仍可重新展开，换成自引用时无法完整展开，改回另一种字段类型后按新声明读取。两个视图中的同一低优先级来源分别记录引用文件。
- 反例：泛型记录的整数和字符串实例不混用。两个各有 18 个不同字段的子表能在同一局部查询中交替读取，普通全局表缓存没有收到局部投影。释放时清空局部查询、排序与可见类缓存。
- 证据：`test/vm/cache.lua`、`test/vm/type-compatibility.lua`、`test/vm/class-factory.lua`。实现见 `script/vm/annotation.lua`、`script/vm/type-visibility.lua`、`script/vm/environment-field.lua`、`script/vm/vm.lua`。
- 状态：已验证。

## 读取来源与返回类型

- 断言：没有显式 `@return` 时，`@reads` 的泛型键随本次调用的绑定变化，也可从嵌套记录推断。字符串、整数和布尔字面量可以指定固定键。同名类型别名优先于形参名。单键写入和记录写入均能按实际键读回值，联合键写入保留未写路径。已声明的接收者类型可以提供定义处的返回类型。交替读取整数、字符串和整数，调用悬浮与签名帮助的返回值依次对应三个读点。
- 反例：未绑定的键类型不能按同名形参读取或收窄。联合键读取能合并对应字段的结果，但不能证明其中某个字段非空。原表没有目标字段时，普通读取会找到元表的后备字段，显式使用 `Lua.RawMember` 的 `rawget` 返回空值。显式多返回值仍保留第二个结果。
- 证据：`test/vm/signature-keys.lua`、`test/vm/signature-writes.lua`、`test/vm/type-index-argument.lua`、`test/feature/partial-signature.lua`、`test/feature/diagnostic/nil-field.lua`。
- 代码：`script/vm/signature-reads.lua`、`script/vm/annotation.lua`、`meta/template/basic.lua`。
- 状态：已验证。

## 重载调用的字段写入（2026-12-29）

- 断言：调用处按表实参选中带 `@writes` 的主签名时，读点能观察到可选字段、泛型记录和别名写入。末尾的多组实参都选中该签名时同样生效。
- 反例：无匹配的回退候选、选中另一重载、多个等价候选、实参分组选中不同签名、重绑和撤回声明均不证明本次写入。
- 证据：`test/vm/signature-writes.lua`。
- 代码：`script/vm/signature-writes.lua`、`script/vm/signature-overload.lua`。
- 状态：已验证。

## 显式类型的签名写入

- 断言：同一次索引写入的两个候选键都保留各自旧值，空表读取包含空值，已有非空字段写入非空值不增加空值。计算出的两个访问器都进入候选，点号、冒号和可选方法调用都能取得返回类型。只有一个列表参数的函数可以直接声明数字元素。
- 反例：单纯以原记录替换实参会丢失无关字段。只在字段读点保留可达写入会使点号调用成功、冒号调用丢失方法。
- 证据：`test/vm/signature-writes.lua`、`test/parser/cats.lua`。
- 代码：`script/vm/signature-writes.lua`、`script/vm/array-builder.lua`、`script/vm/flow-read.lua`、`script/vm/flow-write-prefix.lua`。
- 状态：已验证。

## 泛型类型索引和记录形参按目标键读取实参（2026-12-27）

- 断言：固定键类型索引和具名记录不因不相交的写入失去原字段。泛型键已绑定为常量时沿用同一读点。布尔键、稀疏数值键和具名字段可以分别取得值。重载顺序和同一实参绑定多个泛型不影响选择。
- 反例：可能同名的字符串键、未知键、同名条件覆盖、捕获写入及依赖完整表结构的复合类型不能沿用局部字段结果。原始泛型透传继续使用原表。
- 证据：`test/vm/type-index-argument.lua`、[声明包复测](../../../../docs/v4-meta-audit.md#泛型类型索引和记录形参按目标键读取实参)。
- 代码：`script/vm/field.lua`、`script/vm/signature-index.lua`、`script/vm/signature.lua`、`script/vm/signature-overload.lua`。
- 状态：已验证。

## 显式元数据函数与内置库同路径时的来源选择（2026-12-27）

- 断言：显式元数据的唯一静态函数与内置库方法同路径时，全局名及稳定别名解析到项目函数。显式库类型按类声明解析，内置库内部保留原有实现。撤销项目声明、切换根目录后重新判断。
- 反例：普通用户文件不自动取得优先级。局部遮蔽、词法环境重绑、重复键、动态写入或条件写入都不足以证明替代关系。同级冲突不能按发布顺序选择。后续的别名写入不改变此前读点的签名。
- 证据：`test/vm/meta-member.lua`、`test/lsp/stdio-restoration.mjs`、[三包签名及导航复测](../../../../docs/v4-meta-audit.md#显式元数据函数与内置库同路径时的来源选择)。
- 代码：`script/vm/meta-member.lua`、`script/vm/global-alias.lua`、`script/vm/global-preference.lua`、`script/vm/ast.lua`、`script/vm/field.lua`、`script/vm/method-references.lua`。
- 状态：已验证。

## 类表函数字段的跨实例引用与重命名（2026-12-27）

- 断言：同一组类方法实现既可以来自具名声明，也可以来自固定字符串键的构造器函数或静态函数赋值。从定义和调用查到同一组引用，关闭包含声明后只剩读取。跳转到子类覆盖赋值的定义时保留当前写入。
- 反例：同名的其他类、子类自行覆盖和普通构造器值不合并。实例单独覆盖，即使没有后续读取，也不能只改类和其他实例。动态覆盖、重复键和重绑时拒绝不完整编辑。
- 证据：`test/feature/references/method.lua`、`test/feature/rename.lua`、`test/feature/definition/types.lua`、`test/feature/implementation/init.lua`、[声明包复测](../../../../docs/v4-meta-audit.md#类表函数字段的跨实例引用与重命名)。
- 代码：`script/vm/class-field.lua`、`script/vm/class-initializer.lua`、`script/vm/method-references.lua`、`script/feature/references.lua`、`script/feature/rename.lua`、`script/feature/definition.lua`。
- 状态：已验证。

## 按方法实现集合查找跨实例引用与重命名（2026-12-27）

- 断言：绑定到同一整组方法实现的实例、类表、稳定别名、隐式接收者和继承调用共享引用。只补充重载的子类字段注解参加同一方法的改名。文件变更后按当前快照重算。
- 反例：子类独立实现、普通值遮挡和同名无关表不属于该组。两个实例可能指向不同实现、只有部分实现重叠、实例另有单独写入或目标名已被占用时，不能返回不完整编辑。共享注解不能证明两个工作区的实现相同。
- 证据：`test/feature/references/method.lua`、`test/feature/references/init.lua`、`test/feature/rename.lua`、`test/lsp/stdio-restoration.mjs`、[方法引用复查](../../../../docs/v4-meta-audit.md#按方法实现集合查找跨实例引用与重命名)。
- 代码：`script/vm/method-references.lua`、`script/vm/class-field.lua`、`script/feature/navigation.lua`、`script/feature/references.lua`、`script/feature/rename.lua`、`script/language-server/capability/language-features/rename.lua`。
- 状态：已验证。

## 字段实现只定位实际写入（2026-12-27）

- 断言：共享表的直接成员和别名成员只在根名、环境与整条静态路径相同时匹配。转到实现保留实际赋值、方法和能定位的构造器字段。查找引用还包括读取。固定字符串键可与同名点字段共同重命名，编辑不含引号。
- 反例：读取、调用、局部遮蔽、改绑后的新对象、分支路径冲突、其他环境与动态键不能作为原表的实现。子表字段不匹配父表同名键。重名或内容含转义且与原文不一致时拒绝整次改名。
- 证据：`test/feature/implementation/init.lua`、`test/feature/implementation/field.lua`、`test/feature/references/field.lua`、`test/feature/rename.lua`、[X4 导航核查](../../../../docs/v4-meta-audit.md#字段实现只定位实际写入)。
- 代码：`script/feature/navigation.lua`、`script/feature/implementation.lua`、`script/feature/references.lua`、`script/feature/rename.lua`。
- 状态：成立。

## 跨文件共享公开类的工厂与同名默认值（2026-12-27）

- 断言：外部读取时，单次无条件写入的相容工厂、同路径默认表和无注解表可保留共同的公开类。根名定义保留各处来源，类查询不返回唯一对象绑定。撤回、重发、改变工厂返回注解和释放求值缓存后重新计算。
- 反例：不同类、文件局部类、冲突的父类类型参数、确定的标量、错误默认路径、条件写入、同文件重绑不满足条件。类名相同不足以从冲突的同名方法中选取实现。
- 证据：`test/vm/global-factory.lua`、`test/vm/global-preference.lua`、[两版 Umbrella 对照](../../../../docs/v4-meta-audit.md#跨文件共享公开类的工厂与同名默认值)。
- 代码：`script/vm/global-preference.lua`、`script/vm/environment-field.lua`、`script/vm/vm.lua`。
- 状态：成立。

## 全局名从静态字段取得类实例（2026-12-27）

- 断言：唯一共享绑定可保留静态字段提供的类、类型别名和后续确定的方法。具名声明和精确键不被不相容写入覆盖。只有确定的顶层方法优先于宽泛索引，导航命中方法写入。
- 反例：标量、可空值、动态键、重绑、多个来源和私有环境不能据此认定唯一实例。不能提前读取同名全局类稍后定义的方法。其他实例不获得本次新增的成员。混合赋值与条件写入不越过宽泛索引。
- 证据：`test/vm/global-factory.lua`、[静态字段与工厂对照](../../../../docs/v4-meta-audit.md#全局名从静态字段取得类实例)。
- 代码：`script/vm/class-initializer.lua`、`script/vm/environment-field.lua`、`script/vm/class-export.lua`、`script/vm/field.lua`。
- 状态：成立。

## 宽泛全局表按原路径补默认值（2026-12-27）

- 断言：以同路径旧值或表构造器初始化宽泛表时，旧表里的方法和初始项仍可用于签名、补全、定义和参数检查。没有旧表时可读取默认构造式的初始项。宽泛表别名和静态子表同样适用。
- 反例：已有表时不得取默认表独有的字段。换表、置空后再初始化、读取其他路径或改用显式记录都不能继续沿用旧表的字段。
- 证据：`test/vm/global-preference.lua`、[跨文件调用](../../../../docs/v4-meta-audit.md#宽泛全局表按原路径补默认值)。
- 代码：`script/vm/environment-field.lua`、`script/vm/field-key.lua`。
- 状态：成立。

## 行内记录省略字段类型（2026-12-27）

- 断言：记录中省略值类型的具名键、整数索引与布尔索引按 `unknown` 读取，可选字段保留空值。相邻已标类型字段和跨文件重载仍可求值，改为显式类型后重新求值。
- 反例：省略字段类型不允许省略该必填字段。已有冒号但缺少类型仍有语法错误。单个名为 `number` 的字段不提供数字数组元素。
- 证据：`test/parser/cats.lua`、`test/vm/type-value.lua`、`test/vm/meta-overload.lua`、`test/feature/diagnostic-vm.lua`。[核查记录](../../../../docs/v4-meta-audit.md#行内记录省略字段类型)。
- 代码：`script/parser/cats.lua`、`script/vm/annotation.lua`。
- 状态：成立。

## 逻辑非和比较的确定结果（2026-12-27）

- 断言：语法完整时，无声明调用作为逻辑非或比较的操作数仍有布尔结果。确定的逻辑非保留精确真值，比较两侧的 `never` 及其别名保留不正常返回的结论。补齐或替换声明后，逻辑非从布尔类型变为具体真值，撤回时恢复布尔类型。
- 反例：未写完的操作数、未闭合的调用、循环别名、返回推断重入和模块读取重入不能据此补齐。短路取到未知调用、算术和一元负号也不能由这条规则补齐。
- 证据：`test/vm/operator.lua`、`test/vm/module-table.lua`、`test/feature/diagnostic-vm.lua`。[实测](../../../../docs/v4-meta-audit.md#逻辑非和比较的确定结果)中未定义全局的报告数不变，14 处错误赋值恢复诊断，12 处无正常结果的比较不再误报。
- 代码：`script/parser/expression.lua`、`script/vm/expression.lua`、`script/vm/annotation.lua`、`script/vm/semantic.lua`、`script/vm/signature.lua`。
- 状态：成立。

## 模块别名与宽泛子表的成员来源（2026-12-27）

- 断言：有成员无法求值时，经稳定局部别名导出仍能查到正常成员和未完成成员的定义。局部表的宽泛子表可沿固定键或别名读取初值和追加写入。工厂同次返回的多处引用共享改写，第二次调用取得原值，捕获的外部表继续共享。
- 反例：未知键仍不确定，显式删除保留空值。普通记录和索引字典按显式声明读取。重绑后的新表不沿用旧成员，捕获后出现改写的全局路径不能用最终状态补齐。
- 证据：`test/vm/module-table.lua`、`test/vm/return-fields.lua`、`test/feature/module-index.lua`。[跨文件对照](../../../../docs/v4-meta-audit.md#模块别名与宽泛子表的成员来源)覆盖悬浮、跳转、错误实参、错误字段写入和文档更新。
- 代码：`script/vm/global-alias.lua`、`script/vm/table.lua`、`script/vm/field.lua`、`script/vm/returned-table.lua`、`script/vm/signature.lua`。
- 状态：成立。

## 局部表长写入序列的数字和布尔下标（2026-12-27）

- 断言：在长写入历史中，等值数值、负数、稀疏键、非整数和布尔键按 Lua 键相等规则读取，与同文字符串分开。中间读点不会看到后续覆盖，已缓存为普通表的接收者按实际对象区分。
- 反例：动态键及调用效果不可按不同的固定键排除。通过别名动态改写布尔键时，较早的读取保留原值和可能的覆盖值，后续固定写入覆盖两者。重置求值缓存后结果不变。
- 证据：`test/vm/flow.lua`、`test/vm/field-key.lua`。[规模对照](../../../../docs/v4-meta-audit.md#局部表长写入序列的数字和布尔下标)中 144 份边界样例保留相同的 270 条诊断。6,144 组写入用时 1.483 秒，诊断后回收的 Lua 堆为 18.86 MiB。
- 代码：`script/vm/field-write-index.lua`、`script/vm/field.lua`。
- 状态：成立。

## 全局表模块导出的未完成成员（2026-12-27）

- 断言：直接返回全局表或固定子表时，缺少类型实参的函数和未知调用的结果不再抹去同表已知成员。错误声明自身的诊断和定义位置保留。重发依赖后原先不确定的字段可得到具体值。
- 反例：同一返回节点的普通求值仍未完成。动态键、条件覆盖、函数内写入与递归重入不能据此组成稳定记录。原有自定义加载器的返回声明仍优先。
- 证据：`test/vm/module-table.lua`、`test/feature/module-index.lua`。Scribunto 标准包库对照中 14 个成员全部可补全和跳转，11 个有具体类型，[另 3 处的源声明仍有问题](../../../../docs/v4-meta-audit.md#全局表模块导出的未完成成员)。
- 代码：`script/vm/semantic.lua`、`script/vm/table.lua`、`script/vm/environment-field.lua`。
- 状态：成立。

## 静态全局数据表的嵌套写入检查（2026-12-27）

- 断言：检查同一来源的顶层静态数据写入时，可跨过唯一的无约束空表，按字符串、数值及布尔键查询可见性。无需为赋值左侧的各个读点缓存全量父表。实际读值和跳转仍按对应读点确定。
- 反例：受类型约束的子表、父表重绑、条件或动态写入、显式转换、全局别名改写及跨文件冲突不得借用此快捷结果。引入或撤回其他来源时必须重新判定。
- 证据：`test/vm/namespace-data.lua`、`test/feature/diagnostic/closed-table.lua`、`test/vm/cache.lua`。384 组嵌套写入，普通脚本 2.730 → 0.063 秒、112.97 → 5.99 MiB，声明类表 2.794 → 0.062 秒、112.97 → 5.99 MiB。384 份边界用例的 214 条赋值错误、167 条注入错误和 314 条字段未定义逐项相同。见[核查记录](../../../../docs/v4-meta-audit.md#静态全局数据表的嵌套写入检查)。
- 代码：`script/vm/namespace-field.lua`、`script/vm/field.lua`、`script/feature/diagnostic/providers/assign-type-mismatch.lua`。
- 状态：成立。

## 模块表的固定下标和定义位置（2026-12-27）

- 断言：导出表保留静态下标、具名成员和最后的可确定定义。连续数组只记录构造来源和被改写位置。同一代内完整的普通模块结果可复用，快照替换后必须更新。
- 反例：动态键、未确定的末项展开、部分值及递归占位不能用于确认完整模块。重名类字段、精确键和类型索引不能被普通初始化项覆盖。重复的字面量索引仍有歧义。
- 证据：`test/vm/module-table.lua`、`test/feature/module-index.lua`。串行诊断 1,536 个独立调用，每组另有一个已知的类型错误，均准确报出一条。复用完整模块结果后，增加按需的精确索引映射，稀疏键 1.299 → 0.229 秒，混合键 1.348 → 0.226 秒，回收后 Lua 堆分别为 5.92 → 5.97、5.85 → 5.88 MiB。连续数组 0.409 → 0.415 秒，均为 5.46 MiB。单次工作区诊断观察，不作固定阈值。
- 代码：`script/vm/field.lua`、`script/vm/field-key.lua`、`script/vm/type.lua`、`script/vm/class-table.lua`、`script/vm/class-export.lua`、`script/vm/environment-field.lua`、`script/vm/declarations.lua`、`script/vm/table.lua`、`script/vm/semantic.lua`。
- 状态：成立。

## 全局类表别名与宽泛表的子字段（2026-12-27）

- 断言：全局类表在外部通过明确的局部别名访问，可见固定子表的后续写入和定义位置。宽泛表声明的全局字面量及其具名子表保留已知初始化项和后续字段声明。外部读取唯一纯数据表可以按键复用结果。
- 反例：显式具名字段、普通实例和别名重绑不触发同一规则。经另一局部别名改写叶子后不能读回全局初值。增加写入来源、重置或撤回原文件必须清除已存结果。
- 证据：`test/feature/global-class-alias.lua`、`test/vm/cache.lua`。384 项独立读取在 `6780bf2f2` 和当前版本上按相同顺序串行诊断。直接读取 4.410 → 2.956 秒，回收后 Lua 堆 181.71 → 110.61 MiB。局部别名读取 2.851 → 2.879 秒，110.64 → 110.84 MiB；基线别名丢失类型。均为单次观察。
- 代码：`script/vm/global-alias.lua`、`script/vm/environment-field.lua`、`script/vm/field.lua`、`script/vm/table.lua`。
- 状态：成立。

## 模块导出的静态类子表优先于宽泛索引（2026-12-27）

- 断言：返回点仍能确认的固定字符串键类子表，在模块外优先于宽泛索引。读取、定义、声明、补全和实参检查使用同一个子表。中间表声明了宽泛索引时也可恢复它的子表。
- 反例：具名字段和精确键声明仍优先。原表内部读取、普通实例、无类绑定、动态或条件覆盖、别名替换与其他文件改写同键均不得沿用该优先级。
- 证据：`test/feature/module-class.lua`。另有整个 Celeste 包的模块导入、错误实参与方法候选对照。
- 代码：`script/vm/class-export.lua`、`script/vm/class-initializer.lua`、`script/vm/class-field.lua`、`script/vm/field.lua`、`script/vm/semantic.lua`。
- 状态：成立。

## 局部记录的字段推断与实参检查（2026-12-27）

- 断言：局部表传给具名记录时，普通泛型调用、类表调用、重载选择和赋值检查都读取该时刻的可达字段。工厂返回前的写入有效，各次调用后的修改独立。
- 反例：字段写入 `nil` 后不能继续按原值推断，单分支赋值保留缺失路径。外层同名字段不参与内层记录。无法证明安全的动态键和捕获写入不能提供过时的证据。
- 证据：`test/vm/record-input.lua` 覆盖别名、嵌套与循环、跨文件工厂和重载。`test/feature/record-input.lua` 核对实参和赋值的诊断范围。
- 代码：`script/vm/signature-index.lua`、`script/vm/signature-overload.lua`、`script/vm/constructor-check.lua`、`script/vm/flow-append.lua`、`script/vm/field.lua`。

## 泛型类表按调用推断类型实参（2026-12-27）

- 断言：类表实参的证据优先于声明默认值，各次调用和各个重载独立推断。继承时参数改名和复合实参均保留声明位置。缺少证据时按声明顺序求默认值，仍未绑定的类参数为 `any`。
- 反例：必填槽显式传入 `nil` 可以提供证据，缺参不能。重载自身声明的同名泛型不替换实例上的类参数。显式实例保留已有类型实参，显式裸类型仍校验必填实参数量。
- 证据：`test/vm/generic-class-call.lua` 覆盖别名、默认值、继承、调用运算符、方法、显式实例和重新发布。`test/feature/generic-class-call.lua` 覆盖活动签名、缺少类型实参和跨文件约束诊断。
- 代码：`script/vm/generic-class-call.lua`、`script/vm/signature-overload.lua`、`script/vm/signature.lua`、`script/feature/diagnostic/signature-info.lua`。

## 类表自身的调用重载（2026-12-27）

- 断言：直接调用由类声明绑定的表可以使用本类和父类的调用签名。全局表写入常量、方法后仍能调用，变更一个局部变量不影响保存旧表的别名。
- 反例：重新绑定到没有类声明的表后，原有重载不再适用。显式函数类型按自身签名调用。其他文件或其他类的调用运算符不控制局部表能否使用重载。
- 证据：`test/vm/operator.lua` 核对局部、全局和子表以及继承、重绑、显式类型。`test/feature/diagnostic/signature-pack.lua` 核对错误参数和旧别名的活动签名。
- 代码：`script/vm/ast.lua`、`script/vm/environment-field.lua`、`script/vm/signature-overload.lua`。

## 全局表导出成员的定义和子表类声明（2026-12-27）

- 断言：全局表及其别名通过模块导出后，初始化键、确定的后续写入和跨文件子表成员保留定义位置。子表绑定的类在追加方法后保留同名字段及继承声明。
- 反例：方法写入前的读取仍为 `nil`。重绑父表或子表后不沿用原类的字段，撤回类声明后同名初始化项重新可见。多来源的定义不因选择优先导出而丢失。
- 证据：`test/feature/definition/global-table.lua` 核对具体文件和范围、字符串与数字及布尔下标、移动定义、撤回末次写入和切换导出。`test/vm/shared-field.lua` 核对方法前后的读取及两种重绑。`test/vm/global-preference.lua` 核对跨文件候选。
- 代码：`script/vm/environment-field.lua`、`script/vm/class-table.lua`、`script/vm/type.lua`、`script/vm/field.lua`。

## 表构造式中部分具名字段无法求值（2026-12-27）

- 断言：局部表或模块表有无法求值的具名项时，仍可查询独立字段、方法签名和子表上的可达写入。未知项本身为 `any`。显式字段注解、覆盖、删除和先写后重绑按实际读点处理。
- 反例：未确定的键和无法展开的末项不据此确定整个表。普通调用仍区分未求出的实参和已知表。临时查询不把不完整的模块当作完整导出复用。
- 证据：`test/vm/module-table.lua` 核对普通表、宽泛表及其类型别名、类表、条件重绑和嵌套写入。发布提供初始化函数的文件再撤回，字段依次为 `any`、`81`、`any`。`test/feature/definition/open-table.lua` 核对补全、定义、悬浮、明确缺失和类型错误。另由 `test/vm/evaluation.lua` 和 `test/vm/type-value.lua` 约束泛型实参与原表查询。
- 代码：`script/vm/table.lua`、`script/vm/semantic.lua`、`script/vm/field.lua`、`script/feature/diagnostic/providers/undefined-field.lua`。

## 直接返回子表时的对象身份和写入（2026-12-27）

- 断言：直接返回本次调用新建的子表、保存的别名或包含子表的多返回值时，保留各返回点可达的写入。同次调用的相同对象共享写入，下次调用新建的对象独立。
- 反例：外部原有对象通过子表返回仍共享。局部闭包经父表写入时使用调用当时的子表，经提前保存的别名写入时仍修改原对象。后一个返回槽触发的写入不改变前面已读出的标量。
- 证据：`test/vm/returned-table.lua`、`test/vm/worker.lua`、`test/feature/definition/returned-table.lua`。涵盖重绑、联合、动态键、重复的同名路径、多个返回槽和四次增量快照。跨文件校验补全、跳转、悬浮、实参类型与删除。
- 代码：`script/vm/returned-table.lua`、`script/vm/flow.lua`、`script/vm/field.lua`、`script/vm/field-write-index.lua`、`script/vm/signature.lua`。
- 状态：成立。

## 嵌套子表与转发工厂的返回来源（2026-12-27）

- 断言：同一工厂创建并放入返回值的子表保留已知字段和方法，多个字段或返回槽指向同一子表时共享写入。转发在当前函数内新建的工厂结果时，调用之间互不影响。局部变量分别接收不同返回槽时，不把同一调用表达式作为同一对象的证据。
- 反例：转发外部已有的对象继续共享。动态键不产生确定成员。闭包只定义而未执行时不能提供后续写入。分支可绕过时保留初值，删除后不能从内层返回值恢复旧方法。
- 证据：`test/vm/returned-table.lua`、`test/vm/worker.lua`、`test/feature/definition/returned-table.lua` 覆盖静态键、相互引用、两层工厂、多返回值、局部闭包、跨文件定义和四次连续编辑。14 层双出口转发保留最内层字段、各层末次覆盖和唯一来源。
- 代码：`script/vm/returned-table.lua`、`script/vm/flow.lua`、`script/vm/field.lua`、`script/vm/signature.lua`。

## 返回从数组选出的推断记录（2026-12-30）

- 断言：数组元素保留表构造来源时，作为返回值实例化的记录仍能解析原字段，重复返回同一元素共享副本，不同调用保留独立副本。
- 反例：用户的 `type` 和 `fields` 不会被类型对象的同名实现字段替代。补全不会出现类型对象的内部键。
- 证据：`test/vm/returned-table.lua`、`test/feature/definition/returned-table.lua`。DM44 客户端 `StarboneUnsealPopupUI.lua` 第 373、388 行的两个字段均可跳转到第 351 行。
- 代码：`script/vm/returned-table.lua`。
- 状态：定向测试通过。

## 工厂返回表的成员与每次调用的独立写入（2026-12-27）

- 断言：函数返回新建普通表时，按可达返回点恢复追加、覆盖和删除的成员。同一调用的两个返回槽可指向同一张表，不同调用的写入独立。固定键在所有分支重写时，旧值退出联合。
- 反例：外层创建的共享表保留同一身份。可绕过的写入保留原值。动态键先写后被固定键完全覆盖时，仅对该键排除旧值。其他表和其他键不受影响。
- 证据：`test/vm/returned-table.lua`、`test/vm/flow.lua`、`test/vm/worker.lua`、`test/feature/definition/returned-table.lua`。新建表的方法删除后消失，第二个对象的方法签名与定义保留。函数外连续编辑四个版本后，分支写入仍指向当前图。
- 代码：`script/vm/returned-table.lua`、`script/vm/signature.lua`、`script/vm/field.lua`、`script/vm/flow-field-coverage.lua`。

## 宽泛表声明的已知成员与返回值（2026-12-27）

- 断言：稳定局部表声明为 `table` 或其别名时，直接读取、经别名写入、模块导出和推断的函数返回均能保留已知字段和方法。未知字段仍然不确定。不同导出表合流时调换顺序仍能取得两种返回类型。
- 反例：重绑、闭包重绑、转换、非构造式初始化、显式记录、字典和 `any` 不能按该路径恢复字段。两个相同宽泛声明的表不共享写入。
- 证据：`test/vm/return-fields.lua`、`test/feature/definition/open-table.lua` 覆盖字段类型、调用诊断、补全、定义及依赖更新。修改源文件中的方法返回注解后，使用处从字符串切换到布尔值。
- 代码：`script/vm/table.lua`、`script/vm/field.lua`、`script/vm/signature.lua`、`script/vm/union.lua`。

## 从外层声明推断表内回调形参（2026-12-27）

- 断言：赋值、传参和返回表构造式时，明确的类型沿静态字段和数组位置为回调形参提供输入。其他实参可以确定泛型和选择重载。
- 反例：显式形参注解（含 `any`）和字段注解优先。动态键、没有签名的表、互相冲突的候选、重复使用或重绑的函数不能靠此路径取得形参类型。
- 证据：`test/vm/constructor-callback.lua`、`test/vm/function-context.lua`、`test/feature/hover/constructor-callback.lua`。修改声明后检查参数悬浮、成员补全和函数体诊断，撤回声明后旧类型消失。
- 代码：`script/vm/constructor-callback.lua`、`script/vm/signature-context.lua`、`script/vm/ast.lua`。

## 包装调用和变参中的候选说明与回调输入（2026-12-27）

- 断言：泛型数组显式展开后，其中的每个回调使用由其他实参确定的形参类型。
- 证据：`test/vm/callback-overload.lua` 检查函数别名、数组别名、内联函数和嵌套转发中的声明与读取。
- 反例：形参重复接收整个数组时，单独传入的函数不取得数组元素的输入。
- 代码：`script/vm/signature-context.lua`、`script/vm/signature.lua`。

## 变参位置的回调输入（2026-12-27）

- 断言：变参中的回调可以按每个实参位置查询参数输入。内联签名、别名、泛型和方法的接收者移位沿用同一规则。
- 证据：`test/vm/callback-overload.lua` 逐项检查回调形参声明与读取。固定输入可为重复的泛型回调确定字符串，类方法实现的第三个参数仍使用声明的变参类型。
- 反例：同一个回调传入两次、显式标为 `any` 或多个重载分别接收字符串和整数时，该形参保持 `any`。
- 代码：`script/vm/signature-context.lua`、`script/vm/signature.lua`。

## 转发实参中的回调和补全（2026-12-26）

- 断言：将函数及其实参一并转发时，内层回调可从选中的重载、普通泛型输入和末尾的多返回值获得类型。补全按内层的当前实参位置取所有匹配声明。
- 证据：`test/vm/signature-forward.lua`、`test/vm/callback-overload.lua`、`test/feature/completion-forward.lua` 覆盖嵌套转发、显式前置参数、方法、跨文件重载和预选项。
- 反例：外层重载明确不转发、内层回调输入仍有歧义或同一局部回调有多个读点时，不借用另一条路径的输入。
- 实测：140 个回调样本、23 个边界样本和 81 个补全位置符合预期。三个包通过 `pcall` 转发 481 个事件，472 个回调参数均与声明相符。
- 代码：`script/vm/signature-context.lua`、`script/vm/signature-forward.lua`、`script/vm/signature-overload.lua`。
- 状态：已验证。

## 直接注解中的模块查询位置（2026-12-26）

- 断言：直接使用自定义模块别名时以注解文件为模块查找起点。通过加载函数的返回签名使用时仍按调用文件选择。两个目录的同名模块各自返回 1 和 2，更新左侧后分别返回 3 和 2，定义位置随之移动。
- 反例：模块间形成无法求值的循环后不再返回旧定义。内置 `Lua.Module` 标注的局部变量和静态字段能读到字符串成员，也能分别检出拼错字段和赋给整数的错误。
- 实测：`1a3820391` 上直接注解的定义查询为零，四处错误均漏报。修改后直接注解有成员补全，字段跳转命中对应模块，四条诊断均定位到预期范围。
- 证据：`test/feature/definition/init.lua`、`test/feature/diagnostic-vm.lua`。
- 代码：`script/vm/annotation.lua`。
- 状态：成立。

## 全局别名的成员写入与隐式接收者的晚写字段（2026-12-26）

- 断言：同一文件中两个全局名通过顶层直接赋值指向同一张表时，经别名写入的方法可在异文件通过原名读取、跳转和补全。别名重绑保留原表已有写入，原名重绑后旧方法的值和定义同时失效。
- 反例：局部同名变量、私有环境、条件建立或可能已改绑的别名不追加成员。撤回写入后重新查询不保留旧成员。
- 断言：局部普通表冒号方法通过隐式接收者读取晚写字段时，首次可能执行前完成的唯一确定写入可给出值和定义。复制到同一张表上的方法仍按原方法的实际使用时机检查。
- 反例：提前取走方法、整表提前传给外部函数、经其他方法或复制后的方法提前调用、顶层早读、重绑后写入和拼错字段仍报告缺失。
- 实测：`f6201daf6` 上两例状态都是 `missing`。修复后全局别名方法的调用结果为 `integer`，晚写字段读到 42。luanti-full-api 和 TTSLua 分别减少 1 条和 3 条 `type-undefined-field`。
- 证据：`test/vm/shared-field.lua`、`test/vm/narrowing.lua`、`test/feature/diagnostic-vm.lua`。
- 代码：`script/vm/global-alias.lua`、`script/vm/ast.lua`、`script/vm/environment-field.lua`、`script/vm/flow-call-writes.lua`。
- 状态：成立。

## 局部子表的类绑定和跨文件成员（2026-12-26）

- 断言：局部模块子表直接绑定类后，点号和冒号方法都能从异文件的实例上调用。查定义得到声明文件，补全能合并两份类声明，撤回其中一份后只移除该份的方法。
- 反例：遮蔽同名根变量、替换子表或父表、有条件地替换子表、通过动态键覆盖时，新增方法不挂到旧类。闭包定义后替换子表也不沿用旧绑定。改写无关字段不影响查找。
- 实测：`a9fdec158` 查询跨文件的 `count` 返回 `missing`。修复后调用结果分别为 `integer` 和 `string`。luvit 的 `discordia/extensions.lua` 减少 22 条 `type-inject-field`。普通实例的额外字段和精确类的未声明字段仍报告。
- 证据：`test/vm/global-class.lua`、`test/feature/diagnostic-vm.lua`。
- 代码：`script/vm/class-initializer.lua`、`script/vm/ast.lua`。

## 大量带类型的全局占位字段（2026-12-26）

- 断言：带类型的空值字段和同文件的同名导出可以使用固定路径索引。经局部环境别名替换根表后，旧索引失效并读到新值。无法走索引时，固定键的字段注入检查与赋值检查均不缓存完整接收者。
- 实测：`bb1854d44` 在原配置下扫描 umbrella-unstable 或单独扫描其 3,832 个带类型字段的 ModelKey.lua 都触发 2 GiB Lua 堆保护。换回 `74858958e` 的字段模块，单文件诊断 43.420 秒，其中注入检查 42.924 秒。当前版本只改按键求值时为 7.540 秒，加入固定路径查询后两次为 0.249 和 0.254 秒，GC 后均为 11.03 MiB，三条诊断一致。
- 同一限制下整包 2,837 个文件完成诊断，墙钟 33.296 秒，GC 后 177.02 MiB。相对旧模块的 376 条诊断，仅减少 8 条将显式声明的 `UIFont` 常量当成空值的参数类型误报。GC 后统计不代表峰值。
- 证据：`test/vm/cache.lua`、`test/vm/global-class.lua`。代码：`script/vm/namespace-field.lua`、`script/vm/field.lua`、`script/vm/environment-field.lua`。

## 普通项目的共享路径与局部表查询（2026-12-26）

- 断言：普通脚本与声明文件可以共用全局固定路径，补写方法时无须先展开同文件中唯一且不带类型约束的空表。局部表的长写入序列按读点截断后，仍按原顺序处理别名、动态键和调用效果。同名方法的接收者只在已缓存普通表值的前缀内按身份区分。
- 反例：父表重绑、函数下再挂子路径、字段类型转换和类字段约束保留普通求值。跨文件路径的撤回、重新发布及清空局部表缓存不会沿用旧的表身份。密集动态下标和反复向未知函数传入同一字段仍需逐次检查。
- 实测：以 `5341047c2` 为基线，2 GiB 上限下串行扫描 8 种普通项目，各 300 和 1,000 项，16 组诊断明细一致。以下为千项夹具工作区诊断墙钟秒数及 GC 后 Lua 堆 MiB，单次计时不含采样。

| 夹具 | 原耗时 | 现耗时 | 原堆大小 | 现堆大小 |
| --- | ---: | ---: | ---: | ---: |
| 五个文件在同一全局表的隐式父路径下各挂 200 张空表和同名方法 | 35.455 | 0.145 | 1060.23 | 9.71 |
| 五个文件直接向全局表挂空表和同名方法 | 12.142 | 0.163 | 360.62 | 9.64 |
| 局部表逐项写入并读取不同字段 | 1.701 | 0.157 | 5.81 | 5.90 |
| 局部子表分别定义并调用同名方法 | 2.588 | 0.315 | 8.39 | 8.57 |
| 每个闭包读取同一外层字段 | 0.592 | 0.157 | 6.88 | 7.05 |
| 每次写入新键后均传入同一字段 | 2.317 | 1.464 | 10.38 | 10.47 |
| 每四项插入一次动态键写入 | 1.191 | 1.082 | 5.73 | 5.80 |
| 仅定义局部表方法 | 0.106 | 0.105 | 6.74 | 6.83 |

- 对照：在同一份含项目配置、bee.lua 声明、`script`、`main.lua` 和 `test.lua` 的临时副本上分别运行基线和当前 VM。375 个文件均无语法错误，40 条诊断一致，耗时 25.287 和 25.335 秒。191 份 C# 声明复测 14.405 秒，GC 后 195.00 MiB，与上轮 36,572 条诊断一致。
- 证据：`test/vm/cache.lua`、`test/vm/flow.lua`、`test/vm/narrowing.lua`、`test/feature/diagnostic-vm.lua`。
- 代码：`script/vm/namespace-field.lua`、`script/vm/field-write-index.lua`、`script/vm/field.lua`、`script/vm/flow.lua`。

## 生成声明中的共享字段路径（2026-12-26）

- 断言：多个 `@meta` 文件仅以空表和函数补充全局固定路径时，隐式父表的成员存在性可以按声明来源和当前文件的首次可见位置判定。查询不会把兄弟路径的表值或函数签名写入该读点的值缓存。清除求值缓存、替换和撤回声明会清除路径索引。
- 反例：显式父表覆盖、不同来源对同一字段赋表、非空根表、根类声明字段及另一文件扩展根类时，仍需普通查询。仅用索引报告一级字段缺失曾令 11 文件分组多出 1 条诊断，恢复根表可检查性判断后消失。标准库版本检查仅在不可用清单中存在同名成员时追溯定义，仍须核实接收者来源。
- 实测：191 份本地 C# 声明，2 GiB 限制下原整组超过 240 秒。优化后工作区诊断 14.267 秒，GC 后 195.00 MiB。最大文件的未定义字段检查累计从 209.380 秒降至 0.550 秒，包含让出。11 份文件的分组从 22.907 秒降至 0.325 秒，GC 后从 595.84 MiB 降至 14.10 MiB，1,976 条诊断逐条一致。
- 证据：`test/vm/cache.lua`、`test/feature/diagnostic-vm.lua`、`test/feature/diagnostic/version.lua`。
- 代码：`script/vm/namespace-field.lua`、`script/vm/field.lua`、`script/vm/vm.lua`、`script/feature/diagnostic/builtin-version.lua`、`script/feature/diagnostic/providers/undefined-field.lua`、`script/feature/diagnostic/providers/assign-type-mismatch.lua`。

## 连续短路初始化中的字段写入（2026-12-26）

- 断言：能证明所有来路共享同一写入顺序时，读点直接使用对应长度的前缀，多个出口共同拥有的写入取最短前缀。无法证明时仍由通用流分析求交。检查共享全局表固定键的赋值时，局部结果不写入完整接收者缓存。同一文件的单来源计划只收集相关键，部分计划不作为完整计划复用。
- 证据：`test/vm/flow.lua` 的两出口、分支来源不同、回边和动态键用例，`test/vm/cache.lua` 的单键写入后再读其他字段和完整接收者，`test/lsp/incremental.lua` 的短路共享序列复用。
- 实测：FicsIt Networks 的 `FINLuaDocumentation.lua` 为 1,331,106 字节、80,297 个节点。原工作区诊断超过 2 GiB Lua 堆限制。改动后同一限制下完整诊断结束，GC 后为 22.76 MiB。前 2,000 行单独诊断的中间对照从 121.092 秒降至 0.896 秒，两次均为 724 条。截取样本缺少后文声明，诊断数量不能和完整文件比较。
- 代码：`script/vm/flow-write-prefix.lua`、`script/vm/flow-read.lua`、`script/vm/field.lua`、`script/vm/environment-field.lua`。

## 多文件交替访问共享表（2026-12-24）

- 断言：多个文件交替读取同一全局表，可以按读点复用写入计划。同名字段写入未重绑的局部新表时，仍不共享求值结果。
- 证据：`test/vm/cache.lua` 交替查询三个来源、同文件写入前后反向读取、重置和撤回来源。876 个项目文件的快照在只改变计划缓存时，诊断墙钟从 212.516 秒降至 56.005 秒，GC 后 Lua 堆从 175.04 MiB 变为 175.23 MiB，1,379 条明细完全相同。
- 反例：把接收者重绑到 `_ENV` 后不按读点缓存计划。
- 代码：`script/vm/environment-field.lua`、`script/vm/vm.lua`。

## 自定义别名挂起与同步回调边界（2026-12-23）

- 断言：别名等待文件时，当前线程仍拥有求值上下文。恢复后返回更新的资源值，最外层查询退出后不再持有该上下文。启用元编程后，保留绑定名称的展示仍然保留透明别名。
- 证据：`test/feature/meta-resources.lua` 的 `IceBolt` 读取主动等待，`test/vm/type-value.lua` 对照同一个 `Identity<UserId>` 的两种展示。见[求值规格](../../../../../openspec/specs/eval-context/spec.md#requirement-可挂起的语义求值)。
- 反例：以修改前的模块运行 `test/feature/symbol-link.lua` 与 `test/vm/field-key.lua`，两处测试替身均在不可让出的 C 回调中执行。排序用的 `viewBoundValue` 本身不展开别名，测试验证的是计算位置。新实现均通过。

## 同文件元数据函数重载（2026-12-23）

- 断言：显式 `@meta` 文件中的同名全局函数、表字段和类方法可以提供多个可选择的签名，调用点的字面量决定回调参数和返回值。泛型类的同组方法只产生一组签名。
- 证据：`test/vm/meta-overload.lua`、`test/feature/meta-overload.lua` 和 [ZL1 云端复测](../../../../docs/diagnostic-history.md#zl1-云端事件注册重载2026-12-23)。
- 反例：撤回文件标记后只读最后一次写入。显式引用原函数签名的包装器保持原有异步契约，见 `test/feature/diagnostic-vm.lua` 中的 `coroutine.create`。
- 代码：`script/vm/meta-overload.lua`、`script/vm/semantic.lua`、`script/vm/class-field.lua`。
- 状态：限于同文件顶层的静态目标。

## DM44 客户端合并前后复测（2026-12-21）

- 断言：在本次客户端原工程上，合入优化后首次全局诊断更快，空闲私有工作集更小，峰值私有工作集和累计 CPU 上升。
- 证据：[12 轮串行对照](../../../../docs/v4-dm44-merge-20261221.md)。持续补全时每版 4 轮，首诊中位数从 19.32 秒降至 12.06 秒，空闲私有工作集从 301.6 降至 114.6 MiB，峰值从 546.1 增至 605.0 MiB。诊断期间不发补全时每版 2 轮，首诊从 15.63 秒降至 11.36 秒。
- 反例：新版忙时 487 次补全中有一次耗时 113.98 毫秒。唤醒后首次补全中位数从 5.94 增至 20.20 毫秒。
- 状态：仅比较 `acb66ec5e` 与 `4e47e7d82` 的整套宿主和脚本，未拆分每项优化的收益。

## 共享快照与本地流分析合并复核（2026-12-21）

- 断言：按节点种类遍历时，签名写入需同时包含普通调用和可选调用，回调索引还需包含字段访问。闭包继承字段事实时不能直接复用旧函数流。
- 证据：合并 `acb66ec5e` 和 `c475f306a` 后，Windows x64 全量测试通过。`test/vm/signature-writes.lua` 同时覆盖 `@reads` 声明撤回和跨 VM 的同代次写入确认。`test/vm/graph-transfer.lua` 和 `test/feature/diagnostic/parallel.lua` 通过。在本仓库 Insiders 会话从 `script/master.lua` 第 6 行查询全局 `ls` 得到 355 个文件中的 6,055 处引用。
- 代码：`script/vm/flow.lua`、`script/vm/signature-context.lua`、`script/vm/signature-writes.lua`、`script/feature/references.lua`。
- 状态：本机集成验证通过。未重复测量万文件样本。

## 空闲回收与临时快照视图（2026-12-20）

- 断言：闭合求值后可以移除超出预算的独立文件图，快照、声明节点和语义诊断版本仍然有效。只读扫描没有遮蔽的全局裸名时可以逐文件临时展开归档，保持原快照归档状态。
- 反例：同名局部声明、自定义 `_ENV` 和全局写入需要保留绑定校验。恢复全部可重建图也会拖慢查询。自举早期全丢图的两轮回放中，空闲后首次补全为 224 和 234 毫秒，保留受限工作集的回放约 17 至 18 毫秒。
- 反例：空白编辑可以移动位置而保留语义代次，文件输入还可能先于新快照到达。分段查询在多个文件间让出时需要核对两种版本，撤销改动后仍须重新查询。
- 证据：[内存实验](../../../../docs/v4-memory-20261220.md)、`test/lsp/navigation.lua`、`test/lsp/idle-gc.lua`、`test/vm/graph-transfer.lua`、`test/project/parallel.lua`。
- 代码：`script/vm/graph-cache.lua`、`script/vm/ast.lua`、`script/parser/shared-snapshot.lua`、`script/language-server/reference-locations.lua`。
- 状态：实验值用于比较冷数据的保留策略。样本、机器和同时运行的任务均影响延迟。

## 空闲压缩与跨线程模块预览（2026-12-20）

- 断言：早期混合万文件样本中，固定分配器与并行诊断实现，仅把空闲正文及快照列压缩从关切到开，进程私有工作集中位数 752 → 615 MiB，工作区诊断交付后至空闲窗口的 CPU 时间约 0.41 → 1.03 秒。外部缓冲释放后主线程 Lua 堆反而从约 269 增至 304 到 306 MiB。
- 反例：仅压缩列的一轮空闲约 768 MiB。单文件拉取可能同步核对其他文件的模块引用，首次空闲通过预算也不能代表编辑后仍然通过。早期对照中，基线在编辑、撤销并完成空闲回收后，混合万文件的私有工作集仍约 1,911 MiB。
- 证据：[内存与 CPU 对照](../../../../docs/v4-memory-20261220.md)、`test/vm/graph-transfer.lua`、`test/feature/diagnostic/parallel.lua`、`test/vm/signature-writes.lua`。
- 代码：`script/language-server/idle.lua`、`script/parser/shared-snapshot.lua`、`script/feature/diagnostic/worker.lua`、`script/feature/diagnostic/parallel.lua`、`script/vm/vm.lua`。
- 状态：Windows x64 实测，比较同一批次的完整报告、唤醒和编辑时的交互结果。不能由进程累计 CPU 秒推断一次补全的等待时间。

## 主线程堆和进程私有工作集（2026-12-19）

- 断言：万份方法密集文件空闲回收后，原版主线程 Lua 堆约 603 MiB，进程私有工作集三轮中位数 1,423 MiB。调整小对象池、主线程增量回收和注解列编码阈值后分别约 549 MiB 和 970 MiB。三轮均返回 10,013 份报告和 100 个预设标记。
- 反例：改用每个 Lua 状态独立的系统堆，空闲约 1,208 MiB，首诊峰值升至 2,326 MiB。只看 Lua 堆或只看空闲工作集都不能判断峰值是否达标。
- 证据：[首诊与空闲内存实验](../../../../docs/v4-memory-20261219.md)记录独立归属统计、实际工作集、首诊 CPU 和交互回放。压缩列经真实线程传输后由 `test/vm/worker.lua` 逐项对照。
- 代码：`make/lua55-pool.patch`、`make/native.cpp`、`script/parser/worker.lua`、`script/language-server/idle.lua`。
- 状态：限 Windows x64 优化宿主及固定输入。唤醒后有短时越过 1,000 MiB 的样本，不能外推为硬上限。

## 原生只读表与按定义归属求值（2026-12-17）

- 断言：三个独立 Lua 状态可直接读取同一原生嵌套表。DM44 首诊辅助 VM 还原文件后 Lua 堆从 41.27 降至 18.25 MiB。两侧切换到同一冻结表的整进程峰值从 383.08 升至 415.90 MiB。
- 反例：按定义归属逐次计算全局写入时，共发出 120,251 次请求，120,171 次未完成。双向循环可通过活动链返回未完成，发布修复后两端均得到 42。类字段状态在本代缓存后只需 479 次远程请求，4,644 个远程或复用结果与本地逐一相符。
- 证据：[原生只读表和分布式求值](../../../../docs/v4-native-sharing.md)记录宿主约束、反向调用、字段合批和本地对照。26 轮完整诊断一致。
- 代码：实验以 `script/feature/diagnostic/parallel.lua`、`script/vm/environment-field.lua`、`script/vm/field.lua` 及 `script/vm/class-field.lua` 为对照。
- 状态：仅限 Windows x64 独立宿主、单工作区和固定输入。未验证多代回收、任意语义对象迁移或完全分片。

## 跨 VM 求值缓存与来源顺序（2026-12-17）

- 断言：DM44 固定首诊的两个 VM 合计 91,647 个不同的已完成求值键，重叠 7,969 个。限定另一边完成且尚未到释放边界，两轮各有 749 次可能复用，按线程周期去重后约 26 毫秒 CPU。重叠节点键同时存活峰值 439。
- 反例：一轮主 VM 有 11 个节点既出现过未完成的求值，也产生过有效缓存项。相同的声明索引内容在不同遍历顺序下可能先遇到不同的未完成来源。固定多来源检查次序后，升序与降序的本地索引首诊分别为 17.595 秒和 12.776 秒，完整诊断一致。
- 证据：[跨 VM 求值实验](../../../../docs/v4-eval-sharing.md)记录生命周期、计时、只读索引核对和顺序对照。
- 代码：`script/vm/semantic.lua`、`script/vm/environment-field.lua`、`script/vm/ast.lua`、`script/vm/vm.lua`。
- 状态：仅限固定输入实验，不保证更换求值顺序后的编辑依赖与循环行为。未接入正式服务。

## 正式 LSP 的并行首诊（2026-12-17）

- 断言：DM44 固定输入上，基线首诊 27.782 秒，双 VM 两轮 16.508、16.180 秒。工作集峰值从 306.00 MiB 升到 359.76、356.33 MiB，空闲工作集从源码的 25.86 倍降到 23.05、23.03 倍。
- 反例：只传内置文件快照会遗漏按内置根保存的版本索引，导致一条字段诊断消息不同。同步索引后 6,954 条完整报告项与单 VM 参考逐项一致。前台有 1/200 次补全超过 100 毫秒。
- 证据：[正式验收](../../../../docs/v4-parallel-diagnostics.md)覆盖冷启动、重复拉取、交互内容、取消及编辑。进程内测试见 `test/feature/diagnostic/parallel.lua` 和 `test/vm/graph-transfer.lua`。
- 代码：`script/feature/diagnostic/parallel.lua`、`script/feature/diagnostic/worker.lua`、`script/parser/shared-snapshot.lua`、`make/snapshot-column.cpp`。
- 状态：Windows x64 默认加速构建已验证。普通构建完成定向验证。

## 同一工作区的调度与撤销（2026-12-17）

- 断言：在固定 DM44 只读回放中，两份 VM 按文件分工且其中一份兼顾补全，bee.thread 两轮全量诊断墙钟均值从 21.16 秒降至 11.31 秒，CPU 增加 5.3%，峰值工作集增加约 119 MiB。另两轮等待辅助线程退出后，工作集分别回落 87.93 和 90.41 MiB。
- 反例：仅在文件结束后收消息时，36 次撤销均未提前停止。复用安全点后 36 次全部提前停止，最慢 4.48 毫秒。2 毫秒的检查间隔不保证 2 毫秒的响应。
- 证据：[同一工作区的调度、排队和取消](../../../../docs/v4-scheduling.md)。47 个独立进程，11 次全量诊断指纹与独立参考一致。全量期间 1,320 次补全最慢 75.26 毫秒。
- 代码：基于 `9632a02b4` 的隔离实验，参照 `script/tools/await.lua`、`script/tools/task.lua` 和 `script/feature/diagnostic/init.lua`。对照含 bee.thread、ltask、固定种子、分配入口和工作线程绑定。
- 状态：未接入正式服务。只验证协程关闭与后续完整重试，未覆盖并发编辑、报告撤回和重载。

## 单个请求内的并行求值（2026-12-17）

- 断言：DM44 固定输入上，同一补全的两个来源分片在不同工作线程执行，首次请求从顺序分片的 246.58 毫秒降至 132.73 毫秒。单 VM 先按全局名筛选来源降至 9.76 毫秒，正常发布完整项目后同一位置由 71.89 降至 7.83 毫秒。
- 反例：索引筛选后额外并行用时 11.58 毫秒。按规则分担单文件诊断，双 VM 重复遍历十份文件的墙钟减少 17.2%，进程 CPU 增加 21.0%，峰值工作集增加约 135 MiB。
- 证据：[单个请求内的并行求值](../../../../docs/v4-request-parallel.md)。5,256 次计时补全及 480 次计时诊断结果和顺序相符。独立参考的 120 个共享类与 19,136 个字段名交叉查询命中 7,602 个写入节点，包含 107 个跨文件写入，所有命中来源均在候选集合内。
- 代码：基于 `cc0f96c34` 的独立回放，参照 `script/vm/ast.lua`、`script/vm/class-field.lua`、`script/vm/field.lua` 和 `script/feature/diagnostic/init.lua`。正式服务未改动。
- 状态：限单代固定输入。只验证收齐后丢弃已取消或过期结果，未验证编辑、强制中断和增量维护来源索引。

## C 层共享快照和写入列表（2026-12-17）

- 断言：DM44 固定输入下，双 VM 共享只读快照列、按需展开字段写入列表时，纯诊断进程峰值工作集中位数从 449.40 降至 387.93 MiB。前后台共用映射会增加后台退出后的工作集。后台独占映射并在引用清零后关闭的两轮，退出后分别为 124.05 和 104.36 MiB，普通读取对照为 116.80 MiB。
- 证据：[共享存储实验](../../../../docs/v4-shared-storage.md)。40 次完整诊断指纹相同，1,195 次同位置补全的名称和顺序与独立参考一致。混合负载期间 700 次往返最大 44.06 毫秒。
- 代码：基于 `59a6a7aa1` 的独立 Windows x64 宿主扩展，验证 1,227,887 个节点及图引用关系。正式 VM 和构建依赖未改动。
- 状态：尚未验证真实编辑、并发版本或所有代理访问方式。单请求内并行见[后续实验](../../../../docs/v4-request-parallel.md)。

## 文件粒度的语义缓存（2026-12-17）

- 断言：在固定的 DM44 客户端输入中，每次按需拉取整个文件块并在读取过程中淘汰超额强引用，可减少同一工作区双 VM 的峰值工作集。仅在报告结束时淘汰曾使峰值升至 697.25 MiB。
- 证据：[按文件取数及延迟](../../../../docs/v4-ltask-diagnostics.md#以文件为单位拉取和淘汰)。22 次完整诊断与独立参考报告一致。双 VM 直接读取的三轮峰值中位数从 540.90 降至 439.01 MiB。三种来源的 183 次补全候选名称和顺序与独立参考一致，各自连续 50 次热请求均未再读取文件块。
- 代码：以 `7000fc66c` 的 VM 和诊断为基线，独立实验按文件打包不可变快照与绑定图，按需恢复图，跨文件求值留在请求方。
- 状态：仅为固定输入实验，未改正式服务。每个 VM 的 16 MiB 仅指可淘汰文件的序列化大小预算。准备进程、真实编辑与跨代一致性不在本次回放内。

## 同一工作区的 ltask 分片求值（2026-12-17）

- 断言：同一份 DM44 固定输入可以由独立 VM 按文件分片求值。在独立实验中，双服务合计加载 2,023 份快照，四服务为 2,980 份，超过输入的 1,159 份。按 128 份报告回收普通文件的快照和图未降低进程峰值。
- 证据：[ltask 语义分片与补全调度](../../../../docs/v4-ltask-diagnostics.md)。41 次完整诊断与独立参考的 6,954 条诊断指纹相同，12 次单独执行字段规则产生相同的 482 条结果。1,633 次同位置热补全的候选名称和顺序保持各自预热结果。独立前台和两个后台分片的两轮往返 P95 为 16.26、14.87 毫秒。
- 代码：基线 `5c6570360` 的 `script/feature/diagnostic/` 与 `script/vm/`。实验使用独立 ltask 宿主扩展，正式依赖和源码未改动。
- 状态：仅覆盖固定输入和预先准备的全局摘要。未验证跨代发布、并发编辑及正式 LSP 端到端收益。未绑定及限制核心的测试中均出现负载波动。

## 并行建图正式接入（2026-12-17）

- 断言：加载后并行准备文件内绑定与流图，前台先建立的图不会被覆盖。位置变化、写入声明变化、取消与重载后旧结果不再发布。两个工作区可在同一线程池处理同一路径。
- 证据：`test/project/parallel.lua`、`test/vm/graph-transfer.lua`、`test/feature/diagnostic/push.lua` 和 [DM44 正式回放](../../../../docs/v4-dm44-cold-graphs.md#同一工作区并行建图验收)。同为四个解析线程，交错运行首诊平均墙钟 31.80 → 29.49 秒，进程 CPU 34.39 → 38.22 秒。原默认到安装后默认空闲工作集 241.52 → 267.44 MiB。诊断指纹、96 次响应与 1,159 份复用报告一致。
- 代码：`script/scope/graph-batch.lua`、`script/parser/graph-worker.lua`、`script/vm/graph-transfer.lua`、`make/graph-column.cpp`。压缩列按批次领取一次。覆盖集合按写入对象序列化，前缀重新绑定共享写入历史。工作区就绪已触发刷新时，加载完成事件复用同一配置版本的任务。
- 状态：Windows x64 已验收。单线程和旧宿主按需建图。主动取消拉取后前台编辑可读到新值。本轮未改变后续诊断失效范围。

## 单工作区并行建图的 CPU 复测（2026-12-17）

- 断言：在同一份 DM44 客户端固定副本上，四个解析线程并行建图缩短了等待，降低了主线程的 CPU 占用。独立建图阶段的进程总 CPU 增加，整程 CPU 变化还包含后续求值与回收。
- 证据：独立实验包 `tmp/flow-cpu-20261217.zip` 的 `CPU.md` 和 `report.py`。仅实验进程选用 8 个性能核。八轮交错拆测从发布完快照到 1,146 份图全部可读，含并行组展开 3,186 列。按需组与移交组各四轮中位数，墙钟 4.46 → 2.16 秒，主线程 CPU 4.41 → 0.34 秒，进程 CPU 4.41 → 5.46 秒。含解析和发布的墙钟 6.13 → 3.71 秒。
- 代码：沿用 `0a3c09477` 的 `script/vm/ast.lua`、`script/vm/flow.lua` 和 `script/vm/graph-cache.lua`。完整诊断另做两组，每种模式每组两轮。带函数计时的 A 组墙钟 66.98 → 51.82 秒，回收后工作集 270.12 → 257.91 MiB。去掉计时包装并反序的 B 组墙钟 38.08 → 31.61 秒，主线程 CPU 36.06 → 28.69 秒，进程 CPU 40.18 → 36.60 秒，峰值 252.16 → 309.20 MiB，回收后工作集 236.48 → 261.14 MiB。B 组后两轮进程 CPU 仅差 0.28 秒，墙钟相差 4.03 秒。
- 状态：八次完整诊断的 6,954 条结果排序后摘要一致。移交组清图回收后待领取编号和原生字节均为零。两组内存差值方向不同，整程耗时波动大，无法据此保证节省进程总 CPU。未验证编辑、取消和交互延迟，未接入正式服务。

## 同一 Scope 的流图和跨线程压缩列（2026-12-17）

- 断言：在 `0a3c09477` 的 DM44 客户端固定副本，四个项目解析线程可以使用同一版写入候选和全局别名，在文件内完成绑定、流分析和绑定诊断。一个 VM 负责类型求值、元编程和最终诊断。将压缩列从通用消息中移出可以减少消息体积，但本次没有减少相对按需建图的进程内存。
- 证据：独立实验包 `tmp/flow-handoff-20261217.zip`，Windows x64，1,146 份项目文件、13 份内置文件。六次完整运行的 6,954 条诊断逐项一致。主线程按需建图两轮峰值为 264.94 和 260.49 MiB。等全部流图到齐再诊断，复制和移交两组峰值分别为 297.79 和 307.71 MiB，主线程诊断期间建图从 1,156 份降到 10 份。按诊断顺序提前 12 个文件并行的两组峰值为 388.61 和 382.55 MiB，各有 110 份图由主线程提前算完。
- 代码：原型复用 `script/vm/signature-writes.lua`、`script/vm/flow.lua` 及 `make/graph-column.cpp` 的列格式。3,186 列约 8.01 MiB，移交方式将通用图消息从 15.63 降到 7.62 MiB。独立原生存储仍占用进程内存。图释放并回收后，两组移交实验的待领取编号及持有的原生字节均为零。
- 状态：未接入正式服务。两次基线墙钟为 41.97 和 71.31 秒，不能由本轮推断稳定加速。未覆盖持续编辑、在途取消、版本交错或完整 LSP 请求。

## 绑定图按列恢复和分批清理（2026-12-17）

- 断言：按列恢复后，读取归属与字段读取作用域继续共用一张表，覆盖集合使用原写入对象作键。释放可重算的值保留已观察模块、表来源和诊断代次。已有报告复用不计入回收批次。
- 证据：`test/vm/graph-cache.lua`、`test/feature/diagnostic/push.lua`、`test/lsp/idle-gc.lua`。[DM44 正式验收](../../../../docs/v4-dm44-cold-graphs.md#正式接入验收)同目录工作集从 363.81 降至 241.11 MiB，6,954 条诊断指纹和 96 次交互响应一致。
- 代码：`make/graph-column.cpp`、`script/vm/graph-cache.lua`、`script/vm/vm.lua`、`script/feature/diagnostic/scope.lua`、`script/language-server/idle.lua`。
- 状态：已接入分批释放和按列恢复，旧宿主保留普通表。诊断失效范围不变。

## DM44 绑定图压缩、内存回收与增量诊断（2026-12-17）

- 断言：同一批绑定图压缩后，逐文件压缩并分批清理与仅在空闲时处理的主线程堆同为 149.39 MiB。前者的进程空闲工作集小 93.56 MiB，主线程小对象池已提交的页少 80.88 MiB。清空求值缓存和诊断报告失效可以分开观测。
- 证据：[DM44 绑定图与编辑回放](../../../../docs/v4-dm44-cold-graphs.md)对照逐列往返、工作区诊断、交互响应及页内占用。独立的基线编辑实验中，单文件重算与强制重算全部 1,159 份报告逐项一致。含字段写入的样本只改一个普通注释字符仍重算全部文件，报告内容没有变化。
- 代码：`script/vm/dependencies.lua` 的 `invalidateDiagnostics`、`script/vm/vm.lua` 的 `resetValues`、`script/feature/diagnostic/file.lua` 的 `isCurrent`、`script/feature/diagnostic/scope.lua` 的 `refreshWorkspace`、`make/lua55-pool.patch`。
- 状态：前期独立实验。正式接入结果见上一节。编辑样本没有验证任意修改下的安全复用。

## DM44 大型 meta 的首次读取与释放（2026-12-17）

- 断言：固定客户端样本中，预先发布声明可以延迟大型 meta 的语法读取。首次完整诊断会访问选中的全部 12 棵树。空闲释放后，若收集诊断文件时只为排序读取结构列长度，即使报告可复用也会读回所有结构。
- 证据：[DM44 客户端实验](../../../../docs/v4-dm44-meta-cache.md)对照了 12 份直接解析、命中与释放后恢复的快照和声明，另核对等长源码替换、解析版本、可见性设置、完整诊断、重复报告与符号查询。
- 代码：`script/feature/diagnostic/scope.lua` 的 `collectUris`、`script/feature/diagnostic/providers/deprecated.lua` 的 `declarations`、`script/feature/outline.lua` 的 `symbols`。
- 状态：独立实验。缓存原型未接入正式服务端。

## 快照整数列与大型声明文件（2026-12-17）

- 断言：链接和注解归属只需按节点号读取及枚举有效项。按列保存相对距离，空洞编码为零。不能表示的列保留原表。函数体没有语句且无需跨函数写入证明时，共用自然落空的返回流。显式空返回仍有返回点。
- 证据：`test/tools/lua-runtime.lua` 比较正负偏移、1/2/4 字节边界、空洞、越界、遍历、稀疏回退和调试钩子。`test/vm/worker.lua` 对照直接解析与线程传输，验证空白编辑复用、消费者修改与同名类型合并。`test/vm/flow.lua` 对照空函数、显式空返回和有返回值的函数。
- 代码：`script/parser/worker.lua`、`make/native.cpp`、`make/lua55-perf.patch`、`script/vm/vm.lua`、`script/vm/flow.lua`。普通构建由 C 函数读取偏移，x64 加速版识别专用闭包并直接读取整数键。仅有指令计数钩子时仍可直接读取，调用、返回、行钩子走常规路径。

### 大型声明文件

Windows x64 默认加速构建，对照 `b3d58d4a1` 与本轮结果。每个样本为一个生成的 `@meta` 文件和一个业务文件。依次声明 8,000 个不同的类，每类有整数 ID、字符串说明，第二个类起还有指向上一个类的可选字段。第二组再为每个类增加同名全局表及一个注解返回整数的空方法。业务函数读取最后一个类及其上一项的 ID。通过真实解析线程加载，执行全工作区诊断。每次进程单独启动，限制为 2 GiB，按旧新、新旧、旧新串行对照三组，表中为中位数。

| 样本 | 项目字节 / 声明文件节点 | 主线程净堆 MiB | 净堆 / 源码 | 加载与首次诊断合计 ms |
| --- | ---: | ---: | ---: | ---: |
| 纯声明 | 909,888 / 135,998 | 14.137 → 10.531 | 16.29 → 12.14 | 862.3 → 868.6 |
| 加空方法 | 1,452,781 / 231,998 | 36.504 → 28.052 | 26.35 → 20.25 | 1,724.8 → 1,711.7 |

净堆为完整 GC 后主线程 Lua 堆减去载入标准库后的基线。耗时排除基线加载和测量用的强制 GC。两版在两组样本上均为零诊断。只改业务函数读取的字段，声明文件的快照、图、诊断版本与结果表均复用，新版刷新中位数分别为 1.165 和 1.170 ms。业务侧增加末项的同名类后，快照和绑定图仍复用，诊断版本与结果表均更新，分别为 267.695 和 507.670 ms。两版原有的依赖传播一致。不能由文件带有 `@meta` 推断其不依赖其他文件。

### DM44 固定客户端副本

使用与下节相同的固定输入和启动顺序。1,146 个项目文件共 10,722,338 字节，另有 13 个标准库文件。进程工作集和主线程堆均包含宿主与标准库开销。计时从启动到收到首次完整诊断，CPU 为进程累计值。

| 指标 | 旧版三轮 | 新版三轮 | 中位数变化 |
| --- | --- | --- | --- |
| 墙钟秒 | 31.238 / 33.052 / 31.541 | 31.311 / 33.152 / 30.285 | 31.541 → 31.311 |
| CPU 秒 | 33.70 / 35.53 / 34.23 | 33.56 / 35.73 / 32.64 | 34.23 → 33.56 |
| 峰值工作集 MiB | 454.57 / 451.64 / 454.52 | 426.38 / 428.12 / 429.87 | 454.52 → 428.12，44.45 → 41.87 倍 |
| 空闲工作集 MiB | 436.04 / 432.95 / 436.40 | 406.35 / 407.81 / 407.46 | 436.04 → 407.46，42.64 → 39.85 倍 |
| 空闲 GC 后主线程堆 MiB | 324.01 / 324.00 / 323.93 | 302.07 / 302.07 / 302.03 | 324.00 → 302.07，31.69 → 29.54 倍 |

六轮 6,954 条诊断的路径、范围、级别、代码和消息指纹均为 `4c98b2158852d428071a6a1e1926a291a7a4aa07df0fb8818c6d24e68514b394`。等待 10 秒后，1,159 份报告全部复用。两轮新版墙钟略慢，无法据此断言提速。此前仅走常规 C 读取的独立三组对照中，墙钟中位数从 32.357 增至 33.782 秒，主线程堆从 324.01 降至 302.05 MiB。紧凑表示有单次读取开销。

### LuaLS 源码编辑回放

在独立 LuaLS 源码快照上交错运行三组，CPU 亲和掩码 `0x550`，每次 328 份报告、72 条诊断、24 次非空悬浮和两轮内存编辑与撤销。六次的诊断、悬浮和编辑指纹分别一致。首次完整诊断中位数从 9,328 变为 9,398 ms。24 次悬浮总耗时旧版 11.57 / 14.73 / 12.99 ms，新版 14.37 / 12.64 / 13.97 ms。编辑和撤销合计旧版 3,651 / 3,731 / 3,787 ms，新版 3,840 / 3,910 / 3,505 ms。三组中位数上升约 2.9%，各轮方向不一致。

## 字段写入计划与紧凑覆盖集合（2026-12-17）

- 断言：外部来源的共享字段写入顺序和冲突由来源文件集合决定。调用文件存在可见写入时，当前偏移和本文件优先级仍参与选择。复用写入计划不能放宽共享字段值的缓存条件。
- 证据：`test/vm/cache.lua` 在有同名普通字段写入时核对外部读点共享计划、当前文件优先、求值重置、跨文件冲突、撤销与替换。`test/lsp/incremental.lua` 在条件写入后追加 130 次写入，对照完整重建，逐项检查覆盖集合的成员、数量、求值结果和写入对象身份。`test/vm/flow.lua` 覆盖固定键、动态键、回边与重绑定。
- 代码：`script/vm/environment-field.lua` 在调用文件没有可见写入时核对来源集合，每个全局名最多保留一份外部计划。`script/vm/flow-write-prefix.lua` 按需分配候选字段。`script/vm/flow-cover.lua` 为同一函数内的大候选组共享写入对象编号。`script/vm/flow-reuse.lua` 为新图重新构造集合。

### 固定输入的性能对照

实验期间 DM44 客户端项目仍在编辑，实时工作区的诊断请求曾因文件变化而取消。重新固定一份本地副本。按实际纳入的 1,146 个 Lua 文件、10,722,338 字节计算倍率，另有 13 个标准库文件。此处不与其他输入的绝对耗时比较。两版使用同一份 Windows x64 默认加速宿主和同一目录，旧版为 `0ae0b4465` 的脚本。按旧新、新旧、旧新的顺序串行运行，每次启动新进程并传入 `--mem-limit=2`。

| 指标 | 旧版三轮 | 新版三轮 | 中位数变化 |
| --- | --- | --- | --- |
| 启动至首次完整诊断墙钟（秒） | 45.419 / 44.759 / 46.175 | 41.854 / 34.688 / 31.643 | 45.419 → 34.688，减少 23.6% |
| 同期进程 CPU（秒） | 47.95 / 47.14 / 47.94 | 44.69 / 37.14 / 34.00 | 47.94 → 37.14，减少 22.5% |
| 峰值工作集（MiB） | 527.54 / 534.12 / 529.44 | 454.85 / 452.27 / 456.33 | 529.44 → 454.85，源码的 51.78 → 44.48 倍 |
| 空闲工作集（MiB） | 507.79 / 496.79 / 511.48 | 435.20 / 433.74 / 436.83 | 507.79 → 435.20，源码的 49.66 → 42.56 倍 |
| 空闲 GC 后主线程 Lua 堆（MiB） | 362.16 / 362.19 / 362.16 | 323.91 / 324.00 / 324.02 | 362.16 → 324.00，源码的 35.42 → 31.69 倍 |

- 首次完整诊断包含此前的工作区符号查询。CPU 为写出报告后首次采样的进程累计值，约 50 ms 采样一次。首次结果返回后等待 10 秒再带结果编号请求。六轮均为 6,954 条诊断，按 URI、范围、严重性、代码和消息排序后 SHA-256 均为 `4c98b2158852d428071a6a1e1926a291a7a4aa07df0fb8818c6d24e68514b394`，重复查询全部复用 1,159 份报告。
- 独立计数时，外部整表查询构造写入计划累计扫描 15,359,964 条记录。覆盖集合共 21,648 个，包含 820,143 条关系。单项试验中，仅缩小候选表时空闲堆为 348.00 MiB，加入外部计划复用后为 350.34 MiB，再将较大的覆盖集合按位保存后为 324.01 MiB。计数与单项试验未纳入上表。

- 另在独立 LuaLS 源码快照上，按相同顺序对照三组，CPU 亲和掩码为 `0x550`。每次有 328 份报告、72 条诊断、24 次非空悬浮和两轮内存编辑与撤销，六次的三类结果指纹分别一致。首次完整诊断中位数从 9,607 降至 9,449 ms，24 次悬浮总耗时中位数从 13.94 降至 12.69 ms。编辑和撤销合计旧版为 3,889、3,855、4,247 ms，新版为 4,047、3,630、3,737 ms。首组新版较慢，三组中位数下降 3.9%，不足以推断每次编辑都会更快。

### 分列释放与序列化实验

使用 `0ae0b4465` Windows x64 默认宿主，在独立进程读取 DM44 客户端 1,147 个项目文件，共 10,725,827 字节、1,221,851 个 AST 节点。完整诊断后堆为 317.32 MiB。依次解除项目快照列引用并完整 GC，合计减少约 64.59 MiB。随后移除绑定图的 `fieldReadWrites` 列时堆减少 67.89 MiB。分列差值取决于释放顺序和共享引用。此实验不在服务进程执行。

另用本地 utility 的 `serialization.lua`（SHA-256 前缀 `190F49114942`）逐文件编解码，分别递归比对表键和内容。所有文件往返一致。各行独立编码，耗时是 `os.clock` 的逐文件差值之和，排除校验。

| 编码对象 | 编码后 MiB | 编码秒数 | 解码秒数 |
| --- | ---: | ---: | ---: |
| 整份 AST | 23.58 | 1.438 | 1.082 |
| 节点类型 kind | 4.29 | 0.331 | 0.300 |
| 位置 positions | 9.36 | 0.137 | 0.044 |
| 首子节点 first | 2.17 | 0.323 | 0.213 |
| 兄弟节点 next | 2.15 | 0.286 | 0.207 |
| 节点数据 data | 4.52 | 0.315 | 0.240 |

首子节点与兄弟节点的分列释放量合计约 24.45 MiB。两列单独编码合计约 4.32 MiB，但现有求值和导航需要按节点随机访问。位置列已按每节点一个整数保存，释放量约 10.55 MiB。整文件冷存储需要额外验证反复解码、编辑延迟和缓存失效。本轮未引入序列化依赖，也未将编码后的体积折算成服务内存收益。

## Lua 5.5 宿主加速（2026-12-17）

- 样本为 Windows x64 的 DM44 客户端 `global_script`，项目 1,147 个 Lua 文件，去掉 BOM 后共 10,725,827 字节。另加载 13 个标准库文件。三组共用 `028d604e7` 的服务脚本、`commonPrefixes`、可选链和取指中断，均未声明 shape。普通版指定 `-noperf`，默认版应用通用和 Windows 内存池补丁，PGO 版在默认版基础上用 VM 测试训练。
- 各轮独立启动 stdio 服务，传入 `--mem-limit=2`。顺序为普通、默认、PGO，默认、PGO、普通，PGO、普通、默认。先请求工作区符号，再拉取完整诊断。墙钟从启动计至首次完整结果返回，CPU 取写出诊断报告后首个进程采样，含所有线程。约每 50 ms 采样一次，等待 10 秒后用结果编号再次拉取。峰值和空闲工作集统计整个进程，Lua 堆取主线程空闲 GC 日志。倍率以项目源码字节为分母。

| 指标 | 普通版 | 默认加速版 | PGO 版 |
| --- | ---: | ---: | ---: |
| 三次墙钟（秒） | 37.966 / 41.100 / 35.051 | 28.589 / 29.987 / 28.887 | 27.221 / 25.545 / 28.596 |
| 墙钟中位数（秒） | 37.966 | 28.887 | 27.221 |
| 进程 CPU 中位数（秒） | 40.47 | 31.09 | 29.48 |
| 峰值工作集中位数（MiB） | 602.25（58.88 倍） | 530.41（51.85 倍） | 528.39（51.66 倍） |
| 空闲工作集中位数（MiB） | 593.34（58.01 倍） | 506.59（49.53 倍） | 509.34（49.79 倍） |
| 空闲 GC 后主线程堆中位数（MiB） | 362.14（35.40 倍） | 362.16（35.41 倍） | 362.18（35.41 倍） |

- 默认版相对普通版墙钟减少 23.9%，CPU 减少 23.2%，峰值工作集减少 11.9%。主线程存活堆几乎不变。PGO 相对默认版墙钟再减少 5.8%。这里只比较完整宿主，不能单独归因于某一个补丁，也不能把 Windows 数据外推到没有内存池的其他平台。
- 九轮各完成一次空闲回收。每轮 6,966 条诊断按 URI、起止位置、严重性、代码和消息排序计算的 SHA-256 均为 `ba19e76533b7b3add45deaefaff7bcbe5d21dd98a623f0e9a1617054baf66e9c`。重复拉取均为 1,160 份未变化报告，服务日志无 error 或 fatal。

- 用独立的 LuaLS 源码快照各跑一次交互检查，固定 CPU 亲和掩码 `0x550`。三个宿主均返回 328 份文件报告、72 条诊断和 24 个非空悬浮。在内存中插入循环外的 break 再撤销，共两轮。初始诊断、悬浮和编辑结果的三组指纹逐项一致。

## 分支字段写入与客户端内存（2026-12-17）

- 断言：两条路径可以经过不同的流点，但只有写入身份和顺序都一致时才能共享前缀。当前点内的写入按事件顺序生效，不能提前影响读点。分支分别写入一次、回边、未识别前驱均不能证明共享。
- 证据：`test/vm/flow.lua` 覆盖晚发现的前驱、分支写入数相同但来源不同、回边、动态键和读点可见范围。`test/lsp/incremental.lua` 在短路表达式所在函数之后编辑，复用该函数流图后读到 20 和 21，写入对象属于新图，与完整重建一致。两组行为测试也在缺少新接口的宿主上通过。
- 代码：`make/native.cpp` 的 `commonPrefixes` 按前驱依赖顺序处理可达流点，每次调用的临时内存随流点和边数线性增长，不跨调用保留。超过 65,536 点或 262,144 边时不提供结果。`script/vm/flow-write-prefix.lua` 和 `script/vm/flow-read.lua` 只在原单一路径处理失败且至少有 16 条可按源码顺序处理的连续写入时尝试调用。没有证明的读点仍走通用分析。
- 样本：本机 Windows，DM44 客户端 `global_script`，项目 1,147 个 Lua 文件，10,725,827 字节，另有 13 个标准库文件。放大倍率以项目源码字节为分母，包含宿主及标准库开销。基线为 `26f097dcd`，第三轮对照用改后脚本和旧宿主。每轮单独启动 stdio 服务，传入 `--mem-limit=2`，完成工作区符号和完整诊断查询，等待空闲回收，再带结果编号重复查询。进程工作集按约 50 ms 采样，堆读数取空闲完整 GC 日志。另有并行性能实验，不以本组耗时评估提速。

| LSP 指标 | 对照三轮（MiB） | 新宿主三轮（MiB） | 中位数相对源码 |
|---|---|---|---|
| 主线程 Lua 堆，空闲 GC 后 | 646.85 / 646.83 / 646.83 | 362.15 / 362.19 / 362.17 | 63.24 倍 → 35.41 倍 |
| 进程峰值工作集 | 982.74 / 991.57 / 986.07 | 611.18 / 714.44 / 610.15 | 96.40 倍 → 59.75 倍 |
| 进程空闲工作集 | 973.83 / 982.66 / 977.16 | 602.27 / 687.37 / 601.24 | 95.53 倍 → 58.88 倍 |

- 状态：六轮均有 6,966 条诊断，按 URI、范围、严重性、代码和消息排序后的 SHA-256 均为 `ba19e76533b7b3add45deaefaff7bcbe5d21dd98a623f0e9a1617054baf66e9c`。重复查询均复用 1,160 份报告。主线程堆中位数减少 284.66 MiB，进程峰值中位数减少 374.89 MiB。进程工作集包含 Lua 堆，二者不能相加。
- 独立的 `--test project.snapshot` 对照各一轮。加载后堆均为 93.97 MiB，诊断后完整回收从 602.08 MiB 降到 317.41 MiB（58.86 倍 → 31.03 倍），进程峰值从 920.50 MiB 降到 533.18 MiB（89.99 倍 → 52.12 倍）。两轮都记录 21 个语法错误和 6,966 条项目诊断。

### 停止其他性能实验后的耗时复测

同一份 `5eb6d4e7c` Lua 脚本分别使用旧宿主和带 `commonPrefixes` 的新宿主。旧宿主走回退路径。每次启动独立进程，沿用上面的 stdio 流程和 2 GiB 限制。四组内依次为旧新、新旧、新旧、旧新。八轮的 1,160 个 URI 一致。1,147 个项目文件在测试期间无修改，磁盘共 10,725,830 字节，扣除一个 UTF-8 BOM 后与快照统计一致。

| 组别 | 启动至首次完整诊断墙钟，旧 / 新（秒） | 同期进程 CPU，旧 / 新（秒） | 主线程协程最长未让出，旧 / 新（毫秒） |
|---|---:|---:|---:|
| 1 | 39.142 / 35.256 | 41.03 / 37.69 | 995 / 259 |
| 2 | 37.132 / 35.167 | 39.06 / 37.28 | 906 / 255 |
| 3 | 37.461 / 35.561 | 39.44 / 38.00 | 901 / 252 |
| 4 | 37.092 / 37.318 | 39.73 / 39.83 | 904 / 263 |
| 各自中位数 | 37.297 / 35.409 | 39.59 / 37.84 | 905 / 257 |

- 首次完整诊断墙钟以客户端启动服务到接收结果计，不含后续 20 秒空闲等待。中位数减少 1.888 秒（5.1%）。第四组新宿主慢 0.226 秒。启动至工作区符号查询返回的中位数约 2.46 / 2.47 秒，从符号查询返回到完整诊断返回为 34.86 / 32.94 秒。
- CPU 为服务进程所有线程累计值，取客户端写出报告后首次采样，约 50 毫秒采样一次。按未舍入值计算，中位数减少约 1.74 秒（4.4%）。
- 按 `script/tools/await.lua` 的主线程协程日志，旧宿主每轮有 3 次连续执行超过 500 毫秒，新宿主四轮均为 0 次。每轮最长区间的中位数下降 71.6%。最长区间均在 `undefined-field` 调用链内。该计时包含下层调用，不能据此归因于单个诊断或等同于编辑器请求延迟。
- 八轮诊断均与上面的 SHA-256 一致，重复查询全部复用。空闲 GC 后主线程堆中位数为 646.85 / 362.17 MiB，峰值工作集中位数为 991.12 / 614.74 MiB。新宿主峰值范围为 608.55 至 725.54 MiB。

## LSP 空闲回收（2026-12-17）

- 断言：工作区全量诊断后等任务和事件循环均空闲至少 5 秒，在主线程合并执行一次完整 GC。取消和只读取缓存不会登记全量诊断完成。同一段空闲不会重复触发。
- 证据：`test/tools/task.lua` 覆盖普通及后台队列分轮清空、后台让出、正常结束、取消及未启动任务超时。`test/feature/diagnostic/push.lua` 覆盖工作区取消、成功和缓存复用。`test/lsp/idle-gc.lua` 用虚拟时钟及堆读数验证加载、任务挂起、空闲边界、增长门槛及关闭后的行为。
- 代码：`script/tools/task.lua`、`script/tools/event-loop.lua`、`script/feature/diagnostic/scope.lua`、`script/language-server/language-server.lua` 和 `script/language-server/idle.lua`。

Windows x64 实测。每轮独立启动一个 stdio 进程，先查工作区符号，再拉取完整诊断。DM44 含 423 个项目文件，共 21,873,130 字节，等待 20 秒后带结果编号复查。双工作区沿用下节的小项目在前顺序，共 4,132,642 字节，等待 12 秒后复查，再等待 7 秒。日志在同一进程内紧邻主动 GC 记录主线程 Lua 堆和墙钟耗时。进程工作集每 50 毫秒采样，列出收到完整诊断时和空闲结束时的工作集，倍率以项目源码字节数为分母。

| 工作区 | 主线程堆前后 MiB | 回收耗时 ms | 工作集前后 MiB | 峰值工作集 MiB | 空闲工作集倍率 |
| --- | ---: | ---: | ---: | ---: | ---: |
| DM44 第一轮 | 652.84 → 529.78 | 260 | 950.76 → 949.71 | 950.76 | 45.53 |
| DM44 第二轮 | 609.61 → 531.49 | 238 | 1021.41 → 1020.36 | 1081.67 | 48.92 |
| DM44 统一空闲判断后第一轮 | 683.32 → 529.04 | 455 | 954.24 → 953.24 | 954.24 | 45.70 |
| DM44 统一空闲判断后第二轮 | 609.53 → 531.49 | 299 | 948.85 → 947.85 | 1066.62 | 45.44 |
| 双工作区 | 159.97 → 143.40 | 133 | 250.28 → 250.23 | 265.30 | 63.49 |
| 双工作区统一空闲判断后 | 165.13 → 143.41 | 111 | 251.01 → 250.96 | 258.00 | 63.68 |

- 各轮日志均只有一次主动回收。DM44 的 1,973 条及双工作区的 427 条诊断按文件、范围、严重性、诊断代码和消息排序后分别与修改前一致。再次请求的 436 和 311 份报告全部返回 unchanged。
- DM44 四轮从启动到收到完整诊断分别为 28.69、28.58、54.26 和 31.06 秒。第三轮的状态日志在回收前记录了 5.825 秒空闲。首轮诊断耗时的波动发生在主动回收之前，原因未确定。
- 反例：主线程 Lua 堆减少不代表进程工作集等量下降。DM44 回收后主线程堆约为源码的 25.4 倍，四轮工作集均只减少约 1 MiB。独立快照测试诊断后堆为 355.44 MiB，加载、缓存和回收时机不同，不能用其推算 LSP 的回收量。长时间编辑下的实际触发频率尚未测量。

## 顺序字段写入与双工作区内存（2026-12-17）

- 断言见 `test/vm/flow.lua`。连续声明 128 个方法时，各读点共用已执行的写入记录，按长度、下标和顺序迭代均看不到后续写入。局部来源为 false 时仍可读取先前写入。分支覆盖、回边和有多个来源的接收者重绑定继续按原有回归检查。
- 增量证据见 `test/lsp/incremental.lua`。在含三次同名写入的叶函数后编辑，复用函数流信息，三个读取值分别为 1、2、3。不同长度的前缀共享新图的写入，逐项与完全重建结果一致。
- 实现见 `script/vm/flow-read.lua`、`script/vm/flow-write-prefix.lua`、`script/vm/flow-reuse.lua`。旧路径逐点求必然写入集合，再逐读点建立候选。连续写入与读取交替出现时，前缀的重复保留量随写入数平方增长。新路径确认单一前驱链且写入位置严格递增后，在同一块内只追加一次。各读点保留可见长度，末次写入后直接使用完整列表。存在回边、分支合流、转换、写入顺序不明或接收者存在多个来源时回到通用分析。增量复用按新图写入对象重建共享序列。
- 实测使用本机 Windows 和仓库宿主，基线为 `aba775825`。两个外部工作区保留各自配置，分别加载 53 和 245 个项目文件，共 4,132,642 字节。每轮独立启动一个 stdio 服务进程，传入两个 workspaceFolders，先查询工作区符号，再拉取完整工作区诊断，约 2.5 秒后带结果编号重复拉取。进程指标按 50 毫秒间隔读取，墙钟从客户端启动服务计至收到完整报告。倍率以项目源码字节数为分母，分子含标准库、线程和宿主。外部项目不随回归套件分发。

| 版本与加载顺序 | 峰值工作集 MiB | 收到诊断时工作集 MiB | 采样私有内存峰值 MiB | 峰值倍率 | 首轮墙钟 s | 进程 CPU s |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 基线，小项目在前 | 1460.19 | 1459.91 | 1489.31 | 370.49 | 35.25 | 36.23 |
| 优化后，小项目在前 | 263.00 | 247.93 | 263.19 | 66.73 | 26.38 | 27.53 |
| 优化后，大项目在前 | 264.32 | 248.11 | 256.43 | 67.07 | 25.63 | 26.98 |

- 三轮的项目诊断数均为 6 和 421，排序后逐条对照文件、范围、严重性、诊断代码和消息，内容一致。第二次报告的 311 个文件全部返回 unchanged。基线有六次长时间片的调用栈包含 readFieldWrites，最长 514 毫秒。两种顺序优化后均未再记录这类长时间片，其他路径最长仍有 336 毫秒。
- 另用 `--test project.snapshot --test-project=<目录> --mem-limit=2` 分别串行测量。大项目加载后 Lua 堆保持 36.67 MiB，诊断后完整 GC 从 884.21 至 884.23 MiB 降至 116.77 MiB，按项目源码计从 243.1 倍降至 32.1 倍。诊断墙钟从 39.65 至 48.73 秒降至 27.47 秒。小项目诊断后从 15.77 至 15.78 MiB 降至 14.23 MiB。两者的检查范围和报告数量均未改变。
- 限制为短时首次加载与诊断，尚未测量长时间编辑后的内存。用户给出的 V3 约 550 MB 作为验收目标，未在本轮复测 V3。

## 同一项目按文件并行计算流图（2026-12-16）

- 断言：本机实验先发布快照，后补同版本流图。首次补全只完成 4 份流分析，另外 55 份仅有绑定。保留已完成的流图、接收其余后台图后，首次扫描没有额外的本地流分析。编辑撤回写入声明时若等待所有受影响文件重算，单次查询明显变慢。
- 证据：[流图发布、编辑与逐项核对](../../../../docs/v4-trial-2026-12-16.md#同一项目按文件并行计算流图)。主对照 18 个进程的响应一致。写入声明和别名撤回、恢复时，主动重算组各处理 309 个文件。重放旧图被拒收。
- 代码：`script/vm/ast.lua` 的 `prepareGraph` 和 `getGraph`、`script/vm/signature-writes.lua` 的 `prepareSignatureWrites` 和 `confirmSignatureWrite`。
- 状态：独立原型，按批次检查版本。单独重建时字段事实和同一结束位置的写入候选可能变序，已测节点的显示类型与就绪状态相同。未覆盖运行中取消。

## 跨版本只读视图（2026-12-16）

- 断言：本机实验中，解析后共享三列 AST 和四列词法绑定时，旧读者在编号撤回及槽位复用后仍读取旧值。双副本和四副本的回收后存活数据均下降，单次查询没有稳定提速。
- 证据：[只读视图实验与复测](../../../../docs/v4-trial-2026-12-16.md#同一项目共享只读快照与词法绑定)。2,593,122 个位置逐格一致，30 个进程响应与原单 VM 摘要一致，四个长序列进程结果相同。
- 代码：`script/vm/ast.lua` 的 `VM.Graph`、`script/vm/vm.lua` 的 `prepareSnapshot` 和 `publishPreparedSnapshot`。
- 状态：限独立实验，正式服务不含共享存储。

## 同一项目的语义副本（2026-12-16）

- 断言：一次全量扫描并连续九次修改互相引用类型的字段后，四个副本即使各只检查 77 至 78 个文件，每个仍保留 327 至 330 份绑定图。单 VM 保留 338 份。
- 证据：[同一项目内的语义并行实验](../../../../docs/v4-trial-2026-12-16.md#同一项目内的语义并行实验)。16 个进程的诊断与选定节点求值摘要一致，16 个使用点均能看到字段撤回和恢复。
- 代码：`script/vm/ast.lua` 的 `collectDeclarations`、`getBindings`、`getGraph` 和 `script/vm/vm.lua` 的 `flushPublications`。
- 状态：仅覆盖同代输入和独立 VM 副本。生产调度保持原状。

## 独立项目的共享声明更新（2026-12-16）

- 断言：合成的两个项目各自持有同名类型。相同共享字段被撤回时，两边的补全都移除该字段，悬浮变为 `any`，每个后台文件产生 8 条缺失字段诊断。字段恢复后诊断清空，私有字段始终只在所属项目出现。
- 证据：[独立实验的输入与测量](../../../../docs/v4-trial-2026-12-16.md#跨项目语义并行实验)。36 个进程共 3,780 项响应。同一项目数量下，串行、bee.thread、ltask 返回的有序结果摘要相同。
- 代码：`script/parser/worker.lua`、`script/vm/vm.lua`、`script/feature/completion.lua`、`script/feature/diagnostic/init.lua`。
- 状态：限同步执行的独立原型。正式 LSP 调度未改动。

## 类型包与自举联调（2026-12-16）

- 断言：连续编辑后的补全、悬浮、定义与最后一次诊断均响应最新版本。多个独立元组联合相乘时有候选预算。
- 证据：两轮 stdio 分别对 475 个文件收到 476 次推送，目标版本均为 7。CLI 检查 437 个文件，零诊断。参数组测试使用 1、3、7、12 组二选一的元组，分别得到 2、8、128、128 个候选。详细负载及观测值见[联调记录](../../../../docs/v4-trial-2026-12-16.md#复测记录)。
- 代码：`script/vm/signature-pack.lua`、`script/vm/signature-overload.lua`、`test/vm/signature-pack.lua`。
- 状态：本机复测通过。该轮 stdio 采用原有调度。

## 类工厂候选与首次补全耗时（2026-12-16）

- 断言：查询字符串字面量对应的类工厂候选时，稳定别名指向的普通函数可以只做词法绑定。函数补上 `@declareclass` 或局部变量被重赋值给类工厂后，仍识别新的类。全局名的直接写入按发布代复用，读点位置、来源歧义和文件撤回仍参与选择。
- 证据：`test/vm/class-factory.lua` 检查普通函数和稳定别名不会触发流分析，并覆盖上述两种变更。`test/vm/cache.lua` 检查字段写入、同文件先后顺序、不同来源冲突与撤回。`test/vm/flow.lua` 检查分支覆盖关系和同一段内不同接收者的重绑定来源。
- 代码：`script/vm/ast.lua`、`script/vm/class-factory.lua` 复用唯一静态函数的查找，不能排除类工厂时保留签名求值。`script/vm/flow-read.lua` 复用同一流点两次写入之间的可达写入，只为需要重绑定信息的读取复制候选。`script/feature/diagnostic/init.lua` 按文件诊断轮次整理节点，`different-requires` 先分段准备有实参调用的文件，再逐个查询签名。
- 对照：Windows 同一宿主、工作区和文件内容，基线进程通过 `package.preload` 加载 `a8fa982af` 的对应模块。每项各起两个新进程，第一轮旧版在前，第二轮新版在前，串行运行。仅单独定位热点时采集 Lua 指令栈，计时轮次不加载采样脚本。
- stdio LSP 在注册完成后打开 `script/language-server/capability/language-features/completion-options.lua`。首次补全从 882.8、955.4 毫秒降至 123.7、132.3 毫秒。每轮再连续编辑六次，改后补全 4.0 至 16.4 毫秒，悬浮和定义断言通过。四次均收到 468 个文件的 469 次诊断推送，编辑文件最终版本为 7。改后日志仍有 122、131 毫秒的连续执行区间。
- CLI 使用 `--check=. --check-format=json --check-out-path=tmp/cli-self-check.json --mem-limit=2`，每次独立输出与日志。431 个文件默认等级均为零条。墙钟从 20.99、24.27 秒降至 18.84、22.28 秒，进程 CPU 时间从 21.72、24.95 秒降至 19.75、22.86 秒。进程峰值工作集从 287、295 MiB 降至 278、281 MiB，最长未让出时间从 801、884 毫秒降至 376、561 毫秒。另加 `--check-level=Hint` 对照，115 条诊断的 JSON 逐字节相同。
- 状态：本仓库首次补全长时间占用明显缩短。两轮样本仅反映本次负载，不能据此估计其他工程或长期驻留内存。CLI 的跨文件首次收集仍有长时间片。

## 共享全局表的写入收集耗时（2026-12-16）

- 断言：同一根名在相同可见范围内重试未完成的求值，可以复用已排序的来源、按层组织的写入和冲突信息。外部同路径冲突不妨碍读取独立字段，当前文件的同路径写入优先。撤回冲突来源后结果更新。
- 证据：`test/vm/cache.lua` 覆盖上述冲突、读点换序、替换快照、未完成的整表和局部函数导出。具有返回注解的稳定函数导出无需为来源文件构建流分析。重赋值、显式类型和 `@cast` 分别保留更新后的函数、声明类型和转换类型。
- 代码：`script/vm/environment-field.lua` 整理写入路径并在求值前识别冲突。`script/vm/field.lua` 在整表构造确定不能完成时停止收集写入，单独查询一个字段时仍按键匹配。
- Windows 本机串行执行 `--check=. --check-format=json --check-out-path=tmp/cli-self-check.json --mem-limit=2`，按轮次隔离日志和输出。修改前两次墙钟 35.15、33.88 秒，修改后 19.54、19.71 秒，均为 431 个文件，默认 Warning 及以上为零。进程峰值工作集改前一次约 270 MiB，改后约 275、272 MiB。最长未让出时间分别从 1242、1218 毫秒降至 735、734 毫秒。自检包含启动与加载，不能代替编辑器请求延迟或 GC 后堆测量。
- 单独采样显示重复整理共享全局表写入是主要开销之一。首次调用的长时间片涉及基础类型的类工厂候选验证、共享成员初始化和跨文件流分析。首个文件下的 `different-requires` 时间包含工作区首次收集。
- 试过：按写入文件分别保留结果的一次自检为 36.32 秒，未采用。沿多级静态路径进一步隔离旁支，可以求出部分先前不完整的方法，但试验版自检出现 259 条诊断，包含试验代码自身问题和新暴露的判空、参数类型等诊断。未逐条定性，未合入这项语义变化。
- 状态：整仓自检耗时已恢复。首轮长时间片仍存在。

## 共享全局表的未完成字段影响其他成员（2026-12-16）

- 修复前：VS Code 中 `main.lua` 第 20 行的 `package.searchpath` 悬浮显示 `[candidate]`。在独立 LSP 会话中只加载 Lua 5.5 标准库和原文 `main.lua` 时无此标记。加入本仓库 `test.lua`、`make/bootstrap.lua`、`tools/locale.lua`、`tools/build-doc.lua` 和 `tools/build-config.lua` 后复现。
- 证据：复用 `test/lsp/stdio-restoration.mjs` 的会话入口，将下列两行分别放在两个文件中，第三个文件查询函数悬浮、调用结果和参数诊断。

```lua
package.path = package.path .. 'a'
package.path = package.path .. 'b'
```

```lua
local result = package.searchpath('vm', '?.lua')
return result, package.searchpath(42, '?.lua')
```

- 两行写入在同一文件时，首个返回值为 `string | nil`，数字实参报告 `param-type-mismatch`。拆分后函数悬浮带候选标记，返回值为 `any`，参数诊断消失。分文件写入两个固定字符串也正常。单独加载 `tools/build-config.lua` 也能复现，临时夹具将其 `root` 改为字符串常量后恢复。
- 反例：只在另一个文件给 `package` 的无关字段赋值为未解析调用的结果，同样触发回退。定义跳转仍指向标准库，签名帮助也带候选标记。将这次写入移到另一张表则恢复。换成用户声明的全局表和带签名的函数也复现。
- 原因：`script/vm/environment-field.lua` 的 `evaluateGlobalFieldTable` 逐项计算可见写入，任一初始化值未完成即返回未完成。跨文件读取还会经过 `script/vm/semantic.lua` 的递归保护。`script/vm/field.lua` 的 `evaluateField` 在接收者未完成时先于成员查询返回。`evaluateForNavigation` 和签名帮助可借用 `script/vm/ast.lua` 的 `getCandidateSignature`，该结果不参与调用求值。
- 修复后：上述独立 LSP 会话中，两种布局均得到 `string | nil`，参数误用均报告 `param-type-mismatch`。加入五个实际源文件时 `package.path` 仍为 `string`，悬浮和签名帮助直接显示 `package.searchpath` 签名。动态键未解析且存在唯一可借用的函数声明时，二者均保留返回列表，首行末尾显示 `-- unresolved`。
- 证据：`test/vm/cache.lua` 覆盖局部遮蔽、读点、冲突、文件替换及跨文件方法。`test/feature/partial-signature.lua` 核对调用结果、参数诊断和展示标记。共享全局表按首个静态字符串键限制写入范围，未确定结果不进入完整值缓存。
- 状态：已修复上述反例。

## 打开被忽略的标准库模板会污染项目全局绑定（2026-12-16）

- 断言：在 `d72016c61` 的 server 工作区，`.luarc.json` 忽略 `/meta` 且关闭被忽略文件的诊断。仅打开 `meta/template/basic.lua` 就会使普通项目文件同时看到模板与生成版标准库的全局函数。关闭它后恢复。
- 证据：Windows x64，VS Code 关闭该标签页后 24 个文件的 52 条 Warning 全部消失。独立 stdio 服务在同一次会话中依次拉取 `workspace/diagnostic`、按磁盘原文发送 `textDocument/didOpen` 后再次拉取、发送 `textDocument/didClose` 后再次拉取。报告的 URI 数为 457、458、457，非 Hint 数为 0、52、0。中间的 52 条与原面板的文件、行、列、诊断码逐项吻合。
- 证据：分别在 `script/feature/diagnostic/providers/different-requires.lua`、`script/runtime/make-env.lua` 和 `script/tools/path-table.lua` 查询 `type`、`assert` 和 `error`。打开期间三者的定义目标同时包含模板和 `meta/Lua 5.5 auto utf-8/basic.lua`，悬浮均为 `any`。打开前和关闭后都只指向生成版，悬浮恢复函数签名。
- 代码：`script/scope/scope.lua` 的 `testUri` 和 `watchFiles` 按路径归属发布打开文件。`script/feature/diagnostic/init.lua` 对忽略文件自身的诊断过滤不能阻止发布。`script/vm/environment-field.lua` 的 `evaluateEnvironmentField` 遇到不同来源的函数对象时无法确定唯一值。
- 状态：2026-12-16 已复现，当时未修复。2026-12-31 [同时恢复生成版和模板版](#恢复已打开的标准库声明2026-12-31)时，两份模板均独立于主项目，未再出现上述误报。

## 名称依赖和文件诊断复用（2026-12-15）

- `test/vm/cache.lua` 核对未命中后增删声明、别名回退、传递及循环依赖。`test/feature/diagnostic/push.lua` 对比缓存和重新查询，新增、改名和撤回声明后缺失类型报告分别撤销、恢复、恢复。无关局部编辑保留原结果。
- `script/vm/dependencies.lua` 在替换索引前传播依赖。`script/feature/diagnostic/file.lua` 将文件诊断版本与求值缓存分开判断。新增或删除文件和未完整追踪的副作用仍保守失效。
- `test/feature/references/init.lua` 验证没有声明的类型使用位置、排除同名局部和泛型、默认环境与局部环境隔离。上述回归通过。

## S1 新VM 可独立加载目录并测量求值

- 断言：目录测试不启动 LSP，递归发布 Lua 文件后，再在同一求值上下文内查询快照。默认夹具显式断言跨文件求值结果；外部目录的完成数表示查询覆盖情况，不表示语义正确率。
- 证据：`test/project/snapshot.lua`。`--test project.snapshot --mem-limit=2`：2 个文件、0 条语法错误、3/3 个查询完成，跨文件表达式的返回类型为 `integer`，不再断言具体值 `42`。

- 实测：`--test project.snapshot --test-project=test/vm --mem-limit=2`：6 个文件、30,032 字节，默认解析配置下报告 1 条语法错误，724/1,922 个查询完成；加载/求值 CPU 时间为 0.009/0.003 秒；GC 后 Lua 堆为加载前 0.74、加载后 0.98、求值后 1.06 MiB。Lua 堆不等于进程驻留或峰值内存。
- 代码：`test/project/snapshot.lua`，通过 `script/vm/vm.lua` 发布并查询。
- 状态：成立（2026-11-29；目录测试入口与内置夹具已运行）。

## 语句注解：循环变量的 `---@param`

- 断言：紧贴 `for` 语句的注解组中的 `---@param <name> <type>` 按变量名作用于该 for 的循环变量，读取该变量得到注解类型，优先于迭代器推导。
- 证据：`test/feature/hover.lua`（`for k in` 与 `for k, v in` 两例）。
- 代码：`script/vm/ast.lua` 的 `bindBlock` 收集 `cat-param` 组内条目，`bindFor` 写入 `graph.declaredTypes`。
- 状态：成立；目标工程语义诊断入口未恢复，基线不可测。

## S2 局部读取提供声明类型，不向算术传播常量

- 断言：`local x = 1; return x` 得到 `integer`。对 `x` 后续赋值不改变初始化给出的声明类型。`1 + 1` 折叠为 `2`，`x + 1` 和 `(object.count) + 1` 只得到 `integer`。
- 证据：`test/vm/evaluation.lua`。新增读取回归在修正前得到数字 `1` 而失败；修正后 `--test vm` 和当前启用的全量测试通过。
- 代码：`script/vm/ast.lua` 的局部声明绑定、`script/vm/semantic.lua` 的 `evaluateInitializer` 和 `evaluateOperation`。
- 状态：成立。

## S3 显式类型随发布换代，未完成结果不入缓存

- 断言：单局部的显式 `string` 与 `any` 优先于隐式初始化类型。跨文件别名发布、替换、移除后，读取依次得到新类型或未完成；循环和不可见别名不产生完成态缓存。同名声明结果见 S5。类的直接声明字段不需要初始化表里存在同名字段。
- 证据：`test/vm/evaluation.lua`。显式 `string` 回归在接入前实际为 `integer`；修正后 `--test vm` 和当前启用的全量测试通过。目录夹具仍为 2 个文件、0 条语法错误、3/3 个查询完成，返回类型 `integer`。
- 代码：`script/vm/ast.lua` 的声明绑定、`script/vm/semantic.lua` 的命名类型求值与类字段查询。
- 状态：成立。

## S4 普通函数注解进入共享调用签名

- 断言：固定形参按名称补充基本类型，逆序注解不改变形参顺序；未标注项及默认返回仍为 `any`。多条返回注解保留 `integer, nil, string` 三个位置，不采用函数体或实参的值。跨文件全局函数的返回类型随发布从 `integer` 换为 `string`，删除声明后求值未完成且不缓存。
- 证据：`test/vm/evaluation.lua`、`test/vm/cache.lua`。参数和返回用例在接入前分别失败于默认 `any`；接入后 `--test vm` 和当前启用的全量测试通过。目录夹具维持 2 个文件、0 条语法错误、3/3 个查询完成及 `integer` 返回类型。
- 代码：`script/vm/ast.lua` 的普通函数声明绑定、`script/vm/semantic.lua` 的 `declaredSignature` 与 `applySignature`。
- 状态：成立。

## S5 命名类型合并与普通签名共享求值

- 断言：可见的同名别名求值取联合，若同名类可见则只取类。类的直接字段优先于继承字段，跨文件普通同键按文件名和 URI 顺序取第一项，反转发布次序不改变结果。类贡献换代立即更新后续查询；别名有循环时不缓存部分联合。普通签名按声明文件解析类型，并保留固定返回中的 `nil` 空槽。
- 证据：`test/vm/evaluation.lua`、`test/vm/cache.lua`。新用例分别在接入前失败于同名别名未完成、后续声明字段未完成、签名参数退回 `any`；接入后 `--test vm` 和当前启用的全量测试通过。内置目录仍为 2 个文件、0 条语法错误、3/3 个查询完成，返回类型 `integer`。目标工程语义诊断改前、改后、移除和新增均不可测。
- 代码：`script/vm/ast.lua` 的命名类型声明收集、`script/vm/annotation.lua` 的 `evaluateType`、`script/vm/class-field.lua` 的 `evaluateClassField` 与 `script/vm/signature.lua` 的 `declaredSignature`。
- 状态：成立。

## S6 内置类型经注解、别名和普通签名共享求值

- 断言：`any`、`unknown`、`truly` 和 `never` 经直接注解或别名读取均返回各自的抽象类型；`never` 与已完成的 `nil` 和未完成查询不同。`falsy` 是成员为字面量 `false` 和 `nil` 的联合，同名别名合并不重复其成员。普通签名保留预设名，调用结果保留 `falsy, nil, never` 三个位置，不采用函数体返回值。
- 证据：`test/vm/evaluation.lua`。接入前 `unknown` 求值未完成；接入后 `--test vm` 和当前启用的全量测试通过。独立目录夹具仍为 2 个文件、83 字节、0 条语法错误、3/3 个查询完成，跨文件返回 `integer`。
- 代码：`script/vm/semantic.lua` 的 `basicTypes`、`typeValue`、`evaluateType` 和 `applySignature`。
- 状态：成立。

## S7 求值器的类型警告复查

- 断言：在 VS Code「问题」面板按 `**/script/vm/semantic.lua` 筛选，求值器不再显示这一轮核对的警告。
- 证据：同一筛选改前 41 条，改后无结果；当前启用的全量测试及目录夹具通过。
- 代码：`script/vm/semantic.lua` 的 AST 与绑定图断言、可选节点守卫及类型对象识别。
- 状态：成立。

## S8 VM AST 绑定器的类型警告复查

- 断言：在 VS Code「问题」面板按 `**/script/vm/**` 筛选，不再显示 AST 绑定器的可选节点 ID 和初始化值类型警告。
- 证据：同一筛选改前 25 条，均在绑定器；改后无结果。当前启用的全量测试及目录夹具通过。
- 代码：`script/vm/ast.lua` 的声明扫描、赋值遍历和函数签名绑定。
- 状态：成立。

## S9 已知键命中状态独立于求值完成状态

- 断言：普通表的 `false` 值命中，写入 `nil` 后未命中，未完成的写入使存在性无法判定。类字段有声明即命中，即使其类型未解析；没有声明时，未解析的基类使查询返回无法判定。原求值结果不变。
- 证据：`test/vm/evaluation.lua`。新增断言在接口接入前失败，接入后 `--test vm` 和当前启用的全量测试通过；项目夹具仍为 3/3 个查询完成。
- 代码：`script/vm/field.lua` 的 `VM:getFieldStatus`、普通表写入查找和类字段查找。
- 状态：成立。

## S10 跨文件快照换代反映在悬浮响应

- 断言：依赖文件更新后，不变的请求文件仍使用同一份 AST，悬浮类型随依赖快照更新，UTF-16 范围不变。
- 证据：`test/lsp/hover.lua`。修复前实际返回 `table`；修复后依次返回 `integer`、`boolean`、`string`，当前启用的全量测试通过。用例直接调用协议 handler，不经过消息传输。
- 代码：`script/feature/snapshot.lua` 的抽象类型展示。
- 状态：成立。

## S11 普通表动态键与字段写入

- 断言：普通表按动态整数或字符串键读取已知字段的可能值；顺序写入覆盖同一具体键的旧值，分支、循环和跳转中的不确定写入保留可能值。显式写入的 `nil` 保留，无法确定的别名写入使求值未完成；跨函数调用的写入副作用不在本阶段范围内。
- 证据：`test/vm/evaluation.lua`，覆盖动态键、别名、覆盖、`nil`、循环和 `goto`；`--test vm` 通过。
- 代码：`script/vm/ast.lua` 收集字段写入和读点作用域，`script/vm/field.lua` 合并普通表字段可能值。
- 状态：成立。

### 闭包共享局部表的动态下标

- 断言：两个独立闭包捕获同一未重绑的局部空表，另一个闭包可能向匹配的键写入非空值时，读取保留未知。普通表与经标准库 `setmetatable` 返回的空记录行为一致。
- 证据：`test/feature/diagnostic-vm.lua`。utility 的 `proxy.lua` 第 67、83、99 行原有两条判空和一条参数警告，修复后 `raw` 悬浮从 `nil` 变为 `any`。同类的 `remote-table.lua` 第 23 行也不再误报。
- 反例：读前清空同一键、同名局部表、仅清空、键类型不匹配、变量重绑、显式空记录和外层晚写仍保留判空警告。
- 循环回边：`test/feature/diagnostic-vm.lua` 中，另一闭包压栈、循环内先读再弹栈，修改前仅凭回边上的清空报告一次，修改后不再报告。utility 的 `recursive.lua` 第 58 行悬浮从 `nil` 变为 `any`。同一轮弹栈后再读仍报告，普通表与弱键表均覆盖。没有压栈写入的空表和显式可空元素数组分别保留判空检查。
- 待核对（open）：将共享栈、显式可空元素数组和从未填充的空表放入同一循环，用同一个栈长变量依次索引并在读取后清空三张表。`ce1262326` 与本次修改都只对可空数组报告，未检查空表元素。与上面的独立用例分开记录。
- 代码：`script/vm/field.lua`。

### 未注解的实例表交给外部后允许扩展（2026-12-25）

- 断言：直接赋给实例字段和经未重绑局部变量赋给字段的普通表，在外部读取缺失键时返回 `any`，字段状态为 `unknown`。同一个类的其他方法在建表后写入匹配键时，读值保留元素类型和推测空值。
- 证据：`test/vm/class-table.lua` 覆盖跨文件、局部别名、分步填充元素、模块导出、重发和释放求值缓存。`test/vm/field-key.lua` 覆盖动态与固定键、可空下标、来源撤回和不同键类型。`test/vm/class-factory.lua` 区分带有显式类型的基类字段与子类自己的未注解写入。
- 反例：当前方法重建容器或明确清空元素后读取仍为空值。表和字段的显式声明、元素类型明确可空时的判空、外层类未声明的成员仍按原规则检查。不同类的同名字段不混入候选。跨文件读取不能仅凭一次独立更新把所有元素视为相同类型，同一方法后续写入也不能改变旧值。
- 实测：DM44 的 GM.lua 第 3762 行 `cfg` 原为 `nil`，第 3768 行赋值时为 `never`。修改后分别为带推测空值的索引表和该索引表。第 3779 行与回调内第 3815 行仍带普通空值。
- 代码：`script/vm/class-table.lua`、`script/vm/field.lua`。按来源文件和隐式接收者绑定查找写入，不依赖用户库名称。
- 状态：外部查表已验证。循环内成对赋值后的关联是独立问题。

### 实例表的跨方法动态写入与固定下标（2026-12-25）

- 断言：同一实例的方法用动态下标填表，另一方法用固定下标读取时，匹配写入为元素提供类型，未命中只补推测空值。显式可空声明仍要求判空。
- 证据：`test/vm/field-key.lua` 的同一 VM 反复发布覆盖整数与字符串键、多个写入、布尔假值、部分字段未知、移除和恢复写入。`test/feature/diagnostic-vm.lua` 的 Bucket、Typed 和 Empty 区分循环填表、清空元素、显式可空与不同实例。
- 反例：当前方法重新建表或清空元素时仍得到空值。当前方法明确写入时按读点的值读取。键不相交、其他方法只写空值时，早期版本将读值视为空值，现按上述外部扩展规则返回未知类型。
- 代码：`script/vm/field.lua` 在固定下标缺少写入时收集同一容器的条件写入，部分字段求值失败的表构造式复用 `script/vm/table.lua` 的元素求值。
- 状态：定向测试通过。

### 同一方法先读后写实例缓存

- 证据：`test/feature/diagnostic-vm.lua` 中缓存的 refresh 用例。先读后写的动态下标原本误报，修复后保留 6 个反例。读前清空相同键、构造函数和当前方法都创建空表、另一个对象的同名字段、键类型不匹配、只写空值和显式可空元素仍报判空。
- 代码：`script/vm/field.lua`。同一方法晚写不作为当前可达写入。动态读点缺少实际元素时，匹配的晚写可以让空表的结果保持未知。表构造位置在当前方法内或当前读点必经同字段的新表赋值时不使用该证据。
- 实测：DM44 客户端 WingsEquipmentSystem.lua:199、WingsRefineSystem.lua:184、EquipUnsealSystem.lua:142。修复前原写法悬浮为 nil，副本将写入移入独立方法后为 any。修复后原写法在 Insiders 也为 any。给缓存显式声明可空元素后，直接判断完整条件能排除空值，先存入局部布尔变量再取反则仍保留空值。去掉该变量在分支内的重赋值仍如此。仅保存单个判空比较的结果，再按非空分支读取，无论按相等比较的假分支还是不等比较的真分支读取，三处仍都带有 nil。
- 状态：缓存读点成立。此处记录当时的验证结果，其他方法中仅有不相关写入或仅有空值写入的实例表后续改按外部扩展规则处理。局部布尔变量的取反关联单独验证。

## S12 注解记录动态键读取

- 断言：注解记录及其别名以动态字符串、`any` 和 `unknown` 键读取时合并具名字段；可选字段保留 `nil`，无匹配返回 `nil`，联合键分别读取并合并结果。
- 证据：`test/vm/evaluation.lua`。动态字符串键用例在修正前返回 `nil`；修正后 `--test vm` 通过。
- 代码：`script/vm/field.lua` 的记录字段读取，动态匹配复用 `matchesDynamicField`。
- 状态：成立。

## S13 注解记录交集

- 断言：注解记录的交集合并不同名字段，同名字段取类型交集；可选字段参与交集时保留符合两侧约束的 `nil`。别名、联合和嵌套记录沿相同规则处理，无法完成的递归交集返回未完成。
- 证据：`test/vm/evaluation.lua`。修改前 `{ x: 'x' } & { y: 'y' }` 的 `y` 返回 `nil`；修改后 `--test vm` 通过。
- 代码：`script/vm/annotation.lua` 的记录交集合并与递归保护。
- 状态：成立。

## S14 固定元组与注解记录交集

- 断言：固定元组与注解记录的交集同时保留数字槽与具名字段，两侧顺序不影响读取；动态键合并可能命中的值，两种形状均可参与现有泛型反推。涉及组合结果的交集若两侧元组槽不同则保持未完成。
- 证据：`test/vm/evaluation.lua`。修改前 `[1, 'second'] & { n: false }` 的 `n` 返回 `nil`；修改后 `--test vm` 通过。
- 代码：`script/vm/annotation.lua` 合并形状，`script/vm/field.lua` 查询数字槽和具名字段，`script/vm/type.lua` 保留两者的类型身份。
- 状态：成立。

## S15 形参读取取 `---@param` 声明类型

- 断言：函数体内读取带 `---@param` 注解的形参，得到该注解声明的类型；未注解形参读取仍为 `any`（签名条目没有值类型时按 `typeValue` 回退）。
- 证据：`test/vm/coder.lua`。修复前 `---@param u string` 的参数读值 `nil`（`complete=true`）；修复后 `--test vm` 通过。
- 代码：`script/vm/ast.lua` 的 `bindFunction` 记录形参所属函数与序号，`script/vm/signature.lua` 的 `evaluateParameter` 解析函数签名，`script/vm/semantic.lua` 的 `evaluateInitializer` 消费。
- 状态：成立。

## S16 `---@type` 按位置绑定多名 `local`

- 断言：`---@type A, B` 分别绑定 `local x, y` 的第一个和第二个变量；单类型只绑定第一个；注解覆盖右侧推断结果；循环体内首句注解同样生效。
- 证据：`test/vm/coder.lua`。修复前多值 `local` 完全跳过注解（`x` 读值 `nil` 或右侧推断值）；修复后 `--test vm` 通过。
- 代码：`script/vm/ast.lua` 的 `bindBlock` 按名字顺序与类型子节点顺序配对。
- 状态：成立。

## S17 函数体返回推断

- 断言：无 `---@return` 注解时，函数签名按函数体内每个 `return` 的位置求值并取并集（`return 1, 2` → `(1, 2)`；分支两个返回 → `(1 | 3, 2 | 4)`）；已有注解时不推断。推断跳过嵌套函数，递归函数靠 `graph.inferring` 防环；求值不完成时保持默认 `any`。
- 证据：`test/vm/coder.lua`。修复前未注解函数一律返回 `any`。
- 代码：`script/vm/signature.lua` 的 `inferFunctionReturns`（`declaredSignature` 用 `canInferReturns` 标记默认返回），`script/vm/semantic.lua` 的函数值求值路径。
- 状态：成立。

## S18 分支内的全局写入对外可见

- 断言：`do` 块与 `if`/`elseif`/`else` 分支内的全局写入，在之后的读取点都按最近写入求值（各分支各自可见）。
- 证据：`test/vm/coder.lua`。修复前分支内的写入被丢弃（只共享了 `environments`，未共享 `globalWrites`）。
- 代码：`script/vm/ast.lua` 的 `VM.Graph` 子图初始化共享 `globalWrites`。
- 状态：成立。

## S19 泛型 for 的元素类型

- 断言：`for x, y in next do` 与 `for x, y in pairs() do` 的循环变量取迭代函数返回的对应位置（`1`、`2`）；迭代值不是签名时保持未知。循环体内首槽排除停止迭代的 `nil`，保留 `false`；不以此收窄其他槽。
- 证据：`test/vm/coder.lua`（原行为修复前循环变量读值为 `nil`）；`test/vm/evaluation.lua` 断言首槽 `false | nil` 得到 `false`；`test/feature/diagnostic-vm.lua` 断言只报告可空的第二槽。
- 代码：`script/vm/ast.lua` 的 `bindFor` 记录 `loopVariables`（变量→迭代表达式与位置），`script/vm/signature-overload.lua` 的 `evaluateLoopVariable` 求值。
- 状态：成立；首槽修复后无探针项目报告 342 → 339。

## S20 `---@type` 作用于全局赋值目标

- 断言：`---@type fun(): (boolean, number)` 后 `F = xxx`，读取 `F` 得到该签名，`R1, R2 = F()` 按位置得 `boolean`、`number`；泛型函数类型按实参实例化（`fun<T>(x: T): T[]` → `1[]`）。多目标赋值时尾调用按显式右值个数偏移取返回位。
- 证据：`test/vm/coder.lua`。修复前全局赋值目标不绑定声明类型，读取与调用均不完成。
- 代码：`script/vm/ast.lua` 的 `bindBlock`（`declaredTypeKinds` 含 `cat-function`，赋值目标按位置绑定）与 `bindAssignment`（`position - valueCount + 1` 槽位），`script/vm/environment-field.lua` 的 `evaluateEnvironmentField` 优先返回声明类型。
- 状态：成立。

## S21 `---@generic` 声明式签名

- 断言：`---@generic T` 与 `---@param x T` / `---@return T[]` 组成的函数签名可实例化：`F(1)` 得 `1[]`；纯泛型形参按名字绑定，`T[]` 等复合类型延迟到实例化时按绑定求值。
- 证据：`test/vm/coder.lua`。修复前该形状求值不完成（泛型表为空且签名缺 `uri`）。
- 代码：`script/vm/signature.lua` 的 `declaredSignature` 收集 `cat-generic`/`cat-generics` 并按 `generic`/`expression` 构造槽位。
- 状态：成立。

## S22 裸全局引用随跨文件快照更新

- 断言：从默认共享环境的裸名写入或读取处查询，可找到同一 VM 的跨文件读写，包括只读文件；同名局部与独立 `_ENV` 不混入。`includeDeclaration=false` 排除写入。依赖文件发布新快照或撤销后，不再返回旧范围。
- 证据：`test/feature/references/init.lua`。实现前跨文件回归预期 3 处、实际 2 处；实现后引用套件通过。
- 代码：`script/vm/ast.lua` 收集裸名候选并用绑定图核验，`script/feature/references.lua` 从当前快照转换位置。
- 状态：成立；目标工程语义诊断基线不可测。

## S23 Custom Node 联合复用 VM 值语义

- 断言：包装和拆包保留显式 `nil`、`false` 与记录对象身份。联合展平并去重；同型记录保留双方字段来源，不改写输入。
- 证据：`test/vm/type-value.lua`。实现前缺包装入口；实现后 `--test vm.type-value` 通过。
- 代码：`script/vm/custom-node.lua` 的 `Custom.Node` 与 `script/vm/union.lua` 的 `VM.Union`。
- 扩展运算：交集和差集与注解复用同一套求值。交集得到的显式 `nil` 是完成结果；递归别名导致的未完成结果不转成 `nil` 类型，后续联合和差集也保持未完成。`test/vm/type-value.lua` 覆盖以上区别。
- 状态：成立；尚未接入别名回调，目标工程语义诊断基线不可测。

## S24 Custom 静态声明参与普通别名绑定

- 断言：自定义注释块的静态头登记为普通别名，同名同参量共同入选、不同参量不入选；文件局部别名不跨文件可见，替换或撤销快照使旧贡献失效。绑定不执行求值体。
- 证据：`test/parser/snapshot.lua`、`test/vm/type-value.lua`；解析、类型求值与全量测试通过。
- 代码：`script/parser/init.lua` 提取静态头，`script/parser/cats.lua` 生成别名快照，沿用 `script/vm/annotation.lua` 的匹配入口。
- 状态：成立；尚未执行自定义代码。

## S25 Custom 别名在显式启用的 VM 中按需求值

- 断言：静态别名绑定不执行求值体，启用后同参量普通别名和 Custom 结果合并。求值体只收到包装实参及字面量构造，不继承宿主全局环境；运行失败或返回非扩展节点保持未完成，显式 `nil` 仍可完成。替换快照后可求得新结果。
- 证据：`test/vm/type-value.lua` 覆盖 Union、零参、宿主全局和节点内部字段不可见、默认禁用、非法结果与快照换代。
- 代码：`script/vm/annotation.lua` 的别名展开，`script/vm/custom-node.lua` 的不透明包装，`script/vm/vm.lua` 的显式执行开关。
- 状态：成立；未加入资源限制、模块返回值或编辑器回调，外部语义诊断基线不可测。

## S26 模块返回值按调用文件解析并保留字段位置

- 断言：签名内别名按声明文件绑定，只读模块返回接口按调用文件解析；同名模块不串用。具名字段跳到当前模块快照中的来源，缺字段、过时快照、撤销和循环不返回旧位置。同名普通函数不触发模块查询。
- 证据：`test/feature/definition/init.lua`，定义套件覆盖 `require`、其他函数名、调用方目录、更新前后和循环。
- 代码：`script/vm/annotation.lua` 传入只读接口，`script/vm/signature.lua` 保留调用文件，`script/scope/scope.lua` 复用路径查找，`script/vm/semantic.lua` 查询当前快照。
- 状态：成立；目标工程语义诊断基线不可测。

## S27 标准库 require 默认推断首返回值

- 断言：未打开 Custom 执行开关的 Scope 能通过发布的 `package` 标准库快照推断 `require` 的首返回值。排除唯一匹配的调用文件；存在其他匹配时保留其字段值和定义。模块转发、循环和同名局部函数按各自语义处理。
- 证据：`test/feature/definition/init.lua`。原先默认工作区的跨文件结果预期 1 处、实际 0 处；接入后返回目标字段的精确位置。改写生成文件后不执行其回调，恢复原文后恢复推断；工作区自身的自定义别名也不执行。
- 代码：`meta/template/package.lua` 的标准库签名，`script/scope/scope.lua` 的生成文本核对，`script/vm/semantic.lua` 的模块返回值求值。
- 状态：成立；目标工程语义诊断基线不可测。

## S28 模块名编辑器行为绑定到可信库的别名声明

- 断言：`ModName` 是普通文件局部别名。feature 层按当前快照及别名节点查找回调，不按函数名或别名字符串分派；回调不接收宿主对象，不执行项目脚本。
- 证据：`test/feature/definition/init.lua` 覆盖内置声明、自定义函数、同名局部遮蔽、未注册同名别名、快照替换、调用方路径配置、自身排除及光标前缀替换；外部语义诊断基线不可测。

## S29 Custom 数组构造与逐成员映射

- 断言：Custom 求值体通过显式上下文构造数组。直接构造保留联合元素，逐成员映射才生成数组的联合；显式 `nil`、`false` 不丢失，递归输入或单个映射结果未完成时不返回部分结果。宿主全局和节点内部仍不可见。
- 证据：`test/vm/type-value.lua`。接入前单值数组用例在展开时未完成；接入后专项与当前启用的全量测试通过。
- 代码：`script/vm/annotation.lua` 注入上下文，`script/vm/custom-node.lua` 包装现有数组构造和联合运算。
- 状态：成立；目标工程语义诊断基线不可测。

## S30 Custom 字段变换保留定义来源

- 断言：`Partial<T>` 通过显式上下文把具名记录与类字段变为可选，保留字段值、原定义与继承覆盖选择，不改输入。替换或撤销类快照后不返回旧来源；不支持的形状和未完成字段不会变成空记录。
- 证据：`test/vm/type-value.lua`。接入前记录变换无法完成；接入后专项与当前启用的全量测试通过。
- 代码：`script/vm/field.lua` 枚举具名字段，`script/vm/annotation.lua` 提供不透明字段句柄并构造记录。
- 状态：成立；目标工程语义诊断基线不可测。

## S31 Custom 变换链划定联合分支范围

- 断言：`chain` 开启独立变换链，`every` 拆分联合，`result` 合并并返回普通节点。链内数组逐分支构造，链外数组以整个联合为元素；交集先求交，内外链互不影响，不能返回未收尾的链或部分成功的结果。
- 证据：`test/vm/type-value.lua`。接入前变换链用例未完成；接入后覆盖链内外数组、嵌套、交集、字段来源及未完成传播。
- 代码：`script/vm/custom-node.lua` 的变换链；字段枚举复用 `script/vm/field.lua`。
- 状态：成立；目标工程语义诊断基线不可测。

## S32 模块名跳转返回全部匹配

- 断言：`ModName` 按搜索顺序返回全部候选，排除调用文件；`Module<T>` 仍只取首个候选的返回值，授权不变。
- 证据：`test/feature/definition/init.lua`。新增用例原先只返回一个目标，接入后返回两个，首返回值仍来自首个目标。
- 状态：成立；目标工程语义诊断基线不可测。

## S33 Custom 只读类型查询随快照更新

- 断言：`lua.type` 按别名声明文件解析非参数化类型。缺失与显式 `nil` 区分；递归保持未完成，声明发布、替换与撤销后不复用旧结果。
- 证据：`test/vm/type-value.lua`。专项与全量测试通过；目标工程语义诊断基线不可测。

## S34 Custom 值段与定义段独立执行

- 断言：求值段的类型参数直接指向 `lua.args` 中同一节点。默认类型参数可引用前项。闭包保留捕获的参数，局部声明遮蔽同名参数，宿主名称不被覆盖。共享函数及其他分段不继承这些局部变量。
- 证据：`test/vm/custom-node.lua`、`test/feature/meta-editor.lua`。`test/lsp/stdio-completion.mjs` 两次打开内置工具文件，核对 `Lua.StringBytes` 的参数悬浮、方法补全和声明位置。

- 断言：同一别名的值段与定义段独立保存，字符串和注释中的标记不切段。动态值段可直接读取局部 `lua`；静态类型照常参与收窄。别名块内有同名共享函数时，求值和悬浮仍优先解析局部上下文。`c` 不再由宿主提供。见 `test/vm/custom-node.lua`、`test/feature/meta-editor.lua`。当前可信快照的定义段按顺序一次返回跳转目标，未授权、失败或无结果时不返回部分目标。
- 证据：`test/parser/snapshot.lua`、`test/vm/type-value.lua`、`test/vm/narrowing.lua`、`test/feature/definition/init.lua`。改前分段快照用例产生解析错误；接入后专项和全量测试通过。目标工程语义诊断基线不可测。

## S35 真值泛型与空返回路径

- 断言：`truly` 约束保留候选的真值部分，不确定的名义类型保持未完成；`never` 与其他类型合并时移除，独立时保留。返回包固定槽含 `never` 的路径不污染其他可能路径；变参尾槽可不存在。
- 证据：`test/vm/type-compatibility.lua`、`test/vm/type-value.lua`、`test/vm/evaluation.lua`、`test/feature/hover.lua`。修复通用重载筛选和表交集后，`test/feature/diagnostic-vm.lua` 的函数式及表式 `__index` 用例通过；目标工程语义诊断基线不可测。
- 状态：成立。

## S36 嵌套回调泛型与记录索引交集

- 断言：回调返回的函数签名可经记录字段反推泛型；记录与单侧索引表交集同时保留具名与索引字段。确定的结构重载优先于裸泛型，不匹配、未知字段及相互竞争的候选分别按对应规则处理。
- 证据：`test/vm/evaluation.lua`、`test/feature/hover.lua`、`test/feature/diagnostic-vm.lua`。目标工程语义诊断基线不可测。
- 状态：成立。

## S37 自定义类型节点的读取与复用

- 断言：固定元组的长度包括末尾空值。按下标取出的显式空值仍是节点，变参切片展开后保留各槽位。缺失与未知分别返回 `missing` 和 `unknown`。
- 反例：入口缓存保留上次创建的布尔节点。再次枚举该节点的字段时，若把失败标志写入创建节点时的上下文，本次别名会错误地得到完成结果。
- 证据：`test/vm/custom-node.lua`、`test/feature/meta-editor.lua`。`--test vm.custom-node` 和 `--test feature.meta-editor` 通过。
- 代码：`script/vm/custom-node.lua`、`script/vm/annotation.lua`、`script/metaprogram/editor.lua`。

## E1 求值期不失效：入口 lock、静默点批量 flush

- 断言：一次求值（值推导 / 遍历）从进入到结束期间**不生效任何缓存失效**；失效被推迟到该次求值结束
  （最外层 `exitEval` → `unlockCache` 锁归零）后**批量**生效。失效与求值交错会让节点换身份，
  基于身份的环保护随之失效（先例见 `classes.md` F25 的爆栈）。
- 旧引擎证据（Git `e9e6ab8fc`）：`test/node/eval-context.lua`（①嵌套求值共享可见、出栈回外层；②`withEval` 内抛异常后 ctx 栈清空；
  ③求值期内 `flushCache` 被推迟：期间缓存值不变、出栈后失效生效）
- 代码：`script/node/runtime.lua` 的 `enterEval/exitEval/evalContext/withEval`
  （ctx 栈**按协程隔离**：以 `coroutine.running()` 为键的弱键表 —— LS 的 task 会交错，单一栈会弹错协程的 ctx）；
  入口锁与 ctx 同在 `enterEval/exitEval` 里配对；`flushCacheNow` 加 test 断言「`cacheLocked > 0` 不得旁路」
- 落地范围（2026-09-30 收口，**已全覆盖**产出类型求值的入口）：`script/feature/diagnostic/file.lua`
  （按文件诊断的 task body）、`script/language-server/capability/language-features/` 下的
  `hover.lua` / `completion.lua` / `go-to-definition.lua` / `go-to-references.lua` /
  `go-to-implementation.lua`（在求值调用外各包一层，不重排缩进；`---@async` 贴在**调用**上、闭包不换行、
  结果经闭包外 `local` 带出）
- 包装位置断言：SHALL 落在 **capability 调用点**（`enterEval` 的锁与 ctx 栈按 `scope.rt`），
  SHALL NOT 下沉到 `ls.feature.*` 函数内部 —— 那会让测试与内部调用路径也隐含「求值期」语义
  （已落地的 5 处均为调用点包装，保持一致）
- 状态：成立（2026-09-30；全量 `--test` 与目标工程扫描下断言**零命中**）

## E2 per-eval 与 per-traversal 的环保护必须分开

- 断言：求值期的环保护分两类，**不能混**：
  - **per-traversal**（"这一次遍历别绕回同一节点"）：`simplify` / `each` / `every` / `isTableLike` 等
    的局部 `visited`（`ls.util.visited` 9 处、手写 `visited = visited or {}` 13 处、每次新建 8 处）。
    作用域就是"这一次调用"，**由各自内部维护**；接进 ambient ctx 会让同一次求值里第二个独立遍历
    吞掉合法的重复访问（`union:each/every` 的 `visited` 还是公开 API 参数）。
  - **per-eval**（"这一趟求值里这个环已处理过"）：跨节点互递归的那部分，放 ctx：
    身份键（`ctx.visited` / `ctx.inProgress`）与**结构签名键**（`intersection` 的
    `Node.Intersection.EvalState`）。
- 断言（结构键）：`intersection` 的环保护键是 `rawSignature(rawNodes)`，**节点被重建后依然有效**，
  SHALL NOT 换成身份键（身份会随重建失效，是本轮 147k 爆栈的诱因之一）。
- 旧引擎证据（Git `e9e6ab8fc`）：`test/node/eval-context.lua`；`intersection.lua` 的 `evalState`（有 ctx 用 ctx、无 ctx 退回模块级）；
  数字：目标工程 `[Intersection] values cycle detected` 日志数 2 → 2（未增）
- 代码：`script/node/node.lua`（`Node.ResolveContext` 增 `inProgress` / `intersection`）、
  `script/node/intersection.lua`（`Node.Intersection.EvalState` + `evalState`）
- 收编（2026-09-30，`ls.util.simplify` / `ls.util.visited`）：11 处完全同形的 `simplify` 覆盖体
  （`call/fcall/field/index/list/param_of/select/spread/subtract/ternary/variable`）各收敛成一行，
  另 2 处线程式手写守卫（`union:isTableLike`、`variable:hasAssignedField`）换用 `ls.util.visited`；
  两轮净 **-75 行**、目标工程 154（0/0）。**其余手写 `visited` 形态不同/作用域自足，不收编**
  （`class.lua` 按名去重、`completion/string.lua` 别名链、`node.lua` 链式循环、`runtime-helper.lua` 队列、
  `variable.lua` 的局部递归、`union.lua:124` 集合去重）
- 状态：成立（2026-09-30）

## E3 占位只放 ctx，不进缓存（只缓存完成态）

- 断言：同一节点重入时的「未完成态占位」SHALL 放在 `ctx.inProgress`（身份键，生命周期=一次求值期），
  SHALL NOT 写进 getter 缓存字段；占位作为结果返回时 `needCache = false`（只缓存完成态）。
  这样求值中途异常也不会把"半成品"永久留在缓存里。
- 历史证据（旧 tracer 已移除）：`test/node/eval-context.lua` 原即时写回用例；`test/node/tracer.lua` 的收窄/反推用例。
- 代码：`script/node/variable.lua` 的 `M.__getter.value`（唯一把占位写缓存字段的地方，已迁移；
  无 ctx 时退回旧写法保持行为一致）；`rt.PROVISIONAL` 仍作为**类型/识别标记**保留
  （`runtime.lua` 的 preset、`tracer.lua:387/441`、`union.lua:155/163` 的检查不动）
- 状态：成立（2026-09-30）；**未解决**：`Select.value` / `FCall.returns` 这类值节点的"早期结果被缓存"
  仍存在（见 `returns.md` F2 —— 那两条的 stale 值不在 `Variable.value`，本轮未顺带修掉）

## E5 外部诊断批扫必须与真实诊断调用点使用相同求值边界

- 断言：批扫按文件调用 ls.feature.diagnostic 时也需 withEval，避免求值中 currentValue 被 flush；边界放调用点，不下沉 feature。
- 旧引擎证据（Git `e9e6ab8fc`）：test/project/external-diagnostic.lua；test/feature/diagnostic/need-check-nil.lua 首两例（赋值键守卫/无守卫）；目标 main.lua:41，独立 probe string，但无边界批扫读 string | nil，currentValue 为空，重走后 string。
- 代码：批扫调用点 scope.rt:withEval；真实入口 feature/diagnostic/file.lua:refreshNow 既有同形包装。
- 实测：97 → 127 条，位置/code 差分打印移除 3 / 新增 17；main.lua:41、luadoc.lua:1080、library.lua:323 移除。总数与差分不一致尚需核实重复 key；新增中 completion.lua:848 有 func 真值守卫仍报 nil，parser/compile.lua:3411/3417 的 exp 由非 nil 构造或已守卫返回分支保证，属于候选引擎误报，不能归为合理真实新增。
- 新增 global.lua:276 的 name 确可 nil（getfield 分支缺少 setfield 分支既有的 if not name then return end），是合理暴露；vm/tracer.lua:188-194 的 obj 来自必有 base 或 assign，自身注解不含 nil，仍待求值取证。
- **2026-10-10 收口**：重复 key 已核实：原 97 条=65 个位置，新 127 条=79 个位置；8 个 assign-type-mismatch 坐标重复从各 5 条到 7 条，多重集合移除 3 / 新增 33，唯一位置移除 3 / 新增 17。批扫现在打印唯一位置并另列原始条数，不删除明细。
- **锁内语义写入实测**：先缓存 node.value=string | nil，再 setCurrentValue(string)，锁内仍读旧值，test/node/eval-context.lua 首例修复前失败。setCurrentValue 写入后仅清 self.value，普通 flushCache 的依赖级联仍延迟；修复后 string/nil 两次写入可见，普通失效延迟旧测试仍绿。
- 数字：锁定方案 127 → 117（移除 10 / 新增 0）；相对原无锁 97 → 117，唯一位置 65 → 69（移除 4 / 新增 8），剩余 parser 字段族候选误报另列 open。
- 已知反例：global.lua:276 真实 nil 风险在此修法后不再报；最小 `local name; if flag then name='x' end; consume(name)` 也漏报。根因入口为无初值 local 未在 flow 发 NIL（architecture 已记录），不应把这条消失当修复成果；本轮不扩大到初始化语义。
- 状态：成立（调用点与当前值写入已修；剩余字段族、未初始化局部漏报另列 open）

## E4 面板/诊断的缓存陷阱：跨文件改动不会让已缓存文件重算

- 断言：`vfile.diagnostic` 的结果按 `calculated && version == vfile.version` 命中缓存；
  改**别的文件**（如 `node.lua`）不会让已分析过的文件（如 `intersection.lua`）重算
  ⇒ 本仓库问题面板会出现**旧缓存告警**。排查面板时先确认是不是缓存，必要时 touch 该文件触发重算。
- 证据：2026-09-30 实测 —— 修好 `node.lua` 的 `---@field` 后 `intersection.lua` 仍报 `inject-field`，
  touch 该文件后消失；目标工程侧同一现象见[诊断实践纪要](../../../../docs/diagnostic-history.md)第二十四轮（缓存 30 条 vs 重算 63 条）
- 代码：`script/feature/diagnostic/file.lua` 的 `refreshNow`（缓存判断在 task 体内）
- 状态：成立（2026-09-30）

## 静态全局写入的最近来源（2026-12-12）

- 断言：相同 VM 代数内，没有该名候选写入的两个文件可共享各来源末次静态写入的节点。来源文件内部读点可能只能看见前一次写入，甚至看不到写入。通过环境别名的字段写入不能复用这份静态结果。
- 证据：`test/vm/cache.lua` 对比两个调用方、首个写入之前及两次写入之间，继续验证替换、移除和通过局部环境别名重新写入。见 `script/vm/ast.lua` 与 `script/vm/vm.lua`。

## 局部字段查询及环境写入（2026-12-29）

- `test/vm/cache.lua` 连续读取带有未解析调用的表时复用当前局部结果，发布编辑后取值从 1 变为 2。`test/vm/shared-field.lua` 中沙盒写入不影响共享表起点，签名写入共享环境后不再采用该起点。

## 父类、公开字段与回调转发的编辑提示

- 断言：同一父类方法由注解与工厂共同指向时，同位置同名形参可取得推测类型。两个不同的唯一公开键可在没有方法调用时确定类。回调转发保留可选参数的空值。
- 反例：两个独立实现、重复读取一个键、仅在填默认值时读取特征字段、别名写入和回调重复调用均不足以推测。先查诊断或先查悬浮时，原始未声明形参在诊断中均为 `any`。
- 证据：`test/feature/speculative-argument.lua`、`test/feature/speculative-member.lua`、`test/feature/speculative-callback-call.lua`。
- 代码：`script/vm/speculative-input.lua`、`script/vm/speculative-property.lua`、`script/vm/speculative-use.lua`、`script/vm/signature-context.lua`。

## 非字面量字符串初值

- `test/vm/integer-counter.lua` 先后正序和逆序求值循环内外的读取。字符串形参和返回字符串的函数都能为拼接循环提供 `string~` 初值证据。可空字符串反例未得到该提示。
- `script/vm/speculative-accumulator.lua` 在核对回边和操作数预算后才求初值。诊断仍跳过这条推测路径。

## 局部别名的跨文件静态写入

- 证据：`test/vm/global-class.lua` 的 Panel.options 用例。只发布一个原表和一个扩展文件即可复现，移除再重新发布扩展文件时，跨文件读取与补全同步变化。局部重绑、捕获改写或同名遮蔽时不传播。
- 代码：`script/vm/declarations.lua` 索引顶层静态候选，`script/vm/global-alias.lua` 按词法绑定核实来源，`script/vm/environment-field.lua` 按唯一根表合并。

## 目录模式按实际文件名匹配

- 断言：文件系统的 URI 保持原样，扫描与单文件检查使用解码一次的名称匹配模式。目录形态、下层忽略规则和回调路径仍按原 URI 查询。
- 反例：转义的字面方括号原来无法匹配 URI 编码的方括号。百分号自身被编码时不能再解码第二次。普通 glob 及字符范围继续按原语义匹配。拆分工程、子模块与声明包路径视为字面路径。
- 证据：`test/project/ignore.lua`、`test/project/addons.lua`。
- 代码：`script/scope/load.lua`、`script/tools/glob.lua`、`script/tools/uri.lua`。

## 工厂实例上的方法回调

- 证据：`test/vm/function-context.lua` 中给工厂实例定义具名方法的用例。实例初始化为调用时，点号与冒号定义都能从唯一字段签名取得形参。显式声明的首参可以与实例类型不同，嵌套函数捕获的隐式接收者沿用它。
- 反例：只取首参会把相容子类降成泛型父类。实际子类保留身份，其余形参仍按泛型父类实例化。实现自己的注解优先，缺字段和多个签名不推断接收者。
- 代码：`script/vm/signature-context.lua` 核对赋值目标，`script/vm/semantic-local.lua` 在隐式接收者读点核对实际继承和类型相容性。

## 用类型名指定回调签名

- 断言：反引号形参从字符串得到函数别名，另一形参直接使用该泛型时，匿名函数和单一调用的局部函数可按别名确定输入。交换位置和在另一文件中声明别名均能生效。
- 证据：#2355 首例在 4.0.11-preview 的参数为 `any`，修复后为 `string`。把它赋给整型变量时出现 `type-assign-mismatch`。见 `test/vm/function-context.lua` 与 `script/vm/signature-context.lua`。
- 反例：直接开启所有同名泛型的上下文时，动态名称和另一个整数回调也会给目标回调提供整数形参。限制为只有一个类型名来源后，该例与冲突名称都保留 `any`。显式形参注解仍优先。
- 边界：没有修改裸泛型的实参检查和返回推断。单独传入错误的回调返回值仍可能没有实参诊断；类型名和实际回调同时参与同一返回泛型时仍可能合并为 `any`。

## 具名形参接收变长输入

- 断言：函数实现用多个具名形参接收一个明确的普通变参时，每个位置均保留元素类型。
- 证据：#2556 的类方法在 4.0.11-preview 已获得尾部三个字符串形参。相同签名直接写在局部函数或函数表达式上时，第三、第四个形参却为 `nil`，读取其局部副本的方法会报 `type-need-check-nil`。复用 `signatureParameterAt` 后，声明、读点和悬浮均为 `string`，该警告消失。
- 反例：可空字符串变参仍需判空，整型变参访问字符串方法仍报不可索引。固定签名未覆盖的位置仍为空。显式形参注解和传入错误类型实参的检查保持原样。
- 入口：`script/vm/signature-function.lua`、`test/vm/callback-overload.lua`、`test/feature/diagnostic/nil-signature.lua`。

## 联合字段中的唯一回调签名（2027-01-02）

- 断言：给含一个明确函数分支和其他已知非函数分支的数组元素或字段传入函数时，形参声明和读取与直接实参同样取得签名。适用于类型别名、返回表及只读一次的局部回调。
- 反例：两份冲突签名、宽函数、任意或未知类型、未解析名称及其别名都不确定回调输入。其他已声明的普通类仍可排除。
- 实测：#2250 讨论中把匿名函数放入字符串与函数的联合数组，4.0.11-preview 的形参为 `any`，修正后为 `string`。交换成员、换为具名字段或整数索引表，结果一致。跨文件修改、移除和恢复类型时，三个回调的成员补全与参数诊断随之更新。
- 证据：`test/vm/constructor-callback.lua`、`test/vm/function-context.lua`、`test/feature/hover/constructor-callback.lua`。
- 代码：`script/vm/constructor-callback.lua`、`script/vm/signature-context.lua`。
- 状态：已验证。

## 同一入口按不同名称加载（2027-01-02）

- 证据：#3409。原帖的九个子模块使用顶层变长参数拼接名称。修复前从入口取 ImageButton 只得到 any，修复后和直接加载一样，能补全 render、跳转到 ImageButton.lua 并推断返回值 42。
- 对照：两个名称 ui 和 src.ui 指向同一入口，子模块分别提供 left 和 right。反向查询、先查看入口、先诊断或往返修改子模块后，两个调用方仍分别得到对应结果。普通路径加载没有名称，第二个变长参数不取模块名，嵌套函数独有的变长参数不引入按名缓存。
- 测试：`test/feature/module-name.lua`、`test/vm/module-table.lua`。实现见 `script/vm/semantic-module.lua` 与 `script/vm/value-cache.lua`。
