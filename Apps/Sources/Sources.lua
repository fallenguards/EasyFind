-- Part of the EasyFind_Sources LoadOnDemand companion: loaded on demand
-- via ns.RequestSourceData(), never at login.
local EasyFind = EasyFind
local ns = EasyFind and EasyFind._ns
if not ns then return end
-- This companion's release: read in after an update made while the game
-- ran, it meets another release's core and stops (the funnel says so).
if ns.BUILD ~= "5.19.1" then select(2, ...).stale = true return end

-- Where an item comes from and what it is for, as sections of the item
-- sources page (Search/ItemSources.lua): crafted, gathered, skinned, fished,
-- dropped, pickpocketed, found, contained, quest rewards, and the recipes
-- and quests that need it. The rows are this client's data file
-- (Data_<Client>.lua, read after this file); no client has any at login.
local SourceData = {}

local Utils = ns.Utils
local L = ns.L
local ipairs, pairs, type, tonumber = Utils.ipairs, Utils.pairs, Utils.type, Utils.tonumber
local sformat, tsort, mfloor = Utils.sformat, Utils.tsort, Utils.mfloor
local C_Map = C_Map
local GetItemInfoInstant = C_Item and C_Item.GetItemInfoInstant
local QUEST_ITEM = Enum and Enum.ItemClass and Enum.ItemClass.Questitem or 12

local NONE = {}
-- The spell of each profession: its name in the client's language.
local PROFESSION_SPELLS = {
    [164] = 2018, [165] = 2108, [171] = 2259, [182] = 2366, [186] = 2575, [197] = 3908, [202] = 4036,
    [333] = 7411, [393] = 8613, [755] = 25229, [129] = 3273, [185] = 2550, [356] = 7620, [773] = 45357,
}
local KIND_ICONS = {
    herb = "Interface\\Icons\\Trade_Herbalism", ore = "Interface\\Icons\\Trade_Mining",
    fish = "Interface\\Icons\\Trade_Fishing", chest = "Interface\\Icons\\INV_Box_01",
}
local KIND_SKILL = { herb = 182, ore = 186, fish = 356 }
local QUEST_ICON = "Interface\\GossipFrame\\AvailableQuestIcon"
local WORLD_DROP_ICON = "Interface\\Icons\\INV_Misc_Bag_08"

local D                          -- ns.SOURCE_DATA, taken on the first ask

local function SpellName(id)
    if C_Spell and C_Spell.GetSpellName then return C_Spell.GetSpellName(id) end
    return GetSpellInfo and (GetSpellInfo(id)) or nil
end

local function SpellIcon(id)
    return C_Spell and C_Spell.GetSpellTexture and C_Spell.GetSpellTexture(id) or nil
end

-- ==== the data ================================================================

-- "589:12,590:8+3": { { 589, "12" }, { 590, "8" }, more = 3 }
local function List(s)
    local out = {}
    local body, more = s:match("^(.-)%+(%d+)$")
    if body then
        s = body
        out.more = tonumber(more)
    end
    for id, p in s:gmatch("(%d+):?([%d%.]*)") do out[#out + 1] = { tonumber(id), p ~= "" and p or nil } end
    return out
end

local records = setmetatable({}, { __mode = "v" })

local function Record(itemID)
    local rec = records[itemID]
    if rec then return rec end
    local s = D.items[itemID]
    if not s then return nil end
    rec = {}
    for part in s:gmatch("[^;]+") do
        local code, body = part:sub(1, 1), part:sub(2)
        if code == "w" then
            local lo, hi = body:match("(%d+)%-(%d+)")
            rec.w = { tonumber(lo), tonumber(hi) }
        elseif code == "n" then
            rec.n = body
        elseif code == "x" or code == "t" then
            rec[code] = tonumber(body)
        else
            rec[code] = List(body)
        end
    end
    records[itemID] = rec
    return rec
end

local recipes = setmetatable({}, { __mode = "v" })

local function Recipe(spell)
    local r = recipes[spell]
    if r then return r end
    local s = D.recipes[spell]
    if not s then return nil end
    local head, reag, trainers, books = s:match("^([^|]*)|([^|]*)|([^|]*)|([^|]*)$")
    local skill, rank, out, count, auto = head:match("(%d+),(%d+),(%d+),(%d+),(%d)")
    r = { spell = spell, skill = tonumber(skill), rank = tonumber(rank), out = tonumber(out), count = tonumber(count),
          auto = auto == "1", reagents = {}, trainers = {}, books = {} }
    for id, n in reag:gmatch("(%d+):(%d+)") do r.reagents[#r.reagents + 1] = { tonumber(id), tonumber(n) } end
    for id in trainers:gmatch("%d+") do r.trainers[#r.trainers + 1] = tonumber(id) end
    for id in books:gmatch("%d+") do r.books[#r.books + 1] = tonumber(id) end
    recipes[spell] = r
    return r
end

-- The recipes each item is a reagent of, read once on the first ask.
local usedIn
local function UsedIn(itemID)
    if not usedIn then
        usedIn = {}
        for spell, s in pairs(D.recipes) do
            local reag = s:match("^[^|]*|([^|]*)")
            for id in reag:gmatch("(%d+):%d+") do
                id = tonumber(id)
                local list = usedIn[id]
                if not list then
                    list = {}
                    usedIn[id] = list
                end
                list[#list + 1] = spell
            end
        end
    end
    return usedIn[itemID]
end

local function Object(k)
    local s = D.objects[k]
    if not s then return nil end
    local name, kind, spots = s:match("^(.-)|(%a+)|(.*)$")
    local list = {}
    for m, x, y in spots:gmatch("(%d+):(%d+):(%d+)") do
        list[#list + 1] = tonumber(m)
        list[#list + 1] = tonumber(x) / 1000
        list[#list + 1] = tonumber(y) / 1000
    end
    return { key = k, name = name, kind = kind, spots = list }
end

local function Side()
    local faction = UnitFactionGroup("player")
    return faction == "Horde" and "H" or faction == "Alliance" and "A" or nil
end

-- A quest the player's faction can take, its title the client's own when
-- it has one.
local function Quest(q)
    local s = D.quests[q]
    if not s then return nil end
    local title, level, side, giver, least = s:match("^(.-)|(%-?%d*)|(%a?)|(%a?%d*)|?(%d*)$")
    if not title or (side ~= "" and side ~= Side()) then return nil end
    local live = C_QuestLog and C_QuestLog.GetTitleForQuestID and C_QuestLog.GetTitleForQuestID(q)
    if type(live) == "string" and live ~= "" then title = live end
    return { id = q, title = title, level = tonumber(level), minLevel = tonumber(least),
             giverKind = giver:sub(1, 1), giver = tonumber(giver:sub(2)) }
end

-- ==== names ===================================================================

local professions = {}
local function Profession(skill)
    local name = professions[skill]
    if name == nil then
        local spell = PROFESSION_SPELLS[skill]
        local display = C_TradeSkillUI and C_TradeSkillUI.GetTradeSkillDisplayName
        name = display and display(skill)
        if type(name) ~= "string" or name == "" then name = spell and SpellName(spell) or false end
        professions[skill] = name
    end
    return name or nil
end

local function ProfessionRank(skill, rank)
    local name = Profession(skill) or ""
    if rank and rank > 1 then return sformat("%s %d", name, rank) end
    return name
end

local function RecipeSkill(r)
    return ProfessionRank(r.skill, r.rank)
end

local function CreatureName(id)
    local Npcs = ns.Npcs
    return Npcs and Npcs.NameOfID and Npcs.NameOfID(id) or D.npcs[id]
end

local function ZoneName(m)
    local info = C_Map.GetMapInfo(m)
    return info and info.name or nil
end

-- "45% drop chance" from a kill, "45% of the time" from anything else.
local function Pct(p, drop)
    return p and sformat(L[drop and "SOURCES_DROP_CHANCE_FMT" or "SOURCES_CHANCE_FMT"], p) or nil
end

local function Join(a, b)
    if a and b then return a .. ", " .. b end
    return a or b
end

-- ==== the page's sections =====================================================
-- Rows as the page names them: { creature = id }, { item = id }, { spots },
-- { name, note } (Search/ItemSources.lua Resolve). Every likely source is a
-- row; the page shows a section's first few and asks before showing more.

local function CreatureRows(list, rows, drop)
    local LevelNote = ns.Npcs and ns.Npcs.LevelNote
    for _, e in ipairs(list or NONE) do
        rows[#rows + 1] = { creature = e[1], name = D.npcs[e[1]],
                            note = Join(Pct(e[2], drop), LevelNote and LevelNote(e[1])) or "" }
    end
end

local function QuestRow(q, note)
    local quest = Quest(q)
    if not quest then return nil end
    local level = quest.level and quest.level > 0 and sformat(L["SOURCES_LEVEL_FMT"], quest.level) or nil
    if quest.giverKind == "c" and quest.giver then
        local from = sformat(L["SOURCES_FROM_FMT"], CreatureName(quest.giver) or "")
        return { creature = quest.giver, name = quest.title, label = quest.title, note = Join(Join(note, from), level) }
    end
    if quest.giverKind == "o" and quest.giver then
        local o = Object(quest.giver)
        if o and #o.spots > 0 then
            return { spots = o.spots, name = quest.title, kind = "treasure", icon = QUEST_ICON,
                     note = Join(Join(note, sformat(L["SOURCES_FROM_FMT"], o.name)), level) }
        end
    end
    if quest.giverKind == "i" then note = Join(note, L["SOURCES_ITEM_STARTED"]) end
    return { name = quest.title, icon = QUEST_ICON, note = Join(note, level) or "" }
end

local function QuestRows(list, rows)
    for _, e in ipairs(list or NONE) do
        local row = QuestRow(e[1])
        if row then rows[#rows + 1] = row end
    end
end

-- ==== a dungeon's page =========================================================
-- Its creatures with their levels, what they drop (the item lines' n part
-- read the other way, once) and its quests, as rows the page names
-- (Search/InstancePage.lua); gear first among the drops.
local dropsIn
local gearFirst = {}
local function DropLess(a, b)
    local ga, gb = gearFirst[a.item], gearFirst[b.item]
    if ga ~= gb then return ga end
    return a.item < b.item
end

local function Levels(lo, hi)
    if lo == hi then return sformat(_G["UNIT_LEVEL_TEMPLATE"] or "Level %d", lo) end
    return sformat(L["LEVEL_RANGE_FMT"], lo, hi)
end

function SourceData.Instance(map)
    D = D or ns.SOURCE_DATA
    if not (D and map) then return nil end
    local creatures, drops, quests = {}, {}, {}
    local npcs = D.instanceNpcs and D.instanceNpcs[map]
    for id, lo, hi in (npcs or ""):gmatch("(%d+):(%d+)%-(%d+)") do
        id = tonumber(id)
        creatures[#creatures + 1] = { creature = id, name = CreatureName(id), note = Levels(tonumber(lo), tonumber(hi)) }
    end
    if not dropsIn then
        dropsIn = {}
        for itemID, s in pairs(D.items) do
            local inside = s:match("^n([%d:,%-]+)") or s:match(";n([%d:,%-]+)")
            for m, lo, hi in (inside or ""):gmatch("(%d+):(%d+)%-(%d+)") do
                m = tonumber(m)
                local list = dropsIn[m] or {}
                dropsIn[m] = list
                list[#list + 1] = { item = itemID, note = sformat(L["SOURCES_LEVELS_FMT"], tonumber(lo), tonumber(hi)) }
            end
        end
    end
    for _, row in ipairs(dropsIn[map] or NONE) do
        if gearFirst[row.item] == nil then
            local loc = GetItemInfoInstant and select(4, GetItemInfoInstant(row.item))
            gearFirst[row.item] = type(loc) == "string" and loc ~= "" and loc ~= "INVTYPE_NON_EQUIP_IGNORE"
        end
        drops[#drops + 1] = row
    end
    tsort(drops, DropLess)
    for q in ((D.instanceQuests and D.instanceQuests[map]) or ""):gmatch("%d+") do
        local row = QuestRow(tonumber(q))
        if row then quests[#quests + 1] = row end
    end
    return creatures, drops, quests
end

local function ObjectRow(e)
    local o = Object(e[1])
    if not o then return nil end
    local row = { name = o.name, icon = KIND_ICONS[o.kind], note = Pct(e[2]) or "" }
    if #o.spots > 0 then
        row.spots, row.kind = o.spots, "treasure"
        local skill = KIND_SKILL[o.kind]
        if skill and Profession(skill) then row.note = Join(Profession(skill), Pct(e[2])) end
    end
    return row, o.kind
end

-- A recipe's reagents, a section of their own as on its mats page.
local function ReagentRows(r)
    local rows, count = {}, C_Item and C_Item.GetItemCount
    for _, g in ipairs(r.reagents) do
        local have = count and count(g[1], true) or 0
        rows[#rows + 1] = { item = g[1], note = sformat(L["MATS_NEED_HAVE_FMT"], g[2], have), ownCounted = true }
    end
    return rows
end

-- Who teaches a recipe, or how it is learned.
local function RecipeRows(r)
    local rows = {}
    for _, t in ipairs(r.trainers) do rows[#rows + 1] = { creature = t, name = D.npcs[t], note = L["SOURCES_TEACHES_RECIPE"] } end
    for _, b in ipairs(r.books) do rows[#rows + 1] = { item = b, note = L["SOURCES_TEACHES_RECIPE"] } end
    if r.auto and #r.trainers == 0 then
        rows[#rows + 1] = { name = SpellName(r.spell) or "", icon = SpellIcon(r.spell), note = L["SOURCES_LEARNED"] }
    end
    if #rows == 0 then rows[1] = { name = SpellName(r.spell) or "", icon = SpellIcon(r.spell), note = RecipeSkill(r) } end
    return rows
end

local function RankLess(a, b)
    local ra, rb = Recipe(a), Recipe(b)
    if ra.rank ~= rb.rank then return ra.rank < rb.rank end
    return a < b
end

local function Add(out, label, rows, key)
    if #rows > 0 then out[#out + 1] = { label = label, rows = rows, key = key } end
end

-- The items a quest rewards: the item lines' quest rewards read the other
-- way, once (a quest's rewards as a page, as a boss's loot, 2026-11-25).
local rewardsOf
function SourceData.QuestRewards(questID)
    D = D or ns.SOURCE_DATA
    if not D then return nil end
    if not rewardsOf then
        rewardsOf = {}
        for itemID, s in pairs(D.items) do
            local q = s:match("^q([%d,]+)") or s:match(";q([%d,]+)")
            for id in (q or ""):gmatch("%d+") do
                id = tonumber(id)
                local list = rewardsOf[id] or {}
                rewardsOf[id] = list
                list[#list + 1] = itemID
            end
        end
        for _, list in pairs(rewardsOf) do tsort(list) end
    end
    return rewardsOf[questID]
end

-- ==== a creature's loot ========================================================
-- What a creature drops, is skinned for and has in its pockets: the item
-- lines' d, s and p parts read the other way, once (Search/CreatureLoot.lua).
-- Each list the likeliest first.
local lootOf
local PICK_POCKET = 921

local function LikelierFirst(a, b)
    if a.chance ~= b.chance then return a.chance > b.chance end
    return a.item < b.item
end

-- flat: { item, percent, item, percent, ... }
local function LootRows(flat, drop)
    local rows = {}
    for k = 1, flat and #flat or 0, 2 do
        local p = flat[k + 1]
        rows[#rows + 1] = { item = flat[k], note = Pct(p, drop) or "", chance = tonumber(p) or -1 }
    end
    tsort(rows, LikelierFirst)
    return rows
end

function SourceData.Loot(npcID)
    D = D or ns.SOURCE_DATA
    if not (D and npcID) then return nil end
    if not lootOf then
        lootOf = {}
        for itemID, s in pairs(D.items) do
            for code, body in s:gmatch("([dsp])([%d:%.,]+)") do
                for id, p in body:gmatch("(%d+):?([%d%.]*)") do
                    id = tonumber(id)
                    local lists = lootOf[id]
                    if not lists then
                        lists = {}
                        lootOf[id] = lists
                    end
                    local flat = lists[code]
                    if not flat then
                        flat = {}
                        lists[code] = flat
                    end
                    flat[#flat + 1] = itemID
                    flat[#flat + 1] = p ~= "" and p or false
                end
            end
        end
    end
    local lists = lootOf[npcID]
    if not lists then return nil end
    local out = {}
    Add(out, _G["LOOT"] or "Loot", LootRows(lists.d, true), "loot")
    Add(out, Profession(393) or L["SOURCES_SKINNED"], LootRows(lists.s), "skinned")
    Add(out, SpellName(PICK_POCKET) or L["SOURCES_PICKPOCKETED"], LootRows(lists.p), "pickpocketed")
    return out
end

-- An instance by its map id: its name in the client's language, and the
-- side whose capital holds its door (The Stockade, Ragefire Chasm).
local instances
local function Instance(map)
    if not instances then
        instances = {}
        for _, e in ipairs(ns.FOREVER_INSTANCES or NONE) do instances[e.id] = e end
    end
    local e = instances[map]
    local name = GetRealZoneText and GetRealZoneText(map)
    if type(name) ~= "string" or name == "" then name = e and e.n end
    local serves = e and ns.MapSearch and ns.MapSearch.PlaceFaction and ns.MapSearch.PlaceFaction({ mapID = e.m })
    return name, serves == "Alliance" and "A" or serves == "Horde" and "H" or nil
end

-- An item's gear row from its data string: only the quest, craft, world
-- drop and instance parts are read (a record would parse its drop lists too).
local function GearRow(itemID, s)
    local quests = s:match("^q([%d,]+)") or s:match(";q([%d,]+)")
    for q in (quests or ""):gmatch("%d+") do
        local quest = Quest(tonumber(q))
        if quest then
            local level = quest.level and quest.level > 0 and quest.level or nil
            return { itemID = itemID, kind = "quest", questID = quest.id, level = level, minLevel = quest.minLevel,
                     keywords = { quest.title },
                     note = L["SOURCES_QUEST_REWARD"] .. ": "
                         .. Join(quest.title, level and sformat(L["SOURCES_LEVEL_FMT"], level)) }
        end
    end
    local spell = s:match("^c(%d+)") or s:match(";c(%d+)")
    local recipe = spell and D.recipes[tonumber(spell)]
    if recipe then
        local skill, rank = recipe:match("^(%d+),(%d+)")
        skill, rank = tonumber(skill), tonumber(rank)
        return { itemID = itemID, kind = "crafted", skill = skill, rank = rank, keywords = { Profession(skill) },
                 note = sformat(L["SOURCES_CRAFTED_FMT"], ProfessionRank(skill, rank)) }
    end
    -- Creatures of these levels drop it from a world-drop pool.
    local lo, hi = s:match("^w(%d+)%-(%d+)")
    if not lo then lo, hi = s:match(";w(%d+)%-(%d+)") end
    if lo then
        lo, hi = tonumber(lo), tonumber(hi)
        return { itemID = itemID, kind = "world", minLevel = lo, maxLevel = hi, keywords = { L["SOURCES_WORLD_DROP"] },
                 note = L["SOURCES_WORLD_DROP"] .. ": " .. sformat(L["SOURCES_LEVELS_FMT"], lo, hi) }
    end
    -- Creatures inside instances drop it (trash, rares), lowest first: the
    -- first instance and its creatures' levels; a side only when every one
    -- of its instances is that side's.
    local inside = s:match("^n([%d:,%-]+)") or s:match(";n([%d:,%-]+)")
    if inside then
        local row, names, side
        for map, low, high in inside:gmatch("(%d+):(%d+)%-(%d+)") do
            map = tonumber(map)
            local name, serves = Instance(map)
            if name then names = names or {} names[#names + 1] = name end
            if not row then
                low, high = tonumber(low), tonumber(high)
                local levels = sformat(L["SOURCES_LEVELS_FMT"], low, high)
                row = { itemID = itemID, kind = "dungeon", instanceID = map, minLevel = low, maxLevel = high,
                        note = name and (name .. ": " .. levels) or levels }
                side = serves
            elseif side ~= serves then
                side = nil
            end
        end
        if row then
            row.keywords, row.side = names or {}, side
            return row
        end
    end
end

-- The gear the player's side gets from a quest, else a craft, else a world
-- drop, else creatures inside an instance (the sources gear action,
-- Search/SourceGear.lua): { itemID, kind, note, keywords, questID, level,
-- skill, rank, minLevel, maxLevel, instanceID, side };
-- isGear(itemID) says which items are gear.
function SourceData.Gear(isGear)
    D = D or ns.SOURCE_DATA
    if not D then return nil end
    local out = {}
    for itemID, s in pairs(D.items) do
        if (s:find("^[qcwn]") or s:find(";[qcwn]")) and isGear(itemID) then
            local row = GearRow(itemID, s)
            if row then out[#out + 1] = row end
        end
    end
    return out
end

-- A reward's English name from the data, for when the game names none.
function SourceData.ItemName(itemID)
    D = D or ns.SOURCE_DATA
    return D and D.names and D.names[itemID] or nil
end

-- "A" or "H" when the item asks a reputation only that side can earn.
function SourceData.RepSide(itemID)
    D = D or ns.SOURCE_DATA
    return D and D.repSide and D.repSide[itemID] or nil
end

-- The reputation the item asks: faction id and standing (1 Hated to 8
-- Exalted), or nil.
function SourceData.Rep(itemID)
    D = D or ns.SOURCE_DATA
    local s = D and D.rep and D.rep[itemID]
    if not s then return nil end
    local faction, standing = s:match("^(%d+),(%d+)$")
    return tonumber(faction), tonumber(standing)
end

-- Whether PvP pays for or gates the item: an Honor rank, Honor or Arena
-- Points, a battleground's marks, a battleground faction's reputation.
function SourceData.Pvp(itemID)
    D = D or ns.SOURCE_DATA
    return D ~= nil and D.pvp ~= nil and D.pvp[itemID] == true
end

-- A gear item's quality, binding (1 on pickup, 2 when equipped) and item
-- set; nil where the data has none (Forever's only).
function SourceData.ItemFacts(itemID)
    D = D or ns.SOURCE_DATA
    local packed = D and D.gear and D.gear[itemID]
    if not packed then return nil end
    return packed % 8, mfloor(packed / 8) % 8, packed >= 64 and mfloor(packed / 64) or nil
end

local function Mask(n)
    n = tonumber(n)
    return n and n > 0 and n or nil
end

-- Whether the game files a quest as a dungeon quest, and the classes and
-- races it allows (masks, a bit per id - 1; nil: any).
function SourceData.QuestLimits(questID)
    D = D or ns.SOURCE_DATA
    local s = D and D.questLimits and D.questLimits[questID]
    if not s then return nil end
    local dungeon, classes, races = s:match("^(%d),(%d+),(%d+)$")
    return dungeon == "1" or nil, Mask(classes), Mask(races)
end

-- A vendor's zone's lowest level (0 in a capital), and in a starting zone
-- the races born there (a mask, a bit per race id - 1).
function SourceData.Vendor(npcID)
    D = D or ns.SOURCE_DATA
    local s = D and D.vendors and D.vendors[npcID]
    if not s then return nil end
    local level, born = s:match("^(%d+):?([%d.]*)$")
    local races
    for id in born:gmatch("%d+") do races = (races or 0) + 2 ^ (tonumber(id) - 1) end
    return tonumber(level), races
end

-- Has this client's data anything on the item: a source or a use.
function SourceData.Has(itemID)
    D = D or ns.SOURCE_DATA
    return D ~= nil and (D.items[itemID] ~= nil or UsedIn(itemID) ~= nil)
end

-- The item's sections in page order, the main ways first; nil when the
-- data has nothing on it.
function SourceData.Sections(itemID)
    D = D or ns.SOURCE_DATA
    if not D then return nil end
    local rec = Record(itemID)
    local used = UsedIn(itemID)
    if not (rec or used) then return nil end
    rec = rec or NONE
    local out = {}
    for _, e in ipairs(rec.c or NONE) do
        local r = Recipe(e[1])
        if r then
            Add(out, sformat(L["SOURCES_CRAFTED_FMT"], RecipeSkill(r)), RecipeRows(r))
            Add(out, L["MATS_REAGENTS"], ReagentRows(r))
        end
    end
    local gathered, found, fished = {}, {}, {}
    for _, e in ipairs(rec.o or NONE) do
        local row, kind = ObjectRow(e)
        if row then
            local list = (kind == "herb" or kind == "ore") and gathered or kind == "fish" and fished or found
            list[#list + 1] = row
        end
    end
    for _, e in ipairs(rec.f or NONE) do
        local zone = ZoneName(e[1])
        if zone then fished[#fished + 1] = { name = zone, icon = KIND_ICONS.fish, note = Pct(e[2]) or "" } end
    end
    Add(out, L["SOURCES_GATHERED"], gathered, "gathered")
    local skinned, picked, drops = {}, {}, {}
    CreatureRows(rec.s, skinned)
    Add(out, L["SOURCES_SKINNED"], skinned)
    Add(out, L["SOURCES_FISHED"], fished, "fished")
    CreatureRows(rec.d, drops, true)
    if rec.w then
        drops[#drops + 1] = { name = L["SOURCES_WORLD_DROP"], icon = WORLD_DROP_ICON,
                              note = sformat(L["SOURCES_LEVELS_FMT"], rec.w[1], rec.w[2]) }
    end
    Add(out, L["SOURCES_DROPPED_BY"], drops, "dropped")
    CreatureRows(rec.p, picked)
    Add(out, L["SOURCES_PICKPOCKETED"], picked)
    Add(out, L["SOURCES_FOUND_IN"], found)
    local boxes = {}
    for _, e in ipairs(rec.i or NONE) do boxes[#boxes + 1] = { item = e[1], note = Pct(e[2]) or "" } end
    Add(out, L["SOURCES_CONTAINED"], boxes)
    local rewards = {}
    QuestRows(rec.q, rewards)
    Add(out, L["SOURCES_QUEST_REWARD"], rewards)
    if rec.x then
        local row = QuestRow(rec.x)
        if row then Add(out, L["SOURCES_STARTS_QUEST"], { row }) end
    end
    local taught = rec.t and Recipe(rec.t)
    if taught then Add(out, L["SOURCES_TEACHES"], { { item = taught.out, note = RecipeSkill(taught) } }) end
    if used then
        tsort(used, RankLess)
        local rows = {}
        for k = 1, #used do
            local r = Recipe(used[k])
            local n = 0
            for _, g in ipairs(r.reagents) do
                if g[1] == itemID then n = g[2] end
            end
            rows[#rows + 1] = { item = r.out, note = sformat(L["SOURCES_RECIPE_FMT"], RecipeSkill(r), n) }
        end
        Add(out, L["SOURCES_REAGENT_FOR"], rows)
    end
    local needs = {}
    QuestRows(rec.u, needs)
    -- A quest item's page opens with the quests it is for, above its drops.
    if #needs > 0 and GetItemInfoInstant and select(6, GetItemInfoInstant(itemID)) == QUEST_ITEM then
        table.insert(out, 1, { label = L["SOURCES_NEEDED_FOR"], rows = needs })
    else
        Add(out, L["SOURCES_NEEDED_FOR"], needs)
    end
    return out
end

ns.SourceData = SourceData
