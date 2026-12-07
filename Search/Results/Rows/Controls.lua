local _, ns = ...

local Rows = ns.ResultRows

-- Another addon's control on a row (RegisterSettingsIndex rows, a
-- provider's rows): drawn by its kind, read and written through its get
-- and set under variable. True when the row took it.
local CONTROL_TYPES = { check = "checkbox", radio = "checkbox", slider = "slider", choice = "dropdown",
                        button = "button", keybind = "keybind", input = "input" }
function Rows.ApplyControl(e, control, variable)
    if type(control) ~= "table" or not CONTROL_TYPES[control.kind] then return false end
    if type(control.tooltip) == "string" and control.tooltip ~= "" then e.settingTooltip = control.tooltip end
    local kind = control.kind
    if kind == "button" then
        if type(control.press) ~= "function" then return false end
        e.settingPress = control.press
        return true
    end
    -- EasyFind's own binds (account-wide, kept by EasyFind): the row's key
    -- button reads and sets them through EasyFind.
    if kind == "keybind" then
        if type(control.action) ~= "string" then return false end
        e.settingType, e.bindingAction, e.accountKeybind = "keybind", control.action, true
        return true
    end
    if type(control.get) ~= "function" or type(control.set) ~= "function" then return false end
    local set = control.set
    if kind == "radio" then
        set = function(on) if on then control.set(true) end end
    elseif kind == "slider" then
        if type(control.min) ~= "number" or type(control.max) ~= "number" then return false end
        e.settingMin, e.settingMax, e.settingStep = control.min, control.max, control.step or 1
        if type(control.format) == "function" then e.settingFormatter = control.format end
    elseif kind == "input" then
        -- Whole numbers step by its arrows; nil: a box alone.
        e.settingStep = type(control.step) == "number" and control.step or nil
    elseif kind == "choice" then
        local choices = control.choices
        if type(choices) == "function" then
            local ok, list = pcall(choices)
            choices = ok and list or nil
        end
        local opts = {}
        for _, c in ipairs(type(choices) == "table" and choices or {}) do
            if type(c) == "table" and c.value ~= nil then
                opts[#opts + 1] = { value = c.value, label = tostring(c.label or c.value) }
            end
        end
        if #opts == 0 then return false end
        e.settingOptions = opts
    end
    Rows:RegisterCustomSetting(variable, { get = control.get, set = set })
    e.settingVariable, e.settingType = variable, CONTROL_TYPES[kind]
    return true
end
