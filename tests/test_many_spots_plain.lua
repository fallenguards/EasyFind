-- A row with more than 5 spots on the map shows each as a plain icon: no
-- glow, highlight box, bouncing arrow or blink (88 Solid Chests in
-- Stranglethorn were a wall of yellow: "it's too much when there's this many
-- items", 2026-12-09; his pick B: plain for all). 5 or fewer keep them all,
-- and one pin after a plain many-spot row glows again.
local H = require("Harness")

local function Read(path)
    local f = assert(io.open(H.ADDON_ROOT .. "/" .. path, "rb"))
    local src = f:read("*a"):gsub("\r\n", "\n")
    f:close()
    return src
end

local tests = {}

function tests.pastFiveSpots_eachIsPlain()
    local src = Read("MapSearch/Navigation.lua")
    H.assertTrue(src:find("MapSearch.PLAIN_OVER = 5", 1, true) ~= nil)
    H.assertTrue(src:find("local plain = #instances > MapSearch.PLAIN_OVER", 1, true) ~= nil)
    H.assertTrue(src:find("pin.glow:SetShown(not plain)", 1, true) ~= nil, "no glow")
    local s = assert(src:find("            if plain then\n", 1, true))
    local block = src:sub(s, s + 300)
    H.assertTrue(block:find("highlight:Hide()", 1, true) ~= nil, "no box")
    H.assertTrue(block:find("ind:Hide()", 1, true) ~= nil, "no arrow")
    H.assertTrue(block:find("pin.animGroup:Stop()", 1, true) ~= nil, "no blink")
end

function tests.onePinAfter_glowsAgain()
    local src = Read("MapSearch/Navigation.lua")
    H.assertTrue(src:find("waypointPin.glow:Show()\n    waypointPin.plainSpot = nil", 1, true) ~= nil)
end

function tests.theBlinkSwitch_leavesPlainSpotsStill()
    local src = Read("MapSearch/Pins.lua")
    H.assertTrue(src:find("if blinking and frame:IsShown() and not frame.plainSpot then", 1, true) ~= nil)
end

local pass, fail, failures = H.runSuite("ManySpotsPlain", tests)
return { pass = pass, fail = fail, failures = failures }
