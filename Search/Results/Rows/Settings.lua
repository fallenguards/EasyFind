local _, ns = ...

local Search = ns.Search
local Results = ns.Results
local Rows = ns.ResultRows

local sformat, unpack = ns.Utils.sformat, ns.Utils.unpack
local GetActionBarToggles, SetActionBarToggles = GetActionBarToggles, SetActionBarToggles
local GetActionBarPage = C_ActionBar and C_ActionBar.GetActionBarPage
local CreateFrame, UIParent, InCombatLockdown = CreateFrame, UIParent, InCombatLockdown

-- Bars 2 to 8 in GetActionBarToggles order. Never written through the
-- setter: it runs Edit Mode's bar layout in our name (Rows.FlipBarToggle).
local BAR_TOGGLE_INDEX = {
    PROXY_SHOW_ACTIONBAR_2 = 1, PROXY_SHOW_ACTIONBAR_3 = 2, PROXY_SHOW_ACTIONBAR_4 = 3,
    PROXY_SHOW_ACTIONBAR_5 = 4, PROXY_SHOW_ACTIONBAR_6 = 5, PROXY_SHOW_ACTIONBAR_7 = 6,
    PROXY_SHOW_ACTIONBAR_8 = 7,
}

-- Settings the game answers by redrawing unit frames: from our code that
-- redraw runs in our name and their secret health refuses it (Status Text,
-- 10 errors, 2026-11-17). Each value is a secure click's /console lines,
-- the CVars the game's own setter writes (Rows.ArmOptionPad).
local SECURE_OPTIONS = {
    PROXY_STATUS_TEXT = {
        ["1"] = "/console statusTextDisplay NUMERIC\n/console statusText 1",
        ["2"] = "/console statusTextDisplay PERCENT\n/console statusText 1",
        ["3"] = "/console statusTextDisplay BOTH\n/console statusText 1",
        ["4"] = "/console statusTextDisplay NONE\n/console statusText 0",
    },
}

function Rows.SecureOptionMacro(variable, value)
    local macros = SECURE_OPTIONS[variable]
    return macros and macros[tostring(value)] or nil
end

-- One secure button laid over the hovered option (a picker row or a row's
-- arrow), armed with that value's macro, so the player's click writes it in
-- the game's call. Out of combat only; never left anchored into a fight.
local optionPad
local hookedTargets = setmetatable({}, { __mode = "k" })

local function HideOptionPad()
    if not (optionPad and optionPad:IsShown()) or InCombatLockdown() then return end
    local target = optionPad.target
    if target and target.UnlockHighlight then target:UnlockHighlight() end
    optionPad:Hide()
    optionPad:ClearAllPoints()
    optionPad.target, optionPad.after = nil, nil
end
Rows.HideOptionPad = HideOptionPad

-- after: run on the click, the value already written.
function Rows.ArmOptionPad(target, variable, value, after)
    local macro = Rows.SecureOptionMacro(variable, value)
    if not macro or InCombatLockdown() then return false end
    if not optionPad then
        -- starts shown: hidden at the end of its setup
        optionPad = CreateFrame("Button", "EasyFindSettingOptionPad", UIParent, "SecureActionButtonTemplate")
        optionPad:RegisterForClicks("LeftButtonUp")
        optionPad:SetAttribute("useOnKeyDown", false)
        optionPad:SetAttribute("type", "macro")
        optionPad:SetScript("PostClick", function(self)
            if self.after then self.after() end
        end)
        optionPad:SetScript("OnLeave", HideOptionPad)
        ns.Utils.RegisterClickGuard(optionPad)
        local combat = CreateFrame("Frame")
        combat:RegisterEvent("PLAYER_REGEN_DISABLED")
        combat:SetScript("OnEvent", HideOptionPad)
        optionPad:Hide()
    end
    if not hookedTargets[target] then
        hookedTargets[target] = true
        target:HookScript("OnHide", function(self)
            if optionPad.target == self then HideOptionPad() end
        end)
    end
    if optionPad.target and optionPad.target ~= target and optionPad.target.UnlockHighlight then
        optionPad.target:UnlockHighlight()
    end
    optionPad:ClearAllPoints()
    optionPad:SetAllPoints(target)
    optionPad:SetFrameStrata(target:GetFrameStrata())
    optionPad:SetFrameLevel(target:GetFrameLevel() + 2)
    optionPad:SetAttribute("macrotext", macro)
    optionPad.target, optionPad.after = target, after
    if target.LockHighlight then target:LockHighlight() end
    optionPad:Show()
    return true
end

-- Settings of addon windows (API.RegisterSettingsIndex controls): read and
-- written through their own functions under a made-up variable name, so
-- every settings row widget serves them unchanged.
local customSettings = {}
function Rows:RegisterCustomSetting(variable, control) customSettings[variable] = control end
-- A control may stage like the game's Apply settings: pending(), apply(),
-- revert(), and the pair's labels (applyText, revertText).
function Rows:CustomSetting(variable) return variable and customSettings[variable] or nil end

local function ReadSettingVariable(variable)
    local custom = customSettings[variable]
    if custom then
        local ok, value = pcall(custom.get)
        if ok then return value end
        return nil
    end
    do
        local settObj = ns.Utils.FindSetting(variable)
        if settObj and settObj.GetValue then
            local vok, value = pcall(settObj.GetValue, settObj)
            if vok then return value end
        end
    end
    if GetCVar then
        local ok, value = pcall(GetCVar, variable)
        if ok then return value end
    end
end

local function WriteSettingVariable(variable, value)
    if BAR_TOGGLE_INDEX[variable] or SECURE_OPTIONS[variable] then return false end
    local custom = customSettings[variable]
    if custom then return (pcall(custom.set, value)) end
    -- Prefer the per-setting object: GetSetting returns nil for variables
    -- the Settings panel doesn't know about, so a successful SetValue here
    -- means the write actually went somewhere. Settings.SetValue (static)
    -- is a silent no-op for unregistered variables, so we skip it.
    do
        local settObj = ns.Utils.FindSetting(variable)
        if settObj and settObj.SetValue then
            -- Coerce to the setting's declared variable type before
            -- writing. Type mismatches (e.g. passing "1" to a number
            -- setting) make Setting:SetValue silently no-op, which
            -- looks like a flicker on our row: pcall succeeds but
            -- the underlying value never changes.
            local writeValue = value
            if settObj.GetVariableType then
                local tok, vtype = pcall(settObj.GetVariableType, settObj)
                if tok and type(vtype) == "string" then
                    if vtype == "number" then
                        writeValue = tonumber(value) or value
                    elseif vtype == "string" then
                        writeValue = tostring(value)
                    elseif vtype == "boolean" then
                        if type(value) == "boolean" then
                            writeValue = value
                        elseif value == "1" or value == 1 or value == "true" then
                            writeValue = true
                        elseif value == "0" or value == 0 or value == "false" then
                            writeValue = false
                        end
                    end
                end
            end
            if pcall(settObj.SetValue, settObj, writeValue) then
                -- Settings flagged with CommitFlag.Apply stage to
                -- pendingValue (graphics, resolution, etc.) and need
                -- the user to commit. Tell BlizzOptionsSearch so the
                -- floating Apply/Revert bar can surface the change.
                if ns.BlizzOptionsSearch and ns.BlizzOptionsSearch.NotePendingApply then
                    ns.BlizzOptionsSearch:NotePendingApply(variable)
                end
                -- Verify: SetValue can succeed on the call but reject
                -- the value internally. Read back to confirm it took.
                if settObj.GetValue then
                    local rok, raw = pcall(settObj.GetValue, settObj)
                    if rok and (raw == writeValue or tostring(raw) == tostring(writeValue)) then
                        return true
                    end
                else
                    return true
                end
            end
        end
    end
    -- CVar fallback for raw CVars not registered with the Settings panel.
    -- Booleans need explicit "1"/"0": tostring(true) gives "true", which
    -- a CVar slot would store literally and break the next read.
    if SetCVar then
        local cvarVal
        if type(value) == "boolean" then
            cvarVal = value and "1" or "0"
        else
            cvarVal = tostring(value)
        end
        if pcall(SetCVar, variable, cvarVal) then return true end
    end
    return false
end

function Rows:ReadSettingVariable(variable)
    return ReadSettingVariable(variable)
end

function Rows:WriteSettingVariable(variable, value)
    return WriteSettingVariable(variable, value)
end

-- Refresh rows in place (checkbox states re-read) and hand focus back
-- to the editbox, without closing the search panel.
local function RefreshResultsKeepFocus()
    Search:RefreshResults()
    if Search:GetSearchFrame() and Search:GetSearchFrame().editBox
       and not (Search:GetNavFrame() and Search:GetNavFrame():IsKeyboardEnabled()) then
        Search:GetSearchFrame().editBox.blockFocus = nil
        Search:GetSearchFrame().editBox:SetFocus()
    end
end

-- The value just set, shown at once (some GetValue lags a frame); expires
-- so an outside change still shows.
local function ShowSettingState(results, var, isOn)
    if isOn == nil then return end
    local token = { var = var, isOn = isOn }
    results._settingOptimistic = token
    ns.Utils.SafeAfter(0.6, function()
        if results._settingOptimistic == token then results._settingOptimistic = nil end
    end)
end

-- Toggle a boolean setting in place (clicked from a result row).
-- Tries the Settings API first (handles non-CVar settings like action
-- bar visibility), falls back to GetCVar/SetCVar.
function Results:ToggleSettingCheckbox(data)
    if not data or not data.settingVariable then return end
    local var = data.settingVariable
    local curVal = Rows:ReadSettingVariable(var)
    local newOn
    if type(curVal) == "boolean" then
        Rows:WriteSettingVariable(var, not curVal)
        newOn = not curVal
    elseif curVal == "1" or curVal == "0" then
        Rows:WriteSettingVariable(var, curVal == "1" and "0" or "1")
        newOn = curVal == "0"
    elseif curVal == "true" or curVal == "false" then
        Rows:WriteSettingVariable(var, curVal == "true" and "false" or "true")
        newOn = curVal == "false"
    elseif curVal == 1 or curVal == 0 then
        Rows:WriteSettingVariable(var, curVal == 1 and 0 or 1)
        newOn = curVal == 0
    end
    ShowSettingState(self, var, newOn)
    RefreshResultsKeepFocus()
end

function Rows.IsBarToggle(variable)
    return BAR_TOGGLE_INDEX[variable] ~= nil
end

-- The row's secure macro: a page change and back, so the game redraws the
-- bars in its own call; off in combat, where the press flips nothing.
function Rows.BarRedrawMacro()
    local page = GetActionBarPage()
    return sformat("/changeactionbar [nocombat] %d\n/changeactionbar [nocombat] %d", page == 1 and 2 or 1, page)
end

-- The press: the bar flipped in the game's mask; returns its new state.
function Rows.FlipBarToggle(variable)
    local index = BAR_TOGGLE_INDEX[variable]
    local toggles = { GetActionBarToggles() }
    if not index or index > #toggles then return nil end
    toggles[index] = not toggles[index]
    SetActionBarToggles(unpack(toggles))
    return toggles[index]
end

-- After the secure redraw: the row shows the state it just set.
function Results:ShowBarToggle(variable, isOn)
    ShowSettingState(self, variable, isOn)
    RefreshResultsKeepFocus()
end

local function ActivateSettingResult(data, openMenuHeld)
    if not data then return false end
    -- Merged keybind toggle: a plain click performs the action itself; Alt+click
    -- falls through to the Settings > Keybindings deep link. A customToggle has
    -- no Keybindings row behind it (EasyFind-owned action, e.g. hide chat), so
    -- left-click is its only action -- perform it on Alt too rather than
    -- deep-linking to a panel that can't show it.
    if data.settingType == "keybind" and data.bindingAction
       and (not openMenuHeld or data.customToggle)
       and ns.BlizzOptionsSearch
       and ns.BlizzOptionsSearch:PerformBinding(data.bindingAction) then
        RefreshResultsKeepFocus()
        return true
    end
    -- A button of an addon's window: pressed where it stands.
    if data.settingPress and not openMenuHeld then
        xpcall(data.settingPress, ns.Utils.ErrorHandler)
        RefreshResultsKeepFocus()
        return true
    end
    if not data.settingVariable then return false end
    local stype = data.settingType
    -- A value typed on the row: its box takes the typing.
    if stype == "input" and not openMenuHeld then
        return ns.ResultRender.FocusValueBox(data)
    end
    if (stype == "checkbox" or stype == "checkboxSlider" or stype == "checkboxDropdown")
       and not openMenuHeld and not BAR_TOGGLE_INDEX[data.settingVariable] then
        -- Plain click toggles inline. Alt+click falls through to open
        -- the in-game Settings panel for the same variable. For the
        -- composite types, the cb variable lives at data.settingVariable
        -- so the existing toggle path Just Works.
        Results:ToggleSettingCheckbox(data)
        return true
    end
    -- Sliders, keybinds, dropdowns and bar rows with no secure click (a
    -- code-driven Enter) open Settings there through SelectResult.
    return false
end

function Rows:ActivateSettingResult(data, openMenuHeld)
    return ActivateSettingResult(data, openMenuHeld)
end
