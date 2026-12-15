-- SearchText.LetterMask (eight bytes a call) gives what the byte walk it
-- replaced gives, for every length past the groups of eight, upper case,
-- digits, punctuation and UTF-8 bytes, and or's into a mask passed in.
local H = require("Harness")
local env = H.newEnv()
local ns = H.newNs(env)
local SearchText = H.loadModule("Shared/SearchText.lua", env, ns)

local function Walk(s, m)
    m = m or 0
    for i = 1, #s do
        local b = s:byte(i)
        if b >= 97 and b <= 122 then m = m | (1 << (b - 97)) end
    end
    return m
end

local tests = {}

function tests.everyLength_andEveryKindOfByte()
    local alphabet = "abcdefghijklmnopqrstuvwxyz ABCXYZ 0189 -'_:/" .. "\195\164\195\182\226\128\162"
    math.randomseed(7)
    for len = 0, 40 do
        for _ = 1, 25 do
            local t = {}
            for i = 1, len do
                local p = math.random(#alphabet)
                t[i] = alphabet:sub(p, p)
            end
            local s = table.concat(t)
            H.assertEq(SearchText.LetterMask(s, 0), Walk(s), ("%q"):format(s))
        end
    end
end

function tests.namesAndKeywords()
    for _, s in ipairs({ "", "a", "z", "flight master", "the hinterlands (flight master)", "kel'thuzad",
            "flight master's whistle", "\195\156bermacht rider", "graphics quality", "abcdefgh", "abcdefghi" }) do
        H.assertEq(SearchText.LetterMask(s, 0), Walk(s), s)
    end
end

function tests.orsIntoTheMaskPassedIn()
    local m = SearchText.LetterMask("abc", 0)
    H.assertEq(SearchText.LetterMask("xyz", m), Walk("xyz", Walk("abc")))
    H.assertEq(SearchText.LetterMask("xyz"), Walk("xyz"), "no mask passed: from zero")
end

-- Shared/Utils.lua AccumulateGateMasks (eight bytes a call, a find per word
-- start) gives the byte walk's letters and word-start letters, folding A-Z;
-- the harness's mirror of it agrees.
local function GateWalk(s, cm, im)
    local prevAlpha = false
    for i = 1, #s do
        local b = s:byte(i)
        if b >= 65 and b <= 90 then b = b + 32 end
        if b >= 97 and b <= 122 then
            cm = cm | (1 << (b - 97))
            if not prevAlpha then im = im | (1 << (b - 97)) end
            prevAlpha = true
        else
            prevAlpha = false
        end
    end
    return cm, im
end

local function RealGateMasks()
    local f = assert(io.open(H.ADDON_ROOT .. "/Shared/Utils.lua", "rb"))
    local src = f:read("*a"):gsub("\r\n", "\n")
    f:close()
    local s = assert(src:find("local GATE_BIT = {}", 1, true))
    local e = assert(src:find("\nend\n", assert(src:find("function Utils.AccumulateGateMasks", s, true)), true))
    local Utils = {}
    local chunk = "local Utils, sbyte, sfind, bor, lshift = ...\n" .. src:sub(s, e + 4)
    assert(load(chunk, "=Utils.lua", "t", _G))(Utils, string.byte, string.find, env.bit.bor, env.bit.lshift)
    return Utils.AccumulateGateMasks
end

function tests.theGateMasks_matchTheByteWalk()
    local Gate = RealGateMasks()
    local alphabet = "abcdefghijklmnopqrstuvwxyz ABCXYZ 0189 -'_:/" .. "\195\164\195\182"
    math.randomseed(11)
    for len = 0, 40 do
        for _ = 1, 25 do
            local t = {}
            for i = 1, len do
                local p = math.random(#alphabet)
                t[i] = alphabet:sub(p, p)
            end
            local s = table.concat(t)
            local c1, i1 = GateWalk(s, 4, 8)
            local c2, i2 = Gate(s, 4, 8)
            H.assertEq(c2, c1, ("letters %q"):format(s))
            H.assertEq(i2, i1, ("word starts %q"):format(s))
            local c3, i3 = ns.Utils.AccumulateGateMasks(s, 4, 8)
            H.assertTrue(c3 == c1 and i3 == i1, ("the harness mirror %q"):format(s))
        end
    end
end

local pass, fail, failures = H.runSuite("LetterMask", tests)
return { pass = pass, fail = fail, failures = failures }
