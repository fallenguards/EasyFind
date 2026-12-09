-- Search/InstancePage.lua: a dungeon's page (2026-12-07: "seeing all
-- the mobs in it, bosses in it, loot in it, quests for it, location for it.
-- separated by headers one can minimize"): Ctrl on a dungeon row or its
-- name as a tag (@rfk, @ruinsoflordaeron) opens it.
local H = require("Harness")

local RFK, ROL, AQ20 = 47, 2999, 509

local function fresh(opts)
    opts = opts or {}
    local env = H.newEnv()
    local shown, applied = nil, nil
    local ns = H.newNs(env)
    env.EasyFind = { API = {} }
    env.GetRealZoneText = function(id) return ({ [RFK] = "Razorfen Kraul", [ROL] = "Ruins of Lordaeron",
        [AQ20] = "Ruins of Ahn'Qiraj" })[id] end
    ns.Extensions = { Run = function(fn, ...) return pcall(fn, ...) end }
    if opts.bar then
        -- The bar's own tag code over the page.
        ns.Filters.GetUIBucket = function() return nil end
        ns.Search.GetSelectedIndex = function() return 0 end
        ns.Search.GetSearchFrame = function() return nil end
        ns.Filters.ShowHierarchicalResults = function() end
        ns.Filters.HideResults = function() end
        ns.Filters.OnSearchTextChanged = function() end
        ns.Filters.IsGuildAchievementData = function() return false end
        H.loadModule("Search/Filters/QuickFilter.lua", env, ns)
    else
        ns.Filters = { ApplyQuickFilter = function(_, def, text) applied = { def = def, text = text } end }
    end
    ns.Results = { ShowHierarchicalResults = function(_, entries)
        shown = {}
        for i = 1, #entries do shown[i] = { name = entries[i].name, header = entries[i].isSectionHeader, data = entries[i].data } end
    end }
    ns.MapSearch = { UIRowOf = function(poi) poi.mapSearchResult = true return poi end }
    ns.FOREVER_INSTANCES = {
        { id = RFK, n = "Razorfen Kraul", m = 1413, x = 0.42, y = 0.90 },
        { id = ROL, n = "Ruins of Lordaeron", m = 1420, x = 0.63, y = 0.67 },
        { id = AQ20, n = "Ruins of Ahn'Qiraj", m = 1451, x = 0.29, y = 0.93, raid = true },
    }
    ns.STATIC_LOOT = { { inst = RFK, enc = 1, boss = "Agathelos the Raging", items = { 6690 } } }
    ns.Database.uiSearchData = opts.rows or {}
    ns.Database.InstanceAbbrs = function(name) return name == "razorfen kraul" and { "rfk" } or nil end
    ns.RequestSourceData = function() return opts.instance ~= nil end
    ns.SourceData = { Instance = function(map)
        local got = opts.instance and opts.instance[map]
        if got then return got.creatures, got.drops, got.quests end
    end }
    rawset(ns.L, "INSTANCE_PAGE_CREATURES", "Creatures")
    rawset(ns.L, "INSTANCE_PAGE_BOSS_LOOT", "Boss loot")
    rawset(ns.L, "INSTANCE_PAGE_TRASH_LOOT", "Trash loot")
    env._G.RAID_BOSSES, env._G.LOOT, env._G.QUESTS_LABEL, env._G.LOCATION_COLON = "Bosses", "Loot", "Quests", "Location:"
    env.C_Item = { GetItemNameByID = function(id) return "Item " .. id end, GetItemQualityByID = function() return 2 end,
                   RequestLoadItemDataByID = function() end }
    H.loadModule("Search/ItemSources.lua", env, ns)
    H.loadModule("Search/InstancePage.lua", env, ns)
    return ns.InstancePage, function() return shown end, function() return applied end, ns
end

local function Headers(rows)
    local out = {}
    for _, row in ipairs(rows) do
        if row.header then out[#out + 1] = row.name end
    end
    return table.concat(out, " | ")
end

local tests = {}

function tests.aTagNamesADungeonByShortNameWholeNameOrItsOneStart()
    local Page = fresh()
    H.assertEq(Page.ResolveToken("rfk").instancePage.name, "Razorfen Kraul", "its short name")
    H.assertEq(Page.ResolveToken("ruinsoflordaeron").instancePage.name, "Ruins of Lordaeron", "its name, no spaces")
    H.assertNil(Page.ResolveToken("ruins"), "two dungeons start so: none")
    H.assertEq(Page.ResolveToken("ruinsofl").instancePage.name, "Ruins of Lordaeron", "the one it starts")
    H.assertNil(Page.ResolveToken("ru"), "too short to be a start")
    H.assertEq(Page.ResolveToken("rfk").token, "@Razorfen Kraul", "the pill names it")
end

-- 2026-12-08: "@spoken" typed became a dungeon's page at "@spo". A dungeon
-- is listed as it is typed, spaces and all, and opens on Tab or Enter alone
-- (2026-12-09: "a general issue too for things like dungeons ... that have spaces").
function tests.aDungeonIsListedAsTyped_spacesAndAll_tabOrEnterOpensIt()
    local _, _, _, ns = fresh({ bar = true })
    local text, listed = "", nil
    local box = { GetText = function() return text end, GetCursorPosition = function() return #text end }
    ns.Filters.ShowHierarchicalResults = function(_, entries) listed = entries end
    ns.Filters.HideResults = function() listed = nil end
    local function Typed(now)
        ns.Filters._quickFilter = nil
        text = now
        ns.Filters:HandleQuickFilterTextChanged(box)
        local names = {}
        for i, e in ipairs(listed or {}) do names[i] = e.name end
        return table.concat(names, ", ")
    end
    H.assertEq(Typed("@spo"), "", "no dungeon starts so: nothing")
    H.assertEq(Typed("@raz"), "@Razorfen Kraul", "a start: listed")
    H.assertNil(ns.Filters:GetQuickFilter(), "listed, not opened")
    H.assertEq(Typed("@ruins of l"), "@Ruins of Lordaeron", "spaces and all")
    H.assertFalse(ns.Filters:HandleQuickFilterKeyDown(box, "SPACE"))
    H.assertNil(ns.Filters:GetQuickFilter(), "Space types a space")
    H.assertTrue(ns.Filters:HandleQuickFilterKeyDown(box, "TAB"))
    H.assertEq(ns.Filters:GetQuickFilter().instancePage.name, "Ruins of Lordaeron", "Tab opens it")
    H.assertEq(Typed("@rfk"), "@Razorfen Kraul", "its short name")
    H.assertTrue(ns.Filters:HandleQuickFilterKeyDown(box, "ENTER"))
    H.assertEq(ns.Filters:GetQuickFilter().instancePage.name, "Razorfen Kraul", "Enter opens it")
end

function tests.ctrlOpensThePageForTheRowsDungeon()
    local Page, _, applied = fresh()
    H.assertTrue(Page.Available({ name = "Razorfen Kraul", isDungeonEntrance = true }))
    H.assertFalse(Page.Available({ name = "Somewhere Else" }))
    H.assertTrue(Page:Show({ name = "Razorfen Kraul", isDungeonEntrance = true }))
    H.assertEq(applied().def.instancePage.name, "Razorfen Kraul")
    H.assertEq(applied().text, "")
end

function tests.thePageHoldsLocationBossesLootCreaturesQuests()
    local boss = { name = "Agathelos the Raging", nameLower = "agathelos the raging", category = "Boss", encounterID = 1,
                   instanceName = "Razorfen Kraul" }
    local loot = { name = "Swinetusk Shank", nameLower = "swinetusk shank", category = "Loot", itemID = 6690,
                   lootInstanceName = "Razorfen Kraul", encounterID = 1 }
    local Page, shown = fresh({
        rows = { boss, loot },
        instance = { [RFK] = {
            creatures = { { creature = 4436, name = "Razorfen Quilguard", note = "Levels 25-27" } },
            drops = { { item = 6690, note = "dup of the boss loot" }, { item = 2264, note = "Creatures of level 25 to 27" } },
            quests = { { name = "Blueleaf Tubers", note = "level 26" } },
        } },
    })
    local def = Page.ResolveToken("rfk")
    Page:ShowView(def, "")
    local rows = shown()
    H.assertEq(Headers(rows), "Location | Bosses | Boss loot | Trash loot | Creatures | Quests")
    H.assertEq(rows[2].data.entranceMapID, 1413, "the door, led to as a map row")
    H.assertEq(rows[4].data, boss, "the boss row of the search data")
    H.assertEq(rows[6].data, loot, "its loot row")
    H.assertEq(rows[8].data.itemID, 2264, "then its creatures' drops as trash, the boss's own not twice")
    H.assertEq(rows[10].data.name, "Razorfen Quilguard")
    H.assertEq(rows[12].data.name, "Blueleaf Tubers")
    Page:ShowView(def, "quilguard")
    H.assertEq(Headers(shown()), "Creatures", "typing narrows the rows, their headings follow")
end

function tests.anExtensionsQuestsStandInForEasyFindsOwn()
    local Page, shown = fresh({ instance = { [RFK] = { creatures = {}, drops = {},
        quests = { { name = "Guessed Quest", note = "" } } } } })
    local real = { name = "Mortality Wanes", nameLower = "mortality wanes", category = "ext:questie" }
    Page.Register("questie", "Questie", function(name, map)
        if map == RFK and name == "Razorfen Kraul" then return { sections = { { key = "quests", rows = { real } } } } end
    end)
    local def = Page.ResolveToken("rfk")
    Page:ShowView(def, "")
    local rows = shown()
    H.assertEq(Headers(rows), "Location | Bosses | Boss loot | Quests")
    local quests
    for i, row in ipairs(rows) do if row.name == "Quests" then quests = rows[i + 1] end end
    H.assertEq(quests.data, real, "the extension's quests, not the guess")
end

function tests.aDungeonWithNoDataStillShowsItsDoor()
    local Page, shown = fresh()
    Page:ShowView(Page.ResolveToken("ruinsoflordaeron"), "")
    H.assertEq(Headers(shown()), "Location")
end

-- Words on a dungeon's page keep the items that are what they name, as
-- in loot search (2026-12-09, "@Ruins of Lordaeron priest", "cloth",
-- "mail": every word left only "No known source for Ruins of Lordaeron",
-- labeled Item); a word nothing matches says so, unlabeled.
function tests.aClassOrArmorWord_keepsTheItemsThatAreIt()
    local Page, shown, _, ns = fresh()
    ns.STATIC_LOOT = { { inst = ROL, enc = 3353, boss = "Witherfang", items = { 271201, 271204 } } }
    ns.Database.LootWordScore = function(row, word)
        local robe = row.itemID == 271201
        if word == "priest" or word == "cloth" then return robe and 110 or 0 end
        if word == "plate" then return robe and 0 or 115 end
        return nil
    end
    local view = Page.ResolveToken("ruinsoflordaeron")
    local function Names()
        local names = {}
        for _, row in ipairs(shown()) do names[#names + 1] = row.name end
        return table.concat(names, ", ")
    end
    Page:ShowView(view, "priest loot")
    H.assertEq(Names(), "Boss loot, Item 271201", "the priest's item, under its heading")
    Page:ShowView(view, "plate")
    H.assertEq(Names(), "Boss loot, Item 271204", "the plate one")
    Page:ShowView(view, "zzz")
    local only = shown()[1]
    H.assertEq(only.name, "SOURCES_NONE_MATCH_FMT", "what the words missed")
    H.assertEq(only.data and only.data.sourceNote, "", "no Item label under it")
end

-- Trash drops (no boss) are a section of their own, apart from the bosses'
-- (2026-12-09: "it is extremely bad to lump all trash loot in with boss loot").
function tests.trashLoot_isItsOwnSection()
    local trashRow = { name = "Scouting Belt", nameLower = "scouting belt", category = "Loot", itemID = 900,
                       lootInstanceName = "Ruins of Lordaeron" }
    local bossRow = { name = "Witherfang's Fang", nameLower = "witherfang's fang", category = "Loot", itemID = 901,
                      lootInstanceName = "Ruins of Lordaeron", encounterID = 3353 }
    local Page, shown = fresh({ rows = { trashRow, bossRow } })
    Page:ShowView(Page.ResolveToken("ruinsoflordaeron"), "")
    local order = {}
    for _, row in ipairs(shown()) do
        if row.header or row.name == "Scouting Belt" or row.name == "Witherfang's Fang" then order[#order + 1] = row.name end
    end
    H.assertEq(table.concat(order, " | "), "Location | Boss loot | Witherfang's Fang | Trash loot | Scouting Belt")
end

-- A page that opens in the bar comes before the click's dismiss: the
-- dungeon page's Ctrl ran after it, so the click closed the bar and the
-- page opened into nothing (2026-12-09: "it just closes the search").
function tests.pagesInTheBar_openBeforeTheDismiss()
    local fh = assert(io.open(H.ADDON_ROOT .. "/Search/Results/Handlers/Selection.lua", "rb"))
    local src = fh:read("a"):gsub("\r\n", "\n")
    fh:close()
    local dismiss = src:find("    self:FinishResultSelection()\n\n    -- the secure macrotext", 1, true)
    H.assertTrue(dismiss ~= nil, "the click's dismiss")
    for _, call in ipairs({ "ns.InstancePage:Show(data)", "ns.ItemSources:ShowWares(data)", "ns.RecipeMats:Show(data)" }) do
        local at = src:find(call, 1, true)
        H.assertTrue(at ~= nil and at < dismiss, call .. " runs before the bar closes")
    end
end

local pass, fail, failures = H.runSuite("InstancePage", tests)
return { pass = pass, fail = fail, failures = failures }
