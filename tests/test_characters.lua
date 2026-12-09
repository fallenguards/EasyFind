-- The character pages (2026-11-04: a player asked for a simple way to see
-- the bank and an alt's items): what each character holds in slot
-- order, the profile kept per character, @alts and @Name with their tags,
-- the Character info rows, and the classic clients' bank, never read
-- before (C_Bank's tabs are retail's and Forever's).
local H = require("Harness")

local function Source(path)
    local f = assert(io.open(H.ADDON_ROOT .. "/" .. path, "rb"))
    local src = f:read("*a")
    f:close()
    return src
end

local MAIN = Source("Database/Main.lua")
local BANK_VER = tonumber(MAIN:match("ns%.BANK_CACHE_VER = (%d+)"))
local BAG_VER = tonumber(MAIN:match("ns%.BAG_CACHE_VER = (%d+)"))

local function fakeWidget()
    local w = {}
    setmetatable(w, { __index = function() return function() return w end end })
    return w
end

-- The stored-item helpers in Database/Main.lua between two markers, run
-- against env.
local function LoadStored(env, ns, from, to)
    local s = assert(MAIN:find(from, 1, true), from)
    local e = assert(MAIN:find(to, s, true), to)
    local chunkEnv = setmetatable({ Stored = ns.Stored, ns = ns, Utils = ns.Utils }, { __index = env })
    assert(load(MAIN:sub(s, e - 1), "=Main.lua " .. from, "t", chunkEnv))()
end

local function World(opts)
    opts = opts or {}
    local env = H.newEnv()
    local ns = H.newNs(env)
    env.CreateFont = fakeWidget
    env.CreateFrame = fakeWidget
    env.CreateColor = function(r, g, b, a) return { GetRGBA = function() return r, g, b, a end } end
    env.UIParent = fakeWidget()
    env.WorldFrame = fakeWidget()
    env.GameTooltip = fakeWidget()
    env.hooksecurefunc = function() end
    env.GameFontNormal = setmetatable({}, { __index = function(_, k)
        if k == "GetFont" then return function() return "font", 12, "" end end
        return function() end
    end })
    H.loadModule("Shared/Utils.lua", env, ns)
    H.loadModule("Shared/SearchText.lua", env, ns)
    -- Frames that keep their handlers, so the watcher's events can be sent.
    local frames = {}
    env.CreateFrame = function()
        local f = H.newFrame()
        frames[#frames + 1] = f
        return f
    end
    env.GetUnitName = function() return "Thrall" end
    env.UnitName = function() return "Thrall" end
    env.GetRealmName = function() return "Realm" end
    env.UnitClass = function() return "Warrior", "WARRIOR" end
    env.UnitLevel = function() return 60 end
    env.GetMoney = function() return opts.money or 100 end
    env.GetRealZoneText = function() return "Orgrimmar" end
    env.GetSubZoneText = function() return "" end
    env.GetInventoryItemLink = function(_, slot) return (opts.gear or {})[slot] end
    env.GetDetailedItemLevelInfo = function(link) return (opts.itemLevels or {})[link] end
    env.EasyFindDB = opts.db or {}
    env.EasyFind.db = env.EasyFindDB
    ns.Stored = {}
    ns.BANK_CACHE_VER, ns.BAG_CACHE_VER = BANK_VER, BAG_VER
    LoadStored(env, ns, "function Stored.ItemIcon(itemID)", "Stored.BAG_STORED_KEYWORDS")
    H.loadModule("Database/Characters.lua", env, ns)
    return env, ns, frames
end

local function Pack(ns, rows, spec)
    return ns.Utils.PackRows(rows, spec or ns.Stored.STORED_ITEM_ROW_SPEC)
end

-- A layout from slots naming their item, in the shape Stored.Layout keeps:
-- each slot points at its item's row in the record.
local function Layout(ns, items, slots, sizes, names)
    local rowOf = {}
    for i, item in ipairs(items) do rowOf[item.itemID] = i end
    local rows = {}
    for i, s in ipairs(slots) do rows[i] = { tab = s.tab, slot = s.slot, row = rowOf[s.itemID], count = s.count } end
    return ns.Stored.Layout(rows, sizes, names)
end

-- An alt's bag record in the shape PersistBagContents writes.
local function BagRecord(ns, name, items, slots, sizes, names)
    return {
        name = name, realm = "Realm", class = "MAGE", scannedAt = 1,
        packed = Pack(ns, items),
        layout = Layout(ns, items, slots, sizes, names),
    }
end

local tests = {}

-- ==== folded text ===========================================================

function tests.fold_accentsAndCaseGo()
    local _, ns = World()
    local Fold = ns.CharacterData.Fold
    H.assertEq(Fold("Thrâll"), "thrall")
    H.assertEq(Fold("ÆLFRÏC"), "aelfric")
    H.assertEq(Fold("Łukasz"), "lukasz")
    H.assertEq(Fold("Ёжик"), Fold("ёжик"), "Cyrillic either case")
    H.assertEq(Fold("어둠"), "어둠", "Hangul as it is")
end

function tests.words_pluralAndSkippedWords()
    local _, ns = World()
    local Data = ns.CharacterData
    local words = Data.Words("Potions bank", {})
    H.assertTrue(Data.MatchesAll(Data.Fold("Major Healing Potion"), words, { [2] = true }), "potions finds a Potion")
    H.assertFalse(Data.MatchesAll(Data.Fold("Major Healing Potion"), words), "bank is a word to find unless skipped")
end

-- ==== items in slot order ===================================================

function tests.sections_eachBagsItemsInTheOrderTheySit_noEmptySlots()
    local db = { bagCacheVer = BAG_VER, bagCache = { chars = {} } }
    local _, ns = World({ db = db })
    db.bagCache.chars["Jaina-Realm"] = BagRecord(ns, "Jaina",
        { { itemID = 10, count = 3, name = "Linen Cloth" }, { itemID = 20, count = 1, name = "Hearthstone" },
          { itemID = 30, count = 1, name = "Silk Cloth" } },
        { { tab = 1, slot = 3, itemID = 10, count = 3 }, { tab = 0, slot = 1, itemID = 20, count = 1 },
          { tab = 1, slot = 1, itemID = 30, count = 1 } },
        { [0] = 2, [1] = 3, [2] = 4 }, { [0] = "Backpack", [1] = "Linen Bag", [2] = "Empty Bag" })
    local sections = ns.CharacterData.Sections("Jaina-Realm", "items")
    H.assertEq(#sections, 2, "a section per bag with something in it")
    H.assertEq(sections[1].header, "Backpack")
    H.assertEq(#sections[1].cells, 1, "no empty slots")
    H.assertEq(sections[1].cells[1].name, "Hearthstone")
    H.assertEq(sections[2].header, "Linen Bag")
    H.assertEq(sections[2].cells[1].name, "Silk Cloth", "slot 1 before slot 3")
    H.assertEq(sections[2].cells[2].count, 3)
    H.assertEq(sections[2].cells[2].place, "bags")
    -- Where each sits, for the game's own bag tooltip and cooldown.
    H.assertEq(sections[1].cells[1].bag, 0)
    H.assertEq(sections[1].cells[1].slot, 1)
    H.assertEq(sections[2].cells[1].bag, 1)
    H.assertEq(sections[2].cells[2].slot, 3)
end

function tests.sections_aRecordFromBeforeSlots_listsItsItemsOnce()
    local db = { bankCacheVer = BANK_VER, bankCache = { chars = {} } }
    local _, ns = World({ db = db })
    db.bankCache.chars["Jaina-Realm"] = { name = "Jaina", realm = "Realm", packed = Pack(ns, {
        { itemID = 30, count = 20, tab = -1, slot = 4, name = "Silk Cloth" } }) }
    local sections = ns.CharacterData.Sections("Jaina-Realm", "items")
    H.assertEq(#sections, 1)
    H.assertEq(sections[1].place, "bank")
    H.assertEq(sections[1].cells[1].name, "Silk Cloth")
    H.assertEq(sections[1].cells[1].count, 20)
end

function tests.everyCharacter_aHeaderEach_itemsOnly_thenTheWarband()
    local db = { bagCacheVer = BAG_VER, bagCache = { chars = {} }, bankCacheVer = BANK_VER, bankCache = { chars = {} } }
    local _, ns = World({ db = db })
    db.bagCache.chars["Jaina-Realm"] = BagRecord(ns, "Jaina", { { itemID = 10, count = 1, name = "Linen Cloth" } },
        { { tab = 0, slot = 3, itemID = 10, count = 1 } }, { [0] = 16 }, { [0] = "Backpack" })
    local wool = { { itemID = 40, count = 5, name = "Wool Cloth" } }
    db.bankCache.account = { packed = Pack(ns, wool),
        layout = Layout(ns, wool, { { tab = 12, slot = 1, itemID = 40, count = 5 } }, { [12] = 98 }, { [12] = "Tab 1" }) }
    local sections = ns.CharacterData.Sections(nil, "items")
    local jaina
    for _, s in ipairs(sections) do if s.header == "Jaina" then jaina = s end end
    H.assertNotNil(jaina, "Jaina's section")
    H.assertEq(#jaina.cells, 1, "no empty slots across characters")
    H.assertEq(jaina.charKey, "Jaina-Realm")
    local last = sections[#sections]
    H.assertEq(last.place, "warband")
    H.assertEq(last.cells[1].count, 5)
end

-- @bags and @bank (2026-11-04): each character's own place as a section,
-- the logged-in one first, the warband bank after the banks.
function tests.bagsAndBank_aSectionPerCharacter_theLoggedInOneFirst()
    local db = { bagCacheVer = BAG_VER, bagCache = { chars = {} }, bankCacheVer = BANK_VER, bankCache = { chars = {} },
                 charProfileCacheVer = 1, charProfileCache = {
                     ["Jaina-Realm"] = { name = "Jaina", realm = "Realm", class = "MAGE", seenAt = 50 } } }
    local _, ns = World({ db = db })
    local linen = { { itemID = 10, count = 1, name = "Linen Cloth" } }
    local wool = { { itemID = 40, count = 5, name = "Wool Cloth" } }
    local silk = { { itemID = 70, count = 2, name = "Silk Cloth" } }
    db.bagCache.chars["Jaina-Realm"] = BagRecord(ns, "Jaina", linen,
        { { tab = 0, slot = 1, itemID = 10, count = 1 } }, { [0] = 16 }, { [0] = "Backpack" })
    db.bagCache.chars["Thrall-Realm"] = BagRecord(ns, "Thrall", silk,
        { { tab = 0, slot = 2, itemID = 70, count = 2 } }, { [0] = 16 }, { [0] = "Backpack" })
    db.bagCache.chars["Thrall-Realm"].class = "WARRIOR"
    db.bankCache.chars["Jaina-Realm"] = BagRecord(ns, "Jaina", wool,
        { { tab = -1, slot = 1, itemID = 40, count = 5 } }, { [-1] = 28 }, { [-1] = "Bank" })
    db.bankCache.account = { packed = Pack(ns, wool),
        layout = Layout(ns, wool, { { tab = 12, slot = 1, itemID = 40, count = 5 } }, { [12] = 98 }, { [12] = "Tab 1" }) }
    local bags = ns.CharacterData.Sections(nil, "bags")
    H.assertEq(#bags, 2)
    H.assertEq(bags[1].header, "Thrall", "the logged-in character first")
    H.assertEq(bags[1].cells[1].name, "Silk Cloth")
    H.assertEq(bags[2].header, "Jaina")
    H.assertEq(#bags[2].cells, 1, "bags only: Jaina's bank stays out")
    local bank = ns.CharacterData.Sections(nil, "bank")
    H.assertEq(bank[1].header, "Jaina", "Thrall has no bank on record")
    H.assertEq(bank[1].cells[1].name, "Wool Cloth")
    H.assertEq(bank[#bank].place, "warband", "the warband bank after the banks")
end

function tests.gear_inSlotOrder_fromTheLinks()
    local gear = { [1] = "|cff0070dd|Hitem:111::|h[Helm]|h|r", [5] = "|cffa335ee|Hitem:555::|h[Chest]|h|r" }
    local _, ns = World({ gear = gear })
    local sections = ns.CharacterData.Sections(ns.CurrentCharacterKey(), "gear")
    H.assertEq(#sections[1].cells, 2)
    H.assertEq(sections[1].cells[1].itemID, 111)
    H.assertEq(sections[1].cells[1].name, "Helm")
    H.assertEq(sections[1].cells[2].link, gear[5])
end

-- ==== the profile ===========================================================

function tests.snapshot_recordsTheCharacter()
    local _, ns = World({ money = 4321 })
    ns.CharacterData.Snapshot()
    local p = ns.CharacterData.Get("Thrall-Realm")
    H.assertEq(p.level, 60)
    H.assertEq(p.zone, "Orgrimmar")
    H.assertEq(p.money, 4321)
    H.assertEq(p.class, "WARRIOR")
    H.assertTrue(p.isCurrent)
end

-- A logout to the character list reads 0 money (Forever, /efd goldwatch,
-- 2026-11-14): @alts showed every character left that way with no gold.
local function Watcher(frames)
    local watcher
    for _, f in ipairs(frames) do if f._handlers.OnEvent then watcher = f end end
    return function(event, ...) watcher._handlers.OnEvent(watcher, event, ...) end
end

function tests.aLogout_keepsTheMoneyLastRead()
    local money = 4321
    local env, ns, frames = World()
    env.GetMoney = function() return money end
    local Send = Watcher(frames)
    ns.CharacterData.Snapshot()
    money = 5000
    Send("PLAYER_MONEY")
    money = 0
    Send("PLAYER_LOGOUT")
    H.assertEq(env.EasyFindDB.charProfileCache["Thrall-Realm"].money, 5000, "the money at its last change, not the logout's 0")
end

function tests.aZeroAnOlderLogoutSaved_givesWayToTheLedger()
    local db = { charProfileCache = {}, charGold = { ["Jaina-Realm"] = 2495 } }
    local env, ns = World({ db = db })
    db.charProfileCacheVer = ns.CHAR_PROFILE_CACHE_VER
    db.charProfileCache["Jaina-Realm"] = { name = "Jaina", realm = "Realm", class = "MAGE", money = 0, seenAt = 1 }
    H.assertEq(ns.CharacterData.Get("Jaina-Realm").money, 2495)
    env.EasyFindDB.charGold["Jaina-Realm"] = nil
    ns.CharacterData.Invalidate()
    H.assertEq(ns.CharacterData.Get("Jaina-Realm").money, 0, "a real 0 stays when the ledger knows nothing else")
end

-- Each worn item's level, for @upgrades: kept while the same item stays
-- in its slot and the client has it uncached, dropped once it changes.
function tests.snapshot_keepsEachWornItemsLevel()
    local gear, levels = { [1] = "helm-a", [5] = "chest-b" }, { ["helm-a"] = 30 }
    local _, ns = World({ gear = gear, itemLevels = levels })
    local Data = ns.CharacterData
    Data.Snapshot()
    local p = Data.Get("Thrall-Realm")
    H.assertEq(p.gear[1], "helm-a", "the list entry carries the gear")
    H.assertEq(p.gearLevel[1], 30)
    H.assertNil(p.gearLevel[5], "not cached yet")
    levels["chest-b"], levels["helm-a"] = 40, nil
    Data.Snapshot()
    p = Data.Get("Thrall-Realm")
    H.assertEq(p.gearLevel[5], 40)
    H.assertEq(p.gearLevel[1], 30, "the same helm, uncached now: its level kept")
    gear[1] = "helm-c"
    Data.Snapshot()
    H.assertNil(Data.Get("Thrall-Realm").gearLevel[1], "another helm: the old level goes")
end

function tests.playedTime_countsOnWhileOnline_neverOffline()
    local env, ns = World()
    local Data = ns.CharacterData
    Data.Snapshot()
    env._clock.now = 5
    Data.RecordPlayed(1000)
    env._clock.now = 105
    Data.Snapshot()
    local p = env.EasyFindDB.charProfileCache["Thrall-Realm"]
    H.assertEq(p.played, 1100, "100 s online after the reading")
    -- The next session, a day later: the time offline is not played.
    local env2, ns2 = World({ db = env.EasyFindDB })
    env2._clock.now = 86400
    ns2.CharacterData.Snapshot()
    H.assertEq(p.played, 1100, "a login adds nothing")
    env2._clock.now = 86450
    ns2.CharacterData.Snapshot()
    H.assertEq(p.played, 1150)
end

function tests.playedAsked_quietly_onlyTheGameChatWindowsStopHearingIt()
    local env, ns, frames = World()
    local unregistered, registered, asked = {}, {}, 0
    local function ChatWindow(name)
        return { GetName = function() return name end,
                 UnregisterEvent = function(_, e) unregistered[name] = e end,
                 RegisterEvent = function(_, e) registered[name] = e end }
    end
    local windows = { ChatFrame1 = ChatWindow("ChatFrame1"), ChatFrame3 = ChatWindow("ChatFrame3"),
                      Other = ChatWindow("SomeAddonFrame") }
    env.GetFramesRegisteredForEvent = function() return windows.ChatFrame1, windows.Other, windows.ChatFrame3 end
    env.RequestTimePlayed = function() asked = asked + 1 end
    ns.CharacterData.AskPlayedQuietly()
    H.assertEq(asked, 1)
    H.assertEq(unregistered.ChatFrame1, "TIME_PLAYED_MSG")
    H.assertEq(unregistered.ChatFrame3, "TIME_PLAYED_MSG")
    H.assertNil(unregistered.SomeAddonFrame, "another addon's frame keeps hearing it")
    -- The answer arrives: recorded, and the windows hear again a frame on.
    local watcher
    for _, f in ipairs(frames) do if f._handlers.OnEvent then watcher = f end end
    watcher._handlers.OnEvent(watcher, "TIME_PLAYED_MSG", 3600, 60)
    env._clock:advance(0.1)
    H.assertEq(registered.ChatFrame1, "TIME_PLAYED_MSG")
    H.assertEq(registered.ChatFrame3, "TIME_PLAYED_MSG")
    H.assertEq(env.EasyFindDB.charProfileCache["Thrall-Realm"].played, 3600)
end

function tests.list_theLoggedInOneFirst_thenTheLastPlayed()
    local db = { charProfileCache = {
        ["Jaina-Realm"] = { name = "Jaina", realm = "Realm", class = "MAGE", seenAt = 50 },
        ["Bob-Realm"] = { name = "Bob", realm = "Realm", class = "ROGUE", seenAt = 90 },
    }, charProfileCacheVer = 1 }
    local _, ns = World({ db = db })
    local list = ns.CharacterData.List()
    H.assertEq(list[1].name, "Thrall")
    H.assertEq(list[2].name, "Bob")
    H.assertEq(list[3].name, "Jaina")
end

function tests.gold_fromTheLedger_beforeAProfile()
    local db = { charGold = { ["Jaina-ArgentDawn"] = 777 }, bagCacheVer = BAG_VER,
                 bagCache = { chars = { ["Jaina-Argent Dawn"] = { name = "Jaina", realm = "Argent Dawn" } } } }
    local _, ns = World({ db = db })
    H.assertEq(ns.CharacterData.Get("Jaina-Argent Dawn").money, 777)
end

-- ==== the classic bank ======================================================

function tests.classicBank_theMainSlotsThenEachBankBag()
    local env, ns = World()
    env.C_Bank = nil
    env.BANK_CONTAINER, env.NUM_BAG_SLOTS, env.NUM_BANKBAGSLOTS = -1, 4, 2
    env.GetBagName = function(bag) return "Bag " .. bag end
    local contents = { [-1] = { [1] = { itemID = 7, stackCount = 2, hyperlink = "|Hitem:7|h[Rune]|h" } },
                       [5] = { [3] = { itemID = 7, stackCount = 1 } }, [6] = {} }
    env.C_Container = {
        GetContainerNumSlots = function(bag) return bag == -1 and 28 or (bag == 5 and 4 or 0) end,
        GetContainerItemInfo = function(bag, slot) return contents[bag] and contents[bag][slot] end,
    }
    LoadStored(env, ns, "function Stored.CollectBankTabs", "function Stored.BankCacheStore")
    local tabs = ns.Stored.GetCharacterBankTabs()
    H.assertEq(#tabs, 3, "the bank, then bank bags 5 and 6")
    H.assertEq(tabs[1].id, -1)
    H.assertEq(tabs[2].id, 5)
    H.assertEq(tabs[3].name, "Bag 6")
    local rows, names, seen, layout = ns.Stored.WalkBankTabs(tabs)
    H.assertEq(seen, 32)
    H.assertEq(#rows, 1, "one row per item")
    H.assertEq(rows[1].count, 3)
    H.assertEq(names[-1], "Bank")
    H.assertEq(layout.sizes[-1], 28)
    H.assertEq(layout.sizes[5], 4)
    H.assertNil(layout.sizes[6], "an empty bag slot holds no bag")
    H.assertEq(layout.slots[-1], "1*2", "the bank's first slot: row 1, two of it")
    H.assertEq(layout.slots[5], ",,1", "bag 5's third slot: row 1 once")
    H.assertNil(layout.slots[6])
end

function tests.layout_aSlotIsAFewPlainBytes()
    local _, ns = World()
    local slots = {}
    for slot = 1, 98 do slots[slot] = { tab = 6, slot = slot, row = slot, count = 200 } end
    local layout = ns.Stored.Layout(slots, { [6] = 98 }, {})
    H.assertTrue(#layout.slots[6] < 98 * 8, "a full tab of stacks: " .. #layout.slots[6] .. " bytes")
    H.assertNil(layout.slots[6]:find("[%c\\\"]"), "nothing a saved file escapes")
end

function tests.tabbedBank_staysOnTheTabs()
    local env, ns = World()
    env.Enum = { BankType = { Character = 0, Account = 2 } }
    env.BANK_CONTAINER = -1
    env.C_Bank = { FetchPurchasedBankTabData = function() return { { ID = 6, name = "Tab A" } } end }
    LoadStored(env, ns, "function Stored.CollectBankTabs", "function Stored.BankCacheStore")
    local tabs = ns.Stored.GetCharacterBankTabs()
    H.assertEq(#tabs, 1)
    H.assertEq(tabs[1].id, 6)
end

function tests.bagWalk_keepsEachSlotsCount_andEachBagsSize()
    local env, ns = World()
    env.C_Container = {
        GetContainerNumSlots = function(bag) return bag == 0 and 4 or 0 end,
        GetContainerItemInfo = function(_, slot)
            if slot == 1 then return { itemID = 9, stackCount = 5, iconFileID = 1 } end
            if slot == 4 then return { itemID = 9, stackCount = 2, iconFileID = 1 } end
        end,
    }
    LoadStored(env, ns, "function ns.MaxCarriedBagIndex()", "-- Spec switching and saved talent loadouts")
    local map, order, seen, sizes = ns.Stored.WalkPlayerBags()
    H.assertEq(seen, 4)
    H.assertEq(sizes[0], 4)
    H.assertEq(order[1], 9)
    H.assertEq(map[9].totalCount, 7)
    H.assertEq(map[9].locations[2].slot, 4)
    H.assertEq(map[9].locations[2].count, 2)
end

-- ==== tags and pages ========================================================

local function Pages(db, caps)
    local env, ns = World({ db = db })
    ns.Caps = caps
    ns.Filters.GetUIBucket = function() return nil end
    ns.Search.GetSelectedIndex = function() return 0 end
    ns.Search.GetSearchFrame = function() return nil end
    ns.Filters.ShowHierarchicalResults = function() end
    ns.Filters.HideResults = function() end
    ns.Filters.OnSearchTextChanged = function() end
    ns.Filters.IsGuildAchievementData = function() return false end
    H.loadModule("Search/Filters/QuickFilter.lua", env, ns)
    ns.Answers = { CoinText = function(n) return n .. "c" end, PlainCoinText = function(n) return n .. "c" end }
    ns.Database.uiSearchData = {}
    ns.Database.RemoveEntriesByCategory = function(category)
        local data = ns.Database.uiSearchData
        for i = #data, 1, -1 do if data[i].category == category then table.remove(data, i) end end
    end
    ns.Stored.EmitStoredRow = function(entry, category)
        return { name = entry.row.name, category = category, storedHolders = entry.holders, storedCount = entry.total }
    end
    local shown = {}
    ns.Results.ShowHierarchicalResults = function(_, entries)
        for i = #shown, 1, -1 do shown[i] = nil end
        for i, e in ipairs(entries) do shown[i] = { name = e.name, data = e.data, isSectionHeader = e.isSectionHeader } end
    end
    env.SecondsToTime = function(s) return s .. "s" end
    H.loadModule("Search/Characters.lua", env, ns)
    return env, ns, shown
end

local function TwoJainas()
    return { charProfileCacheVer = 1, charProfileCache = {
        ["Jaina-Realm"] = { name = "Jaina", realm = "Realm", class = "MAGE", seenAt = 50, played = 7200, money = 50,
                            profs = { { name = "Tailoring", rank = 300, max = 300 } } },
        ["Jaina-Other"] = { name = "Jaina", realm = "Other", class = "MAGE", seenAt = 40 },
        ["Bôb-Realm"] = { name = "Bôb", realm = "Realm", class = "ROGUE", seenAt = 90, money = 25,
                          profs = { { name = "Tailoring", rank = 150, max = 300 } } },
    } }
end

function tests.tags_aSharedNameAnswersWithItsRealm()
    local _, ns = Pages(TwoJainas())
    local C = ns.Characters
    H.assertNil(C:ResolveToken("jaina", true), "two Jainas: the name alone is nobody")
    H.assertEq(C:ResolveToken("jaina-other", true).charKey, "Jaina-Other")
    H.assertEq(C:ResolveToken("bob", true).charKey, "Bôb-Realm", "accents fold")
    H.assertEq(C:ResolveToken("bo", false).charKey, "Bôb-Realm", "the one it starts")
    H.assertNil(C:ResolveToken("bo", true))
    local token
    for _, def in ipairs(C:Defs()) do if def.charKey == "Jaina-Other" then token = def.token end end
    H.assertEq(token, "@Jaina-Other")
end

function tests.tags_aFixedWordBeatsACharacter_anExactNameBeatsAPrefix()
    local db = { charProfileCacheVer = 1, charProfileCache = {
        ["Bank-Realm"] = { name = "Bank", realm = "Realm", class = "MAGE" },
        ["Mac-Realm"] = { name = "Mac", realm = "Realm", class = "MAGE" },
    } }
    local _, ns = Pages(db)
    H.assertEq(ns.Filters:ResolveQuickFilterToken("bank").key, "bank", "@bank stays the bank")
    H.assertEq(ns.Filters:ResolveQuickFilterToken("mac").charKey, "Mac-Realm", "Mac over the start of macros")
    H.assertEq(ns.Filters:ResolveQuickFilterToken("ma").key, "macros", "a fixed alias")
    H.assertEq(ns.Filters:ResolveQuickFilterToken("alts").key, "alts")
end

function tests.suggestions_charactersJoinOnceALetterIsTyped()
    local _, ns = Pages(TwoJainas())
    local entries = ns.Filters:GetQuickFilterSuggestionEntries("")
    for _, e in ipairs(entries) do H.assertTrue(e.data.quickFilterDef.key ~= "character", "none on a bare @") end
    entries = ns.Filters:GetQuickFilterSuggestionEntries("jai")
    local n = 0
    for _, e in ipairs(entries) do if e.data.quickFilterDef.key == "character" then n = n + 1 end end
    H.assertEq(n, 2, "both Jainas")
end

function tests.altsPage_itsRows_theCharactersBehindOne()
    local _, ns, shown = Pages(TwoJainas())
    local alts = ns.Filters:ResolveQuickFilterToken("alts")
    ns.Characters:ShowView(alts, "")
    local names = {}
    for i, e in ipairs(shown) do names[i] = e.name end
    H.assertEq(names[1], "Items")
    H.assertEq(names[2], "FILTER_CHARACTERS")
    H.assertEq(names[3], "CHAR_PROFESSIONS")
    H.assertEq(shown[3].data.searchCommandDesc, "Tailoring", "the professions the account has")
    H.assertEq(shown[4].data.searchCommandDesc, "175c", "every character's gold, Thrall's 100 too")
    H.assertEq(names[5], "CHAR_PLAYED")
    H.assertEq(#shown, 5, "no character listed until asked")
    -- A name typed here finds the character.
    ns.Characters:ShowView(alts, "bôb")
    H.assertEq(#shown, 1)
    H.assertEq(shown[1].name, "Bôb")
end

function tests.altsPage_charactersAndProfessions_eachAPageOfTheirOwn()
    local _, ns, shown = Pages(TwoJainas())
    local alts = ns.Filters:ResolveQuickFilterToken("alts")
    ns.Characters:ShowView(alts, "")
    local chars, profs = shown[2].data.quickFilterDef, shown[3].data.quickFilterDef
    H.assertEq(chars.parentDef, alts)
    ns.Characters:ShowView(chars, "")
    H.assertEq(#shown, 4, "every character")
    H.assertEq(shown[1].name, "Thrall", "the logged-in one first")
    ns.Characters:ShowView(profs, "")
    H.assertEq(#shown, 2, "the two who have one")
    local byName = {}
    for _, e in ipairs(shown) do byName[e.name] = e.data.searchCommandDesc end
    H.assertEq(byName["Jaina"], "Tailoring 300")
    H.assertEq(byName["Bôb"], "Tailoring 150")
    H.assertEq(ns.Filters:PillText(profs), "@alts @professions")
end

-- The page open now takes Space after typed text, or Tab on it.
local function SpaceAfter(ns, typed)
    local text = typed .. " "
    return ns.Characters:AcceptTyped({ GetText = function() return text end, GetCursorPosition = function() return #text end })
end

local function TabOn(ns, typed)
    return ns.Characters:AcceptTab({ GetText = function() return typed end, GetCursorPosition = function() return #typed end })
end

-- An @ word on a page lists the pages under it; Space or Tab opens one,
-- never the word as it is typed (2026-12-09).
function tests.anAtWordOnAPage_listsThePagesUnderIt_spaceOrTabOpensOne()
    local _, ns, shown = Pages(TwoJainas())
    local alts = ns.Filters:ResolveQuickFilterToken("alts")
    ns.Filters:ApplyQuickFilter(alts, "")
    ns.Characters:ShowView(alts, "@")
    H.assertEq(shown[1].name, "Items", "a bare @ lists what is under @alts")
    H.assertEq(#shown, 12, "Items, Characters, Professions, Money, Lockouts, Mail, Rested XP, Net worth, four characters")
    ns.Characters:ShowView(alts, "@ite")
    H.assertEq(#shown, 1)
    H.assertEq(shown[1].data.searchCommandDesc, "@items")
    ns.Characters:ShowView(alts, "@items")
    H.assertEq(ns.Filters:GetQuickFilter(), alts, "the whole word typed: listed, not opened")
    H.assertEq(shown[1].data.searchCommandDesc, "@items")
    H.assertTrue(SpaceAfter(ns, "@items"))
    H.assertEq(ns.Filters:GetQuickFilter().gridKind, "items", "Space opens it")
    H.assertEq(ns.Filters:PillText(ns.Filters:GetQuickFilter()), "@alts @items")
    ns.Filters:ApplyQuickFilter(alts, "")
    ns.Characters:ShowView(alts, "@bob")
    H.assertEq(ns.Filters:GetQuickFilter(), alts, "a character's name typed: waits")
    H.assertTrue(SpaceAfter(ns, "@bob"))
    H.assertEq(ns.Filters:GetQuickFilter().charKey, "Bôb-Realm", "Space opens their page")
    H.assertTrue(TabOn(ns, "@ge"), "Tab takes a start")
    H.assertEq(ns.Filters:PillText(ns.Filters:GetQuickFilter()), "@alts @Bôb @gear")
    ns.Filters:ApplyQuickFilter(alts, "")
    ns.Characters:ShowView(alts, "@jaina")
    H.assertEq(#shown, 2, "two Jainas: both listed, neither opened")
    H.assertEq(SpaceAfter(ns, "@jaina"), false, "Space on a name two share opens neither")
    H.assertEq(ns.Filters:GetQuickFilter(), alts)
end

-- The money row opens every character's gold, the richest first (2026-11-04).
function tests.altsMoney_opensEachCharactersGold()
    local _, ns, shown = Pages(TwoJainas())
    local alts = ns.Filters:ResolveQuickFilterToken("alts")
    ns.Characters:ShowView(alts, "")
    local money = shown[4].data
    H.assertEq(money.copyText, "175c", "Ctrl+C still copies the total")
    local page = money.quickFilterDef
    H.assertNotNil(page, "the row opens a page")
    H.assertEq(page.parentDef, alts)
    -- Its hover says what the click opens, the copy beside it (2026-12-02).
    H.assertEq(page.openHint, string.format(ns.L["HINT_EACH_CHARACTERS_FMT"], page.label), "each character's money")
    H.assertEq(shown[1].data.quickFilterDef.openHint, ns.L["HINT_ALL_ITEMS"], "Items: every character's")
    local hints = Source("Search/Results/ActionHints.lua"):gsub("\r\n", "\n")
    local opens = assert(hints:find("data.quickFilterDef.openHint", 1, true))
    H.assertTrue(opens < assert(hints:find("return HINTS.copyChord", 1, true)), "the click named before the copy alone")
    ns.Characters:ShowView(page, "")
    local rows = {}
    for i, e in ipairs(shown) do rows[i] = e.name .. " " .. e.data.searchCommandDesc end
    H.assertEq(table.concat(rows, ", "), "Thrall 100c, Jaina 50c, Bôb 25c", "richest first, none without gold on record")
    H.assertEq(shown[1].data.copyText, "100c")
    H.assertEq(ns.Filters:PillText(page), "@alts @money")
    ns.Filters:ApplyQuickFilter(alts, "")
    H.assertTrue(SpaceAfter(ns, "@money"))
    H.assertEq(ns.Filters:GetQuickFilter(), page, "typed on @alts too, then Space")
end

function tests.bagsAndBank_openTheItemGrid()
    local _, ns = Pages(TwoJainas())
    local opened
    ns.Results.ShowItemGrid = function(_, def) opened = def end
    for _, word in ipairs({ "bags", "bank" }) do
        local def = ns.Filters:ResolveQuickFilterToken(word)
        H.assertEq(def.gridKind, word)
        ns.Characters:ShowView(def, "")
        H.assertEq(opened, def, "@" .. word .. " is a grid")
        H.assertNil(def.charKey, "every character's")
    end
end

-- A page's tag opens on Space, never as it is typed (2026-12-09).
function tests.aPagesTag_opensOnSpace_neverAsItIsTyped()
    local db = TwoJainas()
    db.charProfileCache["Bôbby-Realm"] = { name = "Bôbby", realm = "Realm", class = "MAGE" }
    local _, ns = Pages(db)
    local text = ""
    local box = { GetText = function() return text end, GetCursorPosition = function() return #text end }
    text = "@alts"
    ns.Filters:HandleQuickFilterTextChanged(box)
    H.assertNil(ns.Filters:GetQuickFilter(), "@alts typed: waits")
    text = "@alts "
    ns.Filters:HandleQuickFilterTextChanged(box)
    H.assertEq(ns.Filters:GetQuickFilter().key, "alts", "Space opens it")
    ns.Filters._quickFilter = nil
    text = "@bobby"
    ns.Filters:HandleQuickFilterTextChanged(box)
    H.assertNil(ns.Filters:GetQuickFilter(), "a whole name typed: waits")
    text = "@bob "
    ns.Filters:HandleQuickFilterTextChanged(box)
    H.assertEq(ns.Filters:GetQuickFilter().charKey, "Bôb-Realm", "Space on Bôb is Bôb, Bôbby there or not")
end

function tests.characterPage_itsRows_andItsItemsFound()
    local db = TwoJainas()
    db.bagCacheVer, db.bagCache = BAG_VER, { chars = {} }
    local _, ns, shown = Pages(db)
    db.bagCache.chars["Jaina-Realm"] = BagRecord(ns, "Jaina",
        { { itemID = 10, count = 4, name = "Major Mana Potion" } },
        { { tab = 0, slot = 1, itemID = 10, count = 3 }, { tab = 0, slot = 2, itemID = 10, count = 1 } },
        { [0] = 16 }, { [0] = "Backpack" })
    local jaina = ns.Filters:ResolveQuickFilterToken("jaina-realm")
    ns.Characters:OnApply(jaina)
    ns.Characters:ShowView(jaina, "")
    H.assertEq(shown[1].name, "Items")
    H.assertEq(shown[1].data.quickFilterDef.gridKind, "items")
    H.assertEq(shown[2].data.quickFilterDef.gridKind, "gear")
    H.assertEq(shown[1].data.quickFilterDef.parentDef, jaina, "Backspace steps back to Jaina")
    H.assertEq(ns.Filters:PillText(shown[1].data.quickFilterDef), "@alts @Jaina-Realm @items", "the pill says the way back")
    H.assertEq(shown[3].data.searchCommandDesc, "Tailoring 300/300", "her professions in one row")
    ns.Characters:ShowView(jaina, "potions")
    local item = shown[#shown].data
    H.assertEq(item.name, "Major Mana Potion")
    H.assertEq(item.storedCount, 4, "both stacks, one row")
    H.assertEq(item.storedHolders[1].tabName, "Backpack")
end

-- @upgrades (Search/Upgrades.lua) where the client ships its drops: a
-- row on each character's page, its own page under it, and @upgrades
-- for the character played now; each slot a divider over its drops.
function tests.upgrades_aPageUnderEachCharacter_andForTheOnePlayedNow()
    local env, ns, shown = Pages(TwoJainas(), { Has = function() return true end })
    ns.L.FILTER_UPGRADES = "Upgrades"
    H.loadModule("Search/Upgrades.lua", env, ns)
    local asked
    ns.Upgrades.Rows = function(entry)
        asked = entry and entry.key
        return { { name = "Head: empty", upgradeHeader = true, folded = "head" },
                 { name = "Helm", category = "Loot", itemID = 1, folded = "helm" } }
    end
    local jaina = ns.Filters:ResolveQuickFilterToken("jaina-realm")
    ns.Characters:OnApply(jaina)
    ns.Characters:ShowView(jaina, "")
    local page = shown[3].data.quickFilterDef
    H.assertEq(shown[3].name, "Upgrades", "after Items and Gear")
    H.assertEq(page.charView, "upgrades")
    H.assertEq(ns.Filters:PillText(page), "@alts @Jaina-Realm @upgrades")
    ns.Characters:ShowView(page, "")
    H.assertEq(asked, "Jaina-Realm", "her own gear")
    H.assertTrue(shown[1].isSectionHeader, "the slot a divider")
    H.assertEq(shown[1].name, "Head: empty")
    H.assertEq(shown[2].name, "Helm")
    H.assertTrue(not shown[2].isSectionHeader, "a reused entry forgets it was a divider")
    local top = ns.Filters:ResolveQuickFilterToken("upgrades")
    H.assertEq(top.charView, "upgrades")
    ns.Characters:OnApply(top)
    ns.Characters:ShowView(top, "")
    H.assertEq(asked, "Thrall-Realm", "@upgrades alone: the character played now")
    ns.Characters:ShowView(top, "nothing")
    H.assertEq(#shown, 1, "words finding nothing: one line")
    H.assertEq(shown[1].name, ns.L["CHAR_NO_MATCH"], "saying so")
end

function tests.upgrades_noRowOrTagWhereTheClientShipsNoDrops()
    local _, ns, shown = Pages(TwoJainas(), { Has = function(key) return key ~= "upgrades" end })
    H.assertNil(ns.Filters:ResolveQuickFilterToken("upgrades"), "pruned from the tags")
    local jaina = ns.Filters:ResolveQuickFilterToken("jaina-realm")
    ns.Characters:OnApply(jaina)
    ns.Characters:ShowView(jaina, "")
    H.assertEq(shown[3].data.searchCommandDesc, "Tailoring 300/300", "no Upgrades row")
end

function tests.characterInfo_aRowPerCharacterForEachFact()
    local _, ns = Pages(TwoJainas())
    ns.Database:PopulateDynamicCharPlayed()
    local rows = ns.Database.uiSearchData
    H.assertEq(#rows, 1, "only Jaina of Realm has a played time on record")
    H.assertEq(rows[1].category, "Character Played")
    H.assertEq(rows[1].quickFilterDef.charKey, "Jaina-Realm", "a click opens her page")
    H.assertEq(rows[1].factWords[1], "played", "it waits for its word")
    ns.Database:PopulateDynamicCharRows()
    local own
    for _, r in ipairs(rows) do if r.category == "Character" and r.name == "Bôb" then own = r end end
    H.assertNil(own.factWords, "the character's own row answers its name")
    ns.Database:PopulateDynamicCharGold()
    local gold = 0
    for _, r in ipairs(rows) do if r.category == "Character Gold" then gold = gold + 1 end end
    H.assertEq(gold, 3, "Thrall, Jaina, Bôb")
    ns.Database:PopulateDynamicCharPlayed()
    local played = 0
    for _, r in ipairs(rows) do if r.category == "Character Played" then played = played + 1 end end
    H.assertEq(played, 1, "a repopulate replaces its rows")
end

-- ==== lockouts (2026-11-19) =================================================

function tests.snapshot_keepsTheInstancesTheCharacterIsSavedTo()
    local env, ns = World()
    local saved = {
        { "Molten Core", 1, 7200, 9, true, false, 0, true, 40, "40 Player", 10, 3, false, 409 },
        { "Stratholme", 2, 0, 1, false, false, 0, false, 5, "Normal", 0, 0, false, 329 },
    }
    env.GetNumSavedInstances = function() return #saved end
    env.GetSavedInstanceInfo = function(i) return table.unpack(saved[i]) end
    ns.CharacterData.Snapshot()
    local locks = env.EasyFindDB.charProfileCache["Thrall-Realm"].lockouts
    H.assertEq(#locks, 1, "only the one still locked")
    H.assertEq(locks[1].n, "Molten Core")
    H.assertEq(locks[1].u, env.time() + 7200, "when it resets, not how long from a login long past")
    H.assertEq(locks[1].id, 409)
    H.assertEq(locks[1].k, 3)
    H.assertEq(locks[1].of, 10)
    H.assertTrue(locks[1].r)
end

local function Saved(env)
    local db = TwoJainas()
    local now = os.time()
    db.charProfileCache["Bôb-Realm"].lockouts = {
        { n = "Molten Core", u = now + 90000, d = "40 Player", r = true, id = 409, k = 3, of = 10 },
        { n = "Zul'Gurub", u = now - 5, d = "20 Player", r = true, id = 309 },
    }
    return db
end

function tests.lockouts_aPageOnAlts_aRowPerCharacterAndInstance()
    local env, ns, shown = Pages(Saved())
    env.time = os.time
    ns.CharacterData.Invalidate()
    local alts = ns.Filters:ResolveQuickFilterToken("alts")
    ns.Characters:ShowView(alts, "")
    local row
    for _, e in ipairs(shown) do if e.name == "CHAR_LOCKOUTS" then row = e.data end end
    H.assertNotNil(row, "a Lockouts row on @alts")
    ns.Characters:ShowView(row.quickFilterDef, "")
    H.assertEq(#shown, 1, "the lockout that has reset is gone")
    H.assertEq(shown[1].name, "Molten Core")
    local line = shown[1].data.searchCommandDesc
    H.assertTrue(line:find("Bôb: 40 Player, 3/10, ", 1, true) == 1, "who, the size, the bosses down, the time left: " .. line)
    H.assertEq(ns.Filters:PillText(row.quickFilterDef), "@alts @lockouts")
end

function tests.lockouts_aCharactersOwnPage_andNoRowForOneSavedNowhere()
    local env, ns, shown = Pages(Saved())
    env.time = os.time
    ns.CharacterData.Invalidate()
    local bob = ns.Filters:ResolveQuickFilterToken("bob")
    ns.Characters:OnApply(bob)
    ns.Characters:ShowView(bob, "")
    local row
    for _, e in ipairs(shown) do if e.name == "CHAR_LOCKOUTS" then row = e.data end end
    H.assertTrue(row ~= nil and row.searchCommandDesc:find("Molten Core (", 1, true) == 1, "named on his page")
    ns.Characters:ShowView(row.quickFilterDef, "")
    H.assertEq(#shown, 1)
    local jaina = ns.Filters:ResolveQuickFilterToken("jaina-realm")
    ns.Characters:OnApply(jaina)
    ns.Characters:ShowView(jaina, "")
    for _, e in ipairs(shown) do H.assertTrue(e.name ~= "CHAR_LOCKOUTS", "Jaina is saved nowhere") end
end

function tests.lockouts_anInstanceRowSaysWhoIsSaved()
    local env, ns = Pages(Saved())
    env.time = os.time
    ns.L.SUBTEXT_SAVED_FMT = "Saved: %s"
    ns.CharacterData.Invalidate()
    local byID = ns.Characters.SavedSubtext("Geschmolzener Kern", 409)
    H.assertTrue(byID ~= nil and byID:find("Bôb (", 1, true) ~= nil, "by the instance's id: " .. tostring(byID))
    H.assertNotNil(ns.Characters.SavedSubtext("molten core"), "or its name, any case")
    H.assertNil(ns.Characters.SavedSubtext("Zul'Gurub", 309), "a lockout that has reset says nothing")
    H.assertNil(ns.Characters.SavedSubtext("Stratholme"))
end

-- ==== who can craft an item (2026-11-19) ====================================

local function Crafting(env, ns, learned)
    env.GetProfessions = function() return 1, nil, nil, nil, 2 end
    env.GetProfessionInfo = function(i)
        if i == 1 then return "Tailoring", 1, 150, 300, 0, 0, 197 end
        if i == 2 then return "Cooking", 1, 80, 300, 0, 0, 185 end
    end
    ns.PROFESSION_RECIPES = {
        [197] = { recipesByPage = { [9] = "10,11,12" }, _makesCache = { [9] = { 100, 101, 102 } } },
        [185] = { recipesByPage = { [8] = "20,21" } },
    }
    ns.Database.IsRecipeLearned = function(id) return learned[id] == true end
    ns.Database.PageRecipeIDs = function(data, pageID)
        local ids = {}
        for id in data.recipesByPage[pageID]:gmatch("%d+") do ids[#ids + 1] = tonumber(id) end
        return ids
    end
    env.C_TradeSkillUI = { GetRecipeSchematic = function(id) return { outputItemID = id + 500 } end }
end

function tests.crafts_theItemsTheLearnedRecipesMake_perProfession()
    local env, ns = World()
    Crafting(env, ns, { [10] = true, [12] = true, [21] = true })
    ns.CharacterData.Snapshot()
    local crafts = env.EasyFindDB.charProfileCache["Thrall-Realm"].crafts
    H.assertEq(crafts.Tailoring, ",100,102,", "the shipped item of each learned recipe, the unlearned one left out")
    H.assertEq(crafts.Cooking, ",521,", "no shipped item: the recipe's schematic names it")
end

function tests.crafts_readOncePerSession_thenAsARecipeIsLearned()
    local env, ns, frames = World()
    local learned = { [10] = true }
    Crafting(env, ns, learned)
    ns.CharacterData.Snapshot()
    learned[11] = true
    ns.CharacterData.Snapshot()
    local p = env.EasyFindDB.charProfileCache["Thrall-Realm"]
    H.assertEq(p.crafts.Tailoring, ",100,", "a later snapshot does not walk the recipes again")
    Watcher(frames)("NEW_RECIPE_LEARNED", 11)
    H.assertEq(p.crafts.Tailoring, ",100,101,", "a recipe learned does")
end

-- A few ms a frame, each recipe's schematic asked once a session: all at
-- once, a retail crafter's recipes ran past the game's script limit (a
-- player's report, 2026-11-24). Every lookup here costs 1 ms.
function tests.crafts_areReadAFewMsAFrame_eachSchematicAskedOnce()
    local env, ns = World()
    Crafting(env, ns, { [10] = true, [12] = true, [20] = true, [21] = true })
    local ms, asked = 0, 0
    env.debugprofilestop = function() ms = ms + 1 return ms end
    local read = env.C_TradeSkillUI.GetRecipeSchematic
    env.C_TradeSkillUI.GetRecipeSchematic = function(id) asked = asked + 1 return read(id) end
    ns.CharacterData.Snapshot()
    local p = env.EasyFindDB.charProfileCache["Thrall-Realm"]
    H.assertNil(p.crafts, "not all in the snapshot's frame")
    for _ = 1, 10 do env._clock:advance(0) end
    H.assertEq(p.crafts and p.crafts.Tailoring, ",100,102,", "read on over the next frames")
    H.assertEq(p.crafts.Cooking, ",520,521,")
    H.assertEq(asked, 2, "a schematic for each of Cooking's two")
    ns.CharacterData.RecordCrafts()
    for _ = 1, 10 do env._clock:advance(0) end
    H.assertEq(asked, 2, "read again: no schematic asked twice")
end

function tests.crafters_everyCharacterWhoCanMakeTheItem()
    local db = TwoJainas()
    db.charProfileCache["Jaina-Realm"].crafts = { Tailoring = ",100,2996,", Enchanting = ",11287," }
    db.charProfileCache["Bôb-Realm"].crafts = { Tailoring = ",12996," }
    local _, ns = Pages(db)
    local hits = ns.CharacterData.Crafters(2996, "Bolt of Linen Cloth")
    H.assertEq(#hits, 1, "12996 holds 2996 as text, and is another item")
    H.assertEq(hits[1].entry.name, "Jaina")
    H.assertEq(hits[1].prof, "Tailoring")
    local rows = ns.Characters.CrafterRows(2996, "Bolt of Linen Cloth")
    H.assertEq(rows[1].name, "Jaina")
    H.assertEq(rows[1].searchCommandDesc, "Tailoring", "the profession under the name")
    H.assertEq(rows[1].quickFilterDef.charKey, "Jaina-Realm", "a click opens her page")
    H.assertEq(#ns.Characters.CrafterRows(5, "Nothing"), 0)
end

function tests.crafters_onTheClassicClients_byTheRecipesName()
    local db = TwoJainas()
    db.classicRecipes = { ["Bôb-Realm"] = { ["First Aid"] = { recipes = { ["Linen Bandage"] = 133685 } } } }
    local _, ns = Pages(db, { classic = true, era = true, Has = function() return false end })
    local hits = ns.CharacterData.Crafters(1251, "Linen Bandage")
    H.assertEq(#hits, 1)
    H.assertEq(hits[1].entry.name, "Bôb")
    H.assertEq(hits[1].prof, "First Aid")
end

-- ==== the mail page (2026-11-19) ============================================

function tests.mail_aPageOfEveryCharactersMail_theSoonestGoneFirst()
    local db = TwoJainas()
    local env, ns, shown = Pages(db)
    local mail = {
        ["Jaina-Realm"] = { name = "Jaina", class = "MAGE", money = 500,
            items = { { itemID = 2589, name = "Linen Cloth", count = 20, expires = 900 } } },
        ["Bôb-Realm"] = { name = "Bôb", class = "ROGUE", money = 0,
            items = { { itemID = 2840, name = "Copper Bar", count = 4, expires = 300 } } },
    }
    ns.Stores = { Mail = function(key) return mail[key] end, DaysLeft = function(t) return t .. "s" end }
    ns.L.CHAR_MAIL_ITEMS_FMT = "%d items"
    local alts = ns.Filters:ResolveQuickFilterToken("alts")
    ns.Characters:ShowView(alts, "")
    local row
    for _, e in ipairs(shown) do if e.name == "Mail" then row = e.data end end
    H.assertTrue(row ~= nil and row.searchCommandDesc == "2 items", "a Mail row on @alts")
    ns.Characters:ShowView(row.quickFilterDef, "")
    H.assertEq(shown[1].name, "Copper Bar", "the one gone soonest first")
    H.assertEq(shown[1].data.storedSubtext, "Bôb: 4, 300s")
    H.assertEq(shown[1].data.category, "Mail")
    H.assertEq(shown[2].name, "Linen Cloth")
    H.assertEq(shown[3].name, "Jaina", "then the money waiting")
    H.assertEq(shown[3].data.searchCommandDesc, "500c")
    ns.Characters:ShowView(row.quickFilterDef, "copper")
    H.assertEq(#shown, 1, "typing narrows")
    H.assertTrue(env ~= nil)
end

-- Alt on an item row: who holds it, each with where (2026-11-26: the row
-- says "28 on alts", "need a way into seeing how many for each alt").
function tests.holders_eachCharacterMostFirst_thePlayedOneLive()
    local env, ns = Pages(TwoJainas())
    ns.PlayerName = function() return "Thrall" end
    local counts = {
        ["Jaina-Realm"] = { name = "Jaina", bags = 4, bank = 8 },
        ["Bôb-Realm"] = { name = "Bôb", bags = 0, bank = 3 },
        ["Guild-Realm"] = { name = "The Horde", guild = 5 },
        ["Thrall-Realm"] = { name = "Thrall", bags = 99 },
    }
    ns.StoredItemCounts = function(id) return id == 2589 and counts or nil end
    env.C_Item = { GetItemCount = function(id, withBank)
        if id ~= 2589 then return 0 end
        return withBank and 25 or 5
    end, GetItemIconByID = function(id) return "icon " .. id end }
    local rows = ns.Characters.HolderRows(2589)
    local lines = {}
    for i, row in ipairs(rows) do lines[i] = row.name .. ": " .. row.searchCommandDesc end
    H.assertEq(table.concat(lines, " | "),
        "Thrall: 25 (Bags 5, Bank 20) | Jaina: 12 (Bags 4, Bank 8) | The Horde: Guild Bank 5 | Bôb: Bank 3",
        "most first; the played one the game's count, not the old scan's; one place said alone")
    H.assertNotNil(rows[2].quickFilterDef, "a character's row opens its page")
    H.assertNil(rows[3].quickFilterDef, "a guild's bank is no character")
    -- The item itself at each row's right, so the page says what it lists.
    for _, row in ipairs(rows) do H.assertEq(row.specificIcon, "icon 2589") end
    -- Held by nobody: a line saying so, a click on it doing nothing.
    rows = ns.Characters.HolderRows(4306)
    H.assertEq(#rows, 1)
    H.assertEq(rows[1].name, ns.L["HOLDERS_NONE"])
    H.assertNotNil(rows[1].pageAction, "the page stays on a click")
    H.assertEq(rows[1].specificIcon, "icon 4306")
end

-- ==== rested XP (2026-11-27: "add rested xp tracking for alts in our addon
-- to the list of alts info") ==================================================

local function Leveling(env, rest)
    env.UnitXP = function() return rest.xp end
    env.UnitXPMax = function() return rest.max end
    env.GetXPExhaustion = function() return rest.pool end
    env.IsResting = function() return rest.inn == true end
    env.IsPlayerAtEffectiveMaxLevel = function() return rest.capped == true end
end

function tests.rested_readAtTheSnapshot_andAtOnceOnEachXpEvent()
    local env, ns, frames = World()
    local rest = { xp = 100, max = 1000, pool = 250, inn = true }
    Leveling(env, rest)
    local Send = Watcher(frames)
    ns.CharacterData.Snapshot()
    local p = env.EasyFindDB.charProfileCache["Thrall-Realm"]
    H.assertEq(p.rested, 250)
    H.assertEq(p.xpMax, 1000)
    H.assertTrue(p.resting)
    -- A kill outside: kept at once, a logout a moment later loses nothing.
    rest.pool, rest.xp, rest.inn = 150, 200, false
    Send("PLAYER_XP_UPDATE")
    H.assertEq(p.rested, 150)
    H.assertNil(p.resting, "out of the inn")
    -- The game answers nil for an empty pool: none, not unknown.
    rest.pool = nil
    Send("UPDATE_EXHAUSTION")
    H.assertEq(p.rested, 0)
    rest.max = 0
    Send("PLAYER_XP_UPDATE")
    H.assertEq(p.xpMax, 1000, "an unanswered read keeps what is held")
    rest.max, rest.capped = 1000, true
    Send("PLAYER_XP_UPDATE")
    H.assertNil(p.rested, "the level cap: nothing to track")
    H.assertNil(p.xpMax)
end

-- XP comes with every kill: a snapshot (gear, professions, lockouts) per
-- kill and six providers marked would be paid in every fight.
function tests.rested_xpEvents_markItsRowsOnceInTwoSeconds_withNoSnapshot()
    local env, ns, frames = World()
    Leveling(env, { xp = 0, max = 1000, pool = 100 })
    ns.CharacterData.Snapshot()
    local marked, gearReads = {}, 0
    ns.Database.MarkDynamicCategoryDirty = function(_, key) marked[#marked + 1] = key end
    env.GetInventoryItemLink = function() gearReads = gearReads + 1 end
    local Send = Watcher(frames)
    for _ = 1, 5 do Send("PLAYER_XP_UPDATE") end
    Send("UPDATE_EXHAUSTION")
    env._clock:advance(2.5)
    H.assertEq(table.concat(marked, ","), "charRested", "six events, one mark, the other facts left alone")
    H.assertEq(gearReads, 0, "no snapshot")
end

function tests.rested_anAltsPoolGrowsWhileItIsAway()
    local _, ns = World()
    local Rested = ns.CharacterData.Rested
    local HOUR, DAY = 3600, 86400
    local function Near(a, b) return math.abs(a - b) < 1e-6 end
    -- In an inn or city: a tenth of a level per 16 hours from the reading on.
    local inn = { xpMax = 1000, rested = 0, resting = true, restedAt = 0, seenAt = 500 }
    local share, full, left = Rested(inn, 16 * HOUR)
    H.assertTrue(Near(share, 0.1))
    H.assertFalse(full)
    H.assertTrue(math.abs(left - 14 * 16 * HOUR) < 1, "fourteen more tenths to the level and a half")
    share, full, left = Rested(inn, 11 * DAY)
    H.assertEq(share, 1.5, "never past a level and a half")
    H.assertTrue(full)
    H.assertEq(left, 0)
    -- Anywhere else: a quarter of that, and only from the logout.
    local field = { xpMax = 1000, rested = 500, restedAt = 0, seenAt = 64 * HOUR }
    H.assertTrue(Near(Rested(field, 128 * HOUR), 0.6), "a tenth in the 64 hours logged out, none in the 64 played before")
    -- A pandaren: twice the rate and twice the most.
    local panda = { xpMax = 1000, rested = 0, resting = true, restedAt = 0, race = "Pandaren" }
    H.assertTrue(Near(Rested(panda, 16 * HOUR), 0.2))
    share, full = Rested(panda, 40 * DAY)
    H.assertEq(share, 3)
    H.assertTrue(full)
    -- The one played now: the game's number as it is.
    local played = { isCurrent = true, xpMax = 1000, rested = 300, restedAt = 0, seenAt = 0 }
    share, full, left = Rested(played, 40 * DAY)
    H.assertTrue(Near(share, 0.3))
    H.assertFalse(full)
    H.assertNil(left, "out of a rest area it does not grow while played")
    H.assertNil(Rested({ level = 60 }), "one that gains no XP")
end

-- WoW Forever's Legacy talent Well Rested: 4% faster and 4% more a rank
-- (2026-11-30: "is our restedxp stuff taking into account the legacy
-- talent status in wow forever for more rested xp?"). Read off the
-- Adventure tree by its spell; the account's, so an alt's too.
function tests.rested_wellRested_buildsFaster_andHoldsMore_byItsRank()
    local env, ns = World()
    local Rested = ns.CharacterData.Rested
    local HOUR, DAY = 3600, 86400
    env.Constants = { LegacyConsts = { LEGACY_TREE_ADVENTURE_ID = 1188 } }
    env.C_Traits = {
        GetConfigIDByTreeID = function(tree) return tree == 1188 and 7 or nil end,
        GetTreeNodes = function() return { 110296, 110301 } end,
        GetNodeInfo = function(_, node)
            return node == 110301 and { entryIDs = { 136855 }, activeRank = 5, currentRank = 5 }
                or { entryIDs = { 136864 }, activeRank = 3, currentRank = 3 }
        end,
        GetEntryInfo = function(_, entry) return { definitionID = entry == 136855 and 141618 or 135530 } end,
        GetDefinitionInfo = function(def) return { spellID = def == 141618 and 1225478 or 1225472 } end,
    }
    local inn = { xpMax = 1000, rested = 0, resting = true, restedAt = 0, seenAt = 500 }
    local share = Rested(inn, 16 * HOUR)
    H.assertTrue(math.abs(share - 0.12) < 1e-6, "five ranks: a fifth faster, " .. tostring(share))
    local most, full = Rested(inn, 30 * DAY)
    H.assertTrue(math.abs(most - 1.8) < 1e-6, "and a fifth more held: " .. tostring(most))
    H.assertTrue(full)
end

local function Levelers()
    local db = TwoJainas()
    local jaina, bob = db.charProfileCache["Jaina-Realm"], db.charProfileCache["Bôb-Realm"]
    jaina.level, jaina.xpMax, jaina.rested, jaina.restedAt = 42, 1000, 1500, 50
    bob.level, bob.xpMax, bob.rested, bob.restedAt, bob.resting = 20, 1000, 300, 90, true
    return db
end

-- A character's own row says how rested it is while it still levels
-- (2026-11-30: "why when i look up a char it doesn't list rested xp here").
function tests.rested_onACharactersOwnRow_whileItStillLevels()
    local env, ns = Pages(Levelers())
    env._clock.now = 90
    local L = ns.L
    L.CHAR_LEVEL_FMT, L.CHAR_RESTED_SHORT_FMT = "Level %d", "%d%% rested"
    ns.Database:PopulateDynamicCharRows()
    local bob, thrall
    for _, r in ipairs(ns.Database.uiSearchData) do
        if r.category == "Character" and r.name:find("^B") then bob = r.searchCommandDesc end
        if r.category == "Character" and r.name:find("^Thrall") then thrall = r.searchCommandDesc end
    end
    H.assertTrue(bob ~= nil and bob:find("Level 20, 30% rested", 1, true) == 1, "after its level: " .. tostring(bob))
    H.assertTrue(thrall ~= nil and not thrall:find("rested", 1, true), "one that gains no XP says nothing: " .. tostring(thrall))
end

function tests.rested_aRowOnAlts_aPageOfThoseStillLeveling_aRowOnEachOwnPage()
    local env, ns, shown = Pages(Levelers())
    env._clock.now = 90
    env.SecondsToTime = function(s) return math.floor(s / 86400 + 0.5) .. " Days" end
    local L = ns.L
    L.CHAR_LEVEL_FMT, L.CHAR_RESTED_COUNT_FMT = "Level %d", "%d of %d fully rested"
    L.CHAR_RESTED_FULL_FMT, L.CHAR_RESTED_FULL_IN_FMT = "%d%%, full", "%d%%, full in %s"
    local alts = ns.Filters:ResolveQuickFilterToken("alts")
    ns.Characters:ShowView(alts, "")
    H.assertEq(shown[5].name, "CHAR_RESTED", "after the money")
    H.assertEq(shown[5].data.searchCommandDesc, "1 of 2 fully rested", "Thrall and the other Jaina gain no XP on record")
    local page = shown[5].data.quickFilterDef
    H.assertEq(ns.Filters:PillText(page), "@alts @rested")
    ns.Characters:ShowView(page, "")
    local rows = {}
    for i, e in ipairs(shown) do rows[i] = e.name .. ": " .. e.data.searchCommandDesc end
    H.assertEq(table.concat(rows, " | "), "Jaina: Level 42, 150%, full | Bôb: Level 20, 30%, full in 8 Days",
        "the most rested first, none that gains no XP")
    local bob = ns.Filters:ResolveQuickFilterToken("bob")
    ns.Characters:OnApply(bob)
    ns.Characters:ShowView(bob, "")
    local own
    for _, e in ipairs(shown) do if e.name == "CHAR_RESTED" then own = e.data end end
    H.assertEq(own.searchCommandDesc, "30%, full in 8 Days")
    H.assertEq(own.copyText, "30%, full in 8 Days")
    -- Character info: a row per character still leveling, for its word.
    ns.Database:PopulateDynamicCharRested()
    local facts = {}
    for _, r in ipairs(ns.Database.uiSearchData) do
        if r.category == "Character Rested" then facts[r.name] = r end
    end
    H.assertEq(facts["Bôb"].searchCommandDesc, "CHAR_RESTED: 30%, full in 8 Days")
    H.assertEq(facts["Bôb"].factWords[1], "rested")
    H.assertNil(facts["Thrall"], "none for one that gains no XP")
end

function tests.rested_noRowWhereNoCharacterIsLeveling()
    local _, ns, shown = Pages(TwoJainas())
    local alts = ns.Filters:ResolveQuickFilterToken("alts")
    ns.Characters:ShowView(alts, "")
    for _, e in ipairs(shown) do H.assertTrue(e.name ~= "CHAR_RESTED", "no rested row") end
    ns.Filters:ApplyQuickFilter(alts, "")
    H.assertTrue(SpaceAfter(ns, "@rested"))
    ns.Characters:ShowView(ns.Filters:GetQuickFilter(), "")
    H.assertEq(#shown, 1)
    H.assertEq(shown[1].name, "CHAR_RESTED_NONE", "typed anyway: one line saying so")
end

local pass, fail, failures = H.runSuite("Characters", tests)
return { pass = pass, fail = fail, failures = failures }
