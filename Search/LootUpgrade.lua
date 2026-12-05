-- Loot's "iLvl Upgrades Only" (EasyFind.db.lootUpgradesOnly, where the
-- client has item levels: Caps.itemLevel): a row stays when its item, at
-- the chosen difficulty, beats the item level worn in its slot.
local _, ns = ...

local LootUpgrade = {}
ns.LootUpgrade = LootUpgrade

local GetInventoryItemLink, wipe, C_Item = GetInventoryItemLink, wipe, C_Item

-- Each inventory type's equipment slots: a ring or a trinket beats the
-- lower of its two, a one-hander the lower hand.
local SLOTS = {
    [1] = { 1 }, [2] = { 2 }, [3] = { 3 }, [5] = { 5 }, [20] = { 5 }, [6] = { 6 }, [7] = { 7 }, [8] = { 8 },
    [9] = { 9 }, [10] = { 10 }, [11] = { 11, 12 }, [12] = { 13, 14 }, [13] = { 16, 17 }, [14] = { 17 },
    [15] = { 16 }, [16] = { 15 }, [17] = { 16 }, [21] = { 16 }, [22] = { 17 }, [23] = { 17 }, [26] = { 16 },
}
LootUpgrade.SLOTS = SLOTS

local worn = {}   -- slot -> item level worn, read once a search

local function Level(item)
    if not (item and C_Item and C_Item.GetDetailedItemLevelInfo) then return nil end
    return (C_Item.GetDetailedItemLevelInfo(item))
end

local function Worn(slot)
    local level = worn[slot]
    if level == nil then
        local link = GetInventoryItemLink and GetInventoryItemLink("player", slot)
        level = link and Level(link) or 0
        worn[slot] = level
    end
    return level
end

-- A new search: what is worn is read again.
function LootUpgrade.Begin()
    wipe(worn)
end

-- False only when the row's item is known not to beat what is worn: gear
-- the client has not loaded yet, and loot that is not worn, stay.
function LootUpgrade.Is(d)
    local itemID = d.itemID
    if not (itemID and C_Item and C_Item.GetItemInventoryTypeByID) then return true end
    local slots = SLOTS[C_Item.GetItemInventoryTypeByID(itemID)]
    if not slots then return true end
    local Database = ns.Database
    local level = Level(Database and Database.GetLootItemLink and Database:GetLootItemLink(d) or itemID)
    if not level then return true end
    local lowest
    for i = 1, #slots do
        local w = Worn(slots[i])
        if not lowest or w < lowest then lowest = w end
    end
    return level > lowest
end
