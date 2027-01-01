-- Settings that wait for Apply (graphics, display mode, window size) changed
-- from a result row (Apps/Settings/BlizzSearch.lua, Search/Results): the row's
-- Apply and Reset strip shows as the change stages, and Apply does what the
-- game's own Apply does after its writes (SettingsPanel FinalizeCommit):
-- UpdateWindow for display mode, window size and monitor, RestartGx for the
-- GxRestart settings. Era, 2026-11-04: the strip came only after searching
-- again, and display mode stayed as it was after Apply. A Revertable setting
-- then asks "keep these settings?" in the game's own dialog, reverted when
-- not kept within 8 s (Blizzard_Dialogs.lua GAME_SETTINGS_TIMED_CONFIRMATION).
local H = require("Harness")

local function Read(rel)
    local fh = assert(io.open(H.ADDON_ROOT .. "/" .. rel, "rb"))
    local text = fh:read("*a")
    fh:close()
    return text
end

local Flag = { Apply = 1, GxRestart = 2, UpdateWindow = 4, Revertable = 8 }

-- The client's setting object (Blizzard_Setting.lua SettingMixin): an Apply
-- setting's SetValue stages pendingValue, SetValue(v, true) writes it.
local function Setting(variable, value, flags)
    local s = { variable = variable, value = value, flags = flags }
    function s:GetVariable() return self.variable end
    function s:GetValueDerived() return self.value end
    function s:HasCommitFlag(f) return self.flags & f ~= 0 end
    function s:GetValue()
        if self.pendingValue ~= nil then return self.pendingValue end
        return self.value
    end
    function s:SetValue(v, immediate)
        if immediate or not self:HasCommitFlag(Flag.Apply) then
            self.pendingValue, self.value = nil, v
        elseif v == self.value then
            self.pendingValue = nil
        else
            self.pendingValue = v
        end
        -- The game tells its listeners either way (TriggerValueChanged).
        if self.onChange then self.onChange(v) end
    end
    function s:GetCommitOrder() return self.order or 0 end
    function s:Revert() self.pendingValue = nil end
    return s
end

local function Load()
    local env = H.newEnv()
    env._G = env
    local settings = {
        PROXY_DISPLAY_MODE = Setting("PROXY_DISPLAY_MODE", false,
            Flag.Apply | Flag.UpdateWindow | Flag.Revertable),
        PROXY_VSYNC = Setting("PROXY_VSYNC", false, Flag.Apply | Flag.GxRestart),
        PROXY_MSAA_MODE = Setting("PROXY_MSAA_MODE", 1, Flag.Apply | Flag.GxRestart),
        PROXY_VIEW_DISTANCE = Setting("PROXY_VIEW_DISTANCE", 3, Flag.Apply),
        PROXY_GRAPHICS_QUALITY = Setting("PROXY_GRAPHICS_QUALITY", 2, Flag.Apply),
        PROXY_SHADOW_QUALITY = Setting("PROXY_SHADOW_QUALITY", 1, Flag.Apply),
        PROXY_TEXTURE_RESOLUTION = Setting("PROXY_TEXTURE_RESOLUTION", 0, Flag.Apply),
    }
    -- Graphics Quality (Blizzard_SettingsDefinitions_Shared/Graphics.lua): its
    -- change sets each quality setting under it to the level's value, staged
    -- like any Apply setting; the game commits it last (commit order 1).
    local quality = settings.PROXY_GRAPHICS_QUALITY
    quality.order = 1
    quality.onChange = function(level)
        settings.PROXY_SHADOW_QUALITY:SetValue(math.min(level, 4))
        settings.PROXY_TEXTURE_RESOLUTION:SetValue(math.min(level, 2))
    end
    local registered = {}
    for _, setting in pairs(settings) do registered[setting] = true end
    env.SettingsPanel = { settings = registered }
    env.Settings = {
        GetSetting = function(v) return settings[v] end,
        CommitFlag = Flag,
    }
    local calls = { gx = 0, window = 0, redraw = 0 }
    env.RestartGx = function() calls.gx = calls.gx + 1 end
    env.UpdateWindow = function() calls.window = calls.window + 1 end
    env.mouseDown = false
    env.IsMouseButtonDown = function() return env.mouseDown end
    -- EasyFind's own box, recorded; the game's popups are never touched.
    env.StaticPopupDialogs = setmetatable({}, { __newindex = function() error("a game popup defined") end })
    env.SETTINGS_CONFIRM_TIMEOUT_BUTTON, env.SETTINGS_CANCEL_TIMEOUT_BUTTON = "Keep Settings", "Revert"
    env.SETTINGS_TIMED_CONFIRMATION = "Keep these settings? Reverting in %d seconds."
    local popup = {}
    env.StaticPopup_Show = function() error("a game popup shown") end
    calls.popup = popup
    local ns = H.newNs(env)
    ns.ShowThemedDialog = function(opts) popup.shown = opts end
    local timers = {}
    ns.Utils.SafeAfter = function(_, fn) timers[#timers + 1] = fn end
    local function NextFrame()
        local due = timers
        timers = {}
        for _, fn in ipairs(due) do fn() end
    end
    ns.Database.uiSearchData = {}
    env.EasyFind._ns = ns
    H.loadModule("Search/Openers.lua", env, ns)
    H.loadModule("Apps/Settings/BlizzSearch.lua", env, ns)
    ns.Search.RefreshResults = function() calls.redraw = calls.redraw + 1 end
    local Blizz = ns.BlizzOptionsSearch
    -- A change made on a row: the setting staged, then EasyFind told.
    local function Stage(variable, value)
        settings[variable]:SetValue(value)
        Blizz:NotePendingApply(variable)
    end
    return Blizz, settings, calls, Stage, NextFrame, env, ns
end

local tests = {}

function tests.applyingDisplayMode_switchesTheWindow()
    local Blizz, settings, calls, Stage = Load()
    Stage("PROXY_DISPLAY_MODE", true)
    Blizz:ApplyVariable("PROXY_DISPLAY_MODE")
    H.assertEq(settings.PROXY_DISPLAY_MODE.value, true, "written")
    H.assertNil(settings.PROXY_DISPLAY_MODE.pendingValue)
    H.assertEq(calls.window, 1, "the window takes the new mode, as the game's Apply does it")
    H.assertEq(calls.gx, 0, "no graphics restart for it")
end

function tests.graphicsRestartSettings_restartOnceForTheBatch()
    local Blizz, settings, calls, Stage = Load()
    Stage("PROXY_VSYNC", true)
    Stage("PROXY_MSAA_MODE", 2)
    Blizz:ApplyPendingChanges()
    H.assertEq(settings.PROXY_VSYNC.value, true)
    H.assertEq(settings.PROXY_MSAA_MODE.value, 2)
    H.assertEq(calls.gx, 1, "one restart after both writes")
    Stage("PROXY_VSYNC", false)
    Stage("PROXY_MSAA_MODE", 1)
    Blizz:ApplyVariable("PROXY_VSYNC", "PROXY_MSAA_MODE")
    H.assertEq(calls.gx, 2, "a row's Apply for two variables restarts once too")
end

function tests.aPlainApplySetting_restartsNothing()
    local Blizz, settings, calls, Stage = Load()
    Stage("PROXY_VIEW_DISTANCE", 7)
    Blizz:ApplyVariable("PROXY_VIEW_DISTANCE")
    H.assertEq(settings.PROXY_VIEW_DISTANCE.value, 7)
    H.assertEq(calls.gx + calls.window, 0)
end

-- Graphics Quality's row: Apply writes the quality settings its change
-- staged, not the slider alone (2026-12-05: "it just pretends like it is").
function tests.graphicsQuality_appliesTheQualitySettingsUnderIt()
    local Blizz, settings, _, Stage = Load()
    Stage("PROXY_GRAPHICS_QUALITY", 9)
    H.assertEq(settings.PROXY_SHADOW_QUALITY.pendingValue, 4, "the slider staged shadows at its level")
    Blizz:ApplyVariable("PROXY_GRAPHICS_QUALITY")
    H.assertEq(settings.PROXY_GRAPHICS_QUALITY.value, 9, "the level written")
    H.assertEq(settings.PROXY_SHADOW_QUALITY.value, 4, "shadows written at the level's value")
    H.assertEq(settings.PROXY_TEXTURE_RESOLUTION.value, 2, "textures too")
    H.assertNil(settings.PROXY_SHADOW_QUALITY.pendingValue, "nothing left waiting")
    H.assertNil(settings.PROXY_TEXTURE_RESOLUTION.pendingValue)
end

function tests.graphicsQuality_fromTheBottomBarsApplyToo()
    local Blizz, settings, _, Stage = Load()
    Stage("PROXY_GRAPHICS_QUALITY", 0)
    Blizz:ApplyPendingChanges()
    H.assertEq(settings.PROXY_SHADOW_QUALITY.value, 0)
    H.assertEq(settings.PROXY_TEXTURE_RESOLUTION.value, 0)
end

-- The strip follows the staged value, whatever wrote it (a slider's step
-- arrows redrew nothing).
function tests.stagingOrClearing_redrawsTheRowsOnce()
    local _, _, calls, Stage, NextFrame, env = Load()
    Stage("PROXY_VIEW_DISTANCE", 5)
    NextFrame()
    H.assertEq(calls.redraw, 1, "staged: the strip appears")
    Stage("PROXY_VIEW_DISTANCE", 6)
    NextFrame()
    H.assertEq(calls.redraw, 1, "still staged: nothing new to draw")
    env.mouseDown = true
    Stage("PROXY_VIEW_DISTANCE", 3)
    NextFrame()
    H.assertEq(calls.redraw, 1, "mid-drag: the release redraws")
    env.mouseDown = false
    Stage("PROXY_VIEW_DISTANCE", 4)
    Stage("PROXY_VIEW_DISTANCE", 3)
    NextFrame()
    H.assertEq(calls.redraw, 2, "staged and cleared again in one frame: one redraw")
end

function tests.aDropdownBesideACheckbox_showsAndAppliesItsOwnStrip()
    local Blizz, settings, calls, Stage, _, env, ns = Load()
    local layout = Read("Search/Results/Render/Layout.lua")
    local s = assert(layout:find("\nfunction Render.GetResultPendingApply(data)", 1, true))
    local _, e = layout:find("\nend\r?\n", s)
    local Render = {}
    assert(load("local Render, ns = ...\n" .. layout:sub(s, e), "=Layout.lua", "t", env))(Render, ns)
    local row = { settingVariable = "PROXY_VSYNC_ON", dropdownVariable = "PROXY_MSAA_MODE" }
    Stage("PROXY_MSAA_MODE", 4)
    H.assertTrue(Render.GetResultPendingApply(row), "the dropdown's staged value shows the strip")
    local widgets = Read("Search/Results/Rows/SettingWidgets.lua")
    H.assertTrue(widgets:find("local dropdown = d.dropdownVariable", 1, true) ~= nil, "Apply and Reset take the dropdown's variable")
    Blizz:ApplyVariable(row.settingVariable, row.dropdownVariable)
    H.assertEq(settings.PROXY_MSAA_MODE.value, 4, "applied")
    H.assertEq(calls.gx, 1)
end

function tests.displayMode_asksToKeepIt_inTheGamesWords_inEasyFindsOwnBox()
    local Blizz, _, calls, Stage, _, env = Load()
    Stage("PROXY_DISPLAY_MODE", true)
    Blizz:ApplyVariable("PROXY_DISPLAY_MODE")
    local asked = calls.popup.shown
    H.assertTrue(asked ~= nil, "asked")
    H.assertEq(asked.text, env.SETTINGS_TIMED_CONFIRMATION, "the game's question")
    H.assertEq(asked.countdown, 8, "for the game's 8 seconds")
    H.assertEq(asked.acceptText, env.SETTINGS_CONFIRM_TIMEOUT_BUTTON, "the game's Keep button")
    H.assertEq(asked.cancelText, env.SETTINGS_CANCEL_TIMEOUT_BUTTON, "and its Revert")
end

function tests.notKeptInTime_putsTheOldModeBack()
    local Blizz, settings, calls, Stage = Load()
    Stage("PROXY_DISPLAY_MODE", true)
    Blizz:ApplyVariable("PROXY_DISPLAY_MODE")
    calls.popup.shown.onTimeout()
    H.assertEq(settings.PROXY_DISPLAY_MODE.value, false, "reverted")
    H.assertEq(calls.window, 2, "and the window follows it back")
end

function tests.keepAndRevert_buttons()
    local Blizz, settings, calls, Stage = Load()
    Stage("PROXY_DISPLAY_MODE", true)
    Blizz:ApplyVariable("PROXY_DISPLAY_MODE")
    calls.popup.shown.onAccept()
    H.assertEq(settings.PROXY_DISPLAY_MODE.value, true, "kept")
    calls.popup.shown = nil
    Stage("PROXY_DISPLAY_MODE", false)
    Blizz:ApplyVariable("PROXY_DISPLAY_MODE")
    calls.popup.shown.onCancel()
    H.assertEq(settings.PROXY_DISPLAY_MODE.value, true, "Revert puts back what was kept")
end

function tests.aSettingTheGameDoesNotAskAbout_isNotAsked()
    local Blizz, _, calls, Stage = Load()
    Stage("PROXY_VSYNC", true)
    Blizz:ApplyVariable("PROXY_VSYNC")
    H.assertNil(calls.popup.shown)
end

local pass, fail, failures = H.runSuite("SettingsApply", tests)
return { pass = pass, fail = fail, failures = failures }
