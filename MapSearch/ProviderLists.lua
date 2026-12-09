local _, ns = ...

-- An extension's row with a list of its own (a provider's children(row),
-- MINOR 17) listed in the map's search as that list: a fish as the zones
-- it is caught in, a zone as its fish under its header. A row's level
-- answers a number typed with it: "fishing 150" keeps the rows at the
-- highest level not above 150, "fishing 50-100" those from 50 to 100.
local Lists = {}
ns.ProviderLists = Lists

local tinsert, tsort = ns.Utils.tinsert, ns.Utils.tsort
local GetTime = GetTime

local CHILDREN_FOR = 30             -- seconds a list is kept (its order is by distance)

local listOf = setmetatable({}, { __mode = "k" })
local childPlaces = setmetatable({}, { __mode = "k" })

-- A child row as a map place of its parent's provider, one per row.
local function ChildPlace(parent, row)
    local place = childPlaces[row]
    if not place then
        place = { category = parent.category, providerRow = row, placeOf = parent.placeOf,
                  areasOf = parent.areasOf, isChild = true }
        childPlaces[row] = place
    end
    if place.name ~= row.name then place.name, place.nameLower, place.nameNorm = row.name, nil, nil end
    place.icon, place.keywords = row.icon, row.keywords
    place.mapID, place.level, place.note, place.wholeZone = row.mapID, row.level, row.note, row.wholeZone
    place.noteState = row.noteState
    return place
end

function Lists.Children(parent)
    local cached = listOf[parent]
    local now = GetTime()
    if cached and now - cached.at < CHILDREN_FOR then return cached.places end
    local places = {}
    local ok, rows = ns.Extensions.Run(parent.childrenOf, parent.providerRow)
    if ok and type(rows) == "table" then
        for i = 1, #rows do
            local row = rows[i]
            if type(row) == "table" and row.name then places[#places + 1] = ChildPlace(parent, row) end
        end
    end
    listOf[parent] = { at = now, places = places }
    return places
end

local function Key(place) return place.name .. "\31" .. tostring(place.mapID) end

-- The lists' rows in place of the rows that have them, in the two parts of
-- the map's search. Two rows whose lists name the same place on the same map
-- (two fish both caught in Wetlands) stay rows: listed, it could not be told
-- which is which. A row standing for a whole zone heads its list and drops
-- its provider's other rows in that zone (the zone's own parts). onViewed(place)
-- says a place belongs to the viewed map's part.
function Lists.Expand(localList, globalList, onViewed)
    local parents = {}
    for _, list in ipairs({ localList, globalList }) do
        for i = 1, #list do
            local r = list[i]
            if r.childrenOf and not r.isChild then parents[#parents + 1] = r end
        end
    end
    if #parents == 0 then return end
    local claimed, clash = {}, {}
    for _, parent in ipairs(parents) do
        for _, child in ipairs(Lists.Children(parent)) do
            local key = Key(child)
            local other = claimed[key]
            if other and other ~= parent then
                clash[parent], clash[other] = true, true
            else
                claimed[key] = parent
            end
        end
    end
    local covered, expanded = {}, {}
    for _, parent in ipairs(parents) do
        local children = Lists.Children(parent)
        if not clash[parent] and #children > 0 then
            expanded[parent] = children
            if parent.wholeZone and parent.mapID then covered[parent.category .. "\31" .. parent.mapID] = parent end
        end
    end
    if not next(expanded) then return end
    local function Covered(r)
        if r.wholeZone or r.isChild or not r.mapID or not r.category then return false end
        local head = covered[r.category .. "\31" .. r.mapID]
        return head ~= nil and head ~= r
    end
    local toLocal = {}
    for _, list in ipairs({ localList, globalList }) do
        local out = {}
        for i = 1, #list do
            local r = list[i]
            local children = expanded[r]
            if children then
                if r.wholeZone then out[#out + 1] = r end
                for _, child in ipairs(children) do
                    if list == globalList and onViewed(child) then
                        toLocal[#toLocal + 1] = child
                    else
                        out[#out + 1] = child
                    end
                end
            elseif not Covered(r) then
                out[#out + 1] = r
            end
        end
        for i = #list, 1, -1 do list[i] = nil end
        for i = 1, #out do list[i] = out[i] end
    end
    for i = 1, #toLocal do localList[#localList + 1] = toLocal[i] end
end

-- A row whose spots lie in several zones (a chest found all over) as one
-- same-named place in each, listed under its continent and zone; each
-- folds that zone's spots (2026-12-09: "only showing a fraction of the
-- actual zones where these live"). Spots with no map stay with the row.
local zoneParts = setmetatable({}, { __mode = "k" })

local function ZoneParts(r)
    local cached = zoneParts[r]
    if cached and cached.spots == r.spots then return cached.parts end
    local byMap, order = {}, {}
    for _, s in ipairs(r.spots) do
        local m = s.coordMapID
        if m then
            local here = byMap[m]
            if not here then
                here = {}
                byMap[m], order[#order + 1] = here, m
            end
            here[#here + 1] = s
        end
    end
    local parts = {}
    if #order > 1 then
        for i, m in ipairs(order) do
            local spots = byMap[m]
            parts[i] = { category = r.category, providerRow = r.providerRow, zonePartOf = r, mapID = m,
                         coordMapID = m, x = spots[1].x, y = spots[1].y, allInstances = spots }
        end
    end
    zoneParts[r] = { spots = r.spots, parts = parts }
    return parts
end

function Lists.SplitSpots(localList, globalList, onViewed)
    local toLocal = {}
    for _, list in ipairs({ localList, globalList }) do
        local out, split = {}, false
        for i = 1, #list do
            local r = list[i]
            local parts = r.spots and not r.zonePartOf and ZoneParts(r)
            if parts and #parts > 0 then
                split = true
                for _, part in ipairs(parts) do
                    part.name, part.nameLower, part.nameNorm = r.name, r.nameLower, r.nameNorm
                    part.icon, part.keywords, part.matchNote, part.score = r.icon, r.keywords, r.matchNote, r.score
                    if onViewed(part) then
                        if list == localList then out[#out + 1] = part else toLocal[#toLocal + 1] = part end
                    elseif list == globalList then
                        out[#out + 1] = part
                    else
                        globalList[#globalList + 1] = part
                    end
                end
            else
                out[#out + 1] = r
            end
        end
        if split then
            for i = #list, 1, -1 do list[i] = nil end
            for i = 1, #out do list[i] = out[i] end
        end
    end
    for i = 1, #toLocal do localList[#localList + 1] = toLocal[i] end
end

-- Levels ------------------------------------------------------------------

-- A typed number or range: lo, hi (a lone number: nil, n).
function Lists.LevelWord(token)
    local a, b = token:match("^(%d+)%-(%d+)$")
    if a then
        a, b = tonumber(a), tonumber(b)
        if a > b then a, b = b, a end
        return a, b
    end
    local n = token:match("^%d+$")
    if n then return nil, tonumber(n) end
    return nil
end

-- Whether a row with a level answers the token; nil when the token is no
-- number (its words decide).
function Lists.LevelMatch(place, token)
    if not place.level then return nil end
    local lo, hi = Lists.LevelWord(token)
    if not hi then return nil end
    if lo then return place.level >= lo and place.level <= hi end
    return place.level <= hi
end

function Lists.BestLevel(rows, best)
    best = best or 0
    for _, r in ipairs(rows) do
        if r.level and r.level > best then best = r.level end
    end
    return best
end

local rank = {}
local function LevelLess(a, b)
    if a.level ~= b.level then return a.level < b.level end
    return rank[a] < rank[b]
end

-- After matching: a lone number keeps the rows with a level at the highest
-- level any of them has (best: that level over every part of the search);
-- a range puts them lowest first. Rows without a level stay as matched.
function Lists.KeepLevels(rows, tokens, best)
    local lone, range
    for _, t in ipairs(tokens) do
        local lo, hi = Lists.LevelWord(t)
        if lo then range = true elseif hi then lone = hi end
    end
    if not (lone or range) then return rows end
    best = best or Lists.BestLevel(rows)
    local out, leveled = {}, {}
    for _, r in ipairs(rows) do
        if not r.level then
            out[#out + 1] = r
        elseif range or r.level == best then
            leveled[#leveled + 1] = r
        end
    end
    if range then
        wipe(rank)
        for i, r in ipairs(leveled) do rank[r] = i end
        tsort(leveled, LevelLess)
    end
    for i = #leveled, 1, -1 do tinsert(out, 1, leveled[i]) end
    return out
end
