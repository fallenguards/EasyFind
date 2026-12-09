-- The loot action's rows on WoW Forever carry what the Forever Leveling BiS
-- extension weighs a drop by (2026-12-09): the item's quality, whether it
-- binds when equipped, its item set, the boss's creature, and the lowest
-- level of the boss's wing or instance (Database/LootTrash_Forever.lua).
-- Rows are marked, never dropped.
local H = require("Harness")

local function slice(path, from, to)
    local f = assert(io.open(H.ADDON_ROOT .. "/" .. path, "rb"))
    local src = f:read("*a")
    f:close()
    local s = assert(src:find(from, 1, true), from .. " not found")
    local e = assert(src:find(to, s, true), to .. " not found")
    return src:sub(s, e - 1)
end

-- The loot action as Database/Main.lua registers it, over the shipped
-- Forever tables (or none: retail) and a cache of drops by item id.
local function Entries(cache, shipped)
    local env = H.newEnv()
    local ns = H.newNs(env)
    ns.Caps = { forever = true }
    ns.Database.uiSearchData = {}
    if shipped ~= false then
        for _, f in ipairs({ "Database/Loot_Forever.lua", "Database/LootTrash_Forever.lua" }) do
            assert(loadfile(H.ADDON_ROOT .. "/" .. f, "t", env))("EasyFind", ns)
        end
    end
    H.loadModule("Shared/SearchText.lua", env, ns)
    H.loadModule("Database/InstanceWords.lua", env, ns)
    local actions = {}
    local Corpora = { HasLootCache = function() return true end }
    local chunk = setmetatable({
        ns = ns, Database = ns.Database, slower = ns.SearchText.Normalize, lootItemCache = cache, Corpora = Corpora,
        EasyFind = { API = { RegisterAction = function(id, name, fn) actions[id .. "." .. name] = fn end } },
    }, { __index = _G })
    assert(load(slice("Database/Main.lua", "-- Forever's loot facts, read once",
        '\nEasyFind.API.RegisterAction("loot", "link"'), "=Main.lua loot", "t", chunk))()
    local byItem = {}
    for _, row in ipairs(actions["loot.entries"]()) do byItem[row.itemID] = row end
    return byItem, ns, Corpora
end

local function Drop(name, enc, inst, boss)
    return { name = name, encounterID = enc, instanceID = inst, lootSourceName = boss, lootItemLinks = {} }
end

-- Scarlet Monastery (189): Herod in the Armory, Thalnos in the Graveyard;
-- its trash: Fight Club in the Library, the Armory and the Cathedral,
-- Scarlet Belt in the Armory and the Cathedral, Beguiler Robes in all four.
local HEROD_SHOULDER, THALNOS_ROD = 7718, 7685
local FIGHT_CLUB, SCARLET_BELT, BEGUILER_ROBES = 7736, 10329, 7728
-- The Deadmines (36): Edwin VanCleef's Blackened Defias Armor, one of the
-- Defias Leather set.
local DEFIAS_ARMOR = 10399

local function Cache()
    return {
        [HEROD_SHOULDER] = Drop("Herod's Shoulder", 448, 189, "Herod"),
        [THALNOS_ROD] = Drop("Rod of the Sleepwalker", 2779, 189, "Bloodmage Thalnos"),
        [FIGHT_CLUB] = Drop("Fight Club", nil, 189, "Trash"),
        [SCARLET_BELT] = Drop("Scarlet Belt", nil, 189, "Trash"),
        [BEGUILER_ROBES] = Drop("Beguiler Robes", nil, 189, "Trash"),
        [DEFIAS_ARMOR] = Drop("Blackened Defias Armor", 2747, 36, "Edwin VanCleef"),
    }
end

local tests = {}

function tests.aBossDrop_hasItsBossCreatureAndWingLevel()
    local rows, ns = Entries(Cache())
    local levels = ns.STATIC_LOOT_LEVELS[189]
    H.assertNotNil(levels, "Scarlet Monastery's levels")
    local herod = rows[HEROD_SHOULDER]
    H.assertEq(herod.npcID, 3975, "Herod")
    H.assertEq(herod.minLevel, levels.arm, "the Armory's level")
    H.assertEq(rows[THALNOS_ROD].npcID, 4543, "Bloodmage Thalnos")
    H.assertEq(rows[THALNOS_ROD].minLevel, levels.gy, "the Graveyard's level")
    H.assertTrue(levels.gy < levels.arm, "the Graveyard comes before the Armory")
    H.assertTrue(levels.gy >= levels[1], "no wing below its dungeon")
    H.assertEq(rows[DEFIAS_ARMOR].npcID, 639, "Edwin VanCleef")
    H.assertEq(rows[DEFIAS_ARMOR].minLevel, ns.STATIC_LOOT_LEVELS[36][1], "a dungeon without wings: its own level")
end

function tests.aTrashDrop_hasItsLowestWingsLevel_andNoCreature()
    local rows, ns = Entries(Cache())
    local levels = ns.STATIC_LOOT_LEVELS[189]
    H.assertNil(rows[FIGHT_CLUB].npcID, "no boss")
    H.assertEq(rows[FIGHT_CLUB].minLevel, math.min(levels.lib, levels.arm, levels.cath), "its lowest wing's")
    H.assertEq(rows[SCARLET_BELT].minLevel, math.min(levels.arm, levels.cath), "the Library's left out")
    H.assertTrue(rows[SCARLET_BELT].minLevel > levels[1], "above the Graveyard's, the dungeon's own")
end

function tests.theItemsQualityBindingAndSet()
    local rows = Entries(Cache())
    local armor = rows[DEFIAS_ARMOR]
    H.assertEq(armor.quality, 3, "rare")
    H.assertNil(armor.boe, "binds on pickup")
    H.assertEq(armor.setID, 161, "the Defias Leather set")
    local robes = rows[BEGUILER_ROBES]
    H.assertEq(robes.quality, 3)
    H.assertTrue(robes.boe, "binds when equipped")
    H.assertNil(robes.setID, "no set")
end

-- A client without the tables (retail, Era): the same rows, unmarked.
function tests.withoutTheTables_theRowsStandAsTheyWere()
    local rows = Entries(Cache(), false)
    local herod = rows[HEROD_SHOULDER]
    H.assertEq(herod.bossName, "Herod")
    H.assertEq(herod.encounterID, 448)
    H.assertNil(herod.quality)
    H.assertNil(herod.npcID)
    H.assertNil(herod.minLevel)
    local count = 0
    for _ in pairs(rows) do count = count + 1 end
    H.assertEq(count, 6, "every drop a row")
end

-- Every boss of the shipped table with drops has its creature and its
-- instance's level, and every drop its quality.
function tests.shipped_everyBossDropMarked()
    local _, ns, Corpora = Entries({})
    local items = Corpora.StaticLootIndex().items
    local noCreature, noLevel, noFacts = {}, {}, {}
    for _, boss in ipairs(ns.STATIC_LOOT) do
        if #boss.items > 0 then
            if not ns.STATIC_LOOT_NPCS[boss.enc] then noCreature[#noCreature + 1] = boss.boss end
            if not ns.STATIC_LOOT_LEVELS[boss.inst] and noLevel[#noLevel] ~= boss.inst then
                noLevel[#noLevel + 1] = boss.inst
            end
            for _, itemID in ipairs(boss.items) do
                if not items[itemID] then noFacts[#noFacts + 1] = itemID end
            end
        end
    end
    -- Group encounters with a chest (The Seven, The Four Horsemen, The Vault) name no one creature.
    H.assertEq(table.concat(noCreature, ", "), "The Vault, The Seven, The Four Horsemen")
    -- The world bosses' own maps (Kazzak's, Azuregos', Thunderaan's, the Emerald
    -- Dragons'): no level in the client's dungeon list, no creature of a world
    -- database standing on them.
    H.assertEq(table.concat(noLevel, ", "), "2789, 2791, 2804, 2832")
    H.assertEq(table.concat(noFacts, ", "), "")
end

local pass, fail, failures = H.runSuite("LootFacts", tests)
return { pass = pass, fail = fail, failures = failures }
