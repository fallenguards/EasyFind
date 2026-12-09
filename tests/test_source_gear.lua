-- The sources gear action (Search/SourceGear.lua, SourceData.Gear): every
-- gear item with a source other than a boss, for extensions. The Forever
-- Leveling BiS extension's @bis missed quest, crafted and vendor gear
-- (2026-12-01): its pool was boss drops alone.
local H = require("Harness")

local SPELLS = { [3908] = "Tailoring" }
-- Red Linen Shirt (Red Linen Goods, and Tailoring), Reinforced Linen Cape
-- (Tailoring), Brown Linen Pants (Tailoring), a vendor's boots and bread.
local SHIRT, CAPE, PANTS, BOOTS, BREAD = 2575, 2580, 4343, 999991, 999992
-- Gloves of Holy Might: a world drop, creatures of level 39 to 47.
local GLOVES = 867
-- Thoughtcast Boots: Razorfen Downs' trash; Prison Shank: The Stockade's rare.
local THOUGHTCAST, SHANK = 10578, 2941
-- Highlander's Chain Girdle: the League of Arathor's, an Alliance reputation.
local GIRDLE = 20043
local LOCS = { [SHIRT] = "INVTYPE_BODY", [CAPE] = "INVTYPE_CLOAK", [PANTS] = "INVTYPE_LEGS", [BOOTS] = "INVTYPE_FEET",
               [GLOVES] = "INVTYPE_HAND", [THOUGHTCAST] = "INVTYPE_FEET", [SHANK] = "INVTYPE_WEAPON",
               [GIRDLE] = "INVTYPE_WAIST" }
local ENGLISH = {
    SOURCES_QUEST_REWARD = "Quest reward", SOURCES_LEVEL_FMT = "level %d", SOURCES_CRAFTED_FMT = "Crafted: %s",
    SOURCES_SOLD_BY = "Sold by", SOURCES_WORLD_DROP = "World drop", SOURCES_LEVELS_FMT = "Creatures of level %d to %d",
}

local function Load(opts)
    opts = opts or {}
    local env = H.newEnv()
    local ns = H.newNs(env)
    local st = { asked = 0, actions = {} }
    env.EasyFind = { _ns = ns, API = { RegisterAction = function(id, name, fn) st.actions[id .. "." .. name] = fn end } }
    ns.Caps = { era = true, sourceData = true }
    ns.L = setmetatable({}, { __index = function(_, k) return ENGLISH[k] or k end })
    env.C_Spell = { GetSpellName = function(id) return SPELLS[id] end }
    env.C_Map = { GetMapInfo = function(m) return { name = "Map " .. m } end }
    env.C_QuestLog = { GetTitleForQuestID = function() return nil end }
    env.C_Item = {
        GetItemInfoInstant = function(id) return id, "Armor", "Cloth", LOCS[id] or "" end,
        GetItemNameByID = function(id) return id == BOOTS and "Swift Boots" or nil end,
    }
    env.UnitFactionGroup = function() return opts.faction or "Alliance" end
    local own = {}
    for _, f in ipairs({ "Sources.lua", "Data_Era.lua" }) do
        assert(loadfile(H.ADDON_ROOT .. "/Apps/Sources/" .. f, "t", env))("EasyFind_Sources", own)
    end
    ns.RequestSourceData = function() st.asked = st.asked + 1 return true end
    ns.FOREVER_INSTANCES = { { id = 129, n = "Razorfen Downs", m = 1441 }, { id = 34, n = "Stormwind Stockade", m = 1453 } }
    ns.MapSearch = { PlaceFaction = function(place) return place.mapID == 1453 and "Alliance" or nil end }
    ns.Npcs = {
        SoldItems = function(horde) st.horde = horde return { [SHIRT] = 1, [BOOTS] = 2, [BREAD] = 2, [GIRDLE] = 3 } end,
        NameOfID = function(id) return id == 2 and "Kira Songshine" or "Someone" end,
    }
    H.loadModule("Search/SourceGear.lua", env, ns)
    return ns.SourceGear, st
end

local function ByItem(list)
    local out = {}
    for _, row in ipairs(list) do out[row.itemID] = row end
    return out
end

local tests = {}

function tests.questsCraftsAndVendors_eachGearItemOnce()
    local Gear, st = Load()
    local list = Gear.List()
    local by = ByItem(list)
    H.assertEq(by[SHIRT].kind, "quest", "a quest reward before its craft")
    H.assertEq(by[SHIRT].note, "Quest reward: Red Linen Goods, level 9")
    H.assertEq(by[SHIRT].questID, 83)
    H.assertEq(by[SHIRT].level, 9)
    H.assertEq(by[SHIRT].minLevel, 4, "the level the quest asks")
    H.assertEq(by[SHIRT].keywords[1], "Red Linen Goods")
    H.assertEq(by[SHIRT].equipLoc, "INVTYPE_BODY")
    H.assertEq(by[CAPE].kind, "crafted")
    H.assertEq(by[CAPE].note, "Crafted: Tailoring 60")
    H.assertEq(by[CAPE].skill, 197)
    H.assertEq(by[CAPE].rank, 60)
    H.assertEq(by[PANTS].note, "Crafted: Tailoring 30")
    H.assertEq(by[BOOTS].kind, "sold")
    H.assertEq(by[BOOTS].note, "Sold by: Kira Songshine")
    H.assertEq(by[BOOTS].npcID, 2)
    H.assertEq(by[BOOTS].name, "Swift Boots", "the client's name")
    H.assertNil(by[BREAD], "no gear")
    local shirts = 0
    for _, row in ipairs(list) do if row.itemID == SHIRT then shirts = shirts + 1 end end
    H.assertEq(shirts, 1, "its vendor adds no second row")
    for i = 2, #list do H.assertTrue(list[i - 1].itemID < list[i].itemID, "by item id") end
    H.assertEq(st.horde, false, "the vendors the player's faction may deal with")
end

-- World drops too: the Forever Leveling BiS window's shoulder pick for a
-- level 32 priest was one, and @bis had none to choose from (2026-12-02).
function tests.worldDrops_withTheDroppingCreaturesLevels()
    local Gear = Load()
    local row = ByItem(Gear.List())[GLOVES]
    H.assertNotNil(row, "a world drop is gear from a source")
    H.assertEq(row.kind, "world")
    H.assertEq(row.minLevel, 39)
    H.assertEq(row.maxLevel, 47)
    H.assertEq(row.note, "World drop: Creatures of level 39 to 47")
    H.assertEq(row.equipLoc, "INVTYPE_HAND")
end

-- Creatures inside an instance drop it (trash, rares): the Forever Leveling
-- BiS extension's dungeon section had none of them (2026-12-05).
function tests.instanceDrops_withTheInstanceAndItsCreaturesLevels()
    local Gear = Load()
    local by = ByItem(Gear.List())
    local boots = by[THOUGHTCAST]
    H.assertNotNil(boots, "a dungeon's trash drop is gear from a source")
    H.assertEq(boots.kind, "dungeon")
    H.assertEq(boots.instanceID, 129)
    H.assertEq(boots.minLevel, 34)
    H.assertEq(boots.maxLevel, 40)
    H.assertEq(boots.note, "Razorfen Downs: Creatures of level 34 to 40")
    H.assertEq(boots.keywords[1], "Razorfen Downs")
    H.assertNil(boots.side, "its door is in no side's capital")
    H.assertEq(by[SHANK].side, "A", "The Stockade's door is in Stormwind")
end

-- A vendor the Horde may deal with sold Theramore's seals to a Horde
-- character (the BiS chat, 2026-12-05): a ware behind the other side's
-- reputation is left out.
function tests.otherSidesReputationWares_leftOut()
    local Gear = Load({ faction = "Horde" })
    H.assertNil(ByItem(Gear.List())[GIRDLE], "the League of Arathor's girdle is no Horde ware")
    Gear = Load()
    H.assertEq(ByItem(Gear.List())[GIRDLE].kind, "sold", "an Alliance character still has it")
end

-- A battleground faction's ware is PvP's, with the reputation it asks
-- (Forever Leveling BiS files them under PvP, off by default: Advisor's Ring,
-- the Warsong Outriders', 2026-12-08); a plain vendor's is neither.
function tests.pvpAndReputation_onTheRows()
    local Gear = Load()
    local by = ByItem(Gear.List())
    H.assertTrue(by[GIRDLE].pvp, "the League of Arathor sits under Alliance Forces")
    H.assertEq(by[GIRDLE].repFaction, 509)
    H.assertTrue(by[GIRDLE].repStanding >= 5 and by[GIRDLE].repStanding <= 8, tostring(by[GIRDLE].repStanding))
    H.assertNil(by[BOOTS].pvp)
    H.assertNil(by[BOOTS].repFaction)
end

function tests.builtOnce_onTheFirstCall()
    local Gear, st = Load()
    H.assertEq(st.asked, 0, "nothing read at load")
    local first = Gear.List()
    H.assertTrue(Gear.List() == first)
    H.assertEq(st.asked, 1)
end

function tests.registeredAsTheSourcesGearAction()
    local Gear, st = Load()
    H.assertTrue(st.actions["sources.gear"] == Gear.List)
end

-- ==== WoW Forever's facts on each row ===========================================
-- What the Forever Leveling BiS extension weighs a source by (2026-12-09):
-- the item's quality, binding and set, a quest's kind and who may take it,
-- a vendor's zone level and the races born there. Every item counts as gear
-- here; the vendors' wares are ids of no real item, so only their vendor
-- speaks.

-- Vendors: Corina Steele (Goldshire, Elwynn Forest), Thurman Mullby
-- (Stormwind), Durnan Furcutter (Dun Morogh), Destin Thriceforged (Zephras
-- Isle, where the Skyborne begin), William MacGregor (Westfall).
local CORINA, THURMAN, DURNAN, DESTIN, WILLIAM = 54, 1285, 836, 251364, 1668
local SOLD = { [999981] = CORINA, [999982] = THURMAN, [999983] = DURNAN, [999984] = DESTIN, [999985] = WILLIAM }
local HUMAN, DWARF, NIGHT_ELF, GNOME = 1, 3, 4, 7
local WARRIOR, PRIEST = 1, 5
local function bit(id) return 2 ^ (id - 1) end

local function LoadForever(faction, strip)
    local env = H.newEnv()
    local ns = H.newNs(env)
    env.EasyFind = { _ns = ns, API = { RegisterAction = function() end } }
    ns.Caps = { forever = true, sourceData = true }
    ns.L = setmetatable({}, { __index = function(_, k) return ENGLISH[k] or k end })
    env.C_Spell = { GetSpellName = function(id) return SPELLS[id] end }
    env.C_Map = { GetMapInfo = function(m) return { name = "Map " .. m } end }
    env.C_QuestLog = { GetTitleForQuestID = function() return nil end }
    env.C_Item = {
        GetItemInfoInstant = function(id) return id, "Armor", "Cloth", "INVTYPE_CHEST" end,
        GetItemNameByID = function() return nil end,
    }
    env.UnitFactionGroup = function() return faction end
    local own = {}
    for _, f in ipairs({ "Sources.lua", "Data_Forever.lua" }) do
        assert(loadfile(H.ADDON_ROOT .. "/Apps/Sources/" .. f, "t", env))("EasyFind_Sources", own)
    end
    if strip then ns.SOURCE_DATA.gear, ns.SOURCE_DATA.questLimits, ns.SOURCE_DATA.vendors = nil, nil, nil end
    ns.RequestSourceData = function() return true end
    ns.FOREVER_INSTANCES = {}
    ns.MapSearch = { PlaceFaction = function() return nil end }
    ns.Npcs = { SoldItems = function() return SOLD end, NameOfID = function() return "Someone" end }
    H.loadModule("Search/SourceGear.lua", env, ns)
    return ns.SourceGear.List()
end

function tests.forever_questRows_theirKindClassesAndRaces()
    local by = ByItem(LoadForever("Alliance"))
    -- Slick Deviate Leggings: Deviate Hides, a Wailing Caverns quest.
    local leggings = by[6480]
    H.assertEq(leggings.questID, 1486)
    H.assertTrue(leggings.dungeonQuest, "filed as a Dungeon quest")
    H.assertNil(leggings.reqClass, "any class")
    H.assertNil(leggings.reqRace, "any race")
    -- Whirlwind Axe: Whirlwind Weapon, warriors only.
    H.assertEq(by[6975].questID, 1792)
    H.assertEq(by[6975].reqClass, bit(WARRIOR))
    H.assertNil(by[6975].dungeonQuest)
    -- Moon Robes of Elune: Garments of the Moon, Night Elf priests only.
    H.assertEq(by[16604].questID, 5621)
    H.assertEq(by[16604].reqClass, bit(PRIEST))
    H.assertEq(by[16604].reqRace, bit(NIGHT_ELF))
    -- Vile Protector: Compendium of the Fallen, a Scarlet Monastery quest
    -- for the Horde but the Forsaken.
    by = ByItem(LoadForever("Horde"))
    H.assertEq(by[7747].questID, 1049)
    H.assertTrue(by[7747].dungeonQuest)
    H.assertEq(by[7747].reqRace, bit(2) + bit(6) + bit(8), "orcs, tauren and trolls")
end

function tests.forever_qualityBindingAndSet()
    local by = ByItem(LoadForever("Alliance"))
    -- Imperial Plate Chest: crafted, binds when equipped, of the Imperial Plate set.
    local chest = by[12422]
    H.assertEq(chest.kind, "crafted")
    H.assertEq(chest.quality, 2, "uncommon")
    H.assertTrue(chest.boe)
    H.assertNil(chest.bop)
    H.assertEq(chest.setID, 321)
    -- Robe of Power: crafted, binds on pickup.
    local robe = by[7054]
    H.assertEq(robe.kind, "crafted")
    H.assertTrue(robe.bop)
    H.assertNil(robe.boe)
    H.assertNil(robe.setID)
    H.assertEq(by[6480].quality, 2, "a quest row's item too")
end

function tests.forever_soldRows_theZonesLevelAndTheRacesBornThere()
    local by = ByItem(LoadForever("Alliance"))
    local function Vendor(npcID)
        for itemID, id in pairs(SOLD) do if id == npcID then return by[itemID] end end
    end
    H.assertEq(Vendor(CORINA).minLevel, 1, "Elwynn Forest")
    H.assertEq(Vendor(CORINA).startRaces, bit(HUMAN))
    H.assertEq(Vendor(THURMAN).minLevel, 0, "a capital")
    H.assertNil(Vendor(THURMAN).startRaces)
    H.assertEq(Vendor(DURNAN).startRaces, bit(DWARF) + bit(GNOME))
    H.assertEq(Vendor(DESTIN).startRaces, bit(95) + bit(96), "both Skyborne")
    H.assertEq(Vendor(WILLIAM).minLevel, 9, "Westfall's lowest")
    H.assertNil(Vendor(WILLIAM).startRaces, "no one begins in Westfall")
end

-- The facts mark rows; no row comes or goes with them.
function tests.forever_theSameRows_withOrWithoutTheFacts()
    local marked, plain = LoadForever("Alliance"), LoadForever("Alliance", true)
    H.assertEq(#marked, #plain)
    for i = 1, #plain do
        local a, b = marked[i], plain[i]
        H.assertEq(a.itemID, b.itemID)
        H.assertEq(a.kind, b.kind)
        H.assertEq(a.note, b.note)
        if a.kind ~= "sold" then H.assertEq(a.minLevel, b.minLevel) end
        H.assertNil(b.quality)
        H.assertNil(b.dungeonQuest)
    end
end

local pass, fail, failures = H.runSuite("SourceGear", tests)
return { pass = pass, fail = fail, failures = failures }
