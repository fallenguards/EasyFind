-- The quest pane and the map can have different scales.
local H = require("Harness")

local function Drop(qTop, qs, wTop, ws, tabScale)
    return (qTop * qs - wTop * ws) / tabScale - 28
end

local tests = {}

function tests.theDrop_isTheScreenGap_inTheTabsUnits()
    -- The pane 43.8 screen units under the frame's top, the tab at 0.9.
    local d = Drop((1000 - 43.8) / 0.9, 0.9, 1000 / 0.45, 0.45, 0.9)
    H.assertTrue(math.abs(d - (-43.8 / 0.9 - 28)) < 1e-6, "just under the pane's top, whatever the frame's scale")
end

function tests.placeTab_convertsBothTopsToTheScreen()
    local f = assert(io.open("MapSearch/MapTab.lua", "rb"))
    local src = f:read("*a")
    f:close()
    H.assertTrue(src:find("(qTop * qmf:GetEffectiveScale() - wTop * wmf:GetEffectiveScale()) / backTab:GetEffectiveScale()",
        1, true) ~= nil)
    H.assertTrue(src:find("qTop - wTop - 28", 1, true) == nil, "never the raw difference")
end

local pass, fail, failures = H.runSuite("MapTabPlace", tests)
return { pass = pass, fail = fail, failures = failures }
