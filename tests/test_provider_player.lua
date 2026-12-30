-- A provider's player(name, realm) (MINOR 25): a character named with its
-- realm in the plain bar, each realm of the region known by any spelling.
local H = require("Harness")

local function Env(opts)
    opts = opts or {}
    local env = H.newEnv()
    env.GetCurrentRegion = function() return opts.region or 1 end
    env.GetNormalizedRealmName = function() return opts.realm or "Area52" end
    env.GetAutoCompleteRealms = function() return opts.connected or {} end
    env.InCombatLockdown = function() return false end
    env.geterrorhandler = function() return function(e) error(e) end end
    local ns = H.newNs(env)
    env.EasyFind._ns = ns
    ns.Caps = setmetatable({ retail = opts.retail ~= false, forever = opts.forever or false }, { __index = ns.Caps })
    ns.NormalizedRealmName = function() return env.GetNormalizedRealmName() end
    H.loadModule("Search/Realms.lua", env, ns)
    ns.Database.AddDynamicProvider = function() end
    ns.Database.ReplaceCategoryEntries = function(_, _, rows) return rows ~= nil end
    return ns, env.EasyFind.API
end

local function Lookup(API, key, asked, answer)
    API.RegisterExtension({ id = key, name = key, icon = "Interface\\Icons\\INV_Misc_QuestionMark" })
    API.RegisterSearchProvider({
        key = key, label = key, category = key .. " rows", extension = key,
        rows = function() return {} end, select = function() end,
        player = function(name, realm)
            asked[#asked + 1] = name .. "-" .. realm
            return answer(name, realm)
        end,
    })
end

local tests = {}

function tests.aNameAndItsRealm_howeverTyped()
    local ns = Env()
    local function Is(text, want)
        local name, realm = ns.Realms.Split(text)
        H.assertEq(name and (name .. "-" .. realm) or nil, want, text)
    end
    Is("fallenobake sargeras", "Fallenobake-Sargeras")
    Is("Fallenobake-Sargeras", "Fallenobake-Sargeras")
    Is("  fallenobake   SARGERAS ", "Fallenobake-Sargeras")
    Is("someone area 52", "Someone-Area52")
    Is("someone-area52", "Someone-Area52")
    Is("someone kel'thuzad", "Someone-Kel'Thuzad")
    Is("someone kelthuzad", "Someone-Kel'Thuzad")
    Is("someone azjol-nerub", "Someone-AzjolNerub")
    Is("someone - sisters of elune", "Someone-SistersofElune")
    Is("sargeras", nil)
    Is("tomb of sargeras", nil)
    Is("fallenobake nowhere", nil)
    Is("fallenobake sarg", nil)
    Is("lvl60 sargeras", nil)
    Is("", nil)
end

function tests.europesRealms_withTheirAccentsAndCyrillic()
    local ns = Env({ region = 3, realm = "Kazzak" })
    local function Realm(text) return (select(2, ns.Realms.Split(text))) end
    H.assertEq(Realm("someone pozzo dell'eternita"), "Pozzodell'Eternità")
    H.assertEq(Realm("someone confrerie du thorium"), "ConfrérieduThorium")
    H.assertEq(Realm("someone aggra portugues"), "Aggra(Português)")
    H.assertEq(Realm("someone ревущий фьорд"), "Ревущийфьорд")
    H.assertEq(Realm("someone РЕВУЩИЙ ФЬОРД"), "Ревущийфьорд")
    H.assertEq(Realm("someone черный шрам"), "ЧерныйШрам")
    H.assertEq(Realm("someone area 52"), "Area52")
    H.assertEq(Realm("someone illidan"), "Illidan")
    H.assertNil(Realm("someone moon guard"), "a realm of another region")
end

function tests.theClientsOwnRealms_whereNoListIsKnown()
    local ns = Env({ region = 72, realm = "Testrealm", connected = { "Testrealm", "OtherOne" }, retail = false })
    H.assertEq((select(2, ns.Realms.Split("someone testrealm"))), "Testrealm")
    H.assertEq((select(2, ns.Realms.Split("someone other one"))), "OtherOne")
    H.assertNil(ns.Realms.Split("someone sargeras"))
    local forever = Env({ forever = true, retail = false, realm = "Testrealm" })
    H.assertNil(forever.Realms.Split("someone testrealm"), "Forever's names carry no realm")
end

function tests.eachProviderIsAsked_andItsRowSitsUnderAMatchOfBothWords()
    local ns, API = Env()
    local asked = {}
    Lookup(API, "one", asked, function(name, realm) return { name = name .. "-" .. realm } end)
    Lookup(API, "two", asked, function() return nil end)
    local results = { { data = { name = "Portal: Sargeras" }, score = 495 } }
    ns.Extensions.AddPlayers("portal sargeras", nil, results)
    H.assertEq(table.concat(asked, " "), "Portal-Sargeras Portal-Sargeras")
    H.assertEq(#results, 2, "no row of the one that knows no one")
    local row = results[2]
    H.assertEq(row.data.name, "Portal-Sargeras")
    H.assertEq(row.data.category, "one rows")
    H.assertTrue(row.data.noPin and row.data.noLearn)
    H.assertTrue(row.score < 95, "under a row found by both words")
    H.assertTrue(row.score > 30, "over the loose matches")
    results = {}
    ns.Extensions.AddPlayers("portal-sargeras", nil, results)
    H.assertTrue(results[1].score > 1000, "a dash names a character")
end

function tests.noRealm_orItsFilterOff_asksNoOne()
    local ns, API = Env()
    local asked, results = {}, {}
    Lookup(API, "one", asked, function() return { name = "x" } end)
    ns.Extensions.AddPlayers("bags", nil, results)
    ns.Extensions.AddPlayers("shadow bolt", nil, results)
    ns.Extensions.AddPlayers("someone sargeras", { ["one rows"] = true }, results)
    H.assertEq(#asked, 0)
    H.assertEq(#results, 0)
end

function tests.aRowOfItsOwnForThatCharacter_showsOnce()
    local ns, API = Env()
    Lookup(API, "one", {}, function(name, realm) return { name = name .. "-" .. realm } end)
    local results = {
        { data = { name = "Someone-Sargeras", nameLower = "someone-sargeras", category = "one rows" }, score = 500 },
        { data = { name = "Someone-Sargeras", nameLower = "someone-sargeras", category = "Friend" }, score = 400 },
    }
    ns.Extensions.AddPlayers("someone sargeras", nil, results)
    H.assertEq(#results, 2, "its own row replaced, the friend's kept")
    H.assertEq(results[1].data.category, "Friend")
    H.assertEq(results[2].data.category, "one rows")
end

-- Data read in after the search: the open one asks again.
function tests.aRefreshedLookup_runsTheOpenSearchAgain()
    local ns, API = Env()
    local ran = 0
    ns.Database.RefreshDynamicCategory = function() return false end
    ns.Search = { RefreshActiveSearch = function(_, rowsOnly) ran = ran + (rowsOnly and 1 or 100) end }
    Lookup(API, "one", {}, function() return nil end)
    API.RegisterExtension({ id = "plain", name = "plain", icon = "Interface\\Icons\\INV_Misc_QuestionMark" })
    API.RegisterSearchProvider({ key = "plain", label = "plain", extension = "plain", rows = function() return {} end })
    API.RefreshSearchProvider("one")
    H.assertEq(ran, 1)
    API.RefreshSearchProvider("plain")
    H.assertEq(ran, 1, "rows only: as before")
end

function tests.theBarAsks_withoutAScope()
    local f = assert(io.open(H.ADDON_ROOT .. "/Search/Query.lua", "rb"))
    local src = f:read("*a")
    f:close()
    local calls = 0
    for line in src:gmatch("[^\r\n]+") do
        if line:find("Extensions.AddPlayers(", 1, true) then
            calls = calls + 1
            H.assertTrue(line:find("if not quickFilter then", 1, true) ~= nil, line)
        end
    end
    H.assertEq(calls, 2, "after the scan and after its second run")
end

local pass, fail, failures = H.runSuite("ProviderPlayer", tests)
return { pass = pass, fail = fail, failures = failures }
