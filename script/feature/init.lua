---@class Feature
ls.feature = {}

---@class Feature.Providers
ls.feature.provider = {}

require 'feature.source-node'
require 'feature.helper'
require 'feature.rename'
require 'feature.calls'
require 'feature.outline'
require 'feature.structure'

require 'feature.hover'
require 'feature.completion'
require 'feature.completion.luadoc'
require 'feature.definition'
require 'feature.metaprogram-id'
require 'feature.implementation'
require 'feature.references'
require 'feature.document-highlight'
require 'feature.diagnostic'
require 'feature.edits'
