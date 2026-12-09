-- Whether a companion or extension can load asks the game for THIS
-- character, as the game's addon list does (UnitGUID): asked with no
-- character the answer is "on for some character", and Notes, Snippets and
-- Quicklists switched off here stayed in the menu and the settings picker
-- (2026-12-09).
local H = require("Harness")

local function Load(states)
    local env = H.newEnv()
    local ns = H.newNs(env)
    env.EasyFind._ns = ns
    local asked = {}
    env.ns = ns
    env.UnitGUID = function(unit) return unit == "player" and "Player-1-0001" or nil end
    env.C_AddOns = {
        IsAddOnLoaded = function() return false end,
        DoesAddOnExist = function() return true end,
        GetAddOnEnableState = function(name, character)
            asked[#asked + 1] = character
            local s = states[name]
            if character == nil then return s.any end
            return s.mine
        end,
    }
    local fh = assert(io.open(H.ADDON_ROOT .. "/Search/Modules.lua", "rb"))
    local src = fh:read("a"):gsub("\r\n", "\n")
    fh:close()
    local s = assert(src:find("local COMPANION_CAP", 1, true))
    local e = assert(src:find("\nend\n", src:find("function ns.IsCompanionLoadable", s, true), true))
    ns.Caps = {}
    assert(load(src:sub(s, e + 4), "=Modules.lua IsCompanionLoadable", "t", env))()
    return ns, asked
end

local tests = {}

function tests.offForThisCharacter_isOff_whereOthersHaveItOn()
    local ns, asked = Load({ EasyFind_Notes = { any = 1, mine = 0 }, EasyFind_Snippets = { any = 2, mine = 2 } })
    H.assertEq(ns.IsCompanionLoadable("EasyFind_Notes"), false, "off here")
    H.assertEq(ns.IsCompanionLoadable("EasyFind_Snippets"), true, "on here")
    H.assertEq(asked[1], "Player-1-0001", "asked for this character")
end

local pass, fail, failures = H.runSuite("CompanionEnableState", tests)
return { pass = pass, fail = fail, failures = failures }
