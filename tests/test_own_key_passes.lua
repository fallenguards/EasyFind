-- Tests for EasyFind's own keys inside the bar (Core/Main.lua IsOwnKey):
-- the account keys are override bindings, which the client's
-- GetBindingAction(key) never names, so the toggle key pressed in a focused
-- bar must still be known as ours and reach its binding (issue #37: the
-- toggle opened the bar but never closed it).
local H = require("Harness")

local function Read(rel)
    local fh = assert(io.open(H.ADDON_ROOT .. "/" .. rel, "rb"))
    local text = fh:read("*a")
    fh:close()
    return text
end

local function Slice(src, from, to)
    local s = assert(src:find(from, 1, true), "not in Core/Main.lua: " .. from)
    local _, e = assert(src:find(to, s, true))
    return src:sub(s, e)
end

local function Load(keys, named, tab)
    local src = Read("Core/Main.lua")
    local chunk = Slice(src, "local EASYFIND_BINDINGS = {", "}\n") .. "\n"
        .. Slice(src, "local function BindingActive(action)", "\nend\n")
        .. Slice(src, "function EasyFind:IsOwnKey(combo)", "\nend\n")
    local env = H.newEnv()
    env._G = env
    env.ns = { MapTab = tab or {} }
    env.EasyFind = { db = {} }
    env.EasyFindDB = { accountKeybinds = keys }
    env.GetBindingAction = function(combo) return named and named[combo] or "" end
    assert(load(chunk, "Main.lua slice", "t", env))()
    return env.EasyFind
end

local tests = {}

function tests.theToggleKey_isOurs_thoughTheClientNamesNoBinding()
    local EasyFind = Load({ EASYFIND_TOGGLE_FOCUS = "CTRL-SPACE" })
    H.assertTrue(EasyFind:IsOwnKey("CTRL-SPACE"), "the bar's toggle key passes to its binding")
    H.assertFalse(EasyFind:IsOwnKey("CTRL-F"), "a key EasyFind does not run stays the bar's")
    H.assertFalse(EasyFind:IsOwnKey("SPACE"), "the bare key is not the combo")
end

function tests.onlyAnActiveTabOwnsItsAccountKey()
    local EasyFind = Load({ EASYFIND_CLEAR = "ALT-C", EASYFIND_MAP_FOCUS = "CTRL-SHIFT-M" })
    H.assertTrue(EasyFind:IsOwnKey("ALT-C"))
    H.assertFalse(EasyFind:IsOwnKey("CTRL-SHIFT-M"))
    local withTab = Load({ EASYFIND_MAP_FOCUS = "CTRL-SHIFT-M" }, nil, { Focus = function() end })
    H.assertTrue(withTab:IsOwnKey("CTRL-SHIFT-M"))
    withTab.db.enableMapSearch = false
    H.assertFalse(withTab:IsOwnKey("CTRL-SHIFT-M"))
end

function tests.aNamedEasyFindBinding_isOurs()
    local EasyFind = Load(nil, { ["CTRL-T"] = "EASYFIND_TOGGLEOBJECTIVETRACKER", ["CTRL-B"] = "TOGGLEBACKPACK" })
    H.assertTrue(EasyFind:IsOwnKey("CTRL-T"))
    H.assertFalse(EasyFind:IsOwnKey("CTRL-B"), "the game's own binding is not ours")
end

function tests.bothBarKeyHandlers_passOurKeysOn()
    local bar = Read("Search/SearchBar.lua")
    local _, n = bar:gsub("EasyFind:IsOwnKey%(Utils%.ModifierCombo%(key%)%)", "")
    H.assertEq(n, 2, "the focused box and the results' key handler both ask IsOwnKey")
    H.assertNil(bar:find("GetBindingAction", 1, true), "never the client's binding name alone")
    H.assertTrue(Read("Search/Results/RowActions.lua"):find("EasyFind:IsOwnKey(combo)", 1, true) ~= nil,
        "a row action's chord on one of our keys reads taken")
end

local pass, fail, failures = H.runSuite("OwnKeyPasses", tests)
return { pass = pass, fail = fail, failures = failures }
