-- Drops of WoW Forever's own dungeon creatures name their dungeon: Deep Flora
-- Bindings, The Drowned City's trash, had no instance part (the Forever
-- Leveling BiS extension's chat, 2026-12-07).
local H = require("Harness")

local function ItemString(itemID)
    local fh = assert(io.open(H.ADDON_ROOT .. "/Apps/Sources/Data_Forever.lua", "rb"))
    local text = fh:read("a")
    fh:close()
    return text:match("\n    %[" .. itemID .. "%] = \"([^\"]*)\"")
end

local tests = {}

function tests.drownedCityTrashDrop_namesTheDungeonAndItsLevels()
    local s = ItemString(286998)
    H.assertNotNil(s, "Deep Flora Bindings is in the data")
    H.assertNotNil(s:find("n2970:35%-42"), "The Drowned City at its levels: " .. s)
end

local pass, fail, failures = H.runSuite("ForeverInstanceDrops", tests)
return { pass = pass, fail = fail, failures = failures }
