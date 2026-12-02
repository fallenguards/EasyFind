-- A unit's right-click menu laid out from secret values (Search/NoteMenus.lua
-- UnitMenuRestricted): in a battleground, the target frame's and a player
-- frame's menus in a fight threw "attempt to perform arithmetic on local
-- 'frameLeft' (a secret number value, while execution tainted by
-- 'EasyFind')" in the client's menu layout (2026-12-02). An addon's entry
-- makes the layout ours; with secrets in it, it errors. Make note is added
-- to no such menu; our other addons ask the same.
local H = require("Harness")

local SECRET = setmetatable({}, { __tostring = function() return "<secret>" end })

local function Load(opts)
    opts = opts or {}
    local env = H.newEnv()
    env._G = env
    local ns = H.newNs(env)
    local mods = {}
    env.Menu = { ModifyMenu = function(tag, fn) mods[tag] = fn end }
    env.issecretvalue = function(v) return v == SECRET end
    env.InCombatLockdown = function() return opts.combat == true end
    env.UnitExists = function() return true end
    env.UnitIsUnit = function() return false end
    env.UnitIsPlayer = function() return true end
    env.UnitName = function() return opts.unitName or "Thrall" end
    env.GetUnitName = function() return "Thrall" end
    env.UnitClass = function() return "Shaman", "SHAMAN" end
    env.hooksecurefunc = function() end
    env.CreateFrame = function()
        return { RegisterEvent = function() end, UnregisterEvent = function() end, SetScript = function() end }
    end
    env.EasyFind.db = {}
    env.EasyFind.API = { HasAction = function() return false end, CallAction = function() end }
    ns.IsCompanionLoadable = function() return true end
    ns.NormalizedRealmName = function() return "Realm" end
    ns.PlayerName = function() return "Me" end
    ns.RealmName = function() return "Realm" end
    H.loadModule("Search/NoteMenus.lua", env, ns)
    return mods, ns
end

local function Open(opts)
    local mods = Load(opts)
    local root = { n = 0 }
    function root:CreateDivider() self.n = self.n + 1 end
    function root:CreateButton() self.n = self.n + 1 end
    local owner = { GetLeft = function() return opts and opts.left or 100 end }
    mods.MENU_UNIT_TARGET(owner, root, { unit = "target", name = opts and opts.name or "Thrall" })
    return root.n
end

local tests = {}

function tests.aMenuWithNothingSecret_getsMakeNote()
    H.assertEq(Open({}), 2, "its divider and button")
end

function tests.inAFight_nothingIsAdded()
    H.assertEq(Open({ combat = true }), 0)
end

function tests.aSecretName_orFrame_addsNothing()
    H.assertEq(Open({ name = SECRET }), 0, "the menu's name kept secret")
    H.assertEq(Open({ unitName = SECRET }), 0, "the unit's name kept secret")
    H.assertEq(Open({ left = SECRET }), 0, "the frame it opens from placed by a secret")
end

function tests.theRuleIsSharedWithOurOtherAddons()
    local _, ns = Load({})
    H.assertEq(type(ns.UnitMenuRestricted), "function", "for the GPS's and the messenger's entries")
    H.assertFalse(ns.UnitMenuRestricted(nil, nil), "no menu data: nothing secret")
end

local pass, fail, failures = H.runSuite("UnitMenuRestricted", tests)
return { pass = pass, fail = fail, failures = failures }
