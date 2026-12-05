test.scope.config:set(test.rootUri, 'Lua.diagnostics.neededFileStatus', { ['global-element'] = 'Any' })

TEST_DIAGNOSTIC [[
GLOBAL1 = "allowed"
<?global2?> = "not allowed"
<?GLOBAL3?> = "not allowed"
]] { 'global-element' }

test.scope.config:set(test.rootUri, 'Lua.diagnostics.neededFileStatus', nil)
