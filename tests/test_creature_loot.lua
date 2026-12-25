-- Search/CreatureLoot.lua: a creature's loot page (what it drops, is
-- skinned for and has in its pockets), the item sources data read the
-- other way, and the Shift on its row that opens it.
local H = require("Harness")

local RAPTOR, PANTHER = 7, 9
local ITEMS = {
    [100] = "d7:40,9:2.5+4;q12",            -- "+4" more creatures, a quest's reward
    [200] = "d7:55;s7:30",
    [300] = "s7:60,9:10",
    [400] = "p7:12;c7;w7-9;n7:7-9",         -- a recipe, levels and a map numbered as the raptor
    [500] = "d7",                           -- no chance known
    [600] = "o7:50;f7:20;i7:5;u7;x7;t7",    -- an object, a zone, a box, quests and a recipe numbered 7
}
local NAMES = { [100] = "Raptor Egg", [200] = "Raptor Hide", [300] = "Heavy Leather", [400] = "Silver Bar",
                [500] = "Curved Talon" }
local FILE = { era = "Data_Era.lua", tbc = "Data_TBC.lua", forever = "Data_Forever.lua" }

local function Words(ns)
    ns.L.SOURCES_DROP_CHANCE_FMT, ns.L.SOURCES_CHANCE_FMT = "%s%% drop chance", "%s%% of the time"
end

-- The companion over a small data table, or a client's shipped file.
local function Sources(client)
    local env = H.newEnv()
    local ns = H.newNs(env)
    env.EasyFind = { _ns = ns }
    Words(ns)
    env.LOOT = "Loot"
    env.C_Spell = { GetSpellName = function(id) return ({ [8613] = "Skinning", [921] = "Pick Pocket" })[id] end }
    env.C_TradeSkillUI = nil
    if not client then
        ns.SOURCE_DATA = { items = ITEMS, quests = {}, recipes = {}, npcs = {} }
        H.loadModule("Apps/Sources/Sources.lua", env, ns)
        return ns.SourceData
    end
    ns.Caps = { [client] = true }
    local own = {}
    for _, f in ipairs({ "Sources.lua", FILE[client] }) do
        assert(loadfile(H.ADDON_ROOT .. "/Apps/Sources/" .. f, "t", env))("EasyFind_Sources", own)
    end
    return ns.SourceData, ns.SOURCE_DATA
end

local function Flat(sections)
    local out = {}
    for _, s in ipairs(sections) do
        local rows = {}
        for i, row in ipairs(s.rows) do rows[i] = row.item .. (row.note ~= "" and " " .. row.note or "") end
        out[#out + 1] = s.label .. ": " .. table.concat(rows, ", ")
    end
    return table.concat(out, " | ")
end

-- The page over the sources page's own section code.
local function World(opts)
    opts = opts or {}
    local env = H.newEnv()
    env.C_Item = {
        GetItemNameByID = function(id) return NAMES[id] end,
        GetItemQualityByID = function() return 1 end,
        RequestLoadItemDataByID = function() end,
    }
    env.LOOT, env.NONE = "Loot", "None"
    env._G = env
    local ns = H.newNs(env)
    env.EasyFind = { API = {} }
    local w = { asked = 0 }
    ns.Caps = { sourceData = opts.noData ~= true }
    ns.Npcs = { Fights = function(id) return id ~= 3 end }
    ns.Extensions = { Run = function(fn, ...) return pcall(fn, ...) end }
    ns.RequestSourceData = function() w.asked = w.asked + 1 return true end
    ns.SourceData = Sources()
    ns.Filters = { ApplyQuickFilter = function(_, def, text) w.def, w.text = def, text end,
                   GetQuickFilter = function() return w.def end }
    ns.Results = { ShowHierarchicalResults = function(_, entries)
        local lines = {}
        for i, e in ipairs(entries) do
            lines[i] = e.isSectionHeader and ("# " .. e.name) or (e.name .. " | " .. tostring(e.data.sourceNote))
        end
        w.lines, w.entries = table.concat(lines, "\n"), entries
    end }
    ns.MapSearch = { PlayerFaction = function() end }
    H.loadModule("Search/ItemSources.lua", env, ns)
    H.loadModule("Search/CreatureLoot.lua", env, ns)
    w.Loot, w.ns = ns.CreatureLoot, ns
    return w
end

local function Row(id, name)
    return { name = name or "Stranglethorn Raptor", npcID = id, mapSearchResult = true }
end

local function Read(rel)
    local f = assert(io.open(H.ADDON_ROOT .. "/" .. rel, "rb"))
    local src = f:read("*a"):gsub("\r\n", "\n")
    f:close()
    return src
end

local tests = {}

function tests.aCreaturesLoot_isTheItemLinesReadTheOtherWay()
    local data = Sources()
    H.assertEq(Flat(data.Loot(RAPTOR)),
        "Loot: 200 55% drop chance, 100 40% drop chance, 500 | Skinning: 300 60% of the time, 200 30% of the time"
        .. " | Pick Pocket: 400 12% of the time", "each list the likeliest first, a chance unknown last")
    H.assertEq(Flat(data.Loot(PANTHER)), "Loot: 100 2.5% drop chance | Skinning: 300 10% of the time")
    H.assertNil(data.Loot(12), "a quest's number is no creature's")
    H.assertNil(data.Loot(4), "a line's +n more is a count")
end

function tests.thePage_listsWhatItDrops_eachWithItsChance()
    local w = World()
    w.Loot:Show(Row(RAPTOR))
    H.assertEq(w.def.token, "@Stranglethorn Raptor", "its pill names the creature")
    H.assertEq(w.asked, 0, "the data is asked for when the page draws")
    w.Loot:ShowView(w.def, "")
    H.assertEq(w.asked, 1)
    H.assertEq(w.lines, "# Loot\nRaptor Hide | 55% drop chance\nRaptor Egg | 40% drop chance\nCurved Talon | "
        .. "\n# Skinning\nHeavy Leather | 60% of the time\nRaptor Hide | 30% of the time"
        .. "\n# Pick Pocket\nSilver Bar | 12% of the time")
    H.assertTrue(w.entries[2].data.catalogItem == true and w.entries[2].data.itemID == 200,
        "an item row: a click opens its sources page")
    w.Loot:ShowView(w.def, "hide")
    H.assertEq(w.lines, "# Loot\nRaptor Hide | 55% drop chance\n# Skinning\nRaptor Hide | 30% of the time",
        "typing narrows by name")
    w.Loot:ShowView(w.def, "skinning")
    H.assertEq(w.lines, "# Skinning\nHeavy Leather | 60% of the time\nRaptor Hide | 30% of the time", "or by heading")
    H.assertEq(w.asked, 1, "built once, kept while the page is up")
end

function tests.aCreatureWithNothingKnown_saysSo()
    local w = World()
    w.Loot:Show(Row(4242, "Training Dummy"))
    w.Loot:ShowView(w.def, "")
    H.assertEq(w.lines, "# Loot: None")
end

function tests.thePageIsOffered_onACreatureToFight_whereTheDataHasLoot()
    local w = World()
    H.assertTrue(w.Loot.Available(Row(RAPTOR)))
    H.assertFalse(w.Loot.Available(Row(3)), "a friend of the player's side")
    H.assertFalse(w.Loot.Available({ name = "Stranglethorn Raptor", npcID = RAPTOR }), "no map row")
    H.assertFalse(w.Loot.Available({ name = "Elwynn Forest", mapSearchResult = true }), "a place")
    H.assertFalse(w.Loot.Available(nil))
    H.assertEq(w.asked, 0, "asking reads no data in")
    H.assertFalse(World({ noData = true }).Loot.Available(Row(RAPTOR)), "a client whose data has no loot")
end

-- Both ways agree on each client's shipped file: a creature an item names
-- lists that item, at the same chance.
function tests.theShippedData_readsTheSameBothWays()
    for client in pairs(FILE) do
        local data, D = Sources(client)
        local checked = 0
        for itemID, line in pairs(D.items) do
            local code, npc, p = line:match("^([ds])(%d+):([%d%.]+)")
            if code and checked < 200 then
                checked = checked + 1
                local found
                for _, section in ipairs(data.Loot(tonumber(npc)) or {}) do
                    if section.key == (code == "d" and "loot" or "skinned") then
                        for _, row in ipairs(section.rows) do
                            if row.item == itemID then found = row end
                        end
                    end
                end
                H.assertNotNil(found, client .. ": creature " .. npc .. " lists item " .. itemID)
                H.assertEq(found.chance, tonumber(p), client .. ": item " .. itemID .. " at its chance")
            end
        end
        H.assertEq(checked, 200, client .. ": lines checked")
    end
end

function tests.thePage_isWired()
    H.assertTrue(Read("EasyFind.toc"):find("Search/InstancePage.lua\nSearch/CreatureLoot.lua\n", 1, true) ~= nil,
        "read after the sources page it draws with")
    H.assertTrue(Read("Search/Query.lua"):find(
        "if ns.CreatureLoot then ns.CreatureLoot:ShowView(quickFilter, text) end", 1, true) ~= nil)
    local sel = Read("Search/Results/Handlers/Selection.lua")
    local wares, loot = sel:find("ns.ItemSources:ShowWares(data)", 1, true), sel:find("ns.CreatureLoot:Show(data)", 1, true)
    local dismiss = sel:find("    self:FinishResultSelection()\n\n    -- the secure macrotext", 1, true)
    H.assertTrue(wares ~= nil and loot ~= nil and wares < loot, "a vendor's Shift stays its wares")
    H.assertTrue(dismiss ~= nil and loot < dismiss, "the page opens before the bar closes")
    local hints = Read("Search/Results/ActionHints.lua")
    H.assertTrue(hints:find('pinOrLoot        = Hint(V.click, V.pinOnMap, "Shift", V.loot),', 1, true) ~= nil)
    local sold = hints:find("return HINTS.pinOrWares end", 1, true)
    local dropped = hints:find("if ns.CreatureLoot and ns.CreatureLoot.Available(data) then return HINTS.pinOrLoot end", 1, true)
    H.assertTrue(sold ~= nil and dropped ~= nil and sold < dropped, "the row says its Shift")
    H.assertTrue(Read("Search/ItemSources.lua"):find("shown.instancePage or shown.creatureLoot", 1, true) ~= nil,
        "a name that comes in late draws the page again")
end

local pass, fail, failures = H.runSuite("CreatureLoot", tests)
return { pass = pass, fail = fail, failures = failures }
