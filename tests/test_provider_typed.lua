-- A provider's typed(text) (MINOR 24): rows it makes for the words typed
-- in its own @scope, a name looked up where it keeps no row. They lead the
-- list in the order given; no other scope and no plain search asks it.
local H = require("Harness")

local function Env()
    local env = H.newEnv()
    local ns = H.newNs(env)
    env.EasyFind._ns = ns
    env.InCombatLockdown = function() return false end
    env.geterrorhandler = function() return function(e) error(e) end end
    ns.Database.AddDynamicProvider = function() end
    ns.Database.ReplaceCategoryEntries = function(_, _, rows) return rows ~= nil end
    local API = env.EasyFind.API
    local asked = {}
    API.RegisterExtension({ id = "lookup", name = "Lookup", icon = "Interface\\Icons\\INV_Misc_QuestionMark" })
    API.RegisterSearchProvider({
        key = "lookup", label = "Lookup", category = "Looked Up", extension = "lookup", aliases = { "lk" },
        rows = function() return {} end,
        select = function() end,
        typed = function(text)
            asked[#asked + 1] = text
            if text == "nobody" then return nil end
            if text == "broken" then error("host gone") end
            return { { name = "First " .. text }, { name = "Second " .. text }, { noName = true } }
        end,
    })
    return ns, API, asked
end

local tests = {}

function tests.theScopesTypedWords_getTheProvidersRows_first()
    local ns, API, asked = Env()
    H.assertEq(API.MINOR >= 24, true, "the minor that brings it")
    local natural = { data = { name = "A row found the usual way" }, score = 500 }
    local results = { natural }
    ns.Extensions.AddTyped({ key = "lookup" }, "Thrall", results)
    H.assertEq(asked[1], "Thrall", "asked with the words as typed")
    H.assertEq(#results, 3, "a row without a name is left out")
    H.assertEq(results[1].data.name, "First Thrall", "in the order given")
    H.assertEq(results[2].data.name, "Second Thrall")
    H.assertEq(results[3], natural, "the found rows after them")
    H.assertTrue(results[1].score > results[2].score and results[2].score > natural.score, "scored to stay there")
    local row = results[1].data
    H.assertEq(row.category, "Looked Up", "its provider's row: its click, hover and hint")
    H.assertEq(row.nameLower, "first thrall")
    H.assertTrue(row.noPin and row.noLearn, "no pin and no learned pick of a passing row")
    H.assertEq(ns.Extensions.ProviderOf(row).key, "lookup")
end

function tests.nothingTyped_anotherScope_orNoRows_addsNothing()
    local ns, _, asked = Env()
    local results = {}
    ns.Extensions.AddTyped({ key = "lookup" }, "", results)
    H.assertEq(#asked, 0, "nothing typed: not asked")
    ns.Extensions.AddTyped({ key = "mounts" }, "Thrall", results)
    H.assertEq(#asked, 0, "a scope of EasyFind's own: not asked")
    ns.Extensions.AddTyped({ key = "lookup" }, "nobody", results)
    H.assertEq(#results, 0, "no one found: no row")
end

function tests.aProviderThatErrors_leavesTheListAsItWas()
    local ns = Env()
    local results = { { data = { name = "Kept" }, score = 1 } }
    ns.Extensions.AddTyped({ key = "lookup" }, "broken", results)
    H.assertEq(#results, 1)
    H.assertEq(results[1].data.name, "Kept")
end

-- The search asks it in a scope only, after its own scan of the scope's rows.
function tests.theSearch_asksOnlyUnderAScope()
    local f = assert(io.open(H.ADDON_ROOT .. "/Search/Query.lua", "rb"))
    local src = f:read("*a")
    f:close()
    local calls = 0
    for line in src:gmatch("[^\r\n]+") do
        if line:find("Extensions.AddTyped(", 1, true) then
            calls = calls + 1
            H.assertTrue(line:find("if quickFilter then", 1, true) ~= nil, "under a scope: " .. line)
        end
    end
    H.assertEq(calls, 2, "after the scan and after its second run")
end

local pass, fail, failures = H.runSuite("ProviderTyped", tests)
return { pass = pass, fail = fail, failures = failures }
