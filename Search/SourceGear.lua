local _, ns = ...

-- Every gear item with a source other than a boss, for extensions (API
-- action sources.gear): quest rewards and crafts the player's side gets,
-- world drops, then vendors' wares; built once a session, on the
-- extension's call.
local SourceGear = {}
ns.SourceGear = SourceGear

local Utils = ns.Utils
local L = ns.L
local pairs, type = Utils.pairs, Utils.type
local GetItemInfoInstant = C_Item and C_Item.GetItemInfoInstant
local GetItemNameByID = C_Item and C_Item.GetItemNameByID

local NOT_GEAR = { INVTYPE_BAG = true, INVTYPE_NON_EQUIP_IGNORE = true, INVTYPE_NON_EQUIP = true }
local equipLocs = {}
local list

local function IsGear(itemID)
    local loc = equipLocs[itemID]
    if loc == nil then
        local _, _, _, equipLoc = GetItemInfoInstant(itemID)
        loc = type(equipLoc) == "string" and equipLoc ~= "" and not NOT_GEAR[equipLoc] and equipLoc or false
        equipLocs[itemID] = loc
    end
    return loc ~= false
end

local function Name(itemID)
    local name = GetItemNameByID and GetItemNameByID(itemID)
    if type(name) == "string" and name ~= "" then return name end
    return ns.SourceData and ns.SourceData.ItemName(itemID) or nil
end

local function ByID(a, b) return a.itemID < b.itemID end

-- { itemID, name, equipLoc, kind ("quest", "crafted", "world", "dungeon", "sold"),
-- note, keywords, pvp, repFaction, repStanding, and questID, level, minLevel /
-- skill, rank / minLevel, maxLevel (the dropping creatures' levels) and
-- instanceID, side / npcID }, by item id.
function SourceGear.List()
    if list then return list end
    if not (GetItemInfoInstant and ns.RequestSourceData()) then return {} end
    list = ns.SourceData.Gear(IsGear) or {}
    local have = {}
    for i = 1, #list do have[list[i].itemID] = true end
    local Npcs = ns.Npcs
    local horde = UnitFactionGroup("player") == "Horde"
    local sold = Npcs and Npcs.SoldItems and Npcs.SoldItems(horde) or {}
    -- A ware behind the other side's reputation (Theramore's seals).
    local otherSide, RepSide = horde and "A" or "H", ns.SourceData.RepSide
    for itemID, npcID in pairs(sold) do
        if not have[itemID] and IsGear(itemID) and RepSide(itemID) ~= otherSide then
            local vendor = Npcs.NameOfID(npcID)
            list[#list + 1] = { itemID = itemID, kind = "sold", npcID = npcID, keywords = { vendor },
                                note = vendor and (L["SOURCES_SOLD_BY"] .. ": " .. vendor) or L["SOURCES_SOLD_BY"] }
        end
    end
    local Rep, Pvp = ns.SourceData.Rep, ns.SourceData.Pvp
    for i = 1, #list do
        local row = list[i]
        row.name, row.equipLoc = Name(row.itemID), equipLocs[row.itemID]
        row.pvp = Pvp(row.itemID) or nil
        row.repFaction, row.repStanding = Rep(row.itemID)
    end
    table.sort(list, ByID)
    return list
end

if ns.Caps and ns.Caps.sourceData then EasyFind.API.RegisterAction("sources", "gear", SourceGear.List) end
