-- Extension recommendations at login (picks of 2026-11-25, 12-05): an
-- addon an extension works with on, the extension not installed: one such,
-- its own line; several, one line whose link lists them ("10 lines of spam
-- at once"); none, the thanks line; nothing before the tutorial or with
-- tips hidden. Shortest Path's line says what the GPS does. The pages menu
-- lists the player's first. And an installed extension's news: its own
-- section, once per version.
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

local inCombat, locale, now = false, "enUS", 1800000000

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
        Extensions = { order = {}, byID = {} },
        BlueChatLink = function(target, label) return "[" .. label .. "](" .. target .. ")" end,
        ShowThemedDialog = function(opts) dialogs[#dialogs + 1] = opts end,
        Utils = { ShowCursorMenu = function(_, rows, opts) menus[#menus + 1] = { rows = rows, opts = opts } end },
        RequestOnboarding = function() return true end,
        Onboarding = { ShowExtensions = function(_, list, intro) menus[#menus + 1] = { list = list, intro = intro } end },
    }
    local env = setmetatable({
        ns = ns, L = {
            EXT_WENT_ONE_FMT = "went %s: %s.", EXT_WENT_MANY_FMT = "went %s: %s all.", EXT_GET_ONE_FMT = "get it %s.",
            EXT_SPLIT_GET_FMT = "get %s.", EXT_AND_FMT = "%s and %s",
            APP_CHAT = "Chat", APP_GPS = "GPS", APP_NOTES = "Notes",
            EXT_OTHERS_FMT = "others %s.", EXT_NEW_FMT = "new %s: %s.", EXT_PAGE_COPY = "copy it",
            FILTER_EXTENSIONS = "Extensions", EXT_PAGE_TT = "page", EXT_INSTALLED = "have",
            TUT_EXT_INTRO = "Click one for its link.", EXT_WINDOW_YOURS = "For yours.",
            EXT_OUTDATED_FMT = "%s %s is old.",
            EXT_REMIND_FMT = "More with %s!", EXT_NUDGE_FMT = "Using %s? Try %s.",
            EXT_NUDGE_SHORTEST_PATH_FMT = "Using %s? %s does it in EasyFind.",
            EXT_NUDGE_MANY_FMT = "Several: %s.", EXT_NUDGE_LOOK = "here", EXT_SUGGEST_STOP = "no",
        },
        EasyFind = { db = { tutorialDone = true } },
        C_AddOns = {
            DoesAddOnExist = function(name) return installed and installed[name] ~= nil or false end,
            GetAddOnEnableState = function(name)
                local v = installed and installed[name]
                return type(v) == "table" and v.off and 0 or 2
            end,
            IsAddOnLoaded = function(name) return installed and installed[name] ~= nil or false end,
            GetAddOnMetadata = function(name, field)
                local v = installed and installed[name]
                if type(v) == "table" then return v[field] end
                if field:find("News", 1, true) then return nil end
                return field == "Version" and type(v) == "string" and v or "1.0.0"
            end,
        },
        InCombatLockdown = function() return inCombat end,
        GetLocale = function() return locale end,
        UnitGUID = function() return "me" end,
        time = function() return now end,
        GetTime = function() return 100 end,
        print = function(line) said[#said + 1] = line end,
    }, { __index = _G })
    assert(load(src:sub(s, e - 1), "=Extensions.lua notice", "t", env))()
    for _, x in ipairs(ns.FirstPartyExtensions) do
        if x.addon == "EasyFind_Chat" then x.slug = "easyfind-chat-extension" end
        if x.addon == "EasyFind_GPS" then x.slug = "easyfind-gps-navigation-extension" end
        if x.addon == "EasyFind_Notes" then x.slug = "easyfind-notes-extension" end
    end
    return ns, env.EasyFind.db, said, dialogs, menus
end


local tests = {}

local function Has(lines, part)
    for _, l in ipairs(lines) do if l:find(part, 1, true) then return true end end
    return false
end

function tests.anAddonWeExtend_withoutItsExtension_isOffered()
    local ns = Load({ Auctionator = "1.0" })
    local lines = ns.ExtensionNudgeLines(false)
    H.assertEq(#lines, 1)
    H.assertEq(lines[1], "Using Auctionator? Try [EasyFind: Auctionator Extension](easyfind:page:easyfind-auctionator-extension)."
        .. " [no](easyfind:nosuggest:EasyFind_Auctionator)")
end

function tests.itsExtensionInstalled_noLine()
    local ns = Load({ Auctionator = "1.0", EasyFind_Auctionator = "1.1.3" })
    H.assertEq(#ns.ExtensionNudgeLines(false), 0)
end

function tests.oneAddon_itsOwnLine()
    local ns, _, said = Load({ Pawn = "1.0" })
    ns.TellExtensionTip()
    H.assertEq(said[1], "EF Using Pawn? Try [EasyFind: Pawn Extension](easyfind:page:easyfind-pawn-extension)."
        .. " [no](easyfind:nosuggest:EasyFind_Pawn)")
end

function tests.several_oneLine_itsLinkListsThem()
    local ns, _, said, _, menus = Load({ Pawn = "1.0", TradeSkillMaster = "4.0", RXPGuides = "4.0" })
    ns.TellExtensionTip()
    H.assertEq(#said, 1, "one line, never one each")
    H.assertEq(said[1], "EF Several: [here](easyfind:offers)."
        .. " [no](easyfind:nosuggest:EasyFind_Pawn,EasyFind_TSM,EasyFind_RestedXP)", "its way out turns off all three")
    ns.ShowExtensionOffers(false)
    local names = {}
    for _, e in ipairs(menus[1].list) do names[#names + 1] = e.project end
    H.assertEq(table.concat(names, ", "), "EasyFind: Pawn Extension, EasyFind: TradeSkillMaster Extension, EasyFind: RestedXP Extension")
    H.assertEq(menus[1].intro, "For yours.", "the window says they are for the player's addons")
end

function tests.none_theReminder_untilAllAreInstalled()
    local ns, _, said = Load({})
    ns.TellExtensionTip()
    H.assertEq(said[1], "EF More with [Extensions](easyfind:extensions)!")
    local all = {}
    for _, e in ipairs(ns.FirstPartyExtensions) do all[e.addon] = "9.9.9" end
    local full, _, fullSaid = Load(all)
    full.TellExtensionTip()
    H.assertEq(#fullSaid, 0, "nothing left to get: no reminder")
end

function tests.beforeTheTutorial_nothing()
    local ns, db, said = Load({ Pawn = "1.0", TradeSkillMaster = "4.0" })
    db.tutorialDone = false
    ns.TellExtensionTip()
    H.assertEq(#said, 0)
end

function tests.tipsHidden_nothing()
    local ns, db, said = Load({ Pawn = "1.0" })
    db.hideExtensionTips = true
    ns.TellExtensionTip()
    H.assertEq(#said, 0)
end

function tests.shortestPath_offersTheGPS_untilItIsInstalled()
    local ns = Load({ ShortestPathForever = "1.45" })
    H.assertTrue(Has(ns.ExtensionNudgeLines(false), "Using Shortest Path? [EasyFind: GPS Navigation Extension]"))
    local with = Load({ ShortestPathForever = "1.45", EasyFind_GPS = "1.14.0" })
    H.assertEq(#with.ExtensionNudgeLines(false), 0)
end

function tests.theWindow_yourAddonsFirst()
    local ns, _, _, _, windows = Load({ Pawn = "1.0" })
    ns.ShowExtensionPages()
    H.assertEq(windows[1].list[1].project, "EasyFind: Pawn Extension", "the one for an addon the player runs first")
end

-- The dev preview: every line, whatever is installed.
function tests.thePreview_listsEveryLine()
    local ns = Load({})
    local lines = ns.ExtensionNudgeLines(true)
    for _, project in ipairs({ "Questie", "Auctionator", "Pawn", "TradeSkillMaster", "RestedXP", "AuctionMaster" }) do
        H.assertTrue(Has(lines, "EasyFind: " .. project .. " Extension"), project)
    end
    H.assertTrue(Has(lines, "Using Shortest Path?"))
    H.assertTrue(ns.ExtensionOffersLine(true):find("Several: [here](easyfind:offers:all). [no](easyfind:nosuggest:", 1, true) == 1,
        "the preview's lists every one")
end

function tests.anExtensionsNews_onceAVersion_neverOnANewInstall()
    local ns, db = Load({})
    ns.Extensions.order = { "gps" }
    ns.Extensions.byID.gps = { name = "GPS", whatsNew = { version = "1.14.0", title = "EasyFind: GPS Navigation Extension", text = "a\nb" } }
    local news = ns.GatherExtensionNews(false)
    H.assertEq(#news, 1)
    H.assertEq(news[1].title, "EasyFind: GPS Navigation Extension")
    ns.ExtensionNews = {}
    H.assertEq(#ns.GatherExtensionNews(false), 0, "seen")
    db.extensionNews.gps = "1.13.0"
    H.assertEq(#ns.GatherExtensionNews(false), 1, "a newer version's")
    local fresh, freshDb = Load({})
    fresh.Extensions.order = { "gps" }
    fresh.Extensions.byID.gps = ns.Extensions.byID.gps
    H.assertEq(#fresh.GatherExtensionNews(true), 0, "a new install: nothing to tell")
    H.assertEq(freshDb.extensionNews.gps, "1.14.0", "but marked seen")
end

-- News in the .toc: there for one that loads on demand, in the client's
-- language, for as long as the What's New may be opened late.
function tests.newsInTheToc_toldOnce_keptTwoWeeks()
    local toc = { ["X-EasyFind-News"] = "1.5.0 First ;; second", ["X-EasyFind-News-deDE"] = "1.5.0 Erste" }
    local ns = Load({ EasyFind_Notes = toc })
    local news = ns.GatherExtensionNews(false)
    H.assertEq(#news, 1)
    H.assertEq(news[1].title, "EasyFind: Notes Extension")
    H.assertEq(news[1].version, "1.5.0")
    H.assertEq(news[1].text, "First\nsecond")
    H.assertEq(#ns.GatherExtensionNews(false), 0, "the next login says nothing")
    H.assertEq(#ns.ExtensionNews, 1, "the What's New still has it")
    now = now + 15 * 86400
    ns.GatherExtensionNews(false)
    H.assertEq(#ns.ExtensionNews, 0, "two weeks on it is old")
    toc["X-EasyFind-News"], locale = "1.6.0 Third", "frFR"
    H.assertEq(ns.GatherExtensionNews(false)[1].text, "Third", "a new version; no French, so the English")
    now, locale = 1800000000, "deDE"
    H.assertEq(Load({ EasyFind_Notes = toc }).GatherExtensionNews(false)[1].text, "Erste")
    locale, toc.off = "enUS", true
    H.assertEq(#Load({ EasyFind_Notes = toc }).GatherExtensionNews(false), 0, "off for this character")
    toc.off = nil
    H.assertEq(#Load({ EasyFind_Questie = toc }).GatherExtensionNews(false), 0, "the addon it works with is off")
    H.assertEq(#Load({ EasyFind_Questie = toc, Questie = true }).GatherExtensionNews(false), 1)
    local fresh = Load({ EasyFind_Notes = toc })
    H.assertEq(#fresh.GatherExtensionNews(true) + #fresh.ExtensionNews, 0, "a new install")
end

function tests.offered_onlyWhatThePlayerLacksAndLetsUsRecommend()
    local ns, db = Load({ EasyFind_Notes = true })
    H.assertEq(ns.ExtensionOffered("EasyFind_Notes"), nil, "has it")
    H.assertEq(ns.ExtensionOffered("EasyFind_GPS").project, "EasyFind: GPS Navigation Extension")
    ns.DismissExtensionTip("EasyFind_GPS")
    H.assertEq(ns.ExtensionOffered("EasyFind_GPS"), nil, "closed its line")
    db.extSuggest, db.hideExtensionTips = nil, true
    H.assertEq(ns.ExtensionOffered("EasyFind_GPS"), nil, "hides recommendations")
end

-- The popup: the extension's section under its store name, a line each.
function tests.thePopup_givesEachExtensionASection()
    local src = Read("Apps/Onboarding/WhatsNew.lua")
    local s = assert(src:find('local BULLET = ', 1, true))
    local e = select(2, assert(src:find("Onboarding._ExtensionSections = ExtensionSections", s, true)))
    local env = setmetatable({ Onboarding = {}, ns = { ExtensionNews = {
        { title = "EasyFind: GPS Navigation Extension", version = "1.14.0", text = "first\nsecond" } } } }, { __index = _G })
    assert(load(src:sub(s, e), "=WhatsNew sections", "t", env))()
    local text = env.Onboarding._ExtensionSections()
    H.assertTrue(text:find("EasyFind: GPS Navigation Extension v1.14.0", 1, true) ~= nil)
    H.assertTrue(text:find("-|r first", 1, true) ~= nil and text:find("-|r second", 1, true) ~= nil, text)
end

local pass, fail, failures = H.runSuite("ExtensionNudges", tests)
return { pass = pass, fail = fail, failures = failures }
