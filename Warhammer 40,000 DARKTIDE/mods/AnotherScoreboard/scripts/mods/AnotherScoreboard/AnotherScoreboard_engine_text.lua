-- The game's own text for a localization key, or nil when it has none. Localize does not raise for a
-- missing key: it returns "<unlocalized ...>", which must never be shown as a name.
return function(key)
    if type(key) ~= "string" or key == "" or not Localize then return nil end

    local text = Localize(key)
    if type(text) ~= "string" or text == "" or string.sub(text, 1, 12) == "<unlocalized" then return nil end

    return text
end
