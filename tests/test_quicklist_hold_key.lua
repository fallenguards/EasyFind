-- A Quicklist key with Hold on (Apps/Quicklists/Quicklists.lua): a press
-- opens the list and runs nothing, even with the cursor already over a row
-- where the list opens; only a key held past a press runs the row it is
-- released over (2026-12-06: a press ran the row under the cursor).
local H = require("Harness")

local function Load(rowData)
    local env = H.newEnv()
    local ns = H.newNs(env)
    local noop = function() end
    env.EasyFind = { _ns = ns, db = {}, API = setmetatable({}, { __index = function() return noop end }) }
    local frames = {}
    env.CreateFrame = function(_, name)
        local f = H.newFrame()
        f.GetName = function() return name end
        f.SetSize, f.RegisterForClicks = noop, noop
        if name then frames[name] = f end
        return f
    end
    env.SetOverrideBindingClick, env.ClearOverrideBindings = noop, noop
    local list = { id = 1, name = "Mounts", key = "CTRL-Q", hold = true, items = {} }
    ns.QuicklistStore = { All = function() return { list } end, Get = function(id) return id == 1 and list or nil end }
    local state = { hovering = true }
    local row = { data = rowData, IsShown = function() return true end,
                  IsMouseOver = function() return state.hovering end }
    local qf
    local sf = { IsShown = function() return true end, GetAlpha = function() return 1 end, editBox = {} }
    ns.Search = { Show = noop, Hide = noop, GetSearchFrame = function() return sf end,
                  GetResultButtons = function() return { row } end,
                  GetResultsFrame = function() return { IsShown = function() return qf ~= nil end } end }
    ns.Filters = { GetQuickFilter = function() return qf end, ApplyQuickFilter = function(_, def) qf = def end,
                   ClearQuickFilter = function() qf = nil end }
    ns.Results = { HideResults = noop }
    ns.Utils.SwallowNextCharInsert = noop
    ns.ResultSecureAttributes = { Clear = function(b) b:SetAttribute("type", nil) end,
                                  ApplyAtClick = function(b) b:SetAttribute("type", "spell") end }
    ns.ResultIcons = { IsSecureActionResult = function(_, data) return data.secure == true end }
    ns.ResultRows = { IsBarToggle = function() return false end, ActivateSettingResult = function() return false end }
    ns.ResultHandlers = { SelectResult = function(_, data) state.ran = data end,
                          FinishResultSelection = function() state.finished = true end }
    H.loadModule("Apps/Quicklists/Quicklists.lua", env, ns)
    ns.Quicklists:ApplyBindings()
    local key, owner = frames.EasyFindQuicklistButton1, frames.EasyFindQuicklistOwner
    -- The key held for so many seconds, the owner's OnUpdate run each frame.
    function state.Hold(seconds)
        key._handlers.PreClick(key, "LeftButton", true)
        local t = 0
        while t < seconds do
            env._clock:advance(1 / 60)
            t = t + 1 / 60
            local tick = owner._handlers.OnUpdate
            if tick then tick(owner, 1 / 60) end
        end
        state.armedAtRelease = key:GetAttribute("typerelease")
        key._handlers.PostClick(key, "LeftButton", false)
    end
    return state, ns
end

local tests = {}

function tests.aPress_withTheCursorOverARow_runsNothing()
    local state, ns = Load({ name = "Swift Gray Wolf", category = "Mount" })
    state.Hold(0.08)
    H.assertNil(state.ran, "a press runs no row")
    H.assertTrue(ns.Quicklists:IsOpen(1), "the press leaves the list open")
end

function tests.aPress_onACastableRow_armsNoRelease()
    local state = Load({ name = "Swift Gray Wolf", category = "Mount", secure = true })
    state.Hold(0.08)
    H.assertNil(state.armedAtRelease, "no secure action on the press's key up")
    H.assertNil(state.finished)
end

function tests.aHold_runsTheRowItIsReleasedOver()
    local data = { name = "Swift Gray Wolf", category = "Mount" }
    local state = Load(data)
    state.Hold(0.4)
    H.assertEq(state.ran, data, "the held key runs the hovered row on release")
end

function tests.aHold_onACastableRow_armsItsRelease()
    local state = Load({ name = "Swift Gray Wolf", category = "Mount", secure = true })
    state.Hold(0.4)
    H.assertEq(state.armedAtRelease, "spell", "the row's action fires on the key up")
    H.assertTrue(state.finished, "and the selection finishes")
end

local pass, fail, failures = H.runSuite("QuicklistHoldKey", tests)
return { pass = pass, fail = fail, failures = failures }
