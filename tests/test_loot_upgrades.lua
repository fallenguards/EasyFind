-- Loot's "iLvl Upgrades Only" (Search/LootUpgrade.lua): read nowhere until
-- 2026-12-05, so the switch did nothing. A loot row stays when its item at
-- the chosen difficulty beats the item level worn in its slot.
local H = require("Harness")

-- Items by id: inventory type and item level; worn: slot -> item id.
local function Load(items, worn)
    local env = H.newEnv()
    env.C_Item = {
        GetItemInventoryTypeByID = function(id) return items[id] and items[id].type or 0 end,
        GetDetailedItemLevelInfo = function(item)
            local id = type(item) == "string" and tonumber(item:match("item:(%d+)")) or item
            return items[id] and items[id].level
        end,
    }
    env.GetInventoryItemLink = function(_, slot) return worn[slot] and ("item:" .. worn[slot]) or nil end
    local ns = H.newNs(env)
    ns.Database = ns.Database or {}
    ns.Database.GetLootItemLink = function(_, d) return d.link end
    H.loadModule("Search/LootUpgrade.lua", env, ns)
    ns.LootUpgrade.Begin()
    return ns.LootUpgrade
end

local CHEST, RING, TRINKET = 5, 11, 12
local tests = {}

function tests.aHigherChest_stays_aLowerOneGoes()
    local items = { [1] = { type = CHEST, level = 200 }, [2] = { type = CHEST, level = 210 }, [3] = { type = CHEST, level = 190 } }
    local U = Load(items, { [5] = 1 })
    H.assertTrue(U.Is({ itemID = 2 }), "210 over the 200 worn")
    H.assertTrue(not U.Is({ itemID = 3 }), "190 under it")
end

function tests.aRing_beatsTheLowerOfTheTwoWorn()
    local items = { [1] = { type = RING, level = 200 }, [2] = { type = RING, level = 180 }, [3] = { type = RING, level = 190 } }
    local U = Load(items, { [11] = 1, [12] = 2 })
    H.assertTrue(U.Is({ itemID = 3 }), "190 over the 180 ring")
end

function tests.theChosenDifficultysLink_decides()
    local items = { [1] = { type = TRINKET, level = 200 }, [2] = { type = TRINKET, level = 190 }, [9] = { type = TRINKET, level = 220 } }
    local U = Load(items, { [13] = 1, [14] = 1 })
    H.assertTrue(U.Is({ itemID = 2, link = "item:9" }), "the heroic link's 220, not the base 190")
end

function tests.notGear_orNotLoadedYet_orAnEmptySlot_stays()
    local items = { [1] = { type = CHEST, level = 200 }, [4] = { type = 0, level = 1 }, [5] = { type = CHEST } }
    local U = Load(items, { [5] = 1 })
    H.assertTrue(U.Is({ itemID = 4 }), "a pattern or a mount: not worn")
    H.assertTrue(U.Is({ itemID = 5 }), "no item level yet")
    local empty = Load({ [6] = { type = 1, level = 5 } }, {})
    H.assertTrue(empty.Is({ itemID = 6 }), "nothing on the head")
end

local pass, fail, failures = H.runSuite("LootUpgrades", tests)
return { pass = pass, fail = fail, failures = failures }
