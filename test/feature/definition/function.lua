TEST_DEF [[
function <!x!> () end
<?x?>()
]]

TEST_DEF [[
local function <!x!> () end
<?x?>()
]]

TEST_DEF [[
local x
local function <!x!> ()
    <?x?>()
end
]]

TEST_DEF [[
local <!x!>
<!function x()
end!>
<?x?>()
]]

TEST_DEF [[
local <!f!> = function () end
<?f?>()
]]

TEST_DEF [[
A = {}
A.<!run!> = function() end
A.<?run?>()
]]

TEST_DEF [[
local t = {}
t.<!run!> = function() end
t.<?run?>()
]]

TEST_DEF [[
local <!handler!>
handler = <!function() end!>
<?handler?>()
]]
