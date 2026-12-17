require 'scope'
require 'config'
require 'filesystem'
require 'vm'
require 'file'
require 'feature'

require 'language-server.capability'
require 'language-server.progress'
require 'language-server.idle'
require 'language-server.status'

require 'language-server.capability.lifecycle-messages.initialize'
require 'language-server.capability.lifecycle-messages.shutdown'
require 'language-server.capability.lifecycle-messages.exit'
require 'language-server.capability.lifecycle-messages.initialized'
require 'language-server.capability.lifecycle-messages.cancel-request'

require 'language-server.capability.document-synchronization.did-open-text-document'
require 'language-server.capability.document-synchronization.did-change-text-document'
require 'language-server.capability.document-synchronization.did-save-text-document'
require 'language-server.capability.document-synchronization.did-close-text-document'

require 'language-server.capability.workspace.did-change-configuration'
require 'language-server.capability.workspace.work-done-progress-cancel'
require 'language-server.capability.workspace.did-rename-files'

require 'language-server.capability.language-features.go-to-definition'
require 'language-server.capability.language-features.go-to-type-definition'
require 'language-server.capability.language-features.document-highlight'
require 'language-server.capability.language-features.go-to-declaration'
require 'language-server.capability.language-features.go-to-implementation'
require 'language-server.capability.language-features.go-to-references'
require 'language-server.capability.language-features.hover'
require 'language-server.capability.language-features.completion'
require 'language-server.capability.language-features.diagnostic'
require 'language-server.capability.language-features.actions'
require 'language-server.capability.language-features.rename'
require 'language-server.capability.language-features.calls'
require 'language-server.capability.language-features.formatting'
require 'language-server.capability.language-features.outline'

require 'language-server.capability.private.status'
require 'language-server.capability.private.inspect'
require 'language-server.capability.private.api'

local server = require 'language-server.language-server'

return server
