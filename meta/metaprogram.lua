---@meta _

---@alias table<K, V> { [K]: V }

--- A type argument or a type constructed while evaluating an alias.
---@class Node
---@operator bor(Node): Node
---@operator band(Node): Node
---@operator sub(Node): Node
local Node = {}

--- Read a field or tuple slot. A missing key returns nil and `missing`; an indeterminate lookup returns nil and `unknown`.
---@param key string|integer|Node
---@return Node?, ('missing'|'unknown')?
function Node:get(key) end

--- Return the length of a tuple or a record with consecutive required numeric keys, or nil if unknown.
---@return integer?
function Node:len() end

--- Return the literal value when known. A nonliteral type has no literal value.
---@return string|number|boolean|nil
function Node:literal() end

--- Return the Lua type name, including `integer` for integers.
---@return string?
function Node:valueType() end

--- Mark the type as speculative so it can provide suggestions without imposing a constraint.
---@return Node
function Node:maybe() end

--- Read the underlying type without its fallback.
---@return Node?
function Node:raw() end

--- Iterate the fields available on this type.
---@return fun(): Field?
function Node:fields() end

--- Get a function's parameters as a tuple, including the method receiver.
---@return Node?
function Node:parameters() end

--- Slice a tuple or a dense numeric record using inclusive indices. Omit the last index to keep the rest.
---@param first integer
---@param last? integer
---@return Node?
function Node:slice(first, last) end

--- Keep the function signature or replace its return types and optionally omit the receiver.
---@param options? { omitReceiver?: boolean, returns: Node[] }
---@return Node?
function Node:signature(options) end

--- Use the base type for fields that are absent from this type.
---@param base? Node
---@param meta? Node
---@return Node?
function Node:fallback(base, meta) end

--- Get the attached metatable, or no node if it is unknown.
---@return Node?
function Node:metatable() end

--- Build an array type with this node as its element type.
---@return Node
function Node:array() end

--- Transform each member of a union and combine the results.
---@param callback fun(node: Node): Node
---@return Node
function Node:every(callback) end

--- Start a sequence of transformations on this node.
---@return Chain
function Node:chain() end

--- Add a field to a table created in this evaluation. Return false if the table cannot be changed.
---@param field Field
---@return boolean
function Node:addField(field) end

--- A field descriptor returned by a type node or constructed by the alias.
---@class Field
local Field = {}

--- Return a copy of the field marked optional.
---@return Field?
function Field:optional() end

--- Return a copy of the field marked required.
---@return Field?
function Field:required() end

--- Return a read-only copy of the field.
---@return Field?
function Field:readonly() end

--- Check whether the field name matches the given key type.
---@param key Node
---@return boolean
function Field:matchesKey(key) end

--- Transform a type in steps and read the final node with `result`.
---@class Chain
local Chain = {}

--- Split a union so subsequent operations apply to each branch.
---@return Chain
function Chain:every() end

--- Convert each current branch into an array type.
---@return Chain
function Chain:array() end

--- Transform each field. Return nil from the callback to omit a field.
---@param callback fun(field: Field): Field?
---@return Chain
function Chain:eachField(callback) end

--- Combine the current branches and return the resulting node.
---@return Node
function Chain:result() end

--- Build the result of a custom type alias from its arguments.
---@class AliasValue
---@field args table<string|integer, Node> # Access type arguments by name or by position, starting at one.
local AliasValue = {}

--- Create a node for a literal value, including nil.
---@param value string|number|boolean|nil
---@return Node?
function AliasValue.value(value) end

---@alias(local) AliasValue.BasicType
---| 'any' | 'unknown' | 'truly' | 'falsy' | 'never'
---| 'nil' | 'boolean' | 'string' | 'integer' | 'float' | 'number' | 'imaginary'
---| 'table' | 'function' | 'thread' | 'userdata' | 'lightuserdata' | 'cdata'

--- Look up a type name in the alias declaration's scope.
---@overload fun(name: AliasValue.BasicType): Node
---@param name string|Node|nil
---@return Node?
function AliasValue.type(name) end

--- Combine an ordered list of nodes into a tuple.
---@param nodes Node[]
---@return Node?
function AliasValue.tuple(nodes) end

--- Create a writable anonymous table for the current evaluation.
---@param entries? table<string, Node>
---@return Node?
function AliasValue.table(entries) end

--- Describe a named field with the specified type.
---@param name string
---@param node Node
---@return Field?
function AliasValue.field(name, node) end

--- Combine field descriptors into a record. Duplicate names are rejected.
---@param fields Field[]
---@return Node?
function AliasValue.record(fields) end

--- Resolve a module and get its first return type.
---@param name string|Node
---@return Node?
function AliasValue.moduleReturn(name) end

--- Read the first return type of a file without executing it.
---@param path string|Node
---@return Node?
function AliasValue.fileReturn(path) end

--- Read the return types of a file as a tuple without executing it.
---@param path string|Node
---@return Node?
function AliasValue.fileReturns(path) end

--- Older spellings of node and field operations.
---@class AliasCompatibility
local AliasCompatibility = {}

--- Read a named field. Prefer the get method on the node.
---@param base Node
---@param key string|Node
---@return Node?
function AliasCompatibility.member(base, key) end

AliasCompatibility.literal = Node.literal
AliasCompatibility.raw = Node.raw
AliasCompatibility.fallback = Node.fallback
AliasCompatibility.metatable = Node.metatable
AliasCompatibility.signature = Node.signature
AliasCompatibility.array = Node.array
AliasCompatibility.fields = Node.fields
AliasCompatibility.optional = Field.optional
AliasCompatibility.required = Field.required
AliasCompatibility.readonly = Field.readonly
AliasCompatibility.matchesKey = Field.matchesKey

--- Describe a value matched by this alias.
---@class AliasHover
---@field node? SourceNode # Source of the value, when available.
---@field text string # Text of the matched value.
local AliasHover = {}

--- Find matching modules and their documentation.
---@param name string
---@return Match[]
function AliasHover.findModules(name) end

--- Find matching files and their documentation.
---@param path string
---@return Match[]
function AliasHover.findFiles(path) end

--- Suggest values for this alias at the cursor.
---@class AliasCompletion
---@field node? SourceNode # Source of the value, when available.
---@field text string # Text of the matched value.
---@field prefix string # Text before the cursor to complete.
---@field kind table<string, integer> # Completion item kinds indexed by name.
local AliasCompletion = {}

--- Find module names matching a prefix.
---@param prefix string
---@return Match[]
function AliasCompletion.completeModules(prefix) end

--- Find file paths matching a prefix.
---@param prefix string
---@return Match[]
function AliasCompletion.completeFiles(prefix) end

--- Resolve navigation targets for this alias.
---@class AliasDefinition
---@field node? SourceNode # Source of the value, when available.
---@field text string # Text of the matched value.
local AliasDefinition = {}

--- Find module candidates for a definition request.
---@param name string
---@return Candidates
function AliasDefinition.findModules(name) end

--- Find file candidates for a definition request.
---@param path string
---@return Candidates
function AliasDefinition.findFiles(path) end

--- Convert a candidate into a definition target.
---@param candidate Candidate
---@return Definition
function AliasDefinition.definition(candidate) end

--- A collection of possible definition targets.
---@class Candidates
local Candidates = {}

--- Map each candidate to a definition target.
---@param callback fun(candidate: Candidate): Definition
---@return Definition[]
function Candidates:map(callback) end

--- An opaque handle to a module or file.
---@class Candidate

--- A definition target for the current request.
---@class Definition

--- A module or file matching the query.
---@class Match
---@field name? string # Module name used for completion.
---@field uri string # URI of the matching file.
---@field path string # Display path of the matching file.
---@field searcher? string # Search pattern that produced this match.
---@field documentation? Markdown # Formatted documentation for this match.

--- A source range valid for the current request.
---@class Range
local Range = {}

--- Return this source range.
---@return Range
function Range:range() end

--- A tag attached to a function declaration.
---@class Tag: Range
---@field text? string # Text following the tag name.

--- A source expression in a metaprogram callback.
---@class SyntaxNode
local SyntaxNode = {}

--- Get the known type of the expression.
---@return string?
function SyntaxNode:valueType() end

--- Read the known literal value of this expression.
---@return string|number|boolean|nil
function SyntaxNode:viewLiteral() end

--- Read the source text of this expression.
---@return string?
function SyntaxNode:viewCode() end

--- Get the range of this expression.
---@return Range
function SyntaxNode:range() end

--- Map an inclusive byte interval in the expression to a source range.
---@param first integer
---@param last integer
---@return Range?
function SyntaxNode:codeRange(first, last) end

--- Map a byte interval of the decoded string to its source range.
---@param first integer
---@param last integer
---@return Range?
function SyntaxNode:literalRange(first, last) end

--- Find the source of a known literal value.
---@return SyntaxNode?
function SyntaxNode:literalSource() end

--- Get the string node when the value is known to be a string.
---@return SyntaxNode?
function SyntaxNode:asString() end

--- Iterate over possible sources of the expression.
---@return fun(): SyntaxNode?
function SyntaxNode:each() end

--- Map each possible source and combine the returned nodes.
---@param callback fun(node: SyntaxNode): SyntaxNode
---@return SyntaxNode
function SyntaxNode:every(callback) end

--- A call matched by a diagnostic query.
---@class Call: SyntaxNode
local Call = {}

--- Read an argument by position or parameter name. A trailing call may supply several slots.
---@param key integer|string
---@return SyntaxNode?, integer?
function Call:arg(key) end

--- Returns the minimum and maximum argument counts. If the maximum is unknown, max is `math.huge`. Do not use it directly as a loop limit.
---@return integer, number
function Call:argCount() end

--- A function matched by its tag.
---@class TaggedFunction: SyntaxNode
local TaggedFunction = {}

--- Find the position of a named parameter.
---@param key string
---@return integer?
function TaggedFunction:paramIndex(key) end

--- A diagnostic submitted by the current callback.
---@class Diagnostic
local Diagnostic = {}

--- Attach a related location to the diagnostic.
---@param target Range
---@param message string
function Diagnostic:related(target, message) end

--- Read files visible to the declaring workspace.
---@class Workspace
local Workspace = {}

--- Read the text known to the server, including unsaved changes.
---@param path string
---@return string?
function Workspace:readServerText(path) end

--- Read the original bytes on disk without decoding.
---@param path string
---@return string?
function Workspace:readDiskBytes(path) end

--- The document being inspected.
---@class Document
---@field dir string # Directory containing the document.
---@field text string # Full text of the document.
local Document = {}

--- Create a range from two zero-based byte offsets. Invalid or out-of-bounds offsets return nil.
---@param start integer
---@param finish integer
---@return Range
function Document:range(start, finish) end

--- Utilities for manipulating paths.
---@class Path
local Path = {}

--- Join path components.
---@param base string
---@param ... string
---@return string
function Path.join(base, ...) end

--- Normalize a path.
---@param path string
---@return string
function Path.normalize(path) end

--- Get the parent directory.
---@param path string
---@return string
function Path.dirname(path) end

--- Get the final component of a path.
---@param path string
---@return string
function Path.basename(path) end

--- Get the file extension including the dot, or an empty string if there is none.
---@param path string
---@return string
function Path.extname(path) end

--- Check whether a path is absolute.
---@param path string
---@return boolean
function Path.isAbsolute(path) end

--- Formatted text for a hover or completion item.
---@class Markdown

--- Build formatted text from safe fragments.
---@class Markup
---@field links table<string, table> # Link handles declared by the current callback.
local Markup = {}

--- Create a plain text fragment.
---@param value string
---@return Markdown
function Markup.text(value) end

--- Create a bold text fragment.
---@param value string
---@return Markdown
function Markup.bold(value) end

--- Create an inline code fragment.
---@param value string
---@return Markdown
function Markup.code(value) end

--- Create a code block with an optional language.
---@param value string
---@param language? string
---@return Markdown?
function Markup.block(value, language) end

--- Join text and formatted fragments.
---@vararg string|Markdown
---@return Markdown
function Markup.concat(...) end

--- Link to a declared target.
---@param label string
---@param target table
---@return Markdown?
function Markup.link(label, target) end

--- Source of an alias argument.
---@class SourceNode
local SourceNode = {}

--- Get the zero-based byte interval of the argument, excluding the end offset.
---@return integer[]
function SourceNode:range() end

--- Read the original argument or a subrange of it.
---@param range? integer[]
---@return string?
function SourceNode:source(range) end

--- Map an inclusive byte interval in the decoded string back to the argument.
---@param first integer
---@param last integer
---@return integer[]?
function SourceNode:stringRange(first, last) end

--- Shared services available to metaprogram callbacks.
---@class Services
---@field workspace Workspace # Access workspace files.
---@field path Path # Utilities for manipulating paths.
---@field markdown Markup # Build formatted text from safe fragments.
---@field scriptDir string # Directory of the current script.
---@field cache table # Private cache for this entry, cleared when its snapshot changes.

--- Document information available in an alias.
---@class AliasDocument
---@field dir string # Directory containing the document.

--- Services available in an alias.
---@class AliasHost: Services
---@field document AliasDocument # The document being inspected.

--- Services available in an editor callback.
---@class Host: Services
---@field document Document # The document being inspected.

--- Queries for project diagnostics.
---@class Queries: Host
local Queries = {}

--- Iterate calls to functions carrying this tag.
---@param name string
---@return fun(): Call, Tag
function Queries.callsWithTag(name) end

--- Iterate calls matching this parameter type and get the argument position.
---@param name string
---@return fun(): Call, integer
function Queries.callsWithType(name) end

--- Iterate functions carrying this tag.
---@param name string
---@return fun(): TaggedFunction, Tag
function Queries.functionsWithTag(name) end

--- Iterate the return values of the current module.
---@return fun(): ModuleReturn
function Queries.moduleReturns() end

--- A source expression exported from a module.
---@class Export: SyntaxNode
---@field kind string # Syntax kind of the expression.
local Export = {}

--- Check whether this expression has documentation.
---@return boolean
function Export:hasDoc() end

--- Read the declared visibility, which defaults to public.
---@return string
function Export:visibility() end

--- Follow local references to the defining expression.
---@return ExportBinding?
function Export:binding() end

--- The expression bound to an exported name.
---@class ExportBinding: Export
---@field declaration? SyntaxNode # Local declaration of the exported name.
---@field moduleLevel boolean # Whether the expression belongs to the top level of the module.

--- A named field exported from a module.
---@class ExportField: Export
---@field name string # Field name.
---@field origin Export # Expression that introduced this field.
---@field key Range # Range of the field key.

--- The first expression of a module return statement.
---@class ModuleReturn: Export
local ModuleReturn = {}

--- Iterate the known named fields of a returned table.
---@return fun(): ExportField
function ModuleReturn:fields() end

--- Submit diagnostics and inspect the project.
---@class DiagnosticHost: Queries
local DiagnosticHost = {}

--- Report a diagnostic in the current document.
---@param range Range
---@param message string
---@return Diagnostic
function DiagnosticHost.push(range, message) end

--- Submit diagnostics for the current file.
---@class FileDiagnosticHost: Host
local FileDiagnosticHost = {}

--- Report a diagnostic in the current document.
---@param range Range
---@param message string
---@return Diagnostic
function FileDiagnosticHost.push(range, message) end

--- Information about the position requested by the editor.
---@class CursorHost: Host
---@field offset integer # Zero-based byte offset of the cursor.
---@field node? SyntaxNode # Source expression at the cursor, if any.

--- Provide hover information at the cursor.
---@class HoverHost: CursorHost
local HoverHost = {}

--- Add text or a formatted fragment to the hover.
---@param value string|Markdown
---@param range? Range
function HoverHost.push(value, range) end

--- Provide definition targets at the cursor.
---@class DefinitionHost: CursorHost
local DefinitionHost = {}

--- Add a definition target with an optional origin range.
---@param target Range
---@param origin? Range
function DefinitionHost.push(target, origin) end

--- Services available to shared functions depend on their caller.
---@class SharedHost: Queries
---@field offset integer # Zero-based byte offset of the cursor.
---@field node? SyntaxNode # Source expression at the cursor, if any.
