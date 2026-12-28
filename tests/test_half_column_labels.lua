-- The settings window's half-width switches: a label past the column is
-- cut with dots. Every label there fits in every language: about 26 Latin
-- letters, a CJK or Hangul character counting two.
local H = require("Harness")

local LOCALES = { "enUS", "deDE", "esES", "esMX", "frFR", "itIT", "koKR", "ptBR", "ruRU", "zhCN", "zhTW" }
local ROOM = 26

local function Read(rel)
    local f = assert(io.open(H.ADDON_ROOT .. "/" .. rel, "rb"))
    local s = f:read("*a")
    f:close()
    return s
end

local function Width(text)
    local w = 0
    for _, cp in utf8.codes(text) do w = w + (cp >= 0x2E80 and 2 or 1) end
    return w
end

local tests = {}

function tests.everyHalfColumnLabel_fitsInEveryLanguage()
    local panel = Read("Apps/Options/OptionsPanel.lua")
    local keys = {}
    for key in panel:gmatch('L%["(OPT_[%u%d_]+)"%], L%["OPT_[%u%d_]+_TT"%], true, CHECK_COL_W%)') do keys[#keys + 1] = key end
    H.assertTrue(#keys >= 6, "the half-column switches found: " .. #keys)
    local over = {}
    for _, loc in ipairs(LOCALES) do
        local src = Read("Locales/" .. loc .. ".lua")
        for _, key in ipairs(keys) do
            local text = src:match('L%["' .. key .. '"%]%s*=%s*"([^"]*)"')
            H.assertTrue(text ~= nil, loc .. " has " .. key)
            if Width(text) > ROOM then over[#over + 1] = ("%s %s (%d): %s"):format(loc, key, Width(text), text) end
        end
    end
    H.assertEq(table.concat(over, "; "), "", "labels past the column")
end

local pass, fail, failures = H.runSuite("HalfColumnLabels", tests)
return { pass = pass, fail = fail, failures = failures }
