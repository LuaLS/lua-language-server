local codes = {}
for name in pairs(require 'feature.diagnostic.syntax-messages') do
    codes['syntax-' .. name] = true
end
return codes
