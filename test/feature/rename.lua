TEST_FRAME([[
---@class Class.Base: Class.Registered
---@class Class.Registered

---@declareclass name: Class.Registered
---@param name string
function Declare(name) end

---@param obj Class.Registered
function flush(obj) end

---@param obj Class.Registered
function preset(obj) end

---@class Class.RegisteredExtra
local label = 'Class.Registered'
return label
]], function (_, uri, scope)
    local doc = assert(scope:getDocument(uri))
    local ast = assert(doc.ast)
    local name = 'Class.Registered'
    local offsets = {}
    local pos = 1
    for i = 1, 5 do
        pos = assert(doc.text:find(name, pos, true))
        offsets[pos-1] = true
        pos = pos + #name
    end
    ---@async
    local function rename(offset, replacement)
        local target = assert(ls.feature.rename.target(scope, ast, doc.text, offset))
        return ls.feature.rename.locations(scope, uri, target, replacement, ls.task.create())
    end
    for offset in pairs(offsets) do
        local edits = assert(rename(offset + 7, 'Class.Object'))
        lt.assertEquals(#edits, 5)
        local edited = {}
        for _, edit in ipairs(edits) do
            lt.assertEquals(edit.uri, uri)
            lt.assertEquals(edit.range[2] - edit.range[1], #name)
            edited[edit.range[1]] = true
        end
        lt.assertEquals(edited, offsets)
    end
    local declaration = assert(doc.text:find('Registered\n\n', 1, true))
    for _, invalid in ipairs { 'Class.Base', '.Object', 'Class.', 'Class..Object', 'Class.1', 'Class.Object()' } do
        assert(not rename(declaration, invalid), invalid)
    end
    assert(not rename(assert(doc.text:find('local label', 1, true)) + 6, 'Class.Object'))
end)
