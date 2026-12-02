local harness = require 'test.lsp.harness'

require 'language-server.capability.workspace.did-change-configuration'

-- LSP 协议回归：能力注册与服务器入口与功能语义无关，独立于 feature 测试保留
assert(harness.invoke ~= nil)
assert(ls.capability.registered['workspace/didChangeConfiguration'] ~= nil)

local languageServer = require 'language-server.language-server'
assert(type(languageServer.create) == 'function')
