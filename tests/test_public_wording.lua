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

local CHECKED = { "WHATSNEW_BODY", "WHATSNEW_EXT_CHAT_FMT", "EXT_REMIND_FMT", "EXT_NUDGE_FMT",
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

local pass, fail, failures = H.runSuite("PublicWording", tests)
return { pass = pass, fail = fail, failures = failures }
