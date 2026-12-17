# 设计：平移快照 VM 实现

`require 'vm'` 仍是入口。原快照目录下的实现平移至 `script/vm/`，加载顺序、`ls.snapshot`、类名和测试选择器保持不变。
