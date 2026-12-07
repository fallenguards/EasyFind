-- A dungeon's own trash drops in the loot search, each with its wing's
-- words, and a class word that keeps what the class's stats want (Forever,
-- 2026-12-07: "i should be able to type like 'armory priest loot' and have
-- it show me the armory dungeon loot that makes sense for priest. aka
-- cloth, spell weapons/wands, etc."; "armory cloth loot, etc too"). The
-- Armory's only boss, Herod, drops no cloth or caster gear.
local H = require("Harness")

local PRIEST, WARRIOR = 5, 1
local ROBES, CLUB, STAFF, PLAIN = 7728, 7736, 7757, 10333
-- itemID -> classID, subclassID, equipLoc
local KINDS = {
    [ROBES] = { 4, 1, "INVTYPE_ROBE" }, [CLUB] = { 2, 4, "INVTYPE_WEAPON" },
    [STAFF] = { 2, 10, "INVTYPE_2HWEAPON" }, [PLAIN] = { 4, 3, "INVTYPE_WRIST" },
}
local function bit(classID) return 2 ^ (classID - 1) end

local function slice(path, from, to)
    local f = assert(io.open(H.ADDON_ROOT .. "/" .. path, "rb"))
    local src = f:read("*a")
    f:close()
    local s = assert(src:find(from, 1, true), from .. " not found")
    local e = assert(src:find(to, s, true), to .. " not found")
    return src:sub(s, e - 1)
end

local function Search()
    local env = H.newEnv()
    local ns = H.newNs(env)
    env.C_Item = { GetItemInfoInstant = function(id)
        local k = KINDS[id] or {}
        return id, nil, nil, k[3], nil, k[1], k[2]
    end }
    ns.Caps = { forever = true }
    -- The robes and the staff suit a priest's stats; the club a warrior's.
    ns.STATIC_LOOT_FIT = { [ROBES] = bit(PRIEST), [STAFF] = bit(PRIEST), [CLUB] = bit(WARRIOR) }
    ns.Database.uiSearchData = {}
    H.loadModule("Shared/SearchText.lua", env, ns)
    H.loadModule("Database/InstanceWords.lua", env, ns)
    ns.Database.IsLootStatSearchWord = function() return false end
    ns.Database.IsLootSlotSearchWord = function(_, w) return w == "cloth" end
    local Database = H.loadModule("Database/Search.lua", env, ns)
    ns.SearchSteer.Add("Loot", "loot")
    return Database, ns
end

local function Row(itemID, name, wing)
    local kws = { "trash", "scarlet", "monastery", "sm" }
    for _, w in ipairs(wing or {}) do kws[#kws + 1] = w end
    return { name = name, nameLower = name:lower(), category = "Loot", lootEntry = true, itemID = itemID,
             keywordsLower = {}, lootSlotKw = {}, lootSourceKw = kws, lootStatKw = {} }
end

local function Finds(Database, rows, query)
    local data = Database.uiSearchData
    for i = 1, #rows do data[i] = rows[i] end
    Database:ResetSearchCache()
    local found = {}
    for _, r in ipairs(Database:SearchUI(query)) do found[r.data.itemID] = true end
    for i = #data, 1, -1 do data[i] = nil end
    Database:ResetSearchCache()
    return found
end

local tests = {}

function tests.aWingsFirstWord_namesAllItsWords()
    local Database = Search()
    H.assertEq(table.concat(Database.WING_WORDS.arm, ","), "arm,armory,smarm")
    H.assertEq(table.concat(Database.WING_WORDS.lib, ","), "lib,library,smlib")
end

function tests.armoryPriestLoot_theArmorysCasterGear()
    local Database = Search()
    local arm = Database.WING_WORDS.arm
    local robes, club, staff = Row(ROBES, "Beguiler Robes", arm), Row(CLUB, "Fight Club", arm),
        Row(STAFF, "Windweaver Staff", Database.WING_WORDS.lib)
    local found = Finds(Database, { robes, club, staff }, "armory priest loot")
    H.assertTrue(found[ROBES], "cloth with intellect and spirit, dropped in the Armory")
    H.assertNil(found[CLUB], "a strength mace is no priest's, though a priest wields maces")
    H.assertNil(found[STAFF], "the Library's")
end

function tests.armoryClothLoot()
    local Database = Search()
    local arm = Database.WING_WORDS.arm
    local found = Finds(Database, { Row(ROBES, "Beguiler Robes", arm), Row(PLAIN, "Scarlet Wristguards", arm) },
        "armory cloth loot")
    H.assertTrue(found[ROBES])
    H.assertNil(found[PLAIN], "mail")
end

-- No stats picking a class: the item's kind alone decides, as before.
function tests.noFit_theKindDecides()
    local _, ns = Search()
    H.assertTrue(ns.Database.LootForClass(PLAIN, WARRIOR), "mail, nothing on it picks a class")
    H.assertFalse(ns.Database.LootForClass(PLAIN, PRIEST), "a priest wears no mail")
    H.assertFalse(ns.Database.LootForClass(CLUB, PRIEST), "the fit")
    H.assertTrue(ns.Database.LootForClass(CLUB, WARRIOR))
end

-- The pass in Database/Main.lua that makes the rows: one per trash item, its
-- wings' words, the English name when the client has none, boss loot kept.
function tests.theRows_wingsNamesAndBossLootKept()
    local made = {}
    local cache = { [999] = { lootSourceKw = { "herod" } } }
    local env = setmetatable({
        ns = { STATIC_TRASH = { [189] = "7728:arm.lib,999:arm,10333" },
               STATIC_TRASH_NAMES = { [7728] = "Beguiler Robes", [10333] = "Scarlet Wristguards" } },
        Database = { WING_WORDS = { arm = { "arm", "armory", "smarm" }, lib = { "lib", "library", "smlib" } } },
        Utils = { SliceCheckpoint = function() end },
        Corpora = { StaticInstanceName = function() return "Scarlet Monastery" end, STATIC_DIFF = { any = { key = "*" } } },
        L = { LOOT_TRASH = "Trash" },
        insts = {},
        lootItemCache = cache,
        GetName = function() return nil end,
        GetItemInfoInstant = function() end,
        CacheLootInfo = function(_, info, inst, encName, encID)
            made[#made + 1] = { id = info.itemID, name = info.name, source = encName, enc = encID, inst = inst.name }
            cache[info.itemID] = { lootSourceKw = { "trash" } }
        end,
    }, { __index = _G })
    local src = "local database = nil\n" .. slice("Database/Main.lua",
        "    -- A dungeon's own trash drops, each with its wings' words", "    RebuildLootSearchData()\nend")
    assert(load(src, "=Main.lua trash", "t", env))()
    H.assertEq(#made, 2, "the boss's drop keeps its boss")
    local byID = {}
    for _, m in ipairs(made) do byID[m.id] = m end
    H.assertEq(byID[7728].name, "Beguiler Robes")
    H.assertEq(byID[7728].source, "Trash")
    H.assertNil(byID[7728].enc, "no encounter")
    H.assertEq(table.concat(cache[7728].lootSourceKw, ","), "trash,arm,armory,smarm,lib,library,smlib")
    H.assertEq(table.concat(cache[10333].lootSourceKw, ","), "trash", "no wing: the whole dungeon")
end

-- The shipped file: the Armory's own caster gear, each item's wings.
function tests.shippedForever_armoryHasItsOwn()
    local f = assert(io.open(H.ADDON_ROOT .. "/Database/LootTrash_Forever.lua", "rb"))
    local src = f:read("*a")
    f:close()
    local sm = assert(src:match("%[189%] = \"([^\"]+)\""), "Scarlet Monastery listed")
    H.assertTrue(sm:find("7728:[%a.]*arm") ~= nil, "Beguiler Robes in the Armory")
    H.assertTrue(src:find("[7728] = \"Beguiler Robes\"", 1, true) ~= nil, "named")
    local fit = tonumber(src:match("%[7728%] = (%d+),"))
    H.assertTrue(fit and fit % (2 * bit(PRIEST)) >= bit(PRIEST), "a priest's")
end

local pass, fail, failures = H.runSuite("TrashLoot", tests)
return { pass = pass, fail = fail, failures = failures }
