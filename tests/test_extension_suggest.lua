-- Suggesting an extension for what the player does (an addon it works with
-- on, a /console typed) on a cadence (2026-12-09): one pitch at a fixed rate
-- trains players to ignore it, then to turn every tip off. Each extension at
-- most 3 times, 7 then 30 days apart; never again once its page is opened,
-- it is installed or its own "don't suggest this" is clicked, which takes
-- the line out of chat. One tip a day, reloads included: a suggestion due,
-- else the [Extensions] reminder, weekly once the window was opened.
local H = require("Harness")

local DAY, HOUR = 86400, 3600
local NOSUGGEST = "easyfind:nosuggest:"

local function Read(path)
    local f = assert(io.open(H.ADDON_ROOT .. "/" .. path, "rb"))
    local src = f:read("*a"):gsub("\r\n", "\n")
    f:close()
    return src
end

-- A UI session (a login or a /reload): Core/Extensions.lua's notice part,
-- the saved db and the chat window carried over. world: { now, clock,
-- installed, stack, timers, chat }.
local function Session(db, world)
    local src = Read("Core/Extensions.lua")
    local s = assert(src:find("local PAGE = ", 1, true))
    local e = assert(src:find("local noticeWatch", s, true))
    world.timers, world.clock = {}, 100
    world.chat = world.chat or {}
    local ns = {
        version = "5.12.0", CHAT_LOGO = "EF ", Caps = { forever = true },
        CompareVersion = function() return 0 end,
        BlueChatLink = function(target, label) return "|H" .. target .. "|h[" .. label .. "]|h" end,
        ShowThemedDialog = function() end,
        RequestOnboarding = function() return false end,
    }
    local L = setmetatable({ EXT_NUDGE_FMT = "You use %s: %s.", EXT_SUGGEST_STOP = "don't suggest this",
                             EXT_NUDGE_MANY_FMT = "For your addons: %s.", EXT_NUDGE_LOOK = "look",
                             EXT_NUDGE_SHORTEST_PATH_FMT = "Using %s? %s.",
                             EXT_REMIND_FMT = "More with %s!", FILTER_EXTENSIONS = "Extensions",
                             EXT_SUGGEST_CONSOLE_FMT = "Changing CVars? %s." }, { __index = function(_, k) return k end })
    local chatFrame = {
        RemoveMessagesByPredicate = function(_, drop)
            for i = #world.chat, 1, -1 do
                if drop(world.chat[i].text) then table.remove(world.chat, i) end
            end
        end,
    }
    local env = setmetatable({
        ns = ns, L = L, EasyFind = { db = db }, ChatFrame1 = chatFrame, NUM_CHAT_WINDOWS = 1,
        C_AddOns = {
            DoesAddOnExist = function(name) return world.installed[name] ~= nil end,
            IsAddOnLoaded = function(name) return world.installed[name] ~= nil end,
            GetAddOnMetadata = function() return "1.0.0" end,
        },
        InCombatLockdown = function() return false end,
        time = function() return world.now end,
        GetTime = function() return world.clock end,
        C_Timer = { After = function(delay, fn) world.timers[#world.timers + 1] = { delay = delay, fn = fn } end },
        debugstack = function() return world.stack or "" end,
        print = function(line)
            world.chat[#world.chat + 1] = { text = line, now = world.now, clock = world.clock }
            world.printed = (world.printed or 0) + 1
        end,
    }, { __index = _G })
    env._G = env
    assert(load(src:sub(s, e - 1), "=Extensions.lua notice", "t", env))()
    return ns
end

local function World(installed)
    return { now = 1800000000, clock = 100, installed = installed or {} }
end

-- A session's tip moment: the line it printed, or "".
local function Login(db, world)
    local ns = Session(db, world)
    local before = world.printed or 0
    ns.TellExtensionTip()
    return ns, (world.printed or 0) > before and world.chat[#world.chat].text or ""
end

-- /console typed: the client's handler on the stack; its line comes when due.
local function Console(ns, world)
    world.stack = "[string \"@Interface/AddOns/Blizzard_ChatFrameBase/Shared/SlashCommands.lua\"]:841"
    ns.ExtensionConsoleUsed()
    local pending = world.timers
    world.timers = {}
    for _, t in ipairs(pending) do
        world.clock = world.clock + t.delay
        t.fn()
    end
end

local function Suggests(text, what) return text:find(NOSUGGEST, 1, true) ~= nil and text:find(what, 1, true) ~= nil end

local tests = {}

function tests.anAddonsExtension_isSuggestedThreeTimes_spacedOut()
    local db, world = { tutorialDone = true }, World({ Questie = true })
    local _, line = Login(db, world)
    H.assertTrue(Suggests(line, "easyfind-questie-extension"), "the first login suggests it: " .. line)
    H.assertTrue(line:find(NOSUGGEST .. "EasyFind_Questie|h", 1, true) ~= nil, "with its own way out")
    world.now = world.now + DAY
    _, line = Login(db, world)
    H.assertTrue(line:find("More with", 1, true) ~= nil, "a day on: the reminder: " .. line)
    world.now = world.now + 7 * DAY
    _, line = Login(db, world)
    H.assertTrue(Suggests(line, "easyfind-questie-extension"), "a week on: again")
    world.now = world.now + 20 * DAY
    _, line = Login(db, world)
    H.assertTrue(not Suggests(line, "questie"), "20 days after the second: not yet")
    world.now = world.now + 11 * DAY
    _, line = Login(db, world)
    H.assertTrue(Suggests(line, "easyfind-questie-extension"), "31 days after: the third and last")
    world.now = world.now + 400 * DAY
    _, line = Login(db, world)
    H.assertTrue(not Suggests(line, "questie"), "never a fourth")
end

function tests.itsWayOut_takesTheLineOutOfChat_andEndsIt()
    local db, world = { tutorialDone = true }, World({ Questie = true })
    local ns, line = Login(db, world)
    world.chat[#world.chat + 1] = { text = "someone: hello" }
    local printed = world.printed
    H.assertTrue(ns.StopSuggesting(line:match("|H(" .. NOSUGGEST .. "[^|]+)|h")), "its link")
    H.assertEq(#world.chat, 1, "the suggestion gone from chat, nothing else")
    H.assertEq(world.chat[1].text, "someone: hello")
    H.assertEq(world.printed, printed, "no new line in its place")
    world.now = world.now + 60 * DAY
    line = select(2, Login(db, world))
    H.assertTrue(not Suggests(line, "questie"), "stopped: " .. line)
end

function tests.itsPageOpened_endsIt()
    local db, world = { tutorialDone = true }, World({ Questie = true })
    local ns = Login(db, world)
    ns.ShowExtensionPage("easyfind-questie-extension")
    world.now = world.now + 60 * DAY
    local _, line = Login(db, world)
    H.assertTrue(not Suggests(line, "questie"), "its page looked at: " .. line)
end

function tests.console_suggestsCvarBrowser_onlyFromTheConsoleCommand()
    local db, world = { tutorialDone = true }, World()
    local ns = Session(db, world)
    world.stack = "[string \"@Interface/AddOns/SomeAddon/Core.lua\"]:12"
    ns.ExtensionConsoleUsed()
    H.assertEq(#world.timers, 0, "an addon's own call: nothing")
    world.stack = "[string \"@Interface/AddOns/Blizzard_ChatFrameBase/Shared/SlashCommands.lua\"]:841"
    ns.ExtensionConsoleUsed()
    ns.ExtensionConsoleUsed()
    H.assertEq(#world.timers, 1, "/console: one, however often")
    H.assertEq(world.timers[1].delay, 3, "a few seconds on")
    world.timers[1].fn()
    H.assertTrue(Suggests(world.chat[#world.chat].text, "easyfind-cvar-browser-extension"), world.chat[#world.chat].text)
    H.assertEq(db.extSuggest.EasyFind_CVarBrowser.n, 1)
end

function tests.oneTipADay_reloadsIncluded_consoleRemembered()
    local db, world = { tutorialDone = true }, World({ Questie = true })
    local ns = Login(db, world)
    Console(ns, world)
    H.assertEq(db.extSuggest.EasyFind_CVarBrowser, nil, "the Questie suggestion was today's tip")
    world.now = world.now + HOUR
    ns = Login(db, world)   -- a /reload
    Console(ns, world)
    H.assertEq(db.extSuggest.EasyFind_CVarBrowser, nil, "a reload is the same day")
    world.now = world.now + DAY
    local _, line = Login(db, world)
    H.assertTrue(Suggests(line, "easyfind-cvar-browser-extension"), "the next day's tip, ahead of the reminder: " .. line)
end

function tests.tipsOff_orInstalled_suggestNothing()
    local db, world = { tutorialDone = true, hideExtensionTips = true }, World({ Questie = true })
    Login(db, world)
    H.assertEq(#world.chat, 0, "tips off: no line")
    local db2, world2 = { tutorialDone = true }, World({ EasyFind_CVarBrowser = true })
    local ns = Login(db2, world2)
    world2.stack = "SlashCommands.lua"
    ns.ExtensionConsoleUsed()
    H.assertEq(#world2.timers, 0, "installed: nothing")
end

-- The spam check: a year of play by someone who runs every addon an
-- extension works with and has none of the extensions, logs in every day,
-- reloads twice a day and types /console every session.
function tests.aYearOfPlay_isNeverSpam()
    local hosts = {}
    local probe = Session({}, World())
    for _, e in ipairs(probe.FirstPartyExtensions) do
        for _, host in ipairs(e.hosts or {}) do hosts[host] = true end
    end
    hosts.ShortestPathForever = true
    local db, world = { tutorialDone = true }, World(hosts)
    local start = world.now
    local sessions, suggestions, lastAt, perAddon = 0, {}, nil, {}
    for day = 0, 364 do
        for reload = 0, 2 do
            world.now = start + day * DAY + reload * 3 * HOUR
            local before = world.printed or 0
            local ns = Login(db, world)
            sessions = sessions + 1
            Console(ns, world)
            H.assertTrue((world.printed or 0) - before <= 1, "at most one tip a session, day " .. day)
        end
    end
    local tipAt
    for _, line in ipairs(world.chat) do
        if tipAt then H.assertTrue(line.now - tipAt >= 20 * HOUR, "two tips within a day: " .. (line.now - start) / DAY) end
        tipAt = line.now
        local addons = line.text:match("|H" .. NOSUGGEST .. "([^|]+)|h")
        if addons then
            suggestions[#suggestions + 1] = line
            if lastAt then
                H.assertTrue(line.now - lastAt >= 20 * HOUR, "two suggestions within a day: " .. (line.now - start) / DAY)
            end
            lastAt = line.now
            for addon in addons:gmatch("[^,]+") do
                local seen = perAddon[addon] or {}
                perAddon[addon] = seen
                seen[#seen + 1] = line.now
            end
        end
    end
    local named = 0
    for addon, times in pairs(perAddon) do
        named = named + 1
        H.assertTrue(#times <= 3, addon .. " suggested " .. #times .. " times")
        if times[2] then H.assertTrue(times[2] - times[1] >= 7 * DAY, addon .. ": second within a week") end
        if times[3] then H.assertTrue(times[3] - times[2] >= 30 * DAY, addon .. ": third within 30 days") end
    end
    H.assertTrue(named >= 10, "every extension had its chance: " .. named)
    H.assertTrue(#suggestions <= 6, "suggestion lines in a year: " .. #suggestions)
    H.assertTrue(suggestions[#suggestions].now - start < 60 * DAY, "quiet for good after two months")
    H.assertEq(sessions, 365 * 3)
    H.assertTrue(#world.chat <= 366, "tips in a year: " .. #world.chat)
end

-- The reminder, once the player has opened the window: weekly.
function tests.theReminder_weeklyOnceTheWindowWasOpened()
    local db, world = { tutorialDone = true }, World()
    local ns, line = Login(db, world)
    H.assertTrue(line:find("More with", 1, true) ~= nil, line)
    world.now = world.now + DAY
    line = select(2, Login(db, world))
    H.assertTrue(line:find("More with", 1, true) ~= nil, "daily before the window: " .. line)
    db.extWindowAt = world.now
    for d = 1, 6 do
        world.now = world.now + DAY
        line = select(2, Login(db, world))
        H.assertEq(line, "", "within the week, day " .. d)
    end
    world.now = world.now + DAY
    line = select(2, Login(db, world))
    H.assertTrue(line:find("More with", 1, true) ~= nil, "a week on: " .. line)
    H.assertTrue(ns ~= nil)
end

local pass, fail, failures = H.runSuite("ExtensionSuggest", tests)
return { pass = pass, fail = fail, failures = failures }
