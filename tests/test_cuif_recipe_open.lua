-- A recipe row's click under ClassicUI Forever's profession window
-- (Search/Results/Handlers/Selection.lua OpenProfessionTarget): its window
-- picks a recipe only while it shows, and Smelt Copper's click opened
-- nothing with Mining shut (Forever, 2026-12-07). The profession opens
-- inside the press first, then the recipe is picked as the window shows.
local H = require("Harness")

local function Load(opts)
    local f = assert(io.open(H.ADDON_ROOT .. "/Search/Results/Handlers/Selection.lua", "rb"))
    local src = f:read("*a"):gsub("\r\n", "\n")
    f:close()
    local s = assert(src:find("\nlocal function OpenProfessionTarget(data)", 1, true))
    local _, e = assert(src:find("\nend\n", s + 1, true))
    local w = { opened = {}, picked = {}, timers = {}, open = opts.open }
    local api = {
        Open = function(_, arg)
            if w.open ~= 186 or not w.shown then return false end
            w.picked[#w.picked + 1] = arg
            return true
        end,
    }
    local env = setmetatable({
        Replaced = function(name) return name == "tradeSkill" and api or nil end,
        C_TradeSkillUI = {
            OpenTradeSkill = function(id) w.opened[#w.opened + 1] = id w.open = id end,
            OpenRecipe = function() error("the game's window is not driven under CUIF's") end,
        },
        Handlers = { RecipeProfessionOpen = function() return w.open == 186 end },
        Utils = { SafeAfter = function(_, fn) w.timers[#w.timers + 1] = fn end },
    }, { __index = _G })
    local fn = assert(load(src:sub(s, e) .. "return OpenProfessionTarget\n", "=Selection.lua OpenProfessionTarget",
        "t", env))()
    w.run = function()
        local due = w.timers
        w.timers = {}
        for _, t in ipairs(due) do t() end
    end
    return fn, w
end

local SMELT_COPPER = { name = "Smelt Copper", professionRecipeID = 2657, professionSkillLine = 186,
                       professionOpenID = 2946 }

local tests = {}

function tests.miningShut_opensInThePress_thenPicksTheRecipe()
    local open, w = Load({})
    open(SMELT_COPPER)
    H.assertEq(table.concat(w.opened, ","), "186", "the profession opened in the press")
    H.assertEq(#w.picked, 0, "its window not up yet")
    w.shown = true
    w.run()
    H.assertEq(table.concat(w.picked, ","), "recipe:2657", "picked as the window shows")
    w.run()
    H.assertEq(#w.picked, 1, "once")
end

function tests.miningUp_picksAtOnce_noSecondOpen()
    local open, w = Load({ open = 186 })
    w.shown = true
    open(SMELT_COPPER)
    H.assertEq(#w.opened, 0)
    H.assertEq(table.concat(w.picked, ","), "recipe:2657")
end

function tests.aWindowThatNeverShows_givesUp()
    local open, w = Load({})
    open(SMELT_COPPER)
    for _ = 1, 20 do w.run() end
    H.assertEq(#w.timers, 0, "no endless retry")
    H.assertEq(#w.picked, 0)
end

local pass, fail, failures = H.runSuite("CuifRecipeOpen", tests)
return { pass = pass, fail = fail, failures = failures }
