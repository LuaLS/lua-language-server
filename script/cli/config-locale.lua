local locales = require 'runtime.locales'
local messages = {}
for _, language in ipairs(locales.names) do
    local entries = {}
    for _, group in ipairs { 'setting', 'client' } do
        for key, text in pairs(locales.load(language, group)) do
            entries[key] = text
        end
    end
    local english = messages['en-us']
    if english then
        for key, text in pairs(english) do
            entries[key] = entries[key] or text
        end
    end
    messages[language] = entries
end
return messages
