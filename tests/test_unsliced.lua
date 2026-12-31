-- No checkpoint pauses work under a pcall or xpcall: the game's Lua cannot
-- yield across one. An extension's action called from its provider's rows
-- (a sliced run) hit a checkpoint inside CallAction's xpcall: "attempt to
-- yield across metamethod/C-call boundary" (sources gear, 2026-12-02).
-- This Lua can yield there, so the test asks whether anything paused.
local H = require("Harness")

local function Read(rel)
    local f = assert(io.open(H.ADDON_ROOT .. "/" .. rel, "rb"))
    local src = f:read("*a"):gsub("\r\n", "\n")
    f:close()
    return src
end

-- The real slicer from Shared/Utils.lua, its deadline set by hand.
local function Slicer()
    local src = Read("Shared/Utils.lua")
    local s = assert(src:find("local sliceDeadline", 1, true))
    local e = assert(src:find("-- Returns a handle whose :Cancel()", s, true))
    local env = setmetatable({ Utils = {}, debugprofilestop = function() return 100 end, GetTime = function() return 1 end },
        { __index = _G })
    local chunk = src:sub(s, e - 1) .. "\nreturn Utils, function(d) sliceDeadline = d end"
    return assert(load(chunk, "=Utils.lua slicer", "t", env))()
end

-- Runs fn in a coroutine: whether it paused before finishing.
local function Paused(fn)
    local co = coroutine.create(fn)
    assert(coroutine.resume(co))
    return coroutine.status(co) == "suspended"
end

local tests = {}

function tests.aSpentSlice_pausesAtACheckpoint()
    local Utils, SetDeadline = Slicer()
    SetDeadline(50)
    H.assertTrue(Paused(function() Utils.SliceCheckpoint() end), "the slicer works as ever")
end

function tests.underUnsliced_noCheckpointPauses_andTheDeadlineComesBack()
    local Utils, SetDeadline = Slicer()
    SetDeadline(50)
    H.assertFalse(Paused(function()
        local ok = Utils.Unsliced(xpcall, function() Utils.SliceCheckpoint() end, print)
        assert(ok)
    end))
    H.assertTrue(Paused(function() Utils.SliceCheckpoint() end), "slicing again after it")
    H.assertFalse(Paused(function()
        Utils.Unsliced(pcall, error, "an error in the called code")
    end), "an error in it changes nothing")
    H.assertTrue(Paused(function() Utils.SliceCheckpoint() end))
end

-- Every extension call EasyFind guards (Run) and every action goes
-- through it.
function tests.theApisGuardedCalls_runUnsliced()
    local api = Read("Core/API.lua")
    H.assertTrue(api:find("local ok, result, second = Utils.Unsliced(xpcall, fn, Report, ...)", 1, true) ~= nil, "Run")
    H.assertTrue(api:find("return Results(Utils.Unsliced(xpcall, own[name], Report, ...))", 1, true) ~= nil, "CallAction")
    local bare = 0
    for line in api:gmatch("[^\n]+") do
        if line:find("xpcall(", 1, true) and not line:find("Unsliced(xpcall", 1, true) and not line:match("^%s*%-%-") then
            bare = bare + 1
        end
    end
    H.assertEq(bare, 0, "no xpcall of extension code outside Unsliced")
end

local pass, fail, failures = H.runSuite("Unsliced", tests)
return { pass = pass, fail = fail, failures = failures }
