-- Named creatures as map rows: the catalog (ns.NPC_DATA) read where it
-- ships, matched on name, title, service or what a vendor sells, each row
-- on the creature's spot nearest the player.
local _, ns = ...

local MapSearch = ns.MapSearch
local Search = ns.MapSearchSearch
if not (MapSearch and Search and Search.PreparePOI) then return end

local sbyte, schar, sfind, slower, ssub = string.byte, string.char, string.find, string.lower, string.sub
local sgmatch, sgsub = string.gmatch, string.gsub
local sformat = string.format
local mfloor, mmin, mmax, mceil = math.floor, math.min, math.max, math.ceil
local tsort, tconcat = table.sort, table.concat
local band, bor, lshift = bit.band, bit.bor, bit.lshift
local ZONE_ABBREVIATIONS = ns.MapUtils and ns.MapUtils.ZONE_ABBREVIATIONS or {}
local SpreadBattlegrounds = ns.MapUtils and ns.MapUtils.SpreadBattlegrounds or function(low) return low end
local PreparePOI = Search.PreparePOI
local SliceCheckpoint = ns.Utils and ns.Utils.SliceCheckpoint or function() end

local MIN_QUERY = 3
local MAX_ROWS = 60     -- candidates handed to the map search's scoring
local KIND_MAX = 150    -- creatures a row standing for a whole kind takes
local TOWN_RADIUS2 = 300 ^ 2   -- a town's spots: within this of its inn, in yards squared
local GRID = 4096       -- a spot's x * GRID + y, each in 1/(GRID - 1) of the map
local DANGER_LEVELS = 3 -- the client's orange: three levels above
local RED_LEVELS = 5    -- the client's red: drawn red on a route
local SKULL_LEVELS = 10 -- the client's skull: a route through it is warned of
local ZONE_LEVELS = 5   -- over a zone's top level, a tile's creatures are a neighbour's
local DEADLY_STEP = 16  -- yards between the points a walk is read at
local TILE = 1600 / 3   -- the walking grid's tiles (the GPS extension's Nav.lua)
local CELL = TILE / 4   -- the danger map's cells, a quarter tile a side
local ORIGIN = 32 * TILE
local WEAPON = 2        -- Enum.ItemClass.Weapon
-- The catalog's role bits (dev/tools/npc_catalog.py ROLES), in the groups
-- the filter offers; a creature with none is "other".
local ROLE_GROUP = { quest = 1, vendor = 2 + 256, trainer = 4, flight = 8, services = 16 + 32 + 64 + 128 }
-- Words for what a creature offers, matched as if in its title: English on
-- every client, the client's own beside them. Food, drink, ammo and
-- reagents are what a vendor sells. beside: a word read so only next to
-- one for who sells ("mana vendor"; "mana" alone is a name's word).
local SERVICES = {
    { bits = 2, en = "vendor vendors merchant seller sell sells buy shop", key = "NPC_WORDS_VENDOR" },
    { bits = 256, en = "repair", key = "NPC_WORDS_REPAIR" },
    { bits = 512, en = "food", key = "NPC_WORDS_FOOD" },
    { bits = 8192, en = "drink drinks water", key = "NPC_WORDS_DRINK" },
    { bits = 8192, en = "mana", key = "NPC_WORDS_MANA", beside = true },
    { bits = 1024, en = "ammo arrows bullets restock", key = "NPC_WORDS_AMMO" },
    { bits = 2048, en = "reagents restock", key = "NPC_WORDS_REAGENTS" },
    { bits = 8, en = "flight taxi", short = "fp fm", key = "NPC_WORDS_FLIGHT" },
    { bits = 16, en = "inn innkeeper", key = "NPC_WORDS_INN" },
    { bits = 32, en = "bank banker", key = "NPC_WORDS_BANK" },
    { bits = 64, en = "auction auctioneer", key = "NPC_WORDS_AUCTION" },
    { bits = 128, en = "stable", key = "NPC_WORDS_STABLE" },
    { bits = 4096, en = "class trainer", key = "NPC_WORDS_CLASS_TRAINER" },
    { bits = 4, en = "trainer trainers", key = "NPC_WORDS_TRAINER" },
}
-- A profession as typed finds its trainers by the craftsman their titles
-- name (Artisan Tailor, as the classic clients title them).
local CRAFTSMEN = {
    alchemy = "alchemist", blacksmithing = "blacksmith", enchanting = "enchanter", engineering = "engineer",
    herbalism = "herbalist", inscription = "scribe", jewelcrafting = "jewelcrafter",
    leatherworking = "leatherworker", mining = "miner", skinning = "skinner", tailoring = "tailor",
    cooking = "cook", fishing = "fisherman",
}
local function Craftsman(word)
    if #word < 4 then return nil end
    for craft, title in pairs(CRAFTSMEN) do
        if sfind(craft, word, 1, true) == 1 then return title end
    end
    return nil
end
-- Short words as players type them, each for the title words it stands for.
-- A row whose title holds those answers to the short word as typed (Row).
local SHORT_WORDS = {
    bm = "battlemaster", bs = "blacksmith", lw = "leatherwork", wm = "weapon master", pally = "paladin",
}
-- These start other words and names too: short only beside "trainer".
local SHORT_BESIDE_TRAINER = { fa = "first aid", war = "warrior" }
-- A trainer titled with a class's name (Hunter Trainer): no catalog role,
-- its title marked as shipped (classTitle, dev/tools/npc_plain.py).
local CLASS_TRAINER = 4096
local TRAINER = 4
-- "salt vendor", "buy salt": the word asks for who sells, it names no item.
local VENDOR = 2
local FAR = math.huge

-- The catalog as it ships (dev/tools/npc_plain.py), each part one string
-- read in place: per creature (index i) its record, kind and title; per
-- spot (index k) its map, place and spawns. Names are one text (names) and
-- its lowercase (low), a line per creature starting at At(at, i); the
-- English texts beside them on other clients (enNames, enLow, enAt).
local N = {
    n = nil,
    rec = "", spots = "", kinds = "", titleIdx = "",
    names = "", low = "", at = "", enNames = nil, enLow = nil, enAt = nil,
    titleName = {}, titleLow = {}, titleEnglish = {}, titleLowEnglish = {}, classTitle = {},
    spotCi = {}, spotWx = {}, spotWy = {}, planes = {}, mapNames = {},
    pois = setmetatable({}, { __mode = "v" }),
    hits = {}, top = {}, score = {}, words = {}, wordBits = {}, wordBeside = {}, wordCraft = {}, spot = {}, near = {}, retailEntrance = {},
    mark = {}, cand = {}, titleHit = {}, gen = 0, hitLow = {}, hitEn = {}, scan = {}, len = {},
    titleAt = "", titleCreatures = "", roleIds = {},
    -- Per role its creatures' spots by map (RoleSpots), made at the first ask;
    -- per kind one place they stand in for (iconOf), whose score they take.
    roleSpots = {}, iconOf = {},
    -- Per query word whether it names a service or title (wordRole) or a
    -- place (wordPlace); the places named and the maps of the chosen ones.
    -- asked: the kind the last search asked for whole (N.KindAsked).
    asked = {}, kindWords = {},
    wordRole = {}, wordPlace = {}, hadPlace = {}, placeHit = {}, placeWordsOf = {}, placeList = {}, placeWords = {}, askWords = {}, mapSet = {},
    -- What vendors sell: per item (index j) its names (goodsText, goodsLow,
    -- goodsAt; goodsEn* in English), weapon type and stock lists, per
    -- creature the list it sells (Sells).
    goodsN = nil, goodsText = "", goodsLow = "", goodsAt = "", goodsEnText = nil, goodsEnLow = nil, goodsEnAt = nil,
    goodsTypes = "", goodsListAt = "", goodsLists = "", sells = "", vendors = "",
    listHit = {}, itemScore = {}, matched = {}, sold = {}, goodsCand = {}, goodsSeen = {},
    -- Weapons: per type the client's name; soldType[j] when the query named
    -- the type, not the item.
    typeName = {}, typeLow = {}, typeScore = {}, soldType = {},
    -- The query's best item, and per creature whether only its stock matched.
    bestItem = nil, byItem = {},
    -- Set to an item's lowercase name while only its vendors are wanted (Sellers).
    sellersOnly = nil,
    ROLE_GROUPS = { "quest", "vendor", "trainer", "flight", "services", "other" },
    -- Reads the words extensions give creatures (EasyFind API MINOR 7).
    decoratorWords = true,
}
ns.Npcs = N
-- The catalog as EasyFind loaded it: GPS before 1.6.0 shipped its own and
-- writes it over ns.NPC_DATA as it loads.
N.data = ns.NPC_DATA

-- The lowercase texts and the English titles beside the client's own,
-- made at load: one string.lower costs less than reading a shipped copy.
do
    local data = N.data
    if data and data.names and data.titleName then
        data.namesLow = slower(data.names)
        data.goodsNamesLow = data.goodsNames and slower(data.goodsNames)
        data.localNamesLow = data.localNames and slower(data.localNames)
        data.localGoodsLow = data.localGoods and slower(data.localGoods)
        local english, own = data.titleName, data.localTitleName
        if own and #own == #english then
            local en, enLow = {}, {}
            for t = 1, #english do
                if english[t] ~= own[t] then en[t], enLow[t] = english[t], slower(english[t]) end
            end
            data.titleName, data.titleEnglish, data.titleLowEnglish = own, en, enLow
        end
        local low = {}
        for t = 1, #data.titleName do low[t] = slower(data.titleName[t]) end
        data.titleLow = low
    end
end

-- A creature's record: id (3 bytes), flags (1), display id (3), first
-- spot (3), spot count (2), each byte a plane over all creatures (it
-- ships at half the size). A spot's: map (2), x * GRID + y (3), spawns (2).
local REC, SPOT = 12, 7
local function U16(s, p)
    local a, b = sbyte(s, p, p + 1)
    return a + b * 256
end
local function U24(s, p)
    local a, b, c = sbyte(s, p, p + 2)
    return a + b * 256 + c * 65536
end
-- Entry i of a list of 3-byte numbers.
local function At(s, i)
    return U24(s, i * 3 - 2)
end
-- The starts of a newline-wrapped text's lines as 3-byte numbers, one past
-- the last line included: made here, not shipped (2026-10-27: the tables
-- weighed 1.6 MiB zipped over the clients and compress to nothing).
local function LineStarts(text)
    if not text then return nil end
    local out, n, p = {}, 0, 1
    while true do
        local q = sfind(text, "\n", p, true)
        if not q then break end
        local v = q + 1
        n = n + 1
        out[n] = schar(v % 256, mfloor(v / 256) % 256, mfloor(v / 65536))
        p = v
        if n % 2048 == 0 then SliceCheckpoint() end
    end
    return tconcat(out)
end
N.LineStarts = LineStarts

-- The tables made at login, in the idle slices, so the first query finds
-- them ready (a query before then makes them itself, once).
do
    local function Warm()
        local data = N.data
        if not data or N.n then return end
        local Utils = ns.Utils
        local run = Utils and Utils.RunSliced or function(fn) fn() end
        run(function()
            if N.n then return end
            data.nameAt = data.nameAt or LineStarts(data.names)
            data.localNameAt = data.localNameAt or LineStarts(data.localNames)
            data.goodsNameAt = data.goodsNameAt or LineStarts(data.goodsNames)
            data.localGoodsAt = data.localGoodsAt or LineStarts(data.localGoods)
        end, function() end, 4, "npc line starts")
    end
    N.Warm = Warm
    local f = CreateFrame("Frame")
    f:RegisterEvent("PLAYER_LOGIN")
    f:SetScript("OnEvent", function(self)
        self:UnregisterAllEvents()
        -- GPS before 1.6.0 wrote its own rows over these as it loaded.
        MapSearch.AppendNpcRows, MapSearch.NpcKindQuery = N.Append, N.KindQuery
        if ns.Utils and ns.Utils.SafeAfter then ns.Utils.SafeAfter(3, Warm) else Warm() end
    end)
end
-- Creature i's record field whose planes start at plane p.
local function Planes(p, width, i)
    local rec, n = N.rec, N.n
    local v, mul = 0, 1
    for b = p, p + width - 1 do
        v = v + sbyte(rec, b * n + i) * mul
        mul = mul * 256
    end
    return v
end
local Rec = {
    id = function(i) return Planes(0, 3, i) end,
    flags = function(i) return sbyte(N.rec, 3 * N.n + i) end,
    display = function(i) return Planes(4, 3, i) end,
    first = function(i) return Planes(7, 3, i) end,
    count = function(i) return Planes(10, 2, i) end,
}
local Spot = {
    map = function(k) return U16(N.spots, (k - 1) * SPOT + 1) end,
    xy = function(k) return U24(N.spots, (k - 1) * SPOT + 3) end,
    spawns = function(k) return U16(N.spots, (k - 1) * SPOT + 6) end,
}
-- Creature i's kind (type | expansion + 1 << 4 | roles << 8) and title.
local function Kind(i)
    return U24(N.kinds, i * 3 - 2)
end
local function Title(i)
    return U16(N.titleIdx, i * 2 - 1)
end
-- Its roles, with CLASS_TRAINER for a trainer whose title names a class.
local function Roles(i)
    local roles = mfloor(Kind(i) / 256)
    if band(roles, 4) ~= 0 and band(roles, CLASS_TRAINER) == 0 and N.classTitle[Title(i)] then
        roles = roles + CLASS_TRAINER
    end
    return roles
end
N.Rec, N.Spot, N.Kind, N.Title = Rec, Spot, Kind, Title

-- Creature i's lowest and highest level; nil where the catalog has none.
local function Level(i)
    local levels = N.levels
    local low = levels and sbyte(levels, i) or 0
    if low == 0 then return nil end
    return low, low + sbyte(levels, N.n + i)
end
N.Level = Level

-- A client format with its level taken as text, so a range fits it.
local function LevelText(format, low, high, ...)
    format = format:gsub("%%(%d?%$?)d", "%%%1s")
    return sformat(format, low == high and tostring(low) or low .. "-" .. high, ...)
end

local ELITE, RARE_ELITE, BOSS, RARE = 1, 2, 3, 4
local UNSPECIFIED = 10
-- What creature i is, for its row: "Level 33-34 Elite Beast", or its title
-- and level; nil when the catalog knows neither level nor type.
local function KindText(i, title)
    local low, high = Level(i)
    if title then
        return low and title .. ", " .. LevelText(ns.L["SOURCES_LEVEL_FMT"], low, high) or title
    end
    local typeID = Kind(i) % 16
    local typeName = typeID ~= UNSPECIFIED and N.data.types and N.data.types[typeID] or nil
    local rank = Rec.flags(i) % 8
    local elite = rank == ELITE or rank == RARE_ELITE
    local text
    if low and typeName then
        text = LevelText(elite and (_G["UNIT_TYPE_PLUS_LEVEL_TEMPLATE"] or "Level %d Elite %s")
            or _G["UNIT_TYPE_LEVEL_TEMPLATE"] or "Level %d %s", low, high, typeName)
    else
        text = low and LevelText(_G["UNIT_LEVEL_TEMPLATE"] or "Level %d", low, high) or typeName
        if text and elite then text = text .. ", " .. (_G["ELITE"] or "Elite") end
    end
    if not text then return nil end
    if rank == BOSS then text = text .. ", " .. (_G["BOSS"] or "Boss") end
    if rank == RARE or rank == RARE_ELITE then text = text .. ", " .. (_G["ITEM_QUALITY3_DESC"] or "Rare") end
    return text
end

-- Creature i's model: the catalog's, else one the game told us (MapSearch/NpcFaces.lua); nil for none.
local function Display(i)
    local display = Rec.display(i)
    if display ~= 0 then return display end
    return ns.NpcFaces and ns.NpcFaces.Known(Rec.id(i)) or nil
end

-- The line holding byte position p of a text whose n line starts are at.
local function LineAt(at, n, p)
    local lo, hi = 1, n
    while lo < hi do
        local mid = mfloor((lo + hi + 1) / 2)
        local a, b, c = sbyte(at, mid * 3 - 2, mid * 3)
        if a + b * 256 + c * 65536 <= p then lo = mid else hi = mid - 1 end
    end
    return lo
end

-- Line i of a text, its starts at.
local function Line(text, at, i)
    return ssub(text, At(at, i), At(at, i + 1) - 2)
end

local function Name(i)
    return Line(N.names, N.at, i)
end

-- Creature i's English name when the client shows another, else nil.
local function EnglishName(i)
    if not N.enNames then return nil end
    local en = Line(N.enNames, N.enAt, i)
    if en == "" or en == Name(i) then return nil end
    return en
end
N.Name = Name

-- A creature by its name in any case, for rows saved before they kept
-- the proper name and portrait: { name, npcID, displayID } or nil.
function N.ByName(name)
    if not name or name == "" then return nil end
    if not (N.Load and N.Load()) then return nil end
    local key = "\n" .. string.lower(name) .. "\n"
    local p, at = sfind(N.low, key, 1, true), N.at
    if not p and N.enLow then p, at = sfind(N.enLow, key, 1, true), N.enAt end
    if not p then return nil end
    local i = LineAt(at, N.n, p + 1)
    return { name = Name(i), npcID = Rec.id(i), displayID = Display(i) }
end

-- Every service word with its bits, from SERVICES and the locale; a short
-- one (fp) matched only whole.
local serviceWords
local function ServiceWords()
    if serviceWords then return serviceWords end
    serviceWords = {}
    for _, s in ipairs(SERVICES) do
        local seen = {}
        for w in sgmatch(slower(s.en .. " " .. (ns.L[s.key] or "")), "%S+") do
            if not seen[w] then
                seen[w] = true
                serviceWords[#serviceWords + 1] = { word = w, bits = s.bits, beside = s.beside }
            end
        end
        for w in sgmatch(s.short or "", "%S+") do
            serviceWords[#serviceWords + 1] = { word = w, bits = s.bits, whole = true }
        end
    end
    return serviceWords
end

-- Whether a typed word asks for service word s.
local function ServiceWordMatch(s, word)
    if s.whole then return s.word == word end
    return #word >= MIN_QUERY and sfind(s.word, word, 1, true) == 1
end

-- A word too short to look up, unless it is a service's own (fp).
local function TooShort(word)
    if #word >= MIN_QUERY then return false end
    for _, s in ipairs(ServiceWords()) do
        if s.whole and s.word == word then return false end
    end
    return true
end

-- A lowercase query with its short words spelled out as the titles are.
local function SpellOut(low)
    low = sgsub(SpreadBattlegrounds(low), "%S+", SHORT_WORDS)
    local short, trainer = false, false
    for word in sgmatch(low, "%S+") do
        if SHORT_BESIDE_TRAINER[word] then
            short = true
        else
            for _, s in ipairs(ServiceWords()) do
                if s.bits == TRAINER and ServiceWordMatch(s, word) then trainer = true break end
            end
        end
    end
    if short and trainer then low = sgsub(low, "%S+", SHORT_BESIDE_TRAINER) end
    return low
end

local function Unpack(s)
    local E = C_EncodingUtil
    local method = Enum and Enum.CompressionMethod and Enum.CompressionMethod.Deflate or 0
    return E.DecompressString(E.DecodeBase64(s), method)
end

-- The catalog's parts where they ship (dev/tools/npc_plain.py); N.n is set
-- only once all are in.
local function Bind()
    local data = N.data
    local rec, at = data and data.rec, data and (data.nameAt or LineStarts(data.names))
    if not (rec and at and data.spots and data.kinds and data.titleIdx and data.names and data.namesLow
            and data.titleAt and data.titleCreatures and data.titleName and data.titleLow) then
        N.n = 0
        return
    end
    -- Line starts that miss a creature would send MarkLines round forever.
    local count = mfloor(#rec / REC)
    if #at ~= (count + 1) * 3 then N.n = 0 return end
    N.rec, N.spots, N.kinds, N.titleIdx = rec, data.spots, data.kinds, data.titleIdx
    N.titleAt, N.titleCreatures = data.titleAt, data.titleCreatures
    -- Other clients: their merged names, English beside them.
    local own = data.localNames
    local ownAt = data.localNameAt or LineStarts(own)
    if own and ownAt and data.localNamesLow and #ownAt == #at then
        N.names, N.at, N.low = own, ownAt, data.localNamesLow
        N.enNames, N.enAt, N.enLow = data.names, at, data.namesLow
    else
        N.names, N.at, N.low = data.names, at, data.namesLow
    end
    N.levels = data.levels and #data.levels == count * 2 and data.levels or nil
    N.roleIds = data.roles or {}
    N.planes = data.planes or {}
    N.titleName, N.titleLow, N.classTitle = data.titleName, data.titleLow, data.classTitle or {}
    N.titleEnglish, N.titleLowEnglish = data.titleEnglish or {}, data.titleLowEnglish or {}
    N.sqLow, N.sqAt, N.sqEnLow, N.sqEnAt = nil, nil, nil, nil
    N.rolesHeld = nil
    N.n = count
end

local function Load()
    if not N.n then Bind() end
    return N.n > 0
end
N.Load = Load

-- What vendors sell (dev/tools/npc_layout.py): per item its names, weapon
-- type and stock lists, per creature the list it sells. Like Bind, sets
-- N.goodsN only once all are in.
local function LoadGoods()
    if N.goodsN then return N.goodsN > 0 end
    local data = N.data
    if not (data and data.goodsTypes and Load()) then N.goodsN = 0 return false end
    local types, text = data.goodsTypes, data.goodsNames
    local at = data.goodsNameAt or LineStarts(text)
    if not (data.goodsListAt and data.goodsLists and data.sells and data.vendors and text and at
            and data.goodsNamesLow) or #at ~= (#types + 1) * 3 then
        N.goodsN = 0
        return false
    end
    N.goodsTypes, N.goodsListAt, N.goodsLists = types, data.goodsListAt, data.goodsLists
    N.sells, N.vendors = data.sells, data.vendors
    local own = data.localGoods
    local ownAt = data.localGoodsAt or LineStarts(own)
    if own and ownAt and data.localGoodsLow and #ownAt == #at then
        N.goodsText, N.goodsAt, N.goodsLow = own, ownAt, data.localGoodsLow
        N.goodsEnText, N.goodsEnAt, N.goodsEnLow = text, at, data.goodsNamesLow
    else
        N.goodsText, N.goodsAt, N.goodsLow = text, at, data.goodsNamesLow
    end
    for _, t in ipairs(data.goodsTypeIds or {}) do
        local name = C_Item.GetItemSubClassInfo(WEAPON, t)
        N.typeName[t], N.typeLow[t] = name, name and name ~= "" and slower(name) or false
    end
    N.goodsN = #types
    return N.goodsN > 0
end
N.LoadGoods = LoadGoods

local function Ready()
    local ok = Load()
    LoadGoods()
    return ok
end

-- Item j's name, and in English when the client shows another.
local function GoodsName(j)
    return Line(N.goodsText, N.goodsAt, j)
end
N.GoodsName = GoodsName
local function GoodsEnglishLow(j)
    if not N.goodsEnText then return nil end
    local a, b = At(N.goodsEnAt, j), At(N.goodsEnAt, j + 1) - 2
    if ssub(N.goodsEnText, a, b) == GoodsName(j) then return nil end
    return ssub(N.goodsEnLow, a, b)
end

-- Item j's stock lists: offsets into goodsLists, past the last one.
local function ListSpan(j)
    return At(N.goodsListAt, j), At(N.goodsListAt, j + 1) - 1
end
local function ListOf(o)
    return U16(N.goodsLists, o * 2 + 1)
end

-- Creature i's stock list, nil when it sells nothing.
local function Sells(i)
    local l = U16(N.sells, i * 2 - 1)
    return l ~= 0 and l or nil
end

-- A query word that could name an item: not a place, not a word for who sells.
local function GoodsWord(w)
    return not N.wordPlace[w] and band(N.wordBits[w], VENDOR) == 0
end

-- Every role some creature of this client's catalog carries (retail's
-- marks no one as selling food or drink).
local function RolesHeld()
    local held = N.rolesHeld
    if held then return held end
    held = 0
    local kinds = N.kinds
    for i = 1, N.n do
        local _, k2, k3 = sbyte(kinds, i * 3 - 2, i * 3)
        held = bor(held, k2 + k3 * 256)
    end
    N.rolesHeld = held
    return held
end

-- Every word of the query in a name (low, or alt in English): 3 when the
-- name starts with the first, 2 when a word in it does, else 1; 0 when not.
local function WordsScore(low, alt)
    local words = N.words
    local score, first = 0, true
    for w = 1, #words do
        if GoodsWord(w) then
            local word = words[w]
            local at = sfind(low, word, 1, true)
            local altAt = alt and sfind(alt, word, 1, true)
            if not (at or altAt) then return 0 end
            if first then
                first = false
                local s, pos = at and low or alt, at or altAt
                if pos == 1 then score = 3
                elseif ssub(s, pos - 1, pos - 1) == " " then score = 2
                else score = 1 end
            end
        end
    end
    return score
end

-- Every line of a text holding word, by one find per line that does.
local function MarkLines(blob, at, n, word, mark)
    local p = sfind(blob, word, 1, true)
    while p do
        local i = LineAt(at, n, p)
        mark(i)
        p = sfind(blob, word, At(at, i + 1), true)
    end
end

local function MarkGoods(j)
    if N.goodsSeen[j] ~= N.gen then
        N.goodsSeen[j] = N.gen
        local cand = N.goodsCand
        cand[#cand + 1] = j
    end
end

-- Marks each stock list holding an item the query names with its best such
-- item (listHit[l] = j). False when no item matched.
local function MatchGoods()
    local listHit, itemScore, matched, soldType = N.listHit, N.itemScore, N.matched, N.soldType
    for m = #matched, 1, -1 do
        local a, b = ListSpan(matched[m])
        for o = a, b do listHit[ListOf(o)] = nil end
        itemScore[matched[m]] = nil
        soldType[matched[m]] = nil
        matched[m] = nil
    end
    N.bestItem = nil
    if not LoadGoods() then return false end
    local words = N.words
    local first
    for w = 1, #words do
        if GoodsWord(w) then
            first = words[w]
            break
        end
    end
    if not first then return false end
    -- Candidates: items whose name holds the first word, and the weapons
    -- of a type the query names; no other item can match.
    N.gen = N.gen + 1
    local cand = N.goodsCand
    for c = #cand, 1, -1 do cand[c] = nil end
    MarkLines(N.goodsLow, N.goodsAt, N.goodsN, first, MarkGoods)
    if N.goodsEnLow then MarkLines(N.goodsEnLow, N.goodsEnAt, N.goodsN, first, MarkGoods) end
    local typeScore, types = N.typeScore, N.goodsTypes
    for t, low in pairs(N.typeLow) do
        typeScore[t] = low and WordsScore(low) or 0
        if typeScore[t] > 0 then
            local byte = schar(t + 1)
            local j = sfind(types, byte, 1, true)
            while j do
                MarkGoods(j)
                j = sfind(types, byte, j + 1, true)
            end
        end
    end
    tsort(cand)
    for c = 1, #cand do
        local j = cand[c]
        local a, b = At(N.goodsAt, j), At(N.goodsAt, j + 1) - 2
        local s = WordsScore(ssub(N.goodsLow, a, b), GoodsEnglishLow(j))
        -- A weapon its type names better than its own name (a Shortbow for
        -- "bow"): it is sold as the type.
        local t = sbyte(types, j) - 1
        if t >= 0 and typeScore[t] > s then
            s = typeScore[t]
            soldType[j] = t
        end
        if s > 0 then
            itemScore[j] = s
            matched[#matched + 1] = j
            if not N.bestItem or s > itemScore[N.bestItem] then N.bestItem = j end
            local la, lb = ListSpan(j)
            for o = la, lb do
                local l = ListOf(o)
                local best = listHit[l]
                if not best or s > itemScore[best]
                    or (s == itemScore[best] and b - a < At(N.goodsAt, best + 1) - At(N.goodsAt, best) - 2) then
                    listHit[l] = j
                end
            end
        end
    end
    return #matched > 0
end

-- Instance map id -> its entrance, from the instance list.
local entrances
local function Entrance(id)
    if not entrances then
        entrances = {}
        for _, e in ipairs(ns.FOREVER_INSTANCES or {}) do
            if not entrances[e.id] then entrances[e.id] = e end
        end
    end
    return entrances[id]
end

-- Retail: an instance's entrance, from its journal page and the map
-- search's entrance list (once that list is built).
local function RetailEntrance(mapID)
    local kept = N.retailEntrance[mapID]
    if kept ~= nil then return kept or nil end
    local EJ = C_EncounterJournal
    if not (EJ and EJ.GetInstanceForGameMap and EJ_GetInstanceInfo and MapSearch.HasGlobalInstanceCache
            and MapSearch:HasGlobalInstanceCache()) then
        return nil
    end
    N.retailEntrance[mapID] = false
    local jid = EJ.GetInstanceForGameMap(mapID)
    local name = jid and EJ_GetInstanceInfo(jid)
    if not name then return nil end
    for _, e in ipairs(MapSearch:GetGlobalInstanceCache() or {}) do
        if e.name == name and e.entranceMapID and e.x then
            local found = { m = e.entranceMapID, x = e.x, y = e.y, n = name }
            N.retailEntrance[mapID] = found
            return found
        end
    end
    return nil
end

-- A spot's zone map, x and y; an instance spot is its entrance.
local function SpotPoint(k)
    local m = Spot.map(k)
    if m == 0 then
        local e
        -- The shipped entrances where a client has them (Forever, Era, TBC).
        if ns.Caps and ns.Caps.instanceTable then e = Entrance(Spot.xy(k)) else e = RetailEntrance(Spot.xy(k)) end
        if e then return e.m, e.x, e.y, e end
        return nil
    end
    local xy = Spot.xy(k)
    return m, mfloor(xy / GRID) / (GRID - 1), (xy % GRID) / (GRID - 1)
end

local function SpotWorld(k)
    local ci = N.spotCi[k]
    if ci == nil then
        ci = false
        local m, x, y, e = SpotPoint(k)
        -- Its map's plane as the catalog placed it (npc_planes.py): no
        -- client call per spot.
        local plane = m and not e and N.planes[m]
        if e and e.ci then
            ci, N.spotWx[k], N.spotWy[k] = e.ci, e.wx, e.wy
        elseif plane then
            ci, N.spotWx[k], N.spotWy[k] = plane[1], plane[2] + plane[3] * y, plane[4] + plane[5] * x
        elseif m and C_Map.GetWorldPosFromMapPos and CreateVector2D then
            local ok, c, pos = pcall(C_Map.GetWorldPosFromMapPos, m, CreateVector2D(x, y))
            if ok and pos then ci, N.spotWx[k], N.spotWy[k] = c, pos:GetXY() end
        end
        N.spotCi[k] = ci
    end
    return ci, N.spotWx[k], N.spotWy[k]
end

-- The scan's hot loops read the fields in place, as Rec, Spot, Title and
-- Kind do: a call per field was most of a broad word's scan.

-- Creature i's spots: the first and the last.
local function SpotRange(i)
    local rec, n = N.rec, N.n
    local first = sbyte(rec, 7 * n + i) + sbyte(rec, 8 * n + i) * 256 + sbyte(rec, 9 * n + i) * 65536
    return first, first + sbyte(rec, 10 * n + i) + sbyte(rec, 11 * n + i) * 256 - 1
end

-- Static places a creature of a role stands in for: retail's map icons of
-- a service carry no name ("Repair", "Innkeeper"), so the creature at the
-- icon is listed in its place, by name. 50 yd: the farthest an icon sat
-- from its creature over retail's icons of these kinds.
local STAND_IN = { repairvendor = 256, innkeeper = 16, stablemaster = 128, bank = 32, auctionhouse = 64 }
N.STAND_IN, N.STAND_IN_YARDS = STAND_IN, 50

-- A role's creatures' spots by map, made at the first ask.
local function RoleSpots(role)
    local byMap = N.roleSpots[role]
    if byMap then return byMap end
    byMap = {}
    local ids = N.roleIds[role] or ""
    for o = 1, #ids / 3 do
        local first, last = SpotRange(At(ids, o))
        for k = first, last do
            local m = Spot.map(k)
            if m ~= 0 then
                local list = byMap[m]
                if not list then
                    list = {}
                    byMap[m] = list
                end
                list[#list + 1] = k
            end
        end
    end
    N.roleSpots[role] = byMap
    return byMap
end

-- The nearest creature of a role to a place on map m, in yards squared;
-- nil where the catalog places none on m or has no plane for it.
local function NearestOfRole(role, m, px, py)
    local plane = m and px and py and Load() and N.planes[m]
    if not plane then return nil end
    local best
    local spots = RoleSpots(role)[m] or {}
    for s = 1, #spots do
        local _, x, y = SpotPoint(spots[s])
        local dx, dy = (y - py) * plane[3], (x - px) * plane[5]
        local d2 = dx * dx + dy * dy
        if not best or d2 < best then best = d2 end
    end
    return best
end

-- Whether a creature of the catalog stands at static place loc, of a kind
-- in STAND_IN: its own row then stands in for the place, and takes its
-- score (N.iconOf: one such place a kind). Kept on loc.
-- mapID: the map loc was read on, for a map's area icon that names none.
function N.StandsIn(loc, mapID)
    local stood = loc.stoodIn
    if stood ~= nil then return stood end
    local role = STAND_IN[loc.category]
    local d2 = role and NearestOfRole(role, loc.mapID or mapID, loc.x, loc.y)
    stood = d2 ~= nil and d2 <= N.STAND_IN_YARDS ^ 2
    if stood and not N.iconOf[loc.category] then N.iconOf[loc.category] = loc end
    loc.stoodIn = stood
    return stood
end

-- Dev probe: yards from loc to the nearest creature of its kind's role.
function N.StandInYards(loc, mapID)
    local role = STAND_IN[loc.category]
    local d2 = role and NearestOfRole(role, loc.mapID or mapID, loc.x, loc.y)
    return d2 and d2 ^ 0.5 or nil
end

-- An extension asking what EasyFind lists (API.HasRow, HasCreature):
-- the id of a creature so named, any case, with a spot on one of the
-- maps (a set), and whether an id is in the catalog. Thousands of asks
-- come at one load, so both read indexes, made in the idle slices for an
-- extension that will ask (API.WarmCreatureIndex) or by the first ask; each
-- is set only once whole.
-- Made at once in the first ask they held a retail frame 42 ms (2026-12-13).
local byLow, nextSame, byID
local function IndexNames()
    local names, same = {}, {}
    local low, at, tail = N.low, N.at, {}
    for i = 1, N.n do
        local name = ssub(low, At(at, i), At(at, i + 1) - 2)
        local first = names[name]
        if first then
            same[tail[first]] = i
            tail[first] = i
        else
            names[name], tail[i] = i, i
        end
        if i % 1024 == 0 then SliceCheckpoint() end
    end
    if not byLow then byLow, nextSame = names, same end
end

function N.NamedOn(name, maps)
    if not (type(name) == "string" and name ~= "" and Load()) then return nil end
    if not byLow then IndexNames() end
    local i = byLow[slower(name)]
    while i do
        local first, last = SpotRange(i)
        for k = first, last do
            local m = SpotPoint(k)
            if m and maps[m] then return Rec.id(i) end
        end
        i = nextSame[i]
    end
    return nil
end

-- The catalog index of a creature id, or nil.
local function IndexIDs()
    local ids = {}
    for i = 1, N.n do
        ids[Rec.id(i)] = i
        if i % 2048 == 0 then SliceCheckpoint() end
    end
    if not byID then byID = ids end
end

local function IndexOfID(npcID)
    if not byID then IndexIDs() end
    return byID[npcID]
end

function N.WarmIndexes()
    if not Load() then return end
    if not byLow then IndexNames() end
    if not byID then IndexIDs() end
end

function N.HasID(npcID)
    if not Load() then return false end
    return IndexOfID(npcID) ~= nil
end

-- A creature's model, for its face (the GPS's target tiles); nil when the
-- catalog lacks it or has none.
function N.DisplayOfID(npcID)
    if not Load() then return nil end
    local i = IndexOfID(npcID)
    return i and Display(i) or nil
end

-- A creature's name in the client's language; nil when the catalog lacks it.
function N.NameOfID(npcID)
    if not Load() then return nil end
    local i = IndexOfID(npcID)
    return i and Name(i) or nil
end

-- The words extensions give creatures (EasyFind API MINOR 7 decorator
-- words: "decor"): the ids holding one with word in it, and whether
-- creature i holds one.
local wordedIDs = {}
local function WordedIDs(word)
    local E = ns.Extensions
    if not (E and E.NpcsWithWord) then return nil end
    wipe(wordedIDs)
    E.NpcsWithWord(word, wordedIDs)
    return next(wordedIDs) and wordedIDs or nil
end

local function Worded(i, word)
    local E = ns.Extensions
    local words = E and E.NpcWords and E.NpcWords(Rec.id(i))
    for k = 1, words and #words or 0 do
        if sfind(words[k], word, 1, true) then return true end
    end
    return false
end

-- Whether creature i has a spot on the set's maps, within r2 of the
-- point (continent pci, px, py) when given.
local function Within(i, set, pci, px, py, r2)
    local spots = N.spots
    local first, last = SpotRange(i)
    for k = first, last do
        local p = (k - 1) * SPOT + 1
        local a, b = sbyte(spots, p, p + 1)
        if not set or set[a + b * 256] then
            if not r2 then return true end
            local ci, wx, wy = SpotWorld(k)
            if ci == pci and (wx - px) ^ 2 + (wy - py) ^ 2 <= r2 then return true end
        end
    end
    return false
end

-- The name (as the client shows it) of the creature with the English
-- title nearest (x, y) within r yards, skipping one that stands nearer a
-- spot of others ({ { wx, wy }, ... }: a tower's other docks); or nil.
function N.TitledNear(title, ci, x, y, r, others)
    if not Load() then return nil end
    local want = slower(title)
    local best, bestD
    for t = 1, #N.titleLow do
        if (N.titleLowEnglish[t] or N.titleLow[t]) == want then
            for o = At(N.titleAt, t) + 1, At(N.titleAt, t + 1) do
                local i = At(N.titleCreatures, o)
                local first, last = SpotRange(i)
                for k = first, last do
                    local sci, wx, wy = SpotWorld(k)
                    local d = sci == ci and wx and (wx - x) ^ 2 + (wy - y) ^ 2
                    if d and d <= r * r and (not bestD or d < bestD) then
                        local mine = true
                        for _, p in ipairs(others or {}) do
                            if (wx - p[1]) ^ 2 + (wy - p[2]) ^ 2 < d then mine = false end
                        end
                        if mine then best, bestD = i, d end
                    end
                end
            end
        end
    end
    return best and Name(best) or nil
end

-- The spot to show: of those on the set's maps (within r2 of the point
-- when given), the nearest to the point, else the one with the most spawns.
local function BestSpot(i, set, pci, px, py, r2)
    local best, bestD, most, mostN
    local spots = N.spots
    local first, last = SpotRange(i)
    for k = first, last do
        local p = (k - 1) * SPOT + 1
        local a, b = sbyte(spots, p, p + 1)
        if not set or set[a + b * 256] then
            local d
            if pci then
                local ci, wx, wy = SpotWorld(k)
                if ci == pci then d = (wx - px) ^ 2 + (wy - py) ^ 2 end
            end
            if not r2 or (d and d <= r2) then
                if d and (not bestD or d < bestD) then best, bestD = k, d end
                local s1, s2 = sbyte(spots, p + 5, p + 6)
                local spawns = s1 + s2 * 256
                if not most or spawns > mostN then most, mostN = k, spawns end
            end
        end
    end
    return best or most
end

-- Of creature i's spots on the set's maps, the one a stop at adds the
-- least to the way (along: world spot to seconds, nil off the way), and
-- those seconds; nil when none is along it.
local function AlongSpot(i, set, along)
    local best, bestSec
    local first = Rec.first(i)
    for k = first, first + Rec.count(i) - 1 do
        if not set or set[Spot.map(k)] then
            local ci, wx, wy = SpotWorld(k)
            local sec = ci and along(ci, wx, wy)
            if sec and (not bestSec or sec < bestSec) then best, bestSec = k, sec end
        end
    end
    return best, bestSec
end

local function PlayerWorld()
    local m = C_Map.GetBestMapForUnit("player")
    if not m then return nil end
    local ok, pos = pcall(C_Map.GetPlayerMapPosition, m, "player")
    if not (ok and pos) then return nil end
    local ok2, ci, wp = pcall(C_Map.GetWorldPosFromMapPos, m, pos)
    if not (ok2 and wp) then return nil end
    return ci, wp:GetXY()
end

-- A creature by its id at the spot its search row shows (the nearest to
-- the player, else the most seen): { name, npcID, displayID, mapID, x, y,
-- category } or nil. A unit menu's Directions take it as typing the name
-- and its GPS button would.
function N.SpotOfID(npcID)
    if not (npcID and Load()) then return nil end
    local i = IndexOfID(npcID)
    if not i then return nil end
    local pci, px, py = PlayerWorld()
    local k = BestSpot(i, nil, pci, px, py)
    local m, x, y
    if k then m, x, y = SpotPoint(k) end
    if not m then return nil end
    return { name = Name(i), npcID = Rec.id(i), displayID = Display(i),
             mapID = m, x = x, y = y, category = "npc" }
end

local function MapName(m)
    local name = N.mapNames[m]
    if name == nil then
        local info = C_Map.GetMapInfo(m)
        name = info and info.name or false
        N.mapNames[m] = name
    end
    return name or nil
end

-- Per creature line holding word, where its first hit sits: one find per
-- such line. A find per candidate ran on to the next hit anywhere in the
-- text, the whole text for a service word (repair) few names hold.
local function LineHits(blob, at, n, word, into)
    local p = sfind(blob, word, 1, true)
    while p do
        local i = LineAt(at, n, p)
        into[i] = p
        p = sfind(blob, word, At(at, i + 1), true)
    end
end

-- The names with their spaces and apostrophes out (rothide for Rot Hide,
-- jeneu for Je'neu), with their line starts: made on the first word typed joined, kept with the catalog. Kept
-- only once whole: LineStarts yields, and a search cancelled there left the
-- names without their starts for every later one.
local function Joined()
    if N.sqAt == nil then
        local sqLow = (N.low:gsub("[ ']", ""))
        local sqAt = LineStarts(sqLow)
        local sqEnLow, sqEnAt
        if N.enLow then
            sqEnLow = (N.enLow:gsub("[ ']", ""))
            sqEnAt = LineStarts(sqEnLow)
        end
        N.sqLow, N.sqAt, N.sqEnLow, N.sqEnAt = sqLow, sqAt, sqEnLow, sqEnAt
    end
    return N.sqLow, N.sqAt, N.sqEnLow, N.sqEnAt
end

-- A word's line hits in both texts. One that hits nothing as typed is
-- looked for in the names with their spaces and apostrophes out, and set at its line's
-- start when the name begins so, else just inside it.
local joinedHits = {}
local function WordHits(word, low, en)
    LineHits(N.low, N.at, N.n, word, low)
    if N.enLow then LineHits(N.enLow, N.enAt, N.n, word, en) end
    if next(low) or next(en) then return end
    local sqLow, sqAt, sqEnLow, sqEnAt = Joined()
    wipe(joinedHits)
    LineHits(sqLow, sqAt, N.n, word, joinedHits)
    for i, p in pairs(joinedHits) do low[i] = At(N.at, i) + (p == At(sqAt, i) and 0 or 1) end
    if sqEnLow then
        wipe(joinedHits)
        LineHits(sqEnLow, sqEnAt, N.n, word, joinedHits)
        for i, p in pairs(joinedHits) do en[i] = At(N.enAt, i) + (p == At(sqEnAt, i) and 0 or 1) end
    end
end

-- Whether one creature's name, in either language, holds every word of
-- the query, the words read as places too.
local function NamedByAll()
    local words, hitLow, hitEn = N.words, N.hitLow, N.hitEn
    for w = 1, #words do
        local low, en = hitLow[w], hitEn[w]
        if low then wipe(low) else low = {}; hitLow[w] = low end
        if en then wipe(en) else en = {}; hitEn[w] = en end
        WordHits(words[w], low, en)
    end
    for _, first in ipairs({ hitLow[1], hitEn[1] }) do
        for i in pairs(first) do
            local all = true
            for w = 2, #words do
                if not (hitLow[w][i] or hitEn[w][i]) then all = false break end
            end
            if all then return true end
        end
    end
    return false
end

-- The query words' line hits in both texts (hitLow[w], hitEn[w]).
local function MarkWordHits()
    local words, wordPlace = N.words, N.wordPlace
    for w = 1, #words do
        local low, en = N.hitLow[w], N.hitEn[w]
        if low then wipe(low) else low = {}; N.hitLow[w] = low end
        if en then wipe(en) else en = {}; N.hitEn[w] = en end
        if not wordPlace[w] then WordHits(words[w], low, en) end
    end
end

-- How well creature i matches the query words: 3 the name starts with
-- the first word, 2 a word of the name does, 1 anywhere or by what it
-- offers; 0 no match.
local function Score(i)
    local words, wordPlace, low, at, enLow, enAt = N.words, N.wordPlace, N.low, N.at, N.enLow, N.enAt
    local wordBits, hitLow, hitEn, allService = N.wordBits, N.hitLow, N.hitEn, N.allService
    -- Title(i) and Roles(i), read in place.
    local t1, t2 = sbyte(N.titleIdx, i * 2 - 1, i * 2)
    local t = t1 + t2 * 256
    local _, k2, k3 = sbyte(N.kinds, i * 3 - 2, i * 3)
    local roles = k2 + k3 * 256
    if band(roles, 4) ~= 0 and band(roles, CLASS_TRAINER) == 0 and N.classTitle[t] then
        roles = roles + CLASS_TRAINER
    end
    local tlow, tAlt = N.titleLow[t], N.titleLowEnglish[t]
    local score, first = 0, true
    for w = 1, #words do
        if not wordPlace[w] then
            local word = words[w]
            -- Every word names a service (repair, inn): who offers it, not a
            -- name holding the word (Repaired Bomber above every repairer).
            if allService and band(roles, wordBits[w]) == 0 then return 0 end
            local p, blob, lines = hitLow[w][i], low, at
            if not p and enLow then p, blob, lines = hitEn[w][i], enLow, enAt end
            local craft = N.wordCraft[w]
            if not p and not (tlow and sfind(tlow, word, 1, true)) and not (tAlt and sfind(tAlt, word, 1, true))
                and not (craft and ((tlow and sfind(tlow, craft, 1, true)) or (tAlt and sfind(tAlt, craft, 1, true))))
                and band(roles, wordBits[w]) == 0 and not Worded(i, word) then
                return 0
            end
            if first then
                first = false
                local a1, a2, a3
                if p then a1, a2, a3 = sbyte(lines, i * 3 - 2, i * 3) end
                if p and p == a1 + a2 * 256 + a3 * 65536 then score = 3
                elseif p and sbyte(blob, p - 1) == 32 then score = 2
                else score = 1 end
            end
        end
    end
    return score
end

-- Equal matches nearest first, then the shorter name, then catalog order.
local function HitLess(a, b)
    local sa, sb = N.score[a], N.score[b]
    if sa ~= sb then return sa > sb end
    local na, nb = N.near[a], N.near[b]
    if na ~= nb then return na < nb end
    local la, lb = N.len[a], N.len[b]
    if la ~= lb then return la < lb end
    return a < b
end

-- The best MAX_ROWS of n hits in order at the front: picked, not all
-- sorted (a broad word, "ven", has 1766).
local function TopRows(hits, n)
    local top, k = N.top, 0
    for j = 1, n do
        local h = hits[j]
        if k < MAX_ROWS or HitLess(h, top[k]) then
            if k < MAX_ROWS then k = k + 1 end
            local p = k
            while p > 1 and HitLess(h, top[p - 1]) do
                top[p] = top[p - 1]
                p = p - 1
            end
            top[p] = h
        end
    end
    for j = 1, k do hits[j] = top[j] end
end

local function Row(i, k)
    local m, x, y, e = SpotPoint(k)
    if not m then return nil end
    local poi = N.pois[i]
    if not poi then
        -- Keywords: the title, and the English name and title on other
        -- clients, which the map search's own scoring reads.
        local keywords = {}
        local t = Title(i)
        if N.titleName[t] and N.titleName[t] ~= "" then keywords[#keywords + 1] = N.titleName[t] end
        local english = EnglishName(i)
        if english then keywords[#keywords + 1] = english end
        if N.titleEnglish[t] then keywords[#keywords + 1] = N.titleEnglish[t] end
        local roles = Roles(i)
        for _, s in ipairs(ServiceWords()) do
            if band(roles, s.bits) ~= 0 then keywords[#keywords + 1] = s.word end
        end
        -- A craftsman's title answers to its profession too, as the map
        -- search scores every word ("tailoring trainer": Expert Tailor).
        local low = N.titleLowEnglish[t] or N.titleLow[t]
        if low then
            for craft, title in pairs(CRAFTSMEN) do
                local p = sfind(low, title, 1, true)
                if p and (p == 1 or not sfind(ssub(low, p - 1, p - 1), "%a")) then
                    keywords[#keywords + 1] = craft
                    break
                end
            end
            for short, title in pairs(SHORT_WORDS) do
                if sfind(low, title, 1, true) then keywords[#keywords + 1] = short end
            end
            if band(roles, TRAINER) ~= 0 then
                for short, title in pairs(SHORT_BESIDE_TRAINER) do
                    if sfind(low, title, 1, true) then keywords[#keywords + 1] = short end
                end
            end
        end
        local title = N.titleName[t]
        title = title and title ~= "" and title or nil
        poi = { name = Name(i), category = "npc", isStatic = true, npcID = Rec.id(i), catalog = true,
                displayID = Display(i),
                -- What it is ("Journeyman Enchanter"), for the row's subtext.
                npcTitle = title,
                npcKind = KindText(i, title),
                keywords = #keywords > 0 and keywords or nil }
        poi.levelLow, poi.levelHigh = Level(i)
        poi.baseKeywords = poi.keywords
        -- The kinds of place it stands in for (a set): "repair" lifts it as
        -- it lifted the icons.
        for category, role in pairs(STAND_IN) do
            if band(roles, role) ~= 0 then
                poi.standsFor = poi.standsFor or {}
                poi.standsFor[category] = true
            end
        end
        PreparePOI(poi)
        N.pois[i] = poi
    end
    -- Found by what it sells or where: the item (or weapon type) and the
    -- place words typed ride along as keywords so the map search's own
    -- scoring keeps the row; the item is the row's note too.
    local j = N.sold[i] or nil
    local t = j and N.soldType[j]
    local soldName = j and (t and N.typeName[t] or GoodsName(j)) or nil
    -- Found by its stock alone: scored as the query's best item, its title
    -- left out, as every such vendor is, so the nearest leads (not a "Staff
    -- & Mace Merchant" across the world for quarter staff).
    local scoredAs = N.byItem[i] and N.bestItem or nil
    local placeKey, askKey = N.placeKey, N.askKey
    if poi.soldName ~= soldName or poi.placeKey ~= placeKey or poi.askKey ~= askKey or poi.scoredAs ~= scoredAs then
        poi.soldName, poi.placeKey, poi.askKey, poi.scoredAs = soldName, placeKey, askKey, scoredAs
        local keywords = poi.baseKeywords
        if soldName or placeKey or askKey then
            keywords = {}
            local item = scoredAs or j
            if item then
                local it = N.soldType[item]
                keywords[1] = it and N.typeName[it] or GoodsName(item)
                if not it then keywords[2] = GoodsEnglishLow(item) end
            end
            -- The place words and the words for who sells ("vendor") typed
            -- ride along too: the map search scores every word.
            for w = 1, #N.words do
                if N.wordPlace[w] or (askKey and band(N.wordBits[w], VENDOR) ~= 0) then
                    keywords[#keywords + 1] = N.words[w]
                end
            end
            if not scoredAs then
                for w = 1, #(poi.baseKeywords or {}) do keywords[#keywords + 1] = poi.baseKeywords[w] end
            end
        end
        poi.keywords, poi.kwLower, poi.searchMask = keywords, nil, nil
        poi.matchNote = soldName and sformat(ns.L["NPC_SELLS"] or "Sells %s", soldName) or nil
        PreparePOI(poi)
    end
    poi.mapID, poi.coordMapID, poi.x, poi.y = m, m, x, y
    poi.zoneName = e and e.n or MapName(m)
    poi.score, poi.duplicateKey, poi.allInstances = nil, nil, nil
    return poi
end

-- A creature's row by its id at that spot, as its search row shows it,
-- with nothing a last search left on it (what it sells); nil when the
-- catalog lacks it.
function N.RowOfID(npcID)
    if not (npcID and Load()) then return nil end
    local i = IndexOfID(npcID)
    if not i then return nil end
    local pci, px, py = PlayerWorld()
    local k = BestSpot(i, nil, pci, px, py)
    local poi = k and Row(i, k)
    if not poi then return nil end
    local row = {}
    for key, v in pairs(poi) do row[key] = v end
    row.soldName, row.matchNote, row.scoredAs, row.keywords = nil, nil, nil, poi.baseKeywords
    return row
end

-- "level 33-34, Elite" for a line about the creature of that id, or nil.
function N.LevelNote(npcID)
    if not (npcID and Load()) then return nil end
    local i = IndexOfID(npcID)
    local low, high
    if i then low, high = Level(i) end
    if not low then return nil end
    local text, rank = LevelText(ns.L["SOURCES_LEVEL_FMT"], low, high), Rec.flags(i) % 8
    if rank == ELITE or rank == RARE_ELITE then text = text .. ", " .. (_G["ELITE"] or "Elite") end
    return text
end

-- Whether creature npcID is no friend of the player's side: one to fight.
function N.Fights(npcID)
    if not (npcID and Load()) then return false end
    local i = IndexOfID(npcID)
    if not i then return false end
    local horde = UnitFactionGroup and UnitFactionGroup("player") == "Horde"
    return mfloor(Rec.flags(i) / (horde and 32 or 8)) % 4 ~= 0
end

-- Whether creature i passes the NPC filters (EasyFind.db.npcFilters):
-- per facet a table where false leaves that value out, missing keeps it.
-- type[id], expansion[id] (-1: unknown), role[group], reaction[0 friendly,
-- 1 neutral, 2 hostile] to the player's faction.
local function Passes(i, f, horde)
    local kind = Kind(i)
    if f.type and f.type[kind % 16] == false then return false end
    if f.expansion and f.expansion[mfloor(kind / 16) % 16 - 1] == false then return false end
    local roleF = f.role
    if roleF then
        local roles = mfloor(kind / 256)
        if roles == 0 then
            if roleF.other == false then return false end
        else
            local any = false
            for group, bits in pairs(ROLE_GROUP) do
                if roleF[group] ~= false and band(roles, bits) ~= 0 then
                    any = true
                    break
                end
            end
            if not any then return false end
        end
    end
    if f.reaction and f.reaction[mfloor(Rec.flags(i) / (horde and 32 or 8)) % 4] == false then return false end
    return true
end

-- Marks creature i a candidate once per query.
local function Mark(i)
    if N.mark[i] ~= N.gen then
        N.mark[i] = N.gen
        local cand = N.cand
        cand[#cand + 1] = i
    end
end

-- Whether a word of low starts with word (hill in razor hill).
local function WordStarts(low, word)
    local p = sfind(low, word, 1, true)
    while p do
        if p == 1 or sbyte(low, p - 1) == 32 then return true end
        p = sfind(low, word, p + 1, true)
    end
    return false
end

local function HasWord(low, word)
    local p = sfind(low, word, 1, true)
    while p do
        local after = sbyte(low, p + #word)
        if (p == 1 or sbyte(low, p - 1) == 32) and (not after or after == 32) then return true end
        p = sfind(low, word, p + 1, true)
    end
    return false
end

-- Whether a title's word starts with word, in either language.
local function TitleWord(word)
    local titleLow, titleLowEnglish = N.titleLow, N.titleLowEnglish
    for t = 1, #titleLow do
        if WordStarts(titleLow[t], word) or (titleLowEnglish[t] and WordStarts(titleLowEnglish[t], word)) then
            return true
        end
    end
    return false
end

-- One title holding every word (alterac valley battlemaster): its
-- creatures are meant wherever they stand, though some words name a place.
local function TitledByAll()
    local words, titleLow, titleLowEnglish = N.words, N.titleLow, N.titleLowEnglish
    for t = 1, #titleLow do
        local low, en, all = titleLow[t], titleLowEnglish[t], true
        for w = 1, #words do
            if not (WordStarts(low, words[w]) or (en and WordStarts(en, words[w]))) then
                all = false
                break
            end
        end
        if all then return true end
    end
    return false
end

-- Whether every word of query names a service or starts a word of a title
-- (repair, inn, hunter trainer): a kind of creature asked for, not one.
function N.KindQuery(query)
    if not Ready() then return false end
    local any, sellerAsked, needsSeller = false, false, false
    for word in sgmatch(SpellOut(slower(query)), "%S+") do
        if TooShort(word) then return false end
        local kind = TitleWord(word)
        local plain, beside = false, false
        for _, s in ipairs(ServiceWords()) do
            if ServiceWordMatch(s, word) then
                if s.beside then beside = true else plain = true end
                if band(s.bits, VENDOR) ~= 0 then sellerAsked = true end
            end
        end
        if not (kind or plain or beside) then return false end
        if beside and not (kind or plain) then needsSeller = true end
        any = true
    end
    return any and (sellerAsked or not needsSeller)
end

-- The towns (each inn by area id: EasyFind's own MapSearch/Areas*.lua, the
-- GPS extension's where a client has none here), as places a word can
-- name; retail has none.
local towns
local function Towns()
    if towns then return towns end
    towns = {}
    local own = ns.MapAreas and ns.MapAreas.binds
    local binds = own and next(own) and own or (ns.GPSData and ns.GPSData.binds)
    if not (binds and C_Map.GetAreaInfo) then return towns end
    for area, p in pairs(binds) do
        local ok, name = pcall(C_Map.GetAreaInfo, area)
        if ok and name and p.ci then
            towns[#towns + 1] = { town = true, name = name, low = slower(name), ci = p.ci, wx = p.wx, wy = p.wy }
        end
    end
    return towns
end

-- Map m and every map inside it (a zone's cities) into set.
local descendants = {}
local function AddMaps(set, m)
    set[m] = true
    local kids = descendants[m]
    if not kids then
        kids = {}
        local ok, list = pcall(C_Map.GetMapChildrenInfo, m, nil, true)
        for _, c in ipairs(ok and list or {}) do kids[#kids + 1] = c.mapID end
        descendants[m] = kids
    end
    for _, c in ipairs(kids) do set[c] = true end
end

local function Named(place, w)
    local hit, wordsOf = N.placeHit, N.placeWordsOf
    if not hit[place] then
        N.placeList[#N.placeList + 1] = place
        hit[place], wordsOf[place] = 0, 0
    end
    hit[place], wordsOf[place] = hit[place] + 1, bor(wordsOf[place], lshift(1, w - 1))
end

-- The place the words beside the service and title words name (org
-- repair, inn barrens, razor hill inn): the one named by the most words,
-- a town over a zone. N.wordPlace marks the words taken; the zones' maps
-- fill N.mapSet, a town comes back. Nothing when every word named one.
local function Places()
    local words, wordRole, wordPlace, wordBits = N.words, N.wordRole, N.wordPlace, N.wordBits
    local hit, wordsOf, list, mapSet = N.placeHit, N.placeWordsOf, N.placeList, N.mapSet
    wipe(hit)
    wipe(wordsOf)
    wipe(mapSet)
    for p = #list, 1, -1 do list[p] = nil end
    local placeWords = 0
    for w = 1, #words do
        local word = words[w]
        -- A title's word (Guardian of Feralas) names a place by a whole word.
        local titled = wordRole[w] and wordBits[w] == 0
        if not wordRole[w] or titled then
            local named = false
            local prefix = #word >= 4 and not titled
            for _, t in ipairs(Towns()) do
                if t.low == word or (prefix and WordStarts(t.low, word)) or (titled and HasWord(t.low, word)) then
                    Named(t, w)
                    named = true
                end
            end
            local zones = MapSearch.ZonesNamed and MapSearch:ZonesNamed(word)
            for z = 1, zones and #zones or 0 do
                if not titled or HasWord(zones[z].nameLower or "", word) then
                    Named(zones[z], w)
                    named = true
                end
            end
            if named then placeWords = placeWords + 1 end
        end
    end
    if placeWords == 0 or placeWords == #words then return nil end
    local most = 0
    for p = 1, #list do
        if hit[list[p]] > most then most = hit[list[p]] end
    end
    local town, mask
    for p = 1, #list do
        local place = list[p]
        if hit[place] == most and place.town then
            town = place
            break
        end
    end
    if town then
        mask = wordsOf[town]
    else
        mask = 0
        for p = 1, #list do
            local place = list[p]
            if hit[place] == most then
                AddMaps(mapSet, place.mapID)
                mask = bor(mask, wordsOf[place])
                -- The rest of the zone's name typed too (the barrens, thousand needles).
                for w = 1, #words do
                    if not wordRole[w] and HasWord(place.nameLower or "", words[w]) then
                        mask = bor(mask, lshift(1, w - 1))
                    end
                end
            end
        end
    end
    -- The zone's name alone: no place asked for, nothing left to name a creature.
    local every = lshift(1, #words) - 1
    if band(mask, every) == every then
        wipe(mapSet)
        return nil
    end
    for w = 1, #words do wordPlace[w] = band(mask, lshift(1, w - 1)) ~= 0 or nil end
    return town, true
end

-- The one place the search's place words chose (a town, or the single
-- zone named by the most words) and its map; nothing for several zones.
local function PlaceAsked(town)
    if town then return town.name end
    local list, hit, most = N.placeList, N.placeHit, 0
    for p = 1, #list do
        if hit[list[p]] > most then most = hit[list[p]] end
    end
    local one
    for p = 1, #list do
        local place = list[p]
        if hit[place] == most and not place.town then
            if one then return nil end
            one = place
        end
    end
    if one then return one.name, one.mapID end
    return nil
end

-- A search for a kind of creature, not one by name: every word a service,
-- a title's or the place's, or who sells a thing asked with a seller's
-- word. N.asked then holds its creatures' count, their one title, the
-- kind's words as typed and the place, for a row standing for them all.
local function NoteKind(query, n, town, placed, narrowedTo, goods, askKey)
    local asked = N.asked
    asked.query = nil
    if n < 2 or n > KIND_MAX then return end
    local words, wordRole, wordPlace, wordBits = N.words, N.wordRole, N.wordPlace, N.wordBits
    local sells = goods and askKey ~= nil
    local list = N.kindWords
    for w = #list, 1, -1 do list[w] = nil end
    for w = 1, #words do
        if sells then
            if not wordPlace[w] and band(wordBits[w], VENDOR) == 0 then list[#list + 1] = words[w] end
        elseif wordRole[w] and not wordPlace[w] then
            list[#list + 1] = words[w]
        elseif not wordPlace[w] then
            return
        end
    end
    if #list == 0 then return end
    local hits, title = N.hits, nil
    if not sells then
        title = Title(hits[1])
        for j = 2, n do
            if Title(hits[j]) ~= title then
                title = nil
                break
            end
        end
    end
    local name = title and N.titleName[title]
    asked.title = name ~= "" and name or nil
    asked.words, asked.sells, asked.n = tconcat(list, " "), sells or nil, n
    asked.place, asked.mapID = nil, nil
    if placed then
        asked.place, asked.mapID = PlaceAsked(town)
        asked.place = asked.place or N.placeKey
    elseif narrowedTo then
        asked.place, asked.mapID = MapName(narrowedTo), narrowedTo
    end
    asked.near = narrowedTo
    asked.query = slower(query)
end

-- Marks the creatures carrying a title hit or one of bits, from the lists
-- per title and per role, in creature order as a scan of all would.
local function MarkTitlesAndRoles(titleHit, bits)
    local scan, lists = N.scan, 0
    for c = #scan, 1, -1 do scan[c] = nil end
    local titleAt, titleCreatures = N.titleAt, N.titleCreatures
    local sn = 0
    for t = 1, #N.titleLow do
        if titleHit[t] then
            for o = At(titleAt, t) + 1, At(titleAt, t + 1) do
                local a, b, c = sbyte(titleCreatures, o * 3 - 2, o * 3)
                sn = sn + 1
                scan[sn] = a + b * 256 + c * 65536
            end
            lists = lists + 1
        end
    end
    local role = 1
    while role <= bits do
        if band(bits, role) ~= 0 then
            local ids = N.roleIds[role] or ""
            for o = 1, #ids / 3 do
                local a, b, c = sbyte(ids, o * 3 - 2, o * 3)
                sn = sn + 1
                scan[sn] = a + b * 256 + c * 65536
            end
            lists = lists + 1
            if role == CLASS_TRAINER then
                for t = 1, #N.titleLow do
                    if N.classTitle[t] then
                        for o = At(titleAt, t) + 1, At(titleAt, t + 1) do
                            local i = At(titleCreatures, o)
                            if band(mfloor(Kind(i) / 256), 4) ~= 0 then
                                sn = sn + 1
                                scan[sn] = i
                            end
                        end
                        lists = lists + 1
                    end
                end
            end
        end
        role = role * 2
    end
    if lists > 1 then tsort(scan) end
    for c = 1, #scan do
        Mark(scan[c])
        if c % 512 == 0 then SliceCheckpoint() end
    end
end

-- Scores the candidates, keeping those within the set's maps or r2 of the
-- point, passing the filters and serving the player: hits, in no order.
-- Whether item j is the one named, in either language.
local function GoodsNamed(j, low)
    return ssub(N.goodsLow, At(N.goodsAt, j), At(N.goodsAt, j + 1) - 2) == low or GoodsEnglishLow(j) == low
end

local function Keep(set, pci, px, py, r2, goods, f, horde, service)
    local cand, hits, score = N.cand, N.hits, N.score
    local listHit, sold, len, at = N.listHit, N.sold, N.len, N.at
    local n = 0
    for c = 1, #cand do
        local i = cand[c]
        local s = Score(i)
        -- What it sells that the query names, when a word of the item starts
        -- with it (not "bow" inside Rainbow Fin Albacore): its match when
        -- nothing else matched, else a note beside its name.
        local l = goods and Sells(i)
        local j = l and listHit[l] or false
        if j and N.itemScore[j] < 2 then j = false end
        if j and N.sellersOnly and not GoodsNamed(j, N.sellersOnly) then j = false end
        local byItem = false
        -- Among who offers a service, a seller of an item named so stands
        -- level with them (the nearest first, not it), and only where the
        -- catalog marks no one with the service.
        if s == 0 and j and (not N.allService or N.itemsServe) then
            s, byItem = N.allService and 1 or N.itemScore[N.bestItem], true
        end
        if s > 0 and (set or r2) and not Within(i, set, pci, px, py, r2) then s = 0 end
        if s > 0 and f and not Passes(i, f, horde) then s = 0 end
        if s > 0 and (service or byItem) and mfloor(sbyte(N.rec, 3 * N.n + i) / (horde and 32 or 8)) % 4 == 2 then
            s = 0
        end
        if s > 0 then
            n = n + 1
            hits[n] = i
            score[i] = s
            sold[i] = j
            local a1, a2, a3, b1, b2, b3 = sbyte(at, i * 3 - 2, i * 3 + 3)
            len[i] = (b1 + b2 * 256 + b3 * 65536) - (a1 + a2 * 256 + a3 * 65536)
            N.byItem[i] = byItem
        end
        if c % 256 == 0 then SliceCheckpoint() end
    end
    for j = #hits, n + 1, -1 do hits[j] = nil end
    return n
end

-- Whether an item sold is named by every word of the query, the words read
-- as places too (simple wood is the item, not simple goods in a town
-- named Wood...): each word starts a word of its name, in either language.
-- The goods match is left as it was found.
local function ItemNamedByAll()
    local words, wordPlace, had = N.words, N.wordPlace, N.hadPlace
    for w = 1, #words do had[w], wordPlace[w] = wordPlace[w], nil end
    local named = false
    if MatchGoods() then
        local matched = N.matched
        for m = 1, #matched do
            local j = matched[m]
            local low = ssub(N.goodsLow, At(N.goodsAt, j), At(N.goodsAt, j + 1) - 2)
            local en = GoodsEnglishLow(j)
            local all = true
            for w = 1, #words do
                if GoodsWord(w) and not (WordStarts(low, words[w]) or (en and WordStarts(en, words[w]))) then
                    all = false
                    break
                end
            end
            if all then named = true break end
        end
    end
    for w = 1, #words do wordPlace[w] = had[w] end
    if not named then MatchGoods() end
    return named
end

-- Appends the creatures matching query to out (map POIs). onlyMap keeps
-- those standing on that map; nearMap (the player's) does so for a query
-- of services alone (repair, inn), everywhere when that map has none. A
-- zone or town typed beside the services narrows to it (org repair,
-- auberdine inn). along (world spot to seconds, nil off the way): only
-- those along a route, each at its spot least out of the way. True when
-- more matched than were handed over.
function N.Append(out, nameSet, query, onlyMap, nearMap, along, levelLow, levelHigh)
    local spelled = query and SpellOut(slower(query))
    if not spelled or TooShort(spelled) then return false end
    -- A route's along-the-way search waits for the catalog; typing never.
    if along then Load() end
    if not Ready() then return false end
    local words, wordBits, wordRole, wordPlace = N.words, N.wordBits, N.wordRole, N.wordPlace
    for w = #words, 1, -1 do words[w], wordRole[w], wordPlace[w] = nil, nil, nil end
    for word in sgmatch(spelled, "%S+") do words[#words + 1] = word end
    if #words == 0 then return false end
    -- A word naming a service: only creatures that will serve the player.
    local service, allService, sellerAsked = false, true, false
    local wordBeside = N.wordBeside
    for w = 1, #words do
        local bits, beside = 0, 0
        for _, s in ipairs(ServiceWords()) do
            if ServiceWordMatch(s, words[w]) then
                if s.beside then beside = bor(beside, s.bits) else bits = bor(bits, s.bits) end
            end
        end
        wordBits[w], wordBeside[w] = bits, beside
        if band(bits, VENDOR) ~= 0 then sellerAsked = true end
    end
    for w = 1, #words do
        local bits = sellerAsked and bor(wordBits[w], wordBeside[w]) or wordBits[w]
        wordBits[w] = bits
        N.wordCraft[w] = Craftsman(words[w])
        if bits ~= 0 then service = true else allService = false end
        -- A word an extension gives creatures ("decor") names a kind of
        -- creature, as a title word does, never a place.
        wordRole[w] = bits ~= 0 or (not ZONE_ABBREVIATIONS[words[w]] and TitleWord(words[w]))
            or (#words[w] >= MIN_QUERY and WordedIDs(words[w]) ~= nil)
    end
    N.allService = service and allService
    -- A service the catalog marks its sellers with is theirs alone: "water"
    -- is who sells drinks, never who sells a Snapvine Watermelon. Where it
    -- marks none (retail's food and drink), an item named so stands in.
    N.itemsServe = false
    if N.allService then
        local held = RolesHeld()
        for w = 1, #words do
            if band(wordBits[w], VENDOR) == 0 and band(held, wordBits[w]) == 0 then N.itemsServe = true end
        end
    end
    -- Only an item's vendors wanted: no place read, no creature named like it.
    local sellers = N.sellersOnly
    local town, placed = nil, false
    if not sellers then town, placed = Places() end
    local goods = MatchGoods()
    if placed then
        -- A plain name word beside the place (org thrall), or a creature or
        -- item named by every word, the place's too (greater dusk is the
        -- Greater Duskbat, not the vendors of greater goods in Duskwood;
        -- simple wood the item, not a town): no place meant.
        local plain = NamedByAll() or ItemNamedByAll() or TitledByAll()
        for w = 1, #words do
            if plain or not (wordPlace[w] or wordRole[w] or goods) then
                placed, town = false, nil
                wipe(N.mapSet)
                for v = 1, #words do wordPlace[v] = nil end
                goods = MatchGoods()
                break
            end
        end
    end
    local placeKey
    if placed then
        local list = N.placeWords
        for p = #list, 1, -1 do list[p] = nil end
        for w = 1, #words do
            if wordPlace[w] then list[#list + 1] = words[w] end
        end
        placeKey = tconcat(list, " ")
    end
    N.placeKey = placeKey
    -- The words asking for who sells ("salt vendor", "buy salt").
    local askKey
    if goods then
        local list = N.askWords
        for p = #list, 1, -1 do list[p] = nil end
        for w = 1, #words do
            if band(wordBits[w], VENDOR) ~= 0 then list[#list + 1] = words[w] end
        end
        if #list > 0 then askKey = tconcat(list, " ") end
    end
    N.askKey = askKey
    local f = EasyFind.db and EasyFind.db.npcFilters
    local horde = UnitFactionGroup and UnitFactionGroup("player") == "Horde"
    -- Candidates: the creatures whose name, English name or title holds
    -- the longest word, those offering its service, and the vendors when
    -- an item matched; the rest can match nothing. Scoring runs on these.
    N.gen = N.gen + 1
    local cand = N.cand
    for c = #cand, 1, -1 do cand[c] = nil end
    local lw
    for w = 1, #words do
        if not wordPlace[w] and (not lw or #words[w] > #words[lw]) then lw = w end
    end
    local longest = words[lw]
    if not sellers then
        MarkLines(N.low, N.at, N.n, longest, Mark)
        if N.enLow then MarkLines(N.enLow, N.enAt, N.n, longest, Mark) end
        -- Typed joined (rothide): the names with their spaces out hold it.
        if #cand == 0 then
            local sqLow, sqAt, sqEnLow, sqEnAt = Joined()
            MarkLines(sqLow, sqAt, N.n, longest, Mark)
            if sqEnLow then MarkLines(sqEnLow, sqEnAt, N.n, longest, Mark) end
        end
        local titleHit, anyTitle, craft = N.titleHit, false, N.wordCraft[lw]
        for t = 1, #N.titleLow do
            local hit = sfind(N.titleLow[t], longest, 1, true)
                or (N.titleLowEnglish[t] and sfind(N.titleLowEnglish[t], longest, 1, true))
                or (craft and (sfind(N.titleLow[t], craft, 1, true)
                    or (N.titleLowEnglish[t] and sfind(N.titleLowEnglish[t], craft, 1, true))))
            titleHit[t] = hit and true or nil
            if hit then anyTitle = true end
        end
        local bits = wordBits[lw]
        if anyTitle or bits ~= 0 then MarkTitlesAndRoles(titleHit, bits) end
        local worded = WordedIDs(longest)
        if worded then
            for npcID in pairs(worded) do
                local i = IndexOfID(npcID)
                if i then Mark(i) end
            end
        end
    end
    if goods then
        local vendors = N.vendors
        for o = 1, #vendors / 3 do Mark(At(vendors, o)) end
    end
    -- Where to look: around the town's inn, on the zones named, on the
    -- caller's map, or on the player's own map (and its cities) for
    -- services alone; the nearest of equal matches first.
    local set, r2, nearOnly
    local pci, px, py
    local mapSet = N.mapSet
    if town then
        pci, px, py, r2 = town.ci, town.wx, town.wy, TOWN_RADIUS2
    else
        pci, px, py = PlayerWorld()
        if next(mapSet) then
            set = mapSet
        elseif onlyMap then
            mapSet[onlyMap] = true
            set = mapSet
        elseif allService and nearMap then
            AddMaps(mapSet, nearMap)
            set, nearOnly = mapSet, true
        end
    end
    MarkWordHits()
    local n = Keep(set, pci, px, py, r2, goods, f, horde, service)
    if n == 0 and nearOnly then
        wipe(mapSet)
        set = nil
        n = Keep(nil, pci, px, py, nil, goods, f, horde, service)
    end
    if n == 0 then return false end
    local hits, spot, near = N.hits, N.spot, N.near
    -- A typed level range: only its creatures compete for the rows.
    if levelLow then
        local kept = 0
        for j = 1, n do
            local low, high = Level(hits[j])
            if low and low <= levelHigh and high >= levelLow then
                kept = kept + 1
                hits[kept] = hits[j]
            end
        end
        for j = n, kept + 1, -1 do hits[j] = nil end
        n = kept
        if n == 0 then return false end
    end
    if along then
        local kept = 0
        for j = 1, n do
            local i = hits[j]
            local k, sec = AlongSpot(i, set, along)
            if k then
                kept = kept + 1
                hits[kept], spot[i], near[i] = i, k, sec
            end
        end
        for j = n, kept + 1, -1 do hits[j] = nil end
        n = kept
        if n == 0 then return false end
    else
        -- Every hit's distance, so equal matches come nearest first: an
        -- item's few sellers too, which the sources page shows as they come.
        for j = 1, n do
            if j % 256 == 0 then SliceCheckpoint() end
            local i = hits[j]
            local k = BestSpot(i, set, pci, px, py, r2)
            spot[i], near[i] = k, FAR
            if k and pci then
                local ci, wx, wy = SpotWorld(k)
                if ci == pci then near[i] = (wx - px) ^ 2 + (wy - py) ^ 2 end
            end
        end
    end
    if not along and not sellers then
        NoteKind(query, n, town, placed, nearOnly and set and nearMap or nil, goods, askKey)
    end
    -- N.Every's pass keeps every hit; the search the best MAX_ROWS.
    local rows = n
    if not N.uncut then
        TopRows(hits, n)
        rows = mmin(n, MAX_ROWS)
    end
    for j = 1, rows do
        if j % 16 == 0 then SliceCheckpoint() end
        local i = hits[j]
        local k = spot[i] or BestSpot(i, set, pci, px, py, r2)
        local poi = k and Row(i, k)
        if poi and not (nameSet and nameSet[poi.nameLower]) then out[#out + 1] = poi end
    end
    return n > MAX_ROWS
end

-- The vendors of one item, nearest first, appended to out: the item's
-- name as the query, read as goods alone.
function N.Sellers(out, name)
    N.sellersOnly = slower(name)
    -- Append's checkpoints never pause under this pcall: no yield crosses it,
    -- and a page asking in a sliced run past its slice died there, empty.
    local ok, err = ns.Utils.Unsliced(pcall, N.Append, out, nil, name)
    N.sellersOnly = nil
    if not ok then error(err, 0) end
    return out
end

-- The kind of creature the search of query asked for whole (flight
-- master, org repair, salt vendor), nil for any other: n of them, title
-- the one they share, words as typed, place and mapID where one was
-- named or the search kept to the player's map (near), sells for an
-- item's vendors.
function N.KindAsked(query)
    local asked = N.asked
    return query ~= nil and asked.query == slower(query) and asked or nil
end

-- Every creature a search finds, past the rows it lists; near: the
-- player's map a search for services alone keeps to.
function N.Every(query, near)
    local out = {}
    N.uncut = true
    local ok, err = ns.Utils.Unsliced(pcall, N.Append, out, nil, query, nil, near)
    N.uncut = nil
    if not ok then error(err, 0) end
    return out
end

-- Every item a vendor sells, armor too (dev/tools/npc_catalog.py
-- pack_wares): read on the first ask into each vendor's list and where
-- each list starts; a list's ids are read when asked for.
local wareList, wareAt, wareText

local function Varint(s, p)
    local v, mul = 0, 1
    while true do
        local b = sbyte(s, p)
        p = p + 1
        if b < 128 then return v + b * mul, p end
        v, mul = v + (b - 128) * mul, mul * 128
    end
end

local function LoadWares()
    if wareList ~= nil then return wareList ~= false end
    local s = N.data and N.data.wares
    if not s then
        wareList = false
        return false
    end
    wareList, wareAt, wareText = {}, {}, s
    local count, p = Varint(s, 1)
    local id = 0
    for _ = 1, count do
        local d, list
        d, p = Varint(s, p)
        list, p = Varint(s, p)
        id = id + d
        wareList[id] = list + 1
    end
    count, p = Varint(s, p)
    for k = 1, count do
        wareAt[k] = p
        local items
        items, p = Varint(s, p)
        for _ = 1, items do p = select(2, Varint(s, p)) end
    end
    return true
end

-- How many items creature npcID sells; nil when none is known.
function N.WareCount(npcID)
    if not (npcID and LoadWares()) then return nil end
    local list = wareList[npcID]
    return list and (Varint(wareText, wareAt[list])) or nil
end

-- The item ids creature npcID sells, lowest first; nil when it sells
-- nothing this catalog knows.
function N.Wares(npcID)
    if not (npcID and LoadWares()) then return nil end
    local list = wareList[npcID]
    if not list then return nil end
    local items, p = Varint(wareText, wareAt[list])
    local out, id = {}, 0
    for k = 1, items do
        local d
        d, p = Varint(wareText, p)
        id = id + d
        out[k] = id
    end
    return out
end

-- Every item a vendor sells whom the faction may deal with, to one such
-- vendor: { [itemID] = npcID } (the sources gear action).
function N.SoldItems(horde)
    if not (Load() and LoadWares()) then return {} end
    local out = {}
    for npcID, list in pairs(wareList) do
        local i = IndexOfID(npcID)
        if i and mfloor(Rec.flags(i) / (horde and 32 or 8)) % 4 ~= 2 then
            local items, p = Varint(wareText, wareAt[list])
            local id = 0
            for _ = 1, items do
                local d
                d, p = Varint(wareText, p)
                id = id + d
                if not out[id] then out[id] = npcID end
            end
        end
    end
    return out
end

-- What the filter menu offers: the creature types by id with the client's
-- names, and the expansions this catalog holds (-1: unknown), in order.
function N.FilterChoices()
    if not Load() then return nil end
    local data, types = N.data, {}
    local names = data.types or {}
    for _, id in ipairs(data.kindTypes or {}) do
        if names[id] then types[#types + 1] = { id = id, name = names[id] } end
    end
    tsort(types, function(a, b) return a.name < b.name end)
    local list = {}
    for _, e in ipairs(data.kindExpansions or {}) do list[#list + 1] = e end
    tsort(list, function(a, b) return (a < 0 and 99 or a) < (b < 0 and 99 or b) end)
    return { types = types, expansions = list }
end

-- The danger map's cell under a world point: its column * 256 + its row.
local function CellOf(x, y)
    return mfloor((ORIGIN - y) / CELL) * 256 + mfloor((ORIGIN - x) / CELL)
end
N.CellOf = CellOf

local function Reader(s)
    local pos = 1
    return function()
        local v, mul = 0, 1
        while true do
            local b = sbyte(s, pos)
            pos = pos + 1
            if b < 128 then return v + b * mul end
            v = v + (b - 128) * mul
            mul = mul * 128
        end
    end
end

-- Each danger cell's threat to a faction, decoded once: the level from
-- which its hostile creatures stop being one. { [continent] = { [cell] =
-- level } }, or nil without the catalog's danger map.
function N.Threats(faction)
    local data = N.data
    if not (data and data.danger) then return nil end
    local horde = faction == "Horde"
    if N.threats and N.threatsHorde == horde then return N.threats end
    local set = {}
    for ci, blob in pairs(data.danger) do
        local ok, raw = pcall(Unpack, blob)
        if ok and raw then
            local u = Reader(raw)
            local cells, last = {}, 0
            for _ = 1, u() do
                last = last + u()
                local alliance, hordeLevel = u(), u()
                local level = horde and hordeLevel or alliance
                if level > 0 then cells[last] = level end
            end
            set[ci] = cells
        end
    end
    N.threats, N.threatsHorde = set, horde
    return set
end

-- The danger cells guards hostile to this faction stand or walk in, any
-- level: they come in numbers and call for help. { [continent] = { [cell]
-- = true } }, or nil without the catalog's guard map. Drawn and warned
-- of, never walked around.
function N.Guards(faction)
    local data = N.data
    if not (data and data.guards) then return nil end
    local bit = faction == "Horde" and 2 or 1
    if N.guardCells and N.guardBit == bit then return N.guardCells end
    local set = {}
    for ci, blob in pairs(data.guards) do
        local ok, raw = pcall(Unpack, blob)
        if ok and raw then
            local u = Reader(raw)
            local cells, last = {}, 0
            for _ = 1, u() do
                last = last + u()
                if mfloor(u() / bit) % 2 == 1 then cells[last] = true end
            end
            set[ci] = cells
        end
    end
    N.guardCells, N.guardBit = set, bit
    return set
end

-- The walking tiles a character of this level and faction goes around:
-- those with a cell whose hostile creatures con orange or red to it
-- (DANGER_LEVELS or more above). { [continent] = { [tile] = true } }, or nil.
function N.DangerTiles(level, faction)
    local threats = level and N.Threats(faction)
    if not threats then return nil end
    local key = level .. (faction or "")
    if N.dangerKey == key then return N.dangerSet end
    local set = {}
    for ci, cells in pairs(threats) do
        local out = {}
        for cell, at in pairs(cells) do
            if at >= level + DANGER_LEVELS then out[mfloor(cell / 1024) * 64 + mfloor(cell % 256 / 4)] = true end
        end
        set[ci] = out
    end
    N.dangerKey, N.dangerSet = key, set
    return set
end

-- Where a walk on continent ci crosses ground whose hostile creatures con
-- red to a character of this level or worse, or its enemies' guards: yards
-- along it as runs { from, to, ... } (n of them); skull and guard, how far
-- along each is first met (sx, sy; gx, gy). Kept on the walk for its level;
-- nil without the catalog's danger map.
-- The highest creature level that belongs to the zone a world spot lies
-- in: a cell straddling a zone border carries the neighbour's creatures
-- (Darkshore's east edge reads as Felwood), no threat on this side. nil
-- when the client cannot say.
local function ZoneLevelCap(ci, wx, wy)
    if not (C_Map and C_Map.GetMapPosFromWorldPos and C_Map.GetMapLevels and CreateVector2D) then return nil end
    local ok, m = pcall(C_Map.GetMapPosFromWorldPos, ci, CreateVector2D(wx, wy))
    if not (ok and m) then return nil end
    local lok, _, maxLevel = pcall(C_Map.GetMapLevels, m)
    if lok and type(maxLevel) == "number" and maxLevel > 0 then return maxLevel + ZONE_LEVELS end
    return nil
end

function N.DeadlyAlong(path, ci, level, faction)
    local threats = level and N.Threats(faction)
    local cells = threats and threats[ci]
    if not (cells and path and path.pts) then return nil end
    local guarded = N.Guards(faction)
    guarded = guarded and guarded[ci]
    local d = path.deadly
    if d and d.level == level and d.ci == ci and d.faction == faction then return d end
    d = { level = level, ci = ci, faction = faction, n = 0 }
    local red, skull = level + RED_LEVELS, level + SKULL_LEVELS
    local pts, cum = path.pts, path.cum
    local cap = ZoneLevelCap(ci, pts[#pts - 1], pts[#pts])
    local inside = false
    for v = 1, #pts / 2 - 1 do
        local ax, ay = pts[2 * v - 1], pts[2 * v]
        local dx, dy = pts[2 * v + 1] - ax, pts[2 * v + 2] - ay
        local len = cum[v + 1] - cum[v]
        local k = mmax(1, mceil(len / DEADLY_STEP))
        for j = 0, k - 1 do
            local t = (j + 0.5) / k
            local cell = CellOf(ax + dx * t, ay + dy * t)
            local at = cells[cell] or 0
            if cap and at > cap then at = 0 end
            local guard = guarded and guarded[cell]
            if guard and not d.guard then
                d.guard, d.gx, d.gy = cum[v] + len * j / k, ax + dx * j / k, ay + dy * j / k
            end
            if (at >= red or guard == true) ~= inside then
                inside = not inside
                d.n = d.n + 1
                d[d.n] = cum[v] + len * j / k
            end
            if at >= skull and not d.skull then
                d.skull, d.sx, d.sy = cum[v] + len * j / k, ax + dx * j / k, ay + dy * j / k
            end
        end
    end
    if inside then
        d.n = d.n + 1
        d[d.n] = path.len
    end
    path.deadly = d
    return d
end

MapSearch.AppendNpcRows = N.Append
MapSearch.NpcKindQuery = N.KindQuery
