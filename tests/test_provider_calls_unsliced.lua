-- A provider's place and places calls are made from inside sliced search
-- runs. Code under them may reach a slice checkpoint, and no pause may
-- cross a pcall: the row would lose its place without a word. Each call
-- runs with the checkpoints under it off.
local H = require("Harness")

local function Read(path)
    local f = assert(io.open(H.ADDON_ROOT .. "/" .. path, "rb"))
    local src = f:read("*a"):gsub("\r\n", "\n")
    f:close()
    return src
end

local CALLS = {
    { "Search/Query.lua", "Utils.Unsliced(pcall, p.place, d)", "pcall(p.place, d)" },
    { "MapSearch/Search/Results.lua", "Utils.Unsliced(pcall, p.places, d)", "pcall(p.places, d)" },
    { "MapSearch/Search/Results.lua", "Utils.Unsliced(pcall, data.placeOf, data.providerRow)",
      "pcall(data.placeOf, data.providerRow)" },
}

local tests = {}

function tests.eachProviderCall_runsUnsliced()
    for _, call in ipairs(CALLS) do
        local src = Read(call[1])
        H.assertTrue(src:find(call[2], 1, true) ~= nil, call[1] .. ": " .. call[2])
        local bare = src:gsub(call[2]:gsub("%p", "%%%0"), "")
        H.assertTrue(bare:find(call[3], 1, true) == nil, call[1] .. ": a bare " .. call[3])
    end
end

function tests.unsliced_turnsTheDeadlineOff_andPutsItBack()
    local src = Read("Shared/Utils.lua")
    local s = assert(src:find("local function Resliced", 1, true))
    local e = select(2, assert(src:find("\nend\n", assert(src:find("function Utils.Unsliced", s, true)), true)))
    local env = setmetatable({ Utils = {}, sliceDeadline = 5 }, { __index = _G })
    assert(load(src:sub(s, e), "=Utils.lua Unsliced", "t", env))()
    local seen
    local ok, a, b = env.Utils.Unsliced(pcall, function(x)
        seen = env.sliceDeadline
        return x, "second"
    end, "first")
    H.assertNil(seen, "no deadline while the call runs")
    H.assertEq(env.sliceDeadline, 5, "the deadline back after")
    H.assertTrue(ok)
    H.assertEq(a, "first")
    H.assertEq(b, "second")
    local bad = env.Utils.Unsliced(pcall, error, "boom")
    H.assertFalse(bad)
    H.assertEq(env.sliceDeadline, 5, "back after an error too")
end

local pass, fail, failures = H.runSuite("ProviderCallsUnsliced", tests)
return { pass = pass, fail = fail, failures = failures }
