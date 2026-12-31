-- Player-facing text the author had to correct, kept from coming back
-- (skill player-wording): no addon acting "on its own" (it never acts for
-- the player), no "from where you stand" (a GPS route starts anywhere), no
-- setting "turns it off", and no colons in What's New lines or the extension
-- lines past a store name's.
local H = require("Harness")

local function English()
    local L = {}
    local chunk = assert(loadfile(H.ADDON_ROOT .. "/Locales/enUS.lua"))
    chunk("EasyFind", { L = L })
    return L
end

local CHECKED = { "WHATSNEW_BODY", "WHATSNEW_EXT_CHAT_FMT", "WHATSNEW_EXT_MANY_FMT", "EXT_REMIND_FMT", "EXT_NUDGE_FMT",
    "EXT_NUDGE_SHORTEST_PATH_FMT", "EXT_NUDGE_MANY_FMT", "EXT_WINDOW_YOURS" }
-- " our ": the player cannot tell whose ("with our Extensions").
-- The list's view, not the player's: "keeps the rows", a pin that "wears" a ring.
local BANNED = { "on its own", "on their own", "by itself", "from where you stand", "turns it off", "turns them off",
    " our ", "keeps the rows", " wears ", "where it showed", "where it said", "where they said" }

local function Texts()
    local L = English()
    local out = {}
    for _, key in ipairs(CHECKED) do out[key] = L[key] end
    for key, value in pairs(L) do
        if key:find("^EXT_CARD_") then out[key] = value end
    end
    return out
end

-- The text a player reads: no color codes, no store names (their colon is theirs).
local function Plain(s)
    return (s:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("EasyFind: [%w' ]- Extension", "STORE"))
end

local tests = {}

function tests.noAddonActsForThePlayer_noStartLimit()
    local bad = {}
    for key, value in pairs(Texts()) do
        local lower = value:lower()
        for _, phrase in ipairs(BANNED) do
            if lower:find(phrase, 1, true) then bad[#bad + 1] = key .. ": \"" .. phrase .. "\"" end
        end
    end
    table.sort(bad)
    H.assertEq(table.concat(bad, "; "), "", "see skill player-wording")
end

-- The newest changelog entry too: a setting named without what to do to it
-- ("X in the settings turns it off") reads as its opposite.
function tests.theNewestChangelogEntry_too()
    local f = assert(io.open(H.ADDON_ROOT .. "/CHANGELOG.md", "rb"))
    local src = f:read("*a")
    f:close()
    local entry = assert(src:match("\n(## %[%d+%.%d+%.%d+%].-)\n%-%-%-"), "the newest entry")
    local bad = {}
    for _, phrase in ipairs(BANNED) do
        if entry:lower():find(phrase, 1, true) then bad[#bad + 1] = phrase end
    end
    H.assertEq(table.concat(bad, "; "), "", "see skill player-wording")
end

function tests.noColonsPastStoreNames()
    local bad = {}
    for key, value in pairs(Texts()) do
        for line in Plain(value):gmatch("[^\n]+") do
            if line:find(":", 1, true) then bad[#bad + 1] = key .. ": " .. line end
        end
    end
    table.sort(bad)
    H.assertEq(table.concat(bad, "\n"), "", "a colon only where the sentence cannot work without one")
end

-- Every English string: "addon", never "add-on"; an extension is never
-- called free (2026-12-09: "CUT THE HYPHEN! and no shit they're addons and
-- no shit they're free").
function tests.addonsNeverHyphened_extensionsNeverCalledFree()
    local bad = {}
    for key, value in pairs(English()) do
        if type(value) == "string" then
            local low = value:lower()
            if low:find("add-on", 1, true) or low:find("%f[%a]free%f[%A]") then bad[#bad + 1] = key .. ": " .. value end
        end
    end
    table.sort(bad)
    H.assertEq(#bad, 0, table.concat(bad, "\n"))
end

-- A setting named in a sentence is in quotes, in every language: a bare
-- label reads as part of the sentence. A bold or colored label is set apart.
local LOCALES = { "enUS", "deDE", "esES", "esMX", "frFR", "itIT", "koKR", "ptBR", "ruRU", "zhCN", "zhTW" }
local OPENERS = { '"', "*", "\194\171", "\226\128\158", "\226\128\156", "\227\128\140" }

local function Strings(locale)
    local L = {}
    local env = setmetatable({ GetLocale = function() return locale end }, { __index = _G })
    local chunk = assert(loadfile(H.ADDON_ROOT .. "/Locales/" .. locale .. ".lua", "t", env))
    chunk("EasyFind", { L = L })
    return L
end

-- A settings label by its English: two words or more, capitalized, no sentence.
local function LabelKeys(english)
    local keys = {}
    for key, value in pairs(english) do
        if key:find("^OPT_") and value:find(" ", 1, true) and value:match("^%u") and not value:find("[%%\n]")
            and not value:match("[%.%?!:]$") and not key:match("_TIP$") and not key:match("_TT$")
            and not key:match("_DESC$") then
            keys[#keys + 1] = key
        end
    end
    table.sort(keys)
    return keys
end

local function BareLabel(text, label)
    local from = 1
    while true do
        local first, last = text:find(label, from, true)
        if not first then return nil end
        local apart = text:sub(math.max(1, first - 10), first - 1):match("|c%x%x%x%x%x%x%x%x$") ~= nil
        for _, mark in ipairs(OPENERS) do
            if first > #mark and text:sub(first - #mark, first - 1) == mark then apart = true end
        end
        if not apart then return text:sub(math.max(1, first - 20), math.min(#text, last + 10)) end
        from = last + 1
    end
end

local function BareSetting(strings, keys, text)
    for _, key in ipairs(keys) do
        local label = strings[key]
        local bare = label and #label >= 6 and BareLabel(text, label)
        if bare then return key .. " in \"" .. bare .. "\"" end
    end
    return text:match("[Tt]oggle o[nf]f? %u[^\n]*")
end

-- The labels the English names are the ones looked for in each language: a
-- short label can be ordinary words in another.
function tests.aSettingNamed_isInQuotes_inEveryLanguage()
    local english = Strings("enUS")
    local keys = LabelKeys(english)
    H.assertTrue(#keys > 60, "the settings' labels")
    local bad = {}
    for _, locale in ipairs(LOCALES) do
        local strings = locale == "enUS" and english or Strings(locale)
        for textKey in pairs(Texts()) do
            local named = {}
            for _, key in ipairs(keys) do
                if english[textKey]:find(english[key], 1, true) then named[#named + 1] = key end
            end
            local found = strings[textKey] and BareSetting(strings, named, strings[textKey])
            if found then bad[#bad + 1] = locale .. " " .. textKey .. ": " .. found end
        end
    end
    table.sort(bad)
    H.assertEq(table.concat(bad, "\n"), "", "a setting named without quotes")
end

function tests.aSettingNamedInTheNewestChangelogEntry_too()
    local f = assert(io.open(H.ADDON_ROOT .. "/CHANGELOG.md", "rb"))
    local src = f:read("*a")
    f:close()
    local entry = assert(src:match("\n(## %[%d+%.%d+%.%d+%].-)\n%-%-%-"), "the newest entry")
    local english = Strings("enUS")
    H.assertEq(BareSetting(english, LabelKeys(english), entry) or "", "", "a setting named without quotes")
end

local pass, fail, failures = H.runSuite("PublicWording", tests)
return { pass = pass, fail = fail, failures = failures }
