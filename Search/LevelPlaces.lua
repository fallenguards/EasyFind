local _, ns = ...

-- "level 25": the zones and the dungeons that fit a level. A zone's range
-- spans its sub-areas' levels (Database/ZoneLevels_*.lua: the game answers
-- 0-0 for these zones); a dungeon's runs from the lowest to the highest
-- level its bosses' drops ask for (Database/LootGear_*.lua). Only where
-- zones keep their levels: Forever, Classic Era and TBC Anniversary.
local LevelPlaces = {}
ns.LevelPlaces = LevelPlaces

local Utils, L = ns.Utils, ns.L
local ipairs = Utils.ipairs
local sformat, slower, tsort = Utils.sformat, Utils.slower, Utils.tsort
local wipe = wipe

-- A dungeon still fits a few levels past its last drop's.
local PAST_DROPS = 3
-- A drop that asks for no level: this far under its item level.
local REQ_GAP = 5

local WORDS = { level = true, lvl = true }
WORDS[slower(_G["LEVEL"] or "level")] = true

-- The level a text asks places for ("level 25", "lvl 25"), else nil.
function LevelPlaces.Query(text)
    if type(text) ~= "string" then return nil end
    local Caps = ns.Caps
    if not (Caps and (Caps.forever or Caps.era or Caps.tbc)) then return nil end
    local word, level = slower(text):match("^%s*(%S+)%s+(%d+)%s*$")
    level = word and WORDS[word] and tonumber(level)
    return level and level >= 1 and level <= 80 and level or nil
end

-- Each instance's drop levels, { [instance] = { lo, hi } }, read once.
local dropLevels
local function DropLevels()
    if dropLevels then return dropLevels end
    dropLevels = {}
    local Gear = ns.Upgrades and ns.Upgrades.Gear
    for _, boss in ipairs(Gear and ns.STATIC_LOOT or {}) do
        local range = dropLevels[boss.inst] or {}
        dropLevels[boss.inst] = range
        for _, list in ipairs({ boss.items or {}, boss.heroic or {} }) do
            for _, itemID in ipairs(list) do
                local ilvl, req = Gear(itemID)
                if ilvl and req == 0 then req = ilvl - REQ_GAP end
                if req and req > 0 then
                    if not range.lo or req < range.lo then range.lo = req end
                    if not range.hi or req > range.hi then range.hi = req end
                end
            end
        end
    end
    return dropLevels
end

local function RangeText(lo, hi)
    if lo == hi then return sformat(_G["UNIT_LEVEL_TEMPLATE"] or L["CHAR_LEVEL_FMT"], lo) end
    return sformat(L["LEVEL_RANGE_FMT"], lo, hi)
end

local function RowLess(a, b)
    if a.fitLo ~= b.fitLo then return a.fitLo < b.fitLo end
    return a.name < b.name
end

local function Row(poi, lo, hi)
    local row = ns.MapSearch.UIRowOf(poi)
    row.fitLo, row.noPin, row.noLearn = lo, true, true
    row.matchNote = RangeText(lo, hi)
    return row
end

-- Zones whose level range holds the level; nil while the zone list builds.
local function Zones(level)
    local MapSearch = ns.MapSearch
    local zones = MapSearch and MapSearch.BuildWorldZoneCache and MapSearch:BuildWorldZoneCache()
    local ranges = ns.ZONE_LEVELS
    if not (zones and ranges) then return nil end
    local out, seen = {}, {}
    for _, zone in ipairs(zones) do
        local range = ranges[zone.mapID]
        if range and not seen[zone.name] and range[1] <= level and level <= range[2] then
            seen[zone.name] = true
            out[#out + 1] = Row({ name = zone.name, category = "zone", isZone = true, zoneMapID = zone.mapID,
                                  zoneMapType = zone.mapType, icon = ns.ZONE_ICON, pathPrefix = zone.parentName },
                                range[1], range[2])
        end
    end
    tsort(out, RowLess)
    return out
end

-- Dungeons and raids whose drops fit the level, each once at its door.
local function Instances(level, wantRaid)
    local out, seen = {}, {}
    local levels = DropLevels()
    for _, e in ipairs(ns.FOREVER_INSTANCES or {}) do
        local range = levels[e.id]
        if not seen[e.id] and (e.raid or false) == wantRaid and range and range.lo
           and range.lo <= level and level <= range.hi + PAST_DROPS then
            seen[e.id] = true
            local name = GetRealZoneText and GetRealZoneText(e.id)
            local category = e.raid and "raid" or "dungeon"
            local info = C_Map and C_Map.GetMapInfo and C_Map.GetMapInfo(e.m)
            out[#out + 1] = Row({ name = (name and name ~= "") and name or e.n, category = category, isZone = true,
                                  isDungeonEntrance = true, zoneMapID = e.m, entranceMapID = e.m, entranceX = e.x,
                                  entranceY = e.y, entranceCategory = category, pathPrefix = info and info.name },
                                range.lo, range.hi)
        end
    end
    tsort(out, RowLess)
    return out
end

-- What fits a level: its zones, its dungeons, its raids.
function LevelPlaces.Lists(level)
    return Zones(level) or {}, Instances(level, false), Instances(level, true)
end

local entries = {}

local function SetEntry(n, data)
    local e = entries[n] or {}
    entries[n] = e
    e.name, e.depth, e.isPathNode, e.isMatch, e.isPinned, e.isFlat, e.data = data.name, 0, false, true, false, true, data
    e.isSectionHeader = false
end

local function SetHeader(n, name)
    local e = entries[n] or {}
    entries[n] = e
    e.name, e.depth, e.isPathNode, e.isMatch, e.isPinned, e.isFlat, e.data = name, 0, false, false, false, true, nil
    e.isSectionHeader = true
end

function LevelPlaces:Show(level)
    local zones, dungeons, raids = LevelPlaces.Lists(level)
    local sections = {
        { _G["ZONES"] or "Zones", zones },
        { _G["DUNGEONS"] or "Dungeons", dungeons },
        { _G["RAIDS"] or "Raids", raids },
    }
    local n = 0
    for _, section in ipairs(sections) do
        if #section[2] > 0 then
            n = n + 1
            SetHeader(n, section[1])
            for _, row in ipairs(section[2]) do
                n = n + 1
                SetEntry(n, row)
            end
        end
    end
    if n == 0 then
        n = 1
        SetEntry(1, { name = _G["BROWSE_NO_RESULTS"] or L["CHAR_NO_MATCH"], category = "Character", noPin = true,
                      noLearn = true, noMenu = true, lookupRow = true })
    end
    for i = n + 1, #entries do entries[i] = nil end
    ns.Results:ShowHierarchicalResults(entries)
end

-- ==== a level range in a search ("wolf 30-35", "@quest 30-35") ================
-- Rows that say their level (a creature's, a quest's, the level an item
-- asks for) stay where it meets the range; rows with none leave.
local LevelRange = {}
ns.LevelRange = LevelRange

local MAX_LEVEL = 100
local ITEM_ROWS = { Item = true, Bag = true, Bank = true, Warband = true, Gear = true, Mail = true,
                    ["Guild Bank"] = true, Loot = true }
local GetItemInfo = C_Item and C_Item.GetItemInfo or _G["GetItemInfo"]
-- The item rows the last range kept by their item's level, each with it.
local asked = setmetatable({}, { __mode = "k" })

-- The level an item row's item asks for: the catalog's, a shipped drop's,
-- else the client's (never for a drop: a list of them would ask for each).
function LevelRange.Asks(data)
    if data.reqLevel then return data.reqLevel end
    local itemID = data.itemID
    if type(itemID) ~= "number" or not ITEM_ROWS[data.category] then return nil end
    local Gear = ns.Upgrades and ns.Upgrades.Gear
    local _, req
    if Gear then _, req = Gear(itemID) end
    if req == nil and data.category ~= "Loot" and GetItemInfo then
        _, _, _, _, req = GetItemInfo(itemID)
    end
    return req and req >= 2 and req or nil
end

-- "Requires Level 32" for an item row the range on screen kept by it.
function LevelRange.Note(data)
    local level = asked[data]
    return level and sformat(_G["ITEM_MIN_LEVEL"] or "Requires Level %d", level) or nil
end

-- The text without its range word, then the range; the text alone when it
-- holds none. scoped: under a @scope a range may stand alone (plain, it
-- is the calculator's sum).
function LevelRange.Take(text, scoped)
    if type(text) ~= "string" then return text end
    local before, a, b, after = text:match("^(.-)%f[%d](%d+)%-(%d+)%f[^%d](.*)$")
    local low, high = tonumber(a), tonumber(b)
    if not (low and high and low >= 1 and high >= low and high <= MAX_LEVEL) then return text end
    -- A word of its own, not a part of one ("2-3" in a name's middle is, "x2-3" is not).
    if (before ~= "" and not before:find("%s$")) or (after ~= "" and not after:find("^%s")) then return text end
    local rest = (before .. after):gsub("%s+", " "):match("^%s*(.-)%s*$")
    if rest == "" and not scoped then return text end
    return rest, low, high, a .. "-" .. b
end

-- Whether a row's own level, or the level its item asks for, meets the range.
function LevelRange.Fits(data, low, high)
    local a, b = data.levelLow or data.level, data.levelHigh or data.level
    if a == nil and b == nil then
        a = LevelRange.Asks(data)
        b = a
    end
    return type(a) == "number" and type(b) == "number" and a >= 1 and a <= high and b >= low
end

-- A row stays by its level, by a name holding the range as typed (Crowd
-- Pummeler 9-60), or as a row that makes a new thing or turns a filter on.
function LevelRange.Stays(data, low, high, word)
    if data.createRow or data.turnOnFilter or LevelRange.Fits(data, low, high) then return true end
    return word ~= nil and type(data.name) == "string" and data.name:find(word, 1, true) ~= nil
end

-- The list with only the rows that stay, in their order.
function LevelRange.Keep(list, low, high, word)
    wipe(asked)
    local n = 0
    for i = 1, #list do
        local entry = list[i]
        local data = entry.data
        if data and LevelRange.Stays(data, low, high, word) then
            n = n + 1
            list[n] = entry
            if data.levelLow == nil and data.level == nil then asked[data] = LevelRange.Asks(data) end
        end
    end
    for i = #list, n + 1, -1 do list[i] = nil end
end

-- A kept item's name match, however weak: over a row matched by a keyword
-- (200 at most), under a whole word of a name (300).
function LevelRange.NameScore(score)
    if score <= 0 or score >= 300 then return score end
    return 200 + score / 3
end

-- A search with no range: no row says what its item asks for.
function LevelRange.Forget()
    wipe(asked)
end
