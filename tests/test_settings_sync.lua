-- A setting has one value wherever it shows (2026-11-30: "settings changed
-- from our search bar do not sync with the one in settings in real time";
-- an Alt-click on a setting's row "just opens the settings window"; the
-- row a search jumped to flashed "line above/below, instead of the row
-- itself"). An extension page's controls (Core/API.lua Kit) read their
-- value again when the window syncs, the window's index of settings
-- follows the pages built after it, a setting inside a dropdown opens at
-- the row that holds it, and the row found lights whole.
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

-- A frame that keeps what it was told.
local function Frame()
    local f = { scripts = {}, texts = {} }
    function f:SetChecked(on) self.checked = on end
    function f:GetChecked() return self.checked end
    function f:SetText(text) self.text = text end
    function f:GetText() return self.text end
    function f:SetValue(value) self.value = value end
    function f:SetScript(name, fn) self.scripts[name] = fn end
    function f:GetFontString() return self end
    function f:GetUnboundedStringWidth() return #(self.text or "") * 6 end
    function f:CreateFontString()
        local fs = Frame()
        self.texts[#self.texts + 1] = fs
        return fs
    end
    return setmetatable(f, { __index = function() return function() end end })
end

local function LoadKit()
    local api = Read("Core/API.lua")
    local chunk = Slice(api, "local kitNames = 0", "-- ==== public: extensions")
    local popup = {}
    local refreshed = { n = 0 }
    local env = setmetatable({
        ns = {
            Utils = {},
            ShowTogglePopup = function(_, _, defs) popup.defs = defs end,
            CreateModernButton = function() return Frame() end,
            Search = {
                GetSearchFrame = function() return { IsShown = function() return true end } end,
                RefreshResults = function() refreshed.n = refreshed.n + 1 end,
            },
        },
        Run = function(fn, ...)
            if type(fn) ~= "function" then return false end
            return true, fn(...)
        end,
        CreateFrame = function() return Frame() end,
        EasyFind = {}, GetTime = function() return 0 end,
    }, { __index = _G })
    local kit = assert(load(chunk .. "\nreturn Kit(...)", "=API.lua Kit", "t", env))({
        SELECTOR_ROW_W = 400, SELECTOR_BTN_W = 200,
        CreateCheckbox = function()
            local box = Frame()
            box.Text = Frame()
            return box
        end,
        CreateFlyoutPresetRow = function(_, _, _, _, setter)
            local row = Frame()
            row.setter = setter
            return row
        end,
        CreateStepperRow = function() return Frame() end,
        CreateFlyoutSelector = function()
            local button = Frame()
            return button, button
        end,
        GetCurrentKeybindText = function() return "F" end,
    })
    return kit, env.ns, popup, refreshed
end

local function SyncAll(ns)
    for _, show in pairs(ns.KitSyncs) do show() end
end

local tests = {}

function tests.aSwitch_readsItsValueAgain_whenTheWindowSyncs()
    local kit, ns = LoadKit()
    local on = false
    local box = kit.Checkbox({}, "Note hint on tooltips", function() return on end, function(v) on = v end)
    H.assertEq(box.checked, false)
    on = true   -- the search bar's row changed it
    SyncAll(ns)
    H.assertEq(box.checked, true, "the page shows it at once")
end

function tests.aChoiceAndANumber_followToo()
    local kit, ns = LoadKit()
    local click, scale = "CTRL", 100
    local choice = kit.Choice({}, "Note click", { { label = "Ctrl", value = "CTRL" }, { label = "Alt", value = "ALT" } },
        function() return click end, function(v) click = v end)
    local stepper = kit.Stepper({}, "Window scale", 50, 150, 5, function() return scale end, function(v) scale = v end)
    click, scale = "ALT", 120
    SyncAll(ns)
    H.assertEq(choice.value, "ALT")
    H.assertEq(stepper.value, 120)
end

-- The other way: what the window changes, the bar's shown rows show. The
-- window listens for a release while it is up; a release on the bar is
-- the bar's own change.
function tests.whatTheWindowChanges_theBarsRowsShow()
    local src = Read("Apps/Options/OptionsPanel.lua")
    local released = Slice(src, "function Options.WindowReleased()", "\nend")
    H.assertTrue(released:find("not bar:IsMouseOver()", 1, true) ~= nil)
    H.assertTrue(released:find("Utils.SafeAfter(0, BarRowsRead)", 1, true) ~= nil, "after the control has set its value")
    H.assertTrue(src:find('optionsFrame:HookScript("OnShow", function() barSync:RegisterEvent("GLOBAL_MOUSE_UP") end)', 1, true) ~= nil)
    H.assertTrue(src:find('optionsFrame:HookScript("OnHide", function() barSync:UnregisterEvent("GLOBAL_MOUSE_UP") end)', 1, true) ~= nil,
        "only while the window is up")
end

function tests.ticksOfAKind_shareOneRow_thatSaysWhichAreOn()
    local kit, ns, popup = LoadKit()
    local state = { tips = true, chat = false }
    local row = kit.Checks({}, "Show notes on", {
        { label = "Tooltips", get = function() return state.tips end, set = function(v) state.tips = v end },
        { label = "Names in chat", get = function() return state.chat end, set = function(v) state.chat = v end },
    })
    H.assertEq(row.button.text, "Tooltips", "the ones on, by name")
    row.button.scripts.OnClick(row.button)
    H.assertEq(#popup.defs, 2, "a tick each in its menu")
    H.assertEq(popup.defs[2].kind, "check")
    popup.defs[2].set(true)
    H.assertEq(state.chat, true)
    H.assertEq(row.button.text, "Tooltips, Names in chat")
    state.tips, state.chat = false, false
    SyncAll(ns)
    H.assertEq(row.button.text, "None", "and it follows a change made elsewhere")
end

function tests.namesPastTheButton_areACount()
    local kit = LoadKit()
    local items = {}
    for i = 1, 6 do
        items[i] = { label = "A long situation name " .. i, get = function() return i ~= 6 end, set = function() end }
    end
    local row = kit.Checks({}, "Situation chips", items)
    H.assertEq(row.button.text, "5 / 6")
end

function tests.theWindowsSync_runsThePagesControls()
    local sync = Slice(Read("Apps/Options/OptionsPanel.lua"), "function Options:SyncControls()", "\nend")
    H.assertTrue(sync:find("ns.KitSyncs", 1, true) ~= nil)
    local api = Read("Core/API.lua")
    local option = Slice(api, "function Extensions.DbOption(", "\nend")
    H.assertTrue(option:find("ns.Options:SyncControls()", 1, true) ~= nil, "a quick menu's switch syncs it too")
end

-- The index of settings was built once: a page built or registered after
-- it had no hits, and the window opened at nothing.
function tests.thePagesBuiltLater_areInTheIndex()
    local src = Read("Apps/Options/OptionsPanel.lua")
    local build = Slice(src, "local function EnsureExtensionPage(entry)", "\nend")
    H.assertTrue(build:find("optionsFrame.InvalidateSettingsIndex()", 1, true) ~= nil, "a page built forgets the index")
    local picker = Slice(src, "local function LayoutExtensionPicker()", "\nend")
    H.assertTrue(picker:find("optionsFrame.InvalidateSettingsIndex()", 1, true) ~= nil, "so does a page registered")
    H.assertTrue(picker:find("entry.def.builder ~= def.builder", 1, true) ~= nil,
        "a page its extension took over is built anew")
end

local function LoadSettingHit()
    local src = Read("Apps/Options/OptionsPanel.lua")
    local chunk = Slice(src, "local function LabelMatches(label, name)", "-- A settings row's click:")
    local Options = {}
    assert(load(chunk, "=OptionsPanel.lua SettingHit", "t", setmetatable({ Options = Options }, { __index = _G })))()
    return Options.SettingHit
end

local HITS = {
    { tab = 1, label = "Lock position" },
    { tab = 2, pageID = "notes", label = "Note click" },
    { tab = 2, pageID = "notes", label = "Show notes on" },
    { tab = 2, pageID = "notes", label = "Note hint on tooltips" },
    { tab = 2, pageID = "gps", label = "Arrow" },
}
local function TabName(i) return i == 1 and "General" or "Extensions" end

function tests.aSetting_opensAtItsOwnRow()
    local SettingHit = LoadSettingHit()
    local hit = SettingHit(HITS, TabName, "Extensions", "notes", "Note hint on tooltips")
    H.assertEq(hit, HITS[4])
end

function tests.aTickInsideADropdown_opensAtTheRowThatHoldsIt()
    local SettingHit = LoadSettingHit()
    local hit = SettingHit(HITS, TabName, "Extensions", "notes", "Show notes on: Tooltips")
    H.assertEq(hit, HITS[3])
end

function tests.aSettingWithNoRowThere_lightsNoOtherRow()
    local SettingHit = LoadSettingHit()
    local hit, first = SettingHit(HITS, TabName, "Extensions", "notes", "Reset all")
    H.assertNil(hit, "no row passed off as it")
    H.assertEq(first, HITS[2], "its page still opens")
    local open = Slice(Read("Apps/Options/OptionsPanel.lua"), "function Options:OpenAtSetting(", "\nend")
    H.assertTrue(open:find("optionsFrame.JumpToSetting(first, true)", 1, true) ~= nil, "the page alone")
end

function tests.theRowFound_lightsWhole()
    local flash = Slice(Read("Apps/Options/OptionsPanel.lua"), "local function FlashFrame(target)", "local function FlashBindButton()")
    H.assertTrue(flash:find("glow:SetAllPoints(target)", 1, true) ~= nil, "inside the row's own box")
    H.assertNil(flash:find("-3, 3", 1, true), "no outline past the row: a page clips its sides")
    H.assertTrue(flash:find("wash:SetAllPoints(glow)", 1, true) ~= nil, "the row itself is filled")
end

-- A page's rows read as one column: a switch row's label has the dropdown
-- rows' inset and their color (2 px left and a shade dimmer read as
-- another font, 2026-11-30).
function tests.aSwitchRowsLabel_isDrawnAsTheDropdownRows()
    local make = Slice(Read("Apps/Options/OptionsPanel.lua"), "local function CreateCheckbox(", "\n    UpdateVisual(checkbox)")
    local kit = Slice(Read("Core/API.lua"), "function kit.Checkbox(", "\n    end\n")
    H.assertTrue(kit:find('box.Text:SetPoint("LEFT", box, "LEFT", 8, 0)', 1, true) ~= nil,
        "every kit switch, full row or column, at the dropdown rows' inset")
    H.assertTrue(make:find("text:SetTextColor(Utils.RGB(NORMAL_TEXT, 1))", 1, true) ~= nil)
    H.assertNil(make:find("0.92, 0.92, 0.92", 1, true))
end

local pass, fail, failures = H.runSuite("SettingsSync", tests)
return { pass = pass, fail = fail, failures = failures }
