TEST_DIAGNOSTIC [[
---@field <?x Class?>
]] { 'doc-field-no-class' }

TEST_DIAGNOSTIC [[
---@class Class

---@field <?x Class?>
]] { 'doc-field-no-class' }
