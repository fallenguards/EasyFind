-- The note click (Search/NoteMenus.lua): the right button with the keys
-- picked in the Notes settings, Ctrl by default. It was Ctrl+Right-click
-- and nothing else (2026-11-30, a player whose other addon holds that
-- click: "please make it so we can rebind the note keybind").
local H = require("Harness")

local function Load(saved, keyText)
    local f = assert(io.open(H.ADDON_ROOT .. "/Search/NoteMenus.lua", "rb"))
    local src = f:read("*a")
    f:close()
    local s = assert(src:find("local NOTE_CLICKS = {", 1, true))
    local _, e = assert(src:find("function EasyFind:IsNoteClick(button) return NoteClicked(button) end", s, true))
    local held = { button = "RightButton" }
    local env = setmetatable({
        ns = {}, EasyFind = { db = { notesClick = saved } }, L = { NOTES_RIGHT_CLICK = "Right-click" },
        _G = keyText or {},
        IsControlKeyDown = function() return held.ctrl or false end,
        IsShiftKeyDown = function() return held.shift or false end,
        IsAltKeyDown = function() return held.alt or false end,
        GetMouseButtonClicked = function() return held.button end,
    }, { __index = _G })
    assert(load(src:sub(s, e), "=NoteMenus.lua note click", "t", env))()
    local function Clicked(ctrl, shift, alt, button)
        held.ctrl, held.shift, held.alt, held.button = ctrl, shift, alt, button or "RightButton"
        return env.EasyFind:IsNoteClick()
    end
    return env.ns, Clicked, env, held
end

local tests = {}

function tests.unpicked_itIsCtrlRightClick()
    local ns, Clicked = Load(nil)
    H.assertEq(ns.NoteClick(), "CTRL")
    H.assertTrue(Clicked(true, false, false))
    H.assertFalse(Clicked(true, true, false), "another key held too: not it")
    H.assertFalse(Clicked(false, false, false), "a plain right-click")
    H.assertFalse(Clicked(true, false, false, "LeftButton"), "the left button")
    H.assertEq(ns.NoteClickText(), "Ctrl+Right-click")
end

function tests.aPickedClick_takesItsPlace_ctrlAloneNoLonger()
    local ns, Clicked = Load("CTRL-ALT")
    H.assertTrue(Clicked(true, false, true))
    H.assertFalse(Clicked(true, false, false), "Ctrl alone is the other addon's again")
    H.assertEq(ns.NoteClickText(), "Ctrl+Alt+Right-click")
end

function tests.none_isNoClickAtAll_andNoWords()
    local ns, Clicked = Load("off")
    H.assertFalse(Clicked(true, false, false))
    H.assertNil(ns.NoteClickText(), "no hint to give")
end

function tests.aSavedValueItDoesNotKnow_isCtrl()
    local ns, Clicked = Load("SHIFT")
    H.assertEq(ns.NoteClick(), "CTRL", "Shift alone is the game's socketing click: never offered")
    H.assertTrue(Clicked(true, false, false))
end

function tests.theKeys_areNamedInTheClientsWords()
    local ns = Load("CTRL-SHIFT", { CTRL_KEY_TEXT = "STRG", SHIFT_KEY_TEXT = "UMSCHALT" })
    H.assertEq(ns.NoteClickText(), "Strg+Umschalt+Right-click")
end

-- An addon of ours passing the click on gives the button its own handler
-- was handed: the client's answer is not asked for.
function tests.aButtonHandedOver_isTakenOverTheClientsAnswer()
    local _, _, env, held = Load(nil)
    held.ctrl, held.button = true, nil
    H.assertTrue(env.EasyFind:IsNoteClick("RightButton"))
    H.assertFalse(env.EasyFind:IsNoteClick("LeftButton"))
    H.assertFalse(env.EasyFind:IsNoteClick(), "no button from anywhere")
end

function tests.everyChoice_hasItsWords_butNone()
    local ns = Load(nil)
    for _, click in ipairs(ns.NOTE_CLICKS) do
        local text = ns.NoteClickText(click)
        if click == "off" then H.assertNil(text) else H.assertTrue(text:find("Right-click", 1, true) ~= nil, click) end
    end
end

local pass, fail, failures = H.runSuite("NoteClick", tests)
return { pass = pass, fail = fail, failures = failures }
