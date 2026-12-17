local guide = require 'parser.guide'

ls.feature.provider.definition(function (param, action)
    local ast = param.snapshot
    for _, source in ipairs(param.sources) do
        if ast.kind[source] == 'cat-diagnostic-name' then
            local name = ast.data[source]
            local start, finish = guide.getRange(ast, source)
            local names = require 'metaprogram.registry'.diagnosticNames(param.vm)
            for _, entry in ipairs(names[name] or {}) do
                action.push {
                    uri = entry.uri,
                    range = { entry.block.start, entry.block.finish },
                    originUri = param.uri,
                    originRange = { start, finish },
                }
            end
            return
        end
    end
end)
