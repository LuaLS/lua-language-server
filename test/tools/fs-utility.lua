local fsu = require 'tools.fs-utility'

local source = fsu.dummyFS { ['file.txt'] = 'new' }
local contents = {}
local target = fsu.dummyFS(contents) / 'file.txt'

local created = fsu.fileCopy(source / 'file.txt', target)
lt.assertEquals(contents['file.txt'], 'new')
lt.assertEquals(created.add, { target:string() })

contents['file.txt'] = 'old'
local replaced = fsu.fileCopy(source / 'file.txt', target)
lt.assertEquals(contents['file.txt'], 'new')
lt.assertEquals(replaced.mod, { target:string() })

local failed = fsu.fileCopy(source / 'file.txt', target / 'child.txt')
lt.assertEquals(#failed.err, 1)
lt.assertEquals(#failed.add, 0)
lt.assertEquals(contents['file.txt'], 'new')

local removed = fsu.fileRemove(target)
lt.assertEquals(contents['file.txt'], nil)
lt.assertEquals(removed.del, { target:string() })
lt.assertEquals(#fsu.fileRemove(target).del, 0)
