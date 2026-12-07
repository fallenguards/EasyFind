-- A provider's row with a control (API MINOR 16): drawn and changed where
-- it stands, as a setting's row (Search/Results/Rows/Controls.lua), for the
-- CVar browser's switches and value boxes.
local H = require("Harness")

local function Load(rows)
    local env = H.newEnv()
    local ns = H.newNs(env)
    env.EasyFind._ns = ns
    env.geterrorhandler = function() return function(e) error(e) end end
    local reg = {}
    ns.ResultRows.RegisterCustomSetting = function(_, variable, control) reg[variable] = control end
    H.loadModule("Search/Results/Rows/Controls.lua", env, ns)
    local captured = {}
    ns.Database.AddDynamicProvider = function(_, p) captured.provider = p end
    ns.Database.ReplaceCategoryEntries = function(_, _, list)
        captured.rows = list
        return list ~= nil
    end
    local API = env.EasyFind.API
    API.RegisterExtension({ id = "knobs", name = "Knobs", icon = "Interface\\AddOns\\Knobs\\icon" })
    API.RegisterSearchProvider({ key = "knobs", label = "Knobs", extension = "knobs",
                                 rows = function() return rows end })
    return ns, captured, reg
end

local tests = {}

function tests.aCheckRow_isASettingRowReadAndWrittenThroughItsOwn()
    local state = { on = false }
    local rows = {
        { name = "Show Things", control = { kind = "check", get = function() return state.on end,
                                            set = function(on) state.on = on end } },
        { name = "Plain" },
    }
    local ns, captured, reg = Load(rows)
    H.assertTrue(captured.provider.fn(ns.Database))
    local row = captured.rows[1]
    H.assertEq(row.settingType, "checkbox", "drawn as a check box")
    local control = reg[row.settingVariable]
    H.assertTrue(control ~= nil, "read and written under its variable")
    control.set(true)
    H.assertTrue(state.on, "the row's set")
    H.assertTrue(control.get(), "the row's get")
    H.assertNil(captured.rows[2].settingVariable, "a row without one stays plain")
end

function tests.aButtonRow_isPressed()
    local pressed = 0
    local ns, captured = Load({ { name = "Value", control = { kind = "button", press = function() pressed = pressed + 1 end } } })
    captured.provider.fn(ns.Database)
    local row = captured.rows[1]
    H.assertTrue(row.settingPress ~= nil, "the row's press")
    row.settingPress()
    H.assertEq(pressed, 1)
end

function tests.anInputRow_isATypedValueWithItsStep()
    local state = { v = "60" }
    local rows = { { name = "Distance", control = { kind = "input", step = 1, get = function() return state.v end,
                                                    set = function(text) state.v = text end } } }
    local ns, captured, reg = Load(rows)
    captured.provider.fn(ns.Database)
    local row = captured.rows[1]
    H.assertEq(row.settingType, "input", "drawn as a value box")
    H.assertEq(row.settingStep, 1, "arrows step it by 1")
    reg[row.settingVariable].set("45")
    H.assertEq(state.v, "45")
end

function tests.aRefresh_keepsOneVariablePerRow()
    local rows = { { name = "Show Things", control = { kind = "check", get = function() return true end, set = function() end } } }
    local ns, captured, reg = Load(rows)
    captured.provider.fn(ns.Database)
    local first = captured.rows[1].settingVariable
    captured.provider.fn(ns.Database)
    H.assertEq(captured.rows[1].settingVariable, first, "the same variable again")
    local n = 0
    for _ in pairs(reg) do n = n + 1 end
    H.assertEq(n, 1, "no control left behind per refresh")
end

local pass, fail, failures = H.runSuite("ProviderRowControl", tests)
return { pass = pass, fail = fail, failures = failures }
