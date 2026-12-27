-- The one-time chat notice after an upgrade (Core/Extensions.lua
-- NoteUpgrade, TellExtensions): the extensions the player had inside
-- EasyFind that went (Chat and GPS after 4.0.1, Notes after 4.3.0), each
-- one not installed a bracket link to its CurseForge page, then the other
-- extensions; from before 4.0.0, the extensions. Nothing from 5.0.0 on,
-- nothing for a new install, and never twice.
local H = require("Harness")

local function Read(path)
    local f = assert(io.open(H.ADDON_ROOT .. "/" .. path, "rb"))
    local src = f:read("*a"):gsub("\r\n", "\n")
    f:close()
    return src
end

local function Compare(a, b)
    local pa, pb = {}, {}
    for n in a:gmatch("%d+") do pa[#pa + 1] = tonumber(n) end
    for n in b:gmatch("%d+") do pb[#pb + 1] = tonumber(n) end
    for i = 1, 3 do
        local x, y = pa[i] or 0, pb[i] or 0
        if x ~= y then return x < y and -1 or 1 end
    end
    return 0
end

local inCombat = false

-- installed: addon -> true, or the Version its toc says; caps: the client.
local function Load(installed, caps)
    local src = Read("Core/Extensions.lua")
    local s = assert(src:find("local PAGE = ", 1, true), "the notice's start")
    local e = assert(src:find("local noticeWatch", s, true), "its end")
    local said, dialogs, menus = {}, {}, {}
    inCombat = false
    local ns = {
        version = "5.0.0", CHAT_LOGO = "EF ", Caps = caps or { forever = true },
        CompareVersion = Compare,
        BlueChatLink = function(target, label) return "[" .. label .. "](" .. target .. ")" end,
        ShowThemedDialog = function(opts) dialogs[#dialogs + 1] = opts end,
        Utils = { ShowCursorMenu = function(_, rows, opts) menus[#menus + 1] = { rows = rows, opts = opts } end },
        RequestOnboarding = function() return true end,
        Onboarding = { ShowExtensions = function(_, list, intro) menus[#menus + 1] = { list = list, intro = intro } end },
    }
    local env = setmetatable({
        ns = ns, L = {
            MAP_EXT_MOVED = "Moved to %s.",
            EXT_WENT_ONE_FMT = "went %s: %s.", EXT_WENT_MANY_FMT = "went %s: %s all.", EXT_GET_ONE_FMT = "get it %s.",
            EXT_SPLIT_GET_FMT = "get %s.", EXT_AND_FMT = "%s and %s",
            APP_CHAT = "Chat", APP_GPS = "GPS", APP_NOTES = "Notes",
            EXT_OTHERS_FMT = "others %s.", EXT_NEW_FMT = "new %s: %s.", EXT_PAGE_COPY = "copy it",
            FILTER_EXTENSIONS = "Extensions", EXT_PAGE_TT = "page", EXT_INSTALLED = "have",
            TUT_EXT_INTRO = "Click one for its link.", EXT_WINDOW_YOURS = "For yours.",
            EXT_OUTDATED_FMT = "%s %s is old.",
        },
        EasyFind = { db = {} }, EasyFindDB = {},
        C_AddOns = {
            DoesAddOnExist = function(name) return installed and installed[name] ~= nil or false end,
            IsAddOnLoaded = function(name) return installed and installed[name] ~= nil or false end,
            GetAddOnMetadata = function(name, field)
                local v = installed and installed[name]
                return field == "Version" and type(v) == "string" and v or "1.0.0"
            end,
        },
        InCombatLockdown = function() return inCombat end,
        time = os.time,
        print = function(line) said[#said + 1] = line end,
    }, { __index = _G })
    assert(load(src:sub(s, e - 1) .. "\nns.TryMapNotice = TellMapTabSplit", "=Extensions.lua notice", "t", env))()
    for _, x in ipairs(ns.FirstPartyExtensions) do
        if x.addon == "EasyFind_Chat" then x.slug = "easyfind-chat-extension" end
        if x.addon == "EasyFind_GPS" then x.slug = "easyfind-gps-navigation-extension" end
        if x.addon == "EasyFind_Notes" then x.slug = "easyfind-notes-extension" end
    end
    return ns, env.EasyFind.db, said, dialogs, menus, env.EasyFindDB
end

local CHAT = "[EasyFind: Chat Extension](easyfind:page:easyfind-chat-extension)"
local GPS = "[EasyFind: GPS Navigation Extension](easyfind:page:easyfind-gps-navigation-extension)"
local NOTES = "[EasyFind: Notes Extension](easyfind:page:easyfind-notes-extension)"
local PAGES = "[Extensions](easyfind:extensions)"

local tests = {}

function tests.fromTheBundledReleases_whereChatGPSAndNotesWent()
    local ns, db, said = Load()
    ns.NoteUpgrade("4.0.1")
    H.assertEq(db.extensionsNoticeFrom, "4.0.1")
    ns.TellExtensions()
    H.assertEq(said[1], "EF went 5.0.0: GPS, Notes and Chat all. get " .. GPS .. ", " .. NOTES .. " and " .. CHAT
        .. ". others " .. PAGES .. ".")
    H.assertNil(db.extensionsNoticeFrom, "told once")
    ns.TellExtensions()
    H.assertEq(#said, 1)
end

function tests.fromTheLastBundledNotes_notesWent()
    local ns, _, said = Load()
    ns.NoteUpgrade("4.3.0")
    ns.TellExtensions()
    H.assertEq(said[1], "EF went 5.0.0: Notes. get it " .. NOTES .. ". others " .. PAGES .. ".")
end

function tests.someAlreadyInstalled_onlyTheRestToGet()
    local ns, _, said = Load({ EasyFind_GPS = true, EasyFind_Notes = true })
    ns.NoteUpgrade("4.0.0")
    ns.TellExtensions()
    H.assertEq(said[1], "EF went 5.0.0: GPS, Notes and Chat all. get it " .. CHAT .. ". others " .. PAGES .. ".")
end

function tests.allInstalled_justTheNews()
    local ns, _, said = Load({ EasyFind_Notes = true })
    ns.NoteUpgrade("4.2.0")
    ns.TellExtensions()
    H.assertEq(said[1], "EF went 5.0.0: Notes. others " .. PAGES .. ".")
end

function tests.fromBeforeTheBundle_theLinkAlone()
    local ns, _, said = Load()
    ns.NoteUpgrade("3.5.0")
    ns.TellExtensions()
    H.assertEq(said[1], "EF new 5.0.0: " .. PAGES .. ".")
end

-- A hand-extracted 5.0.0 leaves 4.3.0's own Notes copy in its folder: that
-- copy (its Version in the bundled range) counts as none, links and all.
function tests.theCopyAnOlderEasyFindCameWith_countsAsNone()
    local ns, _, said, _, menus = Load({ EasyFind_Notes = "4.3.0", EasyFind_GPS = "1.2.0" })
    H.assertTrue(ns.OldExtensionCopy("EasyFind_Notes"), "4.3.0's copy")
    H.assertFalse(ns.OldExtensionCopy("EasyFind_GPS"), "an extension's own")
    H.assertFalse(ns.ExtensionInstalled("EasyFind_Notes"))
    ns.NoteUpgrade("4.3.0")
    ns.TellExtensions()
    H.assertEq(said[1], "EF went 5.0.0: Notes. get it " .. NOTES .. ". others " .. PAGES .. ".")
    ns.ShowExtensionPages()
    local listed = false
    for _, e in ipairs(menus[1].list) do listed = listed or e.addon == "EasyFind_Notes" end
    H.assertTrue(listed, "its card in the window, Get it (the card asks ExtensionInstalled)")
    H.assertNotNil(ns.ExtensionTipLink("EasyFind_Notes", "notes"), "still recommended")
    local had = Load({ EasyFind_Notes = "1.0.0" })
    H.assertTrue(had.ExtensionInstalled("EasyFind_Notes"), "the extension itself")
end

-- Notes asked for with none to load (/notes, a menu): where to get it,
-- in the notice's words, never "enable it in your AddOns list".
function tests.notesAskedForWithNone_saysWhereToGetIt()
    local ns, _, said = Load()
    ns.TellExtensionGone("EasyFind_Notes")
    H.assertEq(said[1], "EF went 5.0.0: Notes. get it " .. NOTES .. ".")
    local modules = Read("Search/Modules.lua")
    local s = assert(modules:find("function ns.RequestNotes()", 1, true))
    local gone = modules:find('ns.TellExtensionGone("EasyFind_Notes")', s, true)
    local load = modules:find('LoadCompanion("EasyFind_Notes")', s, true)
    H.assertTrue(gone ~= nil and gone < load, "told before any load")
    H.assertTrue(modules:find("if ns.OldExtensionCopy and ns.OldExtensionCopy(name) then return false end", 1, true) ~= nil,
        "the old copy is never loadable")
end

-- An extension of ours older than this EasyFind works with (GPS before
-- 1.6.0 carried its own creature catalog): a line with its page, each
-- session, until it is updated.
function tests.anExtensionTooOldForThisEasyFind_isToldToUpdate()
    local ns, _, said = Load({ EasyFind_GPS = "1.5.0" })
    ns.TellOutdatedExtensions()
    H.assertEq(said[1], "EF " .. GPS .. " 1.5.0 is old.")
    for _, version in ipairs({ "1.6.0", "1.6.1" }) do
        local fine, _, quiet = Load({ EasyFind_GPS = version })
        fine.TellOutdatedExtensions()
        H.assertEq(#quiet, 0, version)
    end
    local none, _, nothing = Load()
    none.TellOutdatedExtensions()
    H.assertEq(#nothing, 0, "not installed")
    H.assertTrue(Read("Core/Extensions.lua"):find("TellExtensions()\n        TellOutdated()", 1, true) ~= nil, "told at login")
end

-- The [Extensions] link: one menu of every page for this client,
-- installed ones checked, a row's click the page's address.
-- The [Extensions] link opens the extensions window (2026-12-05: "i HATE
-- the window-in-place in chat"): every one for this game, the player's first.
function tests.onlyAnUpgradeMissingTheTabGetsTheNoticeOnce()
    local ns, _, said, dialogs = Load()
    inCombat = true
    ns.TryMapNotice()
    H.assertEq(#said, 0)
    inCombat = false
    ns.TryMapNotice()
    ns.TryMapNotice()
    H.assertEq(#said, 1)
    H.assertTrue(said[1]:find("[EasyFind: Map Search Tab and Utilities Extension]", 1, true) ~= nil)
    local key = assert(said[1]:match("easyfind:page:([%w%-]+)"))
    ns.ShowExtensionPage(key)
    H.assertTrue(dialogs[1].editBoxDefault ~= nil)
    local fresh, _, welcome, _, _, db = Load()
    local main = Read("Core/Main.lua")
    local mark = assert(main:match("if not lastSeen then EasyFindDB.mapTabSplitSeen = true end"))
    assert(load(mark, "=new account", "t", { EasyFindDB = db }))()
    fresh.TryMapNotice()
    H.assertEq(#welcome, 0)
    local have, _, lines = Load({ EasyFind_MapSearch = true })
    have.TryMapNotice()
    H.assertEq(#lines, 0)
end

function tests.theExtensionsLinkListsEveryPage()
    local ns, _, _, _, windows = Load({ EasyFind_GPS = true })
    ns.ShowExtensionPages()
    local shown = windows[1]
    H.assertEq(#shown.list, 18, "the catalog on WoW Forever")
    local order = {}
    for _, e in ipairs(shown.list) do order[#order + 1] = (e.project:gsub("^EasyFind: ", ""):gsub(" Extension$", "")) end
    H.assertEq(table.concat(order, ", "), "Map Search Tab and Utilities, GPS Navigation, Notes, Chat, Questie, Fishing, HandyNotes, Auctionator, "
        .. "DungeonJournal, Classic Bestiary, Spoken, ALL THE THINGS, Pawn, TradeSkillMaster, RestedXP, AuctionMaster, "
        .. "CVar Browser, Forever Leveling BiS",
        "the order the cards show too")
    H.assertEq(shown.intro, "Click one for its link.")

    local retail, _, _, _, retailWindows = Load(nil, { retail = true })
    retail.ShowExtensionPages()
    local names = {}
    for _, e in ipairs(retailWindows[1].list) do names[#names + 1] = e.project end
    H.assertEq(#names, 13, "retail runs no Questie, Spoken, Classic Bestiary or DungeonJournal: " .. table.concat(names, ", "))
end

-- Never a menu at the cursor for these again: the window holds any number.
function tests.theExtensionsLinks_neverAMenuAtTheCursor()
    H.assertNil(Read("Core/Extensions.lua"):find("ShowCursorMenu", 1, true), "Core/Extensions.lua opens a cursor menu")
    local win = Read("Apps/Onboarding/ExtensionsWindow.lua")
    H.assertTrue(win:find('f:SetPoint("CENTER")', 1, true) ~= nil, "the window opens in the middle")
    H.assertTrue(win:find("Wizard.ExtensionCard(", 1, true) ~= nil, "with the tutorial's cards")
    H.assertTrue(win:find("CreateMinimalScrollBar", 1, true) ~= nil, "scrolling past its rows")
    H.assertTrue(Read("Apps/Onboarding/EasyFind_Onboarding.toc"):find("TutorialWizard.lua\nExtensionsWindow.lua") ~= nil,
        "loaded after the cards")
end

function tests.fromTheSplitOn_nothing()
    local ns, db, said = Load()
    ns.NoteUpgrade("5.0.0")
    H.assertNil(db.extensionsNoticeFrom)
    ns.TellExtensions()
    H.assertEq(#said, 0)
end

function tests.inAFight_keptForTheNextLogin()
    local ns, db, said = Load()
    ns.NoteUpgrade("4.0.1")
    inCombat = true
    ns.TellExtensions()
    H.assertEq(#said, 0)
    H.assertEq(db.extensionsNoticeFrom, "4.0.1")
    inCombat = false
    ns.TellExtensions()
    H.assertEq(#said, 1)
end

function tests.aPageLinkGivesTheAddressToCopy()
    local ns, _, _, dialogs = Load()
    ns.ShowExtensionPage("easyfind-questie-extension")
    H.assertEq(dialogs[1].editBoxDefault, "https://www.curseforge.com/wow/addons/easyfind-questie-extension")
    H.assertTrue(dialogs[1].readOnly and dialogs[1].single)
end

-- By its folder: its CurseForge address.
function tests.aPageOpensByItsFolder()
    local ns, _, _, dialogs = Load()
    ns.ShowExtensionPageOf("EasyFind_MapSearch")
    H.assertEq(dialogs[1].editBoxDefault,
        "https://www.curseforge.com/wow/addons/easyfind-map-search-tab-and-utilities-extension")
    ns.ShowExtensionPageOf("EasyFind_GPS")
    H.assertEq(dialogs[2].editBoxDefault, "https://www.curseforge.com/wow/addons/easyfind-gps-navigation-extension")
    ns.ShowExtensionPageOf("EasyFind_Nothing")
    H.assertEq(#dialogs, 2)
end

-- Main.lua hands the notice the version left, and page links to it.
function tests.mainWiresIt()
    local main = Read("Core/Main.lua")
    local block = assert(main:find("if lastSeen ~= nil then", 1, true))
    H.assertTrue(main:find("ns.NoteUpgrade(lastSeen)", block, true) ~= nil)
    H.assertTrue(main:find('PAGE_LINK_PREFIX = "easyfind:page:"', 1, true) ~= nil)
    H.assertTrue(main:find("ns.ShowExtensionPage(link:sub(#PAGE_LINK_PREFIX + 1))", 1, true) ~= nil)
    H.assertTrue(main:find('EXTENSIONS_LINK = "easyfind:extensions"', 1, true) ~= nil)
    H.assertTrue(main:find("link == EXTENSIONS_LINK then\n            ns.ShowExtensionPages()", 1, true) ~= nil)
end

-- An extension recommended where it would help (2026-11-02): its words a
-- link in the link blue, a click on them the page's address; nothing for
-- a player who has it or hid recommendations ("Hide extension
-- recommendations", General settings).
function tests.aRecommendationLinksThePage_untilHiddenOrInstalled()
    local ns, db, _, dialogs = Load()
    local link = ns.ExtensionTipLink("EasyFind_GPS", "EasyFind's GPS extension")
    H.assertTrue(link ~= nil and link:find("|Heasyfind:page:easyfind-gps-navigation-extension|hEasyFind's GPS extension|h", 1, true) ~= nil,
        "the words, linked: " .. tostring(link))
    H.assertTrue(link:find("^|cff%x%x%x%x%x%x") ~= nil, "in the link blue, no brackets")
    H.assertTrue(ns.ExtensionTipClick("easyfind:page:easyfind-gps-navigation-extension"))
    H.assertTrue(dialogs[1] and dialogs[1].editBoxDefault:find("easyfind-gps-navigation-extension", 1, true) ~= nil,
        "the page's address to copy")
    H.assertFalse(ns.ExtensionTipClick("item:6948"), "another link is not ours")
    db.hideExtensionTips = true
    H.assertNil(ns.ExtensionTipLink("EasyFind_GPS", "x"), "hidden by the setting")
    local had = Load({ EasyFind_GPS = true })
    H.assertNil(had.ExtensionTipLink("EasyFind_GPS", "x"), "the player has it")
end

function tests.aLinesX_stopsThatExtensionsRecommendation_andNoOther()
    local ns, db = Load()
    H.assertTrue(ns.ExtensionTipLink("EasyFind_GPS", "x") ~= nil)
    ns.DismissExtensionTip("EasyFind_GPS")
    H.assertNil(ns.ExtensionTipLink("EasyFind_GPS", "x"), "closed: gone from every window")
    H.assertTrue(db.extSuggest.EasyFind_GPS.hidden, "kept with the account's other extension notes")
    H.assertTrue(ns.ExtensionTipLink("EasyFind_MapSearch", "y") ~= nil, "another extension's line stays")
end

-- A page over the map tab's search takes the search's recommendation line
-- away with the search's other parts.
function tests.aPageOverTheSearch_hidesItsRecommendationLine()
    local tab = Read("MapSearch/MapTab.lua")
    H.assertTrue(tab:find("if id ~= nil then\n            panel.extTip:Hide()\n        elseif panel.LayoutChecks then", 1, true) ~= nil)
end

function tests.theRecommendationSettingIsInTheWindowAndSearch()
    local opts, rows = Read("Apps/Options/OptionsPanel.lua"), Read("Core/SettingsRows.lua")
    H.assertTrue(opts:find('CreateCheckbox(sec3, "HideExtTips", L["OPT_HIDE_EXT_TIPS"], L["OPT_HIDE_EXT_TIPS_TT"])', 1, true) ~= nil, "in General")
    H.assertTrue(opts:find("optionsFrame.extTipsCheckbox:SetChecked(EasyFind.db.hideExtensionTips == true)", 1, true) ~= nil, "kept in step")
    H.assertTrue(rows:find('Check(L["OPT_HIDE_EXT_TIPS"], L["OPT_HIDE_EXT_TIPS_TT"],', 1, true) ~= nil, "found from the search bar")
end

local pass, fail, failures = H.runSuite("ExtensionNotice", tests)
return { pass = pass, fail = fail, failures = failures }
