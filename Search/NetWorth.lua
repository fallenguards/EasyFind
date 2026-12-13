local _, ns = ...

-- What each character owns, estimated: gold plus each item at the most it
-- fetches. At the auction house that is its market value less the house's
-- 5% cut; a bound item (soulbound, warbound, worn) brings only its vendor
-- price, or its disenchant value to a character who knows Enchanting.
-- Prices come from the auction addons' extensions (RegisterPriceSource);
-- with none, gold and vendor prices alone.
local NetWorth = {}
ns.NetWorth = NetWorth

local Data = ns.CharacterData
local Utils = ns.Utils
local L = ns.L
local sformat = Utils.sformat
local ipairs = Utils.ipairs
local mfloor = Utils.mfloor
local tinsert, tremove = table.insert, table.remove
local GetItemInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
local RequestLoad = C_Item and C_Item.RequestLoadItemDataByID
local GetSpellName = (C_Spell and C_Spell.GetSpellName) or GetSpellInfo

local AUCTION_SHARE = 0.95       -- what a sale brings after the house's cut
NetWorth.CUT_PERCENT = 5
-- Bind kinds never sold once owned: on pickup, quest, warbound (Enum.ItemBind).
local BOUND_KINDS = { [1] = true, [4] = true, [7] = true, [8] = true }
local DISENCHANT_KINDS = { disenchant = true, destroy = true }
local ENCHANTING_SPELL, ENCHANTING_ICON = 7411, 136244
-- The tooltip's lines, in order: { field, label }.
local PARTS = {
    { "gold", function() return _G["MONEY"] or "Money" end },
    { "bags", function() return _G["BAGSLOT"] or "Bags" end },
    { "bank", function() return _G["BANK"] or "Bank" end },
    { "warband", function() return ns.WarbandBankLabel and ns.WarbandBankLabel() or "Warband Bank" end },
    { "mail", function() return _G["MAIL_LABEL"] or "Mail" end },
    { "gear", function() return _G["CURRENTLY_EQUIPPED"] or "Equipped" end },
}

-- Each auction addon's way to price: its main kind (its first) for the
-- auction side, its disenchant kind when it has one. The addon pricing
-- the item rows leads, so the net worth matches the prices shown there.
local function Estimators()
    local byID, out = {}, {}
    for _, choice in ipairs(ns.PriceChoices and ns.PriceChoices() or {}) do
        local est = byID[choice.id]
        if not est then
            est = { id = choice.id, name = choice.name, auction = choice.key }
            byID[choice.id] = est
            out[#out + 1] = est
        end
        if DISENCHANT_KINDS[choice.key] then est.disenchant = choice.key end
    end
    local Ext = ns.Extensions
    local lead = Ext and Ext.Decorators and Ext.Decorators.bySlot.price
    lead = lead and lead.extension
    for i = 2, #out do
        if out[i].id == lead then
            tinsert(out, 1, tremove(out, i))
            break
        end
    end
    return out
end

local function Price(id, key, itemID, link)
    local def = ns.PriceSources and ns.PriceSources[id]
    if not (def and key) then return nil end
    local ok, value = ns.Extensions.Run(def.price, key, itemID, link)
    if ok and type(value) == "number" and value > 0 then return value end
    return nil
end

local enchantingName
local function KnowsEnchanting(entry)
    if enchantingName == nil then enchantingName = GetSpellName and GetSpellName(ENCHANTING_SPELL) or false end
    for _, prof in ipairs(entry and entry.profs or {}) do
        if prof.icon == ENCHANTING_ICON or (enchantingName and prof.name == enchantingName) then return true end
    end
    return false
end

-- One stack's worth to the character holding it: est prices the auction
-- side, de (any addon's) the disenchant side. nil while the client has
-- not loaded the item; it is asked for, to count next time.
local function StackValue(cell, est, de, enchanter, count)
    local name, _, _, _, _, _, _, _, _, _, sell, _, _, bindType = GetItemInfo(cell.itemID)
    if not name then
        if RequestLoad then RequestLoad(cell.itemID) end
        return nil
    end
    local bound = cell.bound or cell.place == "gear" or BOUND_KINDS[bindType]
    local value = sell or 0
    if de and (enchanter or not bound) then
        local disenchant = Price(de.id, de.disenchant, cell.itemID, cell.link)
        if disenchant and disenchant > value then value = disenchant end
    end
    if est and not bound then
        local auction = Price(est.id, est.auction, cell.itemID, cell.link)
        auction = auction and mfloor(auction * AUCTION_SHARE)
        if auction and auction > value then value = auction end
    end
    return value * (count or cell.count or 1)
end

local function NewTally(gold)
    return { gold = gold or 0, bags = 0, bank = 0, warband = 0, mail = 0, gear = 0, unknown = 0, total = 0 }
end

-- Every character's every item priced once per estimator: a sliced run
-- (the net worth rows' populate, a page drawn in the bar's search) pauses
-- in it; at once it held a retail frame 16 ms (2026-12-13).
local function AddCells(t, field, cells, est, de, enchanter)
    for i, cell in ipairs(cells) do
        if i % 64 == 0 then Utils.SliceCheckpoint() end
        local value = StackValue(cell, est, de, enchanter)
        if value then t[field] = t[field] + value else t.unknown = t.unknown + 1 end
    end
end

local function Sum(t)
    t.total = t.gold + t.bags + t.bank + t.warband + t.mail + t.gear
    return t
end

-- A character's estimate by est: its gold, mail's gold, and every item.
local function CharacterTally(entry, est, de)
    local enchanter = KnowsEnchanting(entry)
    local t = NewTally(entry.money)
    for _, section in ipairs(Data.Sections(entry.key, "items")) do
        AddCells(t, section.place == "bank" and "bank" or "bags", section.cells, est, de, enchanter)
    end
    for _, section in ipairs(Data.Sections(entry.key, "gear")) do
        AddCells(t, "gear", section.cells, est, de, enchanter)
    end
    local mail = ns.Stores and ns.Stores.Mail and ns.Stores.Mail(entry.key)
    if mail then
        t.gold = t.gold + (mail.money or 0)
        local cells = {}
        for i, item in ipairs(mail.items) do cells[i] = { itemID = item.itemID, count = item.count, place = "mail" } end
        AddCells(t, "mail", cells, est, de, enchanter)
    end
    return Sum(t)
end

-- The warband bank, counted once for the account.
local function WarbandTally(est, de, enchanter)
    local t = NewTally(0)
    for _, section in ipairs(Data.Sections(nil, "items")) do
        if section.place == "warband" then AddCells(t, "warband", section.cells, est, de, enchanter) end
    end
    return Sum(t)
end

local function AddInto(sum, t)
    for _, part in ipairs(PARTS) do sum[part[1]] = sum[part[1]] + t[part[1]] end
    sum.unknown = sum.unknown + t.unknown
end

-- Every character's estimate and the account's, or one character's (only):
-- { ests, chars = { { entry, tally, byEst } }, byKey, all = tally, allByEst }.
-- tally is by the leading estimator (vendor prices alone without one);
-- byEst one total per estimator, for the tooltip when several addons price.
-- The estimators in order, the leading one, and the first with disenchant values.
function NetWorth.Context()
    local ests = Estimators()
    local ctx = { ests = ests, est = ests[1] }
    for _, est in ipairs(ests) do
        if est.disenchant then
            ctx.de = est
            break
        end
    end
    return ctx
end

NetWorth.KnowsEnchanting = KnowsEnchanting

-- One of the item's worth by the leading estimator, as net worth counts it
-- (the item grid's cells); nil while the item is not loaded.
function NetWorth.UnitValue(cell, ctx, enchanter)
    return StackValue(cell, ctx.est, ctx.de, enchanter, 1)
end

function NetWorth.Build(only)
    local ctx = NetWorth.Context()
    local ests, de = ctx.ests, ctx.de
    local list = only and { only } or Data.List()
    local anyEnchanter = false
    for _, entry in ipairs(list) do
        if KnowsEnchanting(entry) then anyEnchanter = true end
    end
    local out = { ests = ests, chars = {}, byKey = {}, all = NewTally(0), allByEst = {} }
    local runs = #ests > 0 and #ests or 1
    for r = 1, runs do
        local est = ests[r]
        local all = NewTally(0)
        for i, entry in ipairs(list) do
            local t = CharacterTally(entry, est, de)
            AddInto(all, t)
            local row = out.chars[i] or { entry = entry, byEst = {} }
            out.chars[i] = row
            out.byKey[entry.key] = row
            if r == 1 then row.tally = t end
            row.byEst[r] = t.total
        end
        if not only then AddInto(all, WarbandTally(est, de, anyEnchanter)) end
        Sum(all)
        if r == 1 then out.all = all end
        out.allByEst[r] = all.total
    end
    return out
end

-- The row's subtext: "About 1,234g, by TSM" or "..., at vendor prices".
function NetWorth.Line(built, total, coins)
    local lead = built.ests[1]
    if lead then return sformat(L["NET_WORTH_BY_FMT"], coins(total), lead.name) end
    return sformat(L["NET_WORTH_VENDOR_FMT"], coins(total))
end

-- The estimate split by place, how fresh it is, each addon's own total.
function NetWorth.FillTooltip(tooltip, built, tally, byEst, seenLine, coins)
    tooltip:SetText(L["NET_WORTH_TITLE"], 1, 1, 1)
    for _, part in ipairs(PARTS) do
        local value = tally[part[1]]
        if value > 0 then tooltip:AddDoubleLine(part[2](), coins(value), 1, 0.82, 0, 1, 1, 1) end
    end
    if seenLine then tooltip:AddLine(seenLine, 0.6, 0.6, 0.6) end
    if tally.unknown > 0 then tooltip:AddLine(sformat(L["NET_WORTH_UNLOADED_FMT"], tally.unknown), 0.6, 0.6, 0.6) end
    if #built.ests > 1 then
        tooltip:AddLine(" ")
        for i, est in ipairs(built.ests) do
            tooltip:AddDoubleLine(sformat(L["NET_WORTH_BY_ADDON_FMT"], est.name), coins(byEst[i] or 0), 1, 0.82, 0, 1, 1, 1)
        end
    end
    tooltip:AddLine(" ")
    local rule = #built.ests > 0 and sformat(L["NET_WORTH_RULE"], NetWorth.CUT_PERCENT) or L["NET_WORTH_RULE_VENDOR"]
    tooltip:AddLine(rule, 0.6, 0.6, 0.6, true)
end
