-- Net worth (Search/NetWorth.lua): gold plus each item at the most it
-- fetches, the auction side less the house's 5% cut; bound and worn items
-- at vendor or disenchant value, disenchant only for an enchanter when
-- bound; the warband bank once; each auction addon's own total.
local H = require("Harness")

-- id -> { sell, bindType }; 99 is not loaded yet.
local ITEMS = { [1] = { 10, 2 }, [2] = { 200, 2 }, [3] = { 500, 1 }, [4] = { 700, 2 } }
local MARKET = { [1] = 1000, [2] = 50000, [4] = 99999 }
local TSM = { dbmarket = { [1] = 2000 }, destroy = { [2] = 3000, [4] = 2000 } }

local function Cell(id, count, place, bound)
    return { itemID = id, count = count, place = place, bound = bound }
end

local function World(opts)
    opts = opts or {}
    local env = H.newEnv()
    local ns = H.newNs(env)
    local requested = {}
    env.C_Item = {
        GetItemInfo = function(id)
            local it = ITEMS[id]
            if not it then return nil end
            return "Item " .. id, "link", 1, 1, 1, "t", "s", 1, "", 1, it[1], 1, 1, it[2]
        end,
        RequestLoadItemDataByID = function(id) requested[#requested + 1] = id end,
    }
    env.C_Spell = { GetSpellName = function() return "Enchanting" end }
    local thrall = { key = "Thrall-Realm", name = "Thrall", money = 10000, isCurrent = true,
                     profs = { { name = "Enchanting", icon = 136244 } } }
    local jaina = { key = "Jaina-Realm", name = "Jaina", money = 5000, seenAt = 0 }
    local items = {
        ["Thrall-Realm"] = { { place = "bags", cells = { Cell(1, 2, "bags"), Cell(2, 1, "bags", true) } },
                             { place = "bank", cells = { Cell(3, 1, "bank") } } },
        ["Jaina-Realm"] = { { place = "bags", cells = { Cell(2, 1, "bags", true), Cell(1, 1, "bags") } } },
        ["*"] = { { place = "warband", cells = { Cell(1, 10, "warband") } } },
    }
    if opts.unloaded then items["Jaina-Realm"][1].cells[3] = Cell(99, 1, "bags") end
    local gear = { ["Thrall-Realm"] = { { place = "gear", cells = { Cell(4, 1, "gear") } } }, ["Jaina-Realm"] = {} }
    ns.CharacterData = {
        List = function() return { thrall, jaina } end,
        Sections = function(key, kind)
            if kind == "gear" then return gear[key] end
            return items[key or "*"]
        end,
    }
    ns.Stores = { Mail = function(key)
        if key == "Jaina-Realm" then return { money = 100, items = { { itemID = 1, count = 1 } } } end
    end }
    ns.PriceSources, ns.Extensions = {}, { Run = function(fn, ...) return true, fn(...) end,
                                           Decorators = { bySlot = { price = { extension = "auctionmaster" } } } }
    local choices = {}
    if not opts.noAddons then
        ns.PriceSources.auctionmaster = { price = function(_, id) return MARKET[id] end }
        ns.PriceSources.tsm = { price = function(key, id) return TSM[key] and TSM[key][id] end }
        choices = { { id = "auctionmaster", key = "market", name = "AuctionMaster" },
                    { id = "tsm", key = "dbmarket", name = "TSM" }, { id = "tsm", key = "destroy", name = "TSM" } }
    end
    ns.PriceChoices = function() return choices end
    H.loadModule("Search/NetWorth.lua", env, ns)
    return ns, requested
end

local tests = {}

function tests.eachItem_atTheMostItFetches_boundAtVendorOrDisenchant()
    local ns = World()
    local built = ns.NetWorth.Build()
    local thrall = built.byKey["Thrall-Realm"].tally
    H.assertEq(thrall.gold, 10000)
    H.assertEq(thrall.bags, 1900 + 3000, "2 at 1000 less 5%; the bound one disenchanted (an enchanter)")
    H.assertEq(thrall.bank, 500, "binds on pickup: its vendor price")
    H.assertEq(thrall.gear, 2000, "worn: never its auction value, its disenchant value")
    H.assertEq(thrall.total, 17400)
end

function tests.noEnchanting_aBoundItem_atItsVendorPrice_mailCounted()
    local ns = World()
    local jaina = ns.NetWorth.Build().byKey["Jaina-Realm"].tally
    H.assertEq(jaina.bags, 200 + 950)
    H.assertEq(jaina.gold, 5100, "mail's gold too")
    H.assertEq(jaina.mail, 950)
    H.assertEq(jaina.total, 7200)
end

function tests.allCharacters_theWarbandBankOnce()
    local built = World().NetWorth.Build()
    H.assertEq(built.all.warband, 9500)
    H.assertEq(built.all.total, 17400 + 7200 + 9500)
end

-- The addon pricing the item rows leads; each addon's own total for the
-- tooltip; disenchant values from whichever addon has them.
function tests.severalAddons_theRowPricesAddonLeads_eachItsTotal()
    local built = World().NetWorth.Build()
    H.assertEq(built.ests[1].id, "auctionmaster")
    H.assertEq(built.allByEst[1], 34100)
    H.assertEq(built.allByEst[2], 47400, "TSM's market values, the same disenchant values")
end

function tests.noAuctionAddon_goldAndVendorPrices()
    local ns = World({ noAddons = true })
    local built = ns.NetWorth.Build()
    H.assertEq(built.byKey["Thrall-Realm"].tally.total, 10000 + 20 + 200 + 500 + 700)
    H.assertEq(#built.ests, 0)
end

function tests.anUnloadedItem_askedFor_countedAsUnknown()
    local ns, requested = World({ unloaded = true })
    local jaina = ns.NetWorth.Build().byKey["Jaina-Realm"].tally
    H.assertEq(jaina.unknown, 1)
    H.assertEq(requested[1], 99, "the client asked to load it")
end

function tests.oneCharacter_noWarband()
    local ns = World()
    local built = ns.NetWorth.Build(ns.CharacterData.List()[2])
    H.assertEq(#built.chars, 1)
    H.assertEq(built.all.warband, 0)
    H.assertEq(built.all.total, 7200)
end

function tests.tooltip_byPlace_thenEachAddon()
    local ns = World()
    local built = ns.NetWorth.Build()
    local lines = {}
    local tt = { SetText = function(_, t) lines[#lines + 1] = t end,
                 AddLine = function(_, t) lines[#lines + 1] = t end,
                 AddDoubleLine = function(_, a, b) lines[#lines + 1] = a .. "=" .. b end }
    ns.NetWorth.FillTooltip(tt, built, built.all, built.allByEst, nil, tostring)
    local text = table.concat(lines, "|")
    H.assertTrue(text:find("Bags=", 1, true) ~= nil, "split by place")
    H.assertTrue(text:find("=34100", 1, true) ~= nil and text:find("=47400", 1, true) ~= nil, "a line per addon")
end

-- Pricing every item pauses in a sliced run (16 ms at once on retail,
-- 2026-12-13); a character page stopped mid-build is not kept as built.
function tests.pricing_pausesInASlicedRun_aPageKeptOnlyWhole()
    local function Read(path)
        local f = assert(io.open(H.ADDON_ROOT .. "/" .. path, "rb"))
        local src = f:read("*a"):gsub("\r\n", "\n")
        f:close()
        return src
    end
    local src = Read("Search/NetWorth.lua")
    local at = assert(src:find("local function AddCells(", 1, true))
    local body = src:sub(at, assert(src:find("\nend\n", at, true)))
    H.assertTrue(body:find("Utils.SliceCheckpoint()", 1, true) ~= nil, "a pause in the pricing loop")
    src = Read("Search/Characters.lua")
    at = assert(src:find("local function PageRows(def)", 1, true))
    body = src:sub(at, assert(src:find("\nend\n", at, true)))
    local keyAt = assert(body:find("page.def, page.list, page.rows = def, list, rows", 1, true))
    H.assertTrue(keyAt > assert(body:find("rows = WorthPage()", 1, true)), "the page kept after it is built")
end

local pass, fail, failures = H.runSuite("NetWorth", tests)
return { pass = pass, fail = fail, failures = failures }
