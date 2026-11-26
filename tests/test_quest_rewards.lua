-- A quest's item rewards as a page in the bar, as a boss's loot (Search/
-- QuestRewards.lua; asked for 2026-11-25): the item sources data's quest
-- rewards ("q" in an item's line) read the other way.
local H = require("Harness")

local ITEMS = {
    [2575] = "q101,102",                 -- a shirt, rewarded by two quests
    [6070] = "d1001:5;q101",             -- a dagger, dropped too
    [118] = "c1;q102+3",                 -- a potion, made too, "+3" more quests
    [9000] = "d5:1",                     -- rewarded by none
}
local NAMES = { [2575] = "Red Linen Shirt", [6070] = "Wolfrunner Shoes", [118] = "Minor Healing Potion" }
local INSTANT = { [2575] = { "Armor", "Miscellaneous", "INVTYPE_BODY" }, [6070] = { "Armor", "Leather", "INVTYPE_FEET" },
                  [118] = { "Consumable", "Potion", "" } }

local function Sources(names)
    local env = H.newEnv()
    local ns = H.newNs(env)
    env.EasyFind = { _ns = ns }
    ns.SOURCE_DATA = { items = ITEMS, quests = {}, names = names }
    H.loadModule("Apps/Sources/Sources.lua", env, ns)
    return ns.SourceData
end

local function Page(data)
    local env = H.newEnv()
    env.C_Item = {
        GetItemNameByID = function(id) return NAMES[id] end,
        GetItemQualityByID = function() return 2 end,
        GetItemInfoInstant = function(id) local i = INSTANT[id] return id, i[1], i[2], i[3] end,
        RequestLoadItemDataByID = function() end,
    }
    env.INVTYPE_BODY, env.INVTYPE_FEET, env.QUEST_REWARDS, env.NONE = "Shirt", "Feet", "Rewards", "None"
    env._G = env
    local ns = H.newNs(env)
    local shown = {}
    ns.RequestSourceData = function() return true end
    ns.SourceData = data
    ns.Filters.ApplyQuickFilter = function(_, def, text) shown.def, shown.text = def, text end
    ns.Filters.GetQuickFilter = function() return shown.def end
    ns.Results.ShowHierarchicalResults = function(_, entries) shown.entries = entries end
    H.loadModule("Search/QuestRewards.lua", env, ns)
    return ns.QuestRewards, shown, ns, env
end

local function Lines(entries)
    local out = {}
    for i, e in ipairs(entries) do
        out[i] = e.isSectionHeader and ("# " .. e.name) or (e.name .. " | " .. tostring(e.data.sourceNote))
    end
    return table.concat(out, "\n")
end

local tests = {}

function tests.aQuestsRewards_areTheItemLinesReadTheOtherWay()
    local data = Sources()
    H.assertEq(table.concat(data.QuestRewards(101), ","), "2575,6070")
    H.assertEq(table.concat(data.QuestRewards(102), ","), "118,2575", "a line's +n more left out, the rest read")
    H.assertNil(data.QuestRewards(5), "a quest rewarding nothing")
end

function tests.thePage_listsEachReward_withItsSlotAndKind()
    local Rewards, shown = Page(Sources())
    Rewards:Show(101, "Dangerous!")
    H.assertEq(shown.def.token, "@Dangerous!", "its pill names the quest")
    Rewards:ShowView(shown.def, "")
    H.assertEq(Lines(shown.entries), "# Rewards\nRed Linen Shirt | Shirt, Miscellaneous\nWolfrunner Shoes | Feet, Leather")
    H.assertTrue(shown.entries[2].data.catalogItem == true, "an item row: a click opens its sources page")
    Rewards:ShowView(shown.def, "feet")
    H.assertEq(Lines(shown.entries), "# Rewards\nWolfrunner Shoes | Feet, Leather", "typing narrows by name or kind")
end

function tests.aQuestWithNoItemRewards_saysSo()
    local Rewards, shown = Page(Sources())
    Rewards:Show(5, "Errand")
    Rewards:ShowView(shown.def, "")
    H.assertEq(Lines(shown.entries), "# Rewards: None")
end

-- A Forever item of its own had no name when the page drew, and the load
-- event named none: its rows read "Item #279874" for good (2026-11-26).
-- The page asks again while it shows, by either item call.
function tests.aNameOutAtFirst_isAskedAgainUntilItIsIn()
    local Rewards, shown, ns, env = Page(Sources())
    local later, refreshed = {}, 0
    ns.Utils.SafeAfter = function(_, fn) later[#later + 1] = fn end
    env.C_Timer = { After = function(_, fn) fn() end }
    ns.Search = { RefreshActiveSearch = function() refreshed = refreshed + 1 end }
    NAMES[6070] = nil
    Rewards:Show(101, "Dangerous!")
    Rewards:ShowView(shown.def, "")
    H.assertEq(shown.entries[3].name, "", "not named yet")
    H.assertEq(#later, 1, "a look is set for later")
    table.remove(later, 1)()
    H.assertEq(refreshed, 0, "still out: nothing drawn again")
    H.assertEq(#later, 1, "and it looks again")
    env.C_Item.GetItemInfo = function(id) return id == 6070 and "Wolfrunner Shoes" or nil end
    table.remove(later, 1)()
    H.assertEq(refreshed, 1, "in by the other call: the page drawn again")
    Rewards:ShowView(shown.def, "")
    H.assertEq(shown.entries[3].name, "Wolfrunner Shoes")
    H.assertEq(#later, 0, "every name in: no more looks")
    NAMES[6070] = "Wolfrunner Shoes"
end

-- The game's name calls answered nothing for Forever's own rewards, the
-- re-asking too ("NOT FIXED", 2026-11-26): the data's own name shows until
-- the game gives one, as written, never "Item #".
function tests.aRewardTheGameNeverNames_showsTheDatasName()
    local Rewards, shown, ns = Page(Sources({ [6070] = "Wolfrunner Shoes of the Whale" }))
    ns.Utils.SafeAfter = function() end
    NAMES[6070] = nil
    Rewards:Show(101, "Dangerous!")
    Rewards:ShowView(shown.def, "")
    local row = shown.entries[3].data
    H.assertEq(shown.entries[3].name, "Wolfrunner Shoes of the Whale")
    H.assertEq(row.shippedName, "Wolfrunner Shoes of the Whale", "the row's renderer shows it as written")
    Rewards:ShowView(shown.def, "whale")
    H.assertEq(#shown.entries, 2, "and typing finds it by that name")
    NAMES[6070] = "Wolfrunner Shoes"
    local f = assert(io.open(H.ADDON_ROOT .. "/Search/Results/Render/RowContent.lua", "rb"))
    local src = f:read("*a")
    f:close()
    H.assertNotNil(src:find("displayName = data.shippedName or TitleCaseName(", 1, true), "the renderer reads it")
end

function tests.thePage_isWired()
    local function Read(rel)
        local f = assert(io.open(H.ADDON_ROOT .. "/" .. rel, "rb"))
        local src = f:read("*a"):gsub("\r\n", "\n")
        f:close()
        return src
    end
    H.assertTrue(Read("Search/Query.lua"):find("if ns.QuestRewards then ns.QuestRewards:ShowView(quickFilter, text) end", 1, true) ~= nil)
    H.assertTrue(Read("Core/API.lua"):find("ns.QuestRewards:Show(questID, title)", 1, true) ~= nil)
    H.assertTrue(Read("EasyFind.toc"):find("Search/QuestRewards.lua\n", 1, true) ~= nil)
    H.assertTrue(Read("API/README.md"):find("| `ShowQuestRewards(questID, title)` |", 1, true) ~= nil, "documented")
end

local pass, fail, failures = H.runSuite("QuestRewards", tests)
return { pass = pass, fail = fail, failures = failures }
