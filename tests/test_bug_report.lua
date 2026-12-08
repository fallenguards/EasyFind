-- Every bug report carries the player's setup: /ef bug and /ef status open
-- the one report (client, addons, settings changed, the profile as a code to
-- import), and its button gives the form's link; a GPS route report too:
-- no bug report goes out without the setup (2026-12-08).
local H = require("Harness")

local function Read(path)
    local f = assert(io.open(H.ADDON_ROOT .. "/" .. path, "rb"))
    local src = f:read("*a"):gsub("\r\n", "\n")
    f:close()
    return src
end

local function Load(db)
    local env = H.newEnv()
    local ns = H.newNs(env)
    local st = { included = nil }
    ns.version = "5.12.0"
    ns.Caps = { forever = true }
    ns.L = setmetatable({}, { __index = function(_, k) return k end })
    ns.DB_DEFAULTS = { uiSearchScale = 1, theme = "Modern", mapFilters = { npcs = true, inns = true } }
    ns.Profiles = {
        SECTIONS = { { id = "settings" }, { id = "snippets" }, { id = "learned" } },
        IsSettingKey = function(key) return key ~= "queryLearn" and key ~= "itemCache" end,
    }
    function ns.Profiles:Export(include) st.included = include return "EFP1!abc" end
    local addons = {
        { "EasyFind", "5.12.0" }, { "EasyFind_GPS", "1.15.0" }, { "Questie", "11.2" },
        { "Blizzard_Collections" }, { "Details", "" }, { "Unloaded", "1", false },
    }
    env.C_AddOns = {
        GetNumAddOns = function() return #addons end,
        GetAddOnInfo = function(i) return addons[i][1] end,
        IsAddOnLoaded = function(name)
            for _, a in ipairs(addons) do if a[1] == name then return a[3] ~= false end end
            return false
        end,
        GetAddOnMetadata = function(name)
            for _, a in ipairs(addons) do if a[1] == name then return a[2] end end
        end,
    }
    env.GetBuildInfo = function() return "1.60.1", "70448", "Dec 1 2026", 16001 end
    env.GetLocale = function() return "enUS" end
    env.GetPhysicalScreenSize = function() return 2560, 1440 end
    env.UIParent = { GetScale = function() return 0.71 end }
    env.C_Map = {
        GetBestMapForUnit = function() return 85 end,
        GetMapInfo = function() return { name = "Orgrimmar" } end,
    }
    env.UnitClass = function() return "Hunter", "HUNTER" end
    env.UnitFactionGroup = function() return "Horde" end
    env.UnitLevel = function() return 42 end
    env.EasyFind.db = db
    local shown = {}
    ns.ShowPasteDialog = function(opts) shown[#shown + 1] = opts end
    H.loadModule("Core/Report.lua", env, ns)
    return ns.Report, st, shown
end

local tests = {}

function tests.theReport_clientAddonsChangedSettingsAndCode()
    local Report, st = Load({ uiSearchScale = 1, theme = "Dark", mapFilters = { npcs = false, inns = true },
                              queryLearn = { a = 1 }, newKey = 3 })
    local text = Report.Build()
    H.assertTrue(text:find("EasyFind 5.12.0", 1, true) == 1, text)
    H.assertTrue(text:find("Client: WoW Forever 1.60.1 (70448), toc 16001, enUS", 1, true) ~= nil, text)
    H.assertTrue(text:find("Where: Orgrimmar (map 85), Horde level 42 HUNTER", 1, true) ~= nil, text)
    H.assertTrue(text:find("EasyFind parts: EasyFind 5.12.0, EasyFind_GPS 1.15.0", 1, true) ~= nil, text)
    H.assertTrue(text:find("Other addons (2): Details, Questie 11.2", 1, true) ~= nil, "no client or unloaded addons")
    H.assertTrue(text:find('theme = "Dark"', 1, true) ~= nil)
    H.assertTrue(text:find("mapFilters.npcs = false", 1, true) ~= nil, "a filter one level down")
    H.assertTrue(text:find("newKey = 3", 1, true) ~= nil, "a setting with no default")
    H.assertNil(text:find("uiSearchScale =", 1, true), "a setting at its default stays out")
    H.assertNil(text:find("mapFilters.inns", 1, true))
    H.assertNil(text:find("queryLearn =", 1, true), "not a setting")
    H.assertTrue(text:find("\nEFP1!abc", 1, true) ~= nil, "the profile as a code")
    H.assertTrue(st.included.settings and st.included.learned, "remembered picks in")
    H.assertNil(st.included.snippets, "snippets stay out")
end

function tests.aRoutesLines_afterTheHeader()
    local Report = Load({})
    local text = Report.Build({ "Route: R1", "Step: walk" })
    H.assertTrue(text:find("EasyFind 5.12.0\nRoute: R1\nStep: walk\nClient:", 1, true) ~= nil, text)
end

function tests.open_theReportToCopy_itsButtonTheForm()
    local Report, _, shown = Load({})
    local asked = false
    Report.Open(nil, function() asked = true end)
    H.assertEq(#shown, 1)
    H.assertTrue(shown[1].text:find("Client:", 1, true) ~= nil, "the box holds the report")
    shown[1].onAccept()
    H.assertTrue(asked, "the button shows the form's link")
end

-- Both commands and the route report open it; nothing reaches a form's link
-- without it.
function tests.bugStatusAndRoute_allOpenTheReport()
    local main = Read("Core/Main.lua")
    H.assertTrue(main:find('elseif msg == "bug" or msg == "status" then\n            OpenBugReport()', 1, true) ~= nil)
    local opens = 0
    for _ in main:gmatch("ns%.Report%.Open%(") do opens = opens + 1 end
    H.assertEq(opens, 2, "the bug report and the route report")
    for url in main:gmatch('template=([%w_]+)%.yml') do
        if url ~= "feature_request" then
            local s = main:find("template=" .. url .. ".yml", 1, true)
            local body = main:sub(s, s + 600)
            H.assertTrue(body:find("ns.Report.Open(", 1, true) ~= nil, url .. " goes through the report")
        end
    end
    H.assertTrue(Read("EasyFind.toc"):find("\nCore/Report.lua", 1, true) ~= nil)
end

local pass, fail, failures = H.runSuite("BugReport", tests)
return { pass = pass, fail = fail, failures = failures }
