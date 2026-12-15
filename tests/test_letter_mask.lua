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

local pass, fail, failures = H.runSuite("LetterMask", tests)
return { pass = pass, fail = fail, failures = failures }
