local _, ns = ...

-- A dungeon's page: where it is, its bosses, its loot (its bosses' and its
-- creatures' drops), its creatures and its quests, each under a heading
-- that folds, in the look of an item's sources page. Ctrl on a dungeon row
-- opens it (Gestures: overview), and so does its name typed as a tag
-- (@rfk, @ruinsoflordaeron). Extensions add rows or sections
-- (API.RegisterInstancePage); a section keyed "quests" stands in for
-- EasyFind's own quests.
local InstancePage = {}
ns.InstancePage = InstancePage

local L, Utils = ns.L, ns.Utils
local ipairs, type = Utils.ipairs, Utils.type
local slower = Utils.slower
local GetRealZoneText = GetRealZoneText

local TOKEN_PREFIX_MIN = 3              -- letters before a tag may be the start of a name
local LOCATION = ((_G["LOCATION_COLON"] or "Location:"):gsub("%s*[:\239\188\154]%s*$", ""))

local added = {}

-- An extension's rows for a dungeon: fn(name, mapID) under its label.
function InstancePage.Register(id, label, fn, glyph)
    for i = 1, #added do
        if added[i].id == id then
            added[i].label, added[i].fn, added[i].glyph = label, fn, glyph
            return
        end
    end
    added[#added + 1] = { id = id, label = label, fn = fn, glyph = glyph }
end

local function Squeeze(text)
    return (slower(text):gsub("[%s%p]", ""))
end

-- The dungeons this client knows, by lower-case name: { name, key, map,
-- entrances }, from the instance list (classic clients, Forever) and the
-- boss rows' instances (every client).
local byKey, list, builtFrom, builtN
local function Known()
    local data = ns.Database and ns.Database.uiSearchData
    local n = data and #data or 0
    if byKey and builtFrom == data and builtN == n then return byKey end
    byKey, list, builtFrom, builtN = {}, {}, data, n
    local function Add(name, map, entry)
        if type(name) ~= "string" or name == "" then return nil end
        local key = slower(name)
        local info = byKey[key]
        if not info then
            info = { name = name, key = key, map = map, entrances = {} }
            byKey[key], list[#list + 1] = info, info
        end
        info.map = info.map or map
        if entry then info.entrances[#info.entrances + 1] = entry end
        return info
    end
    -- The client's name for it, its English one too.
    for _, e in ipairs(ns.FOREVER_INSTANCES or {}) do
        local shown = GetRealZoneText and GetRealZoneText(e.id)
        if type(shown) ~= "string" or shown == "" then shown = e.n end
        local info = Add(shown, e.id, e)
        if info and type(e.n) == "string" and not byKey[slower(e.n)] then byKey[slower(e.n)] = info end
    end
    for i = 1, n do
        local d = data[i]
        if d.category == "Boss" and type(d.instanceName) == "string" then Add(d.instanceName) end
    end
    return byKey
end

local function InfoOf(name)
    return type(name) == "string" and Known()[slower(name)] or nil
end

function InstancePage.Available(data)
    return data ~= nil and InfoOf(data.name) ~= nil
end

-- The page's pill and rows, one per dungeon, built on first use.
local defs = {}
local function DefOf(info)
    local def = defs[info.key]
    if not def then
        def = { key = "instancePage", instancePage = info, canonical = Squeeze(info.name), token = "@" .. info.name,
                displayToken = "@" .. info.name, label = info.name, aliases = {}, nestedParent = true,
                categoryLookup = {}, bucketLookup = {} }
        defs[info.key] = def
    end
    return def
end

-- The dungeons a typed tag names or starts, spaces and all, for the tag
-- list: { def, rank } into out, its whole or short name ranked first.
function InstancePage.Candidates(token, out)
    if type(token) ~= "string" then return out end
    local want = Squeeze(token)
    if want == "" then return out end
    Known()
    local Abbrs = ns.Database and ns.Database.InstanceAbbrs
    for _, info in ipairs(list) do
        local squeezed, rank = Squeeze(info.name), nil
        if squeezed == want then rank = 2 end
        for _, abbr in ipairs(Abbrs and Abbrs(info.key) or {}) do
            if abbr == want then rank = 2 end
        end
        if not rank and #want >= TOKEN_PREFIX_MIN and squeezed:find(want, 1, true) == 1 then rank = 30 end
        if rank then out[#out + 1] = { def = DefOf(info), rank = rank } end
    end
    return out
end

-- A tag naming a dungeon: its short name (rfk, sm), its name with no
-- spaces, or the one name the tag starts.
function InstancePage.ResolveToken(token)
    if type(token) ~= "string" or token == "" then return nil end
    Known()
    local want = Squeeze(token)
    local Abbrs = ns.Database and ns.Database.InstanceAbbrs
    local found, count = nil, 0
    for _, info in ipairs(list) do
        local squeezed = Squeeze(info.name)
        if squeezed == want then return DefOf(info) end
        for _, abbr in ipairs(Abbrs and Abbrs(info.key) or {}) do
            if abbr == want then return DefOf(info) end
        end
        if #want >= TOKEN_PREFIX_MIN and squeezed:find(want, 1, true) == 1 then found, count = info, count + 1 end
    end
    if count == 1 then return DefOf(found) end
    return nil
end

-- Its door at each spot the instance list gives, else the row it came from.
local function Location(info, from)
    local rows = {}
    for _, e in ipairs(info.entrances) do
        rows[#rows + 1] = ns.ItemSources.MapRow({ name = info.name, category = e.raid and "raid" or "dungeon",
            mapID = e.m, x = e.x, y = e.y, isDungeonEntrance = true, zoneMapID = e.m, entranceMapID = e.m,
            entranceX = e.x, entranceY = e.y })
    end
    if #rows == 0 and from and from.isDungeonEntrance then rows[1] = from end
    return rows
end

-- Its bosses and their loot: the static loot tables where the client has
-- them, the boss and loot rows of the search data by the dungeon's name.
-- A drop with no boss (no encounter) is the trash's, a section of its own
-- (2026-12-09: "it is extremely bad to lump all trash loot in with boss loot").
local function BossesAndLoot(info, bosses, loot, trash)
    local seenBoss, seenItem = {}, {}
    local IS = ns.ItemSources
    for _, boss in ipairs(ns.STATIC_LOOT or {}) do
        if boss.inst == info.map and not seenBoss[boss.enc] then
            seenBoss[boss.enc] = true
            bosses[#bosses + 1] = IS.BossRow(boss.enc) or { name = boss.boss, note = "" }
        end
    end
    local data = ns.Database and ns.Database.uiSearchData
    for i = 1, data and #data or 0 do
        local d = data[i]
        local category = d.category
        if category == "Boss" and d.encounterID and not seenBoss[d.encounterID]
           and (d.instanceNameLower or slower(d.instanceName or "")) == info.key then
            seenBoss[d.encounterID] = true
            bosses[#bosses + 1] = d
        elseif category == "Loot" and d.itemID and not seenItem[d.itemID]
               and type(d.lootInstanceName) == "string" and slower(d.lootInstanceName) == info.key then
            seenItem[d.itemID] = true
            local list = d.encounterID and loot or trash
            list[#list + 1] = d
        end
    end
    if #loot == 0 then
        for _, boss in ipairs(ns.STATIC_LOOT or {}) do
            if boss.inst == info.map then
                for _, id in ipairs(boss.items or {}) do
                    if not seenItem[id] then
                        seenItem[id] = true
                        local row = IS.ItemRow(id)
                        row.sourceNote = boss.boss
                        loot[#loot + 1] = row
                    end
                end
            end
        end
    end
    return seenItem
end

local function Sections(info, from)
    local IS = ns.ItemSources
    local out = {}
    IS.AddSection(out, LOCATION, Location(info, from), "location")
    local bosses, loot, trash = {}, {}, {}
    local seenItem = BossesAndLoot(info, bosses, loot, trash)
    IS.AddSection(out, _G["RAID_BOSSES"] or "Bosses", bosses, "bosses")
    local data = ns.RequestSourceData and ns.RequestSourceData() and ns.SourceData
    local creatures, drops, quests
    if data and data.Instance then creatures, drops, quests = data.Instance(info.map) end
    -- The creatures' drops the sources know: the trash's, past the bosses'.
    for _, row in ipairs(drops or {}) do
        if not seenItem[row.item] then trash[#trash + 1] = row end
    end
    IS.AddSection(out, L["INSTANCE_PAGE_BOSS_LOOT"], loot, "loot")
    IS.AddSection(out, L["INSTANCE_PAGE_TRASH_LOOT"], trash, "trash")
    IS.AddSection(out, L["INSTANCE_PAGE_CREATURES"], creatures or {}, "creatures")
    local ext = {}
    for i = 1, #added do
        local ok, given = ns.Extensions.Run(added[i].fn, info.name, info.map)
        if ok then IS.AddExtension(ext, added[i].label, given, added[i].glyph) end
    end
    local theirQuests = false
    for _, section in ipairs(ext) do
        if section.key == "quests" then theirQuests = true end
    end
    if not theirQuests then IS.AddSection(out, _G["QUESTS_LABEL"] or "Quests", quests or {}, "quests") end
    for _, section in ipairs(ext) do
        local joined = false
        for _, own in ipairs(out) do
            if section.key and own.key == section.key then
                for _, row in ipairs(section.rows) do own.rows[#own.rows + 1] = row end
                joined = true
            end
        end
        if not joined then
            if section.key == "quests" then section.label = _G["QUESTS_LABEL"] or section.label end
            out[#out + 1] = section
        end
    end
    return out
end

-- The page of the dungeon a row names (a dungeon row's Ctrl).
function InstancePage:Show(data)
    local info = data and InfoOf(data.name)
    if not info then return false end
    local def = DefOf(info)
    def.from, def.sections = data, nil
    ns.Filters:ApplyQuickFilter(def, "")
    return true
end

function InstancePage:ShowView(view, text)
    local info = view.instancePage
    if not info then return end
    if not view.sections then view.sections = Sections(info, view.from) end
    ns.ItemSources.ShowSections(view.sections, info.name, text)
end
