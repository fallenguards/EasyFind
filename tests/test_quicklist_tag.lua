-- Apps/Quicklists/Quicklists.lua: a quicklist in the bar's tag list as its
-- name is typed, spaces and all; Tab or Enter opens it (2026-12-09).
local H = require("Harness")

local function Load()
    local env = H.newEnv()
    local ns = H.newNs(env)
    local noop = function() end
    env.EasyFind = { _ns = ns, db = {}, API = setmetatable({}, { __index = function() return noop end }) }
    env.CreateFrame = function()
        local f = H.newFrame()
        f.SetSize, f.RegisterForClicks = noop, noop
        return f
    end
    env.SetOverrideBindingClick, env.ClearOverrideBindings = noop, noop
    local lists = { { id = 1, name = "Mounts", items = {} }, { id = 2, name = "My Farm Route", items = {} } }
    ns.QuicklistStore = { All = function() return lists end, Get = function(id) return lists[id] end }
    ns.Search = { Show = noop, Hide = noop, GetSearchFrame = function() return nil end }
    ns.Filters = { GetQuickFilter = function() return nil end }
    ns.Utils.SwallowNextCharInsert = noop
    H.loadModule("Apps/Quicklists/Quicklists.lua", env, ns)
    return ns.Quicklists
end

local tests = {}

function tests.aListIsListedAsItsNameIsTyped_spacesAndAll()
    local Q = Load()
    local function Listed(token)
        local out = {}
        for i, c in ipairs(Q:Candidates(token, {})) do out[i] = c.def.label .. " " .. c.rank end
        return table.concat(out, ", ")
    end
    H.assertEq(Listed("my f"), "My Farm Route 25", "spaces and all")
    H.assertEq(Listed("mounts"), "Mounts 3", "its whole name ranks first")
    H.assertEq(Listed("zz"), "")
    H.assertEq(Listed(""), "", "nothing typed: none")
    H.assertEq(Q:Candidates("my", {})[1].def.displayToken, "My Farm Route", "the row names the list")
end

local pass, fail, failures = H.runSuite("QuicklistTag", tests)
return { pass = pass, fail = fail, failures = failures }
