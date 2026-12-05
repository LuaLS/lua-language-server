TEST_DIAGNOSTIC [[
---@class <?A : B?>
---@class <?B : C?>
---@class <?C : D?>
---@class <?D : A?>
]] { 'circle-doc-class', 'circle-doc-class', 'circle-doc-class', 'circle-doc-class' }
