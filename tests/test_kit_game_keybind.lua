-- An extension's game key binding on its own settings page (Core/API.lua
-- kit.GameKeybind, MINOR 19): every setting an extension has is editable on
-- its page (2026-12-12: "we should NEVER have an extension setting that
-- isn't editable from its extension settings page"), its Bindings.xml keys
-- too. The row shows and sets the key the game's key bindings window does,
-- and leaves it alone in a fight; EasyFind's own keys stay account-wide.
local H = require("Harness")

local function Read(path)
    local f = assert(io.open(H.ADDON_ROOT .. "/" .. path, "rb"))
    local src = f:read("*a"):gsub("\r\n", "\n")
    f:close()
    return src
end

local function Slice(src, from, to)
    local s = assert(src:find(from, 1, true), from .. " not found")
    local e = assert(src:find(to, s + #from, true), to .. " not found")
    return src:sub(s, e - 1)
end

local function Frame()
    local f = { scripts = {} }
    function f:SetText(text) self.text = text end
    function f:SetScript(name, fn) self.scripts[name] = fn end
    function f:CreateFontString() return Frame() end
    -- Methods (capitalised) do nothing; a field never set is nil, as on a frame.
    return setmetatable(f, { __index = function(_, k)
        if type(k) == "string" and k:match("^%u") then return function() end end
    end })
end

-- The kit with a game whose bindings live in `keys` (action -> keys).
local function LoadKit(keys)
    local world = { keys = keys, saved = 0, fight = false, account = {} }
    local env = setmetatable({
        ns = { CreateModernButton = function() return Frame() end },
        L = { OPT_KB_PRESS_KEY = "Press a key..." },
        Utils = {
            ArmBindingCapture = function(_, onCombo) world.capture = onCombo end,
            DisarmBindingCapture = function() world.capture = nil end,
        },
        Run = function(fn, ...) return true, fn(...) end,
        CreateFrame = function() return Frame() end,
        GetTime = function() return 0 end,
        NOT_BOUND = "Not Bound",
        InCombatLockdown = function() return world.fight end,
        GetBindingKey = function(action) return (table.unpack or unpack)(world.keys[action] or {}) end,
        SetBinding = function(key, action)
            for _, list in pairs(world.keys) do
                for i = #list, 1, -1 do if list[i] == key then table.remove(list, i) end end
            end
            if action then
                world.keys[action] = world.keys[action] or {}
                table.insert(world.keys[action], key)
            end
        end,
        SaveBindings = function(set) world.saved, world.set = world.saved + 1, set end,
        GetCurrentBindingSet = function() return 2 end,
        EasyFind = { SetAccountKeybind = function(_, action, key) world.account[action] = key or false end },
    }, { __index = _G })
    local chunk = Slice(Read("Core/API.lua"), "local kitNames = 0", "-- ==== public: extensions")
    local kit = assert(load(chunk .. "\nreturn Kit(...)", "=API.lua Kit", "t", env))({
        SELECTOR_ROW_W = 400, SELECTOR_BTN_W = 200,
        GetCurrentKeybindText = function(action) return world.account[action] or "Not Bound" end,
        StartCapture = function(_, action) world.started = action end,
        MakeKeybindTooltip = function() end,
    })
    return kit, world
end

local ACTION = "EASYFIND_GPS_FOCUSED_QUEST"

local function Click(row, button) row.button.scripts.OnClick(row.button, button or "LeftButton") end

local tests = {}

function tests.theRow_showsTheGamesKey()
    local kit = LoadKit({ [ACTION] = { "CTRL-G" } })
    H.assertEq(kit.GameKeybind({}, "Directions to focused quest", ACTION).button.text, "CTRL-G")
    kit = LoadKit({})
    H.assertEq(kit.GameKeybind({}, "Directions to focused quest", ACTION).button.text, "Not Bound")
end

function tests.aKeyPressed_replacesTheOldOnes_andIsSaved()
    local kit, world = LoadKit({ [ACTION] = { "CTRL-G", "F7" }, MOVEFORWARD = { "W" } })
    local row = kit.GameKeybind({}, "Directions to focused quest", ACTION)
    Click(row)
    H.assertEq(row.button.text, "Press a key...")
    world.capture(row.button, "ALT-Q")
    H.assertEq(table.concat(world.keys[ACTION], ","), "ALT-Q", "the old keys let go")
    H.assertEq(world.keys.MOVEFORWARD[1], "W", "another action keeps its key")
    H.assertEq(world.saved, 1)
    H.assertEq(world.set, 2, "saved in the binding set in use")
    H.assertEq(row.button.text, "ALT-Q")
    H.assertNil(world.capture, "the capture ends")
end

function tests.escape_setsNothing()
    local kit, world = LoadKit({ [ACTION] = { "CTRL-G" } })
    local row = kit.GameKeybind({}, "Directions to focused quest", ACTION)
    Click(row)
    world.capture(row.button, "stop")
    H.assertEq(world.keys[ACTION][1], "CTRL-G")
    H.assertEq(world.saved, 0)
    H.assertEq(row.button.text, "CTRL-G")
end

function tests.aRightClick_unbinds()
    local kit, world = LoadKit({ [ACTION] = { "CTRL-G" } })
    local row = kit.GameKeybind({}, "Directions to focused quest", ACTION)
    Click(row, "RightButton")
    H.assertEq(#world.keys[ACTION], 0)
    H.assertEq(world.saved, 1)
    H.assertEq(row.button.text, "Not Bound")
end

function tests.inAFight_theKeyStays()
    local kit, world = LoadKit({ [ACTION] = { "CTRL-G" } })
    local row = kit.GameKeybind({}, "Directions to focused quest", ACTION)
    world.fight = true
    Click(row)
    H.assertNil(world.capture, "no capture in a fight")
    Click(row, "RightButton")
    H.assertEq(world.keys[ACTION][1], "CTRL-G")
    H.assertEq(world.saved, 0)
end

-- EasyFind's own keys stay in its account store, never the game's.
function tests.easyFindsOwnKeys_stayAccountWide()
    local kit, world = LoadKit({})
    local row = kit.Keybind({}, "Note for what you hover", "EASYFIND_HOVER_NOTE")
    Click(row)
    H.assertEq(world.started, "EASYFIND_HOVER_NOTE")
    Click(row, "RightButton")
    H.assertEq(world.account.EASYFIND_HOVER_NOTE, false)
    H.assertEq(world.saved, 0, "the game's bindings untouched")
end

local pass, fail, failures = H.runSuite("KitGameKeybind", tests)
return { pass = pass, fail = fail, failures = failures }
