local _, ns = ...
local Database = ns.Database
local SearchText = ns.SearchText

local slower = SearchText.Normalize
local sfind, ssub = string.find, string.sub
local bband = bit.band
local GetItemInfoInstant = C_Item and C_Item.GetItemInfoInstant or _G.GetItemInfoInstant

-- Instances as players name them, by the client's own name in lower case
-- (a wing's prefix and a leading "the" are dropped on lookup).
local INSTANCE_ABBRS = {
    ["ragefire chasm"]    = {"rfc"},
    ["wailing caverns"]   = {"wc"},
    ["deadmines"]         = {"dm", "vc"},
    ["shadowfang keep"]   = {"sfk"},
    ["blackfathom deeps"] = {"bfd"},
    ["stormwind stockade"] = {"stocks", "stockades", "stockade"},
    ["stockade"]          = {"stocks", "stockades"},
    ["gnomeregan"]        = {"gnomer"},
    ["razorfen kraul"]    = {"rfk"},
    ["razorfen downs"]    = {"rfd"},
    ["scarlet monastery"] = {"sm"},
    ["scarlet halls"]     = {"sm"},
    ["uldaman"]           = {"ulda"},
    ["zul'farrak"]        = {"zf"},
    ["maraudon"]          = {"mara"},
    ["sunken temple"]     = {"st"},
    ["temple of atal'hakkar"] = {"st", "sunken temple"},
    ["blackrock depths"]  = {"brd"},
    ["blackrock spire"]   = {"brs", "lbrs", "ubrs"},
    ["lower blackrock spire"] = {"lbrs", "brs"},
    ["upper blackrock spire"] = {"ubrs", "brs"},
    ["dire maul"]         = {"dm"},
    ["stratholme"]        = {"strat", "strath"},
    ["scholomance"]       = {"scholo"},
    ["molten core"]       = {"mc"},
    ["onyxia's lair"]     = {"ony", "onyxia"},
    ["blackwing lair"]    = {"bwl"},
    ["zul'gurub"]         = {"zg"},
    ["ruins of ahn'qiraj"] = {"aq", "aq20"},
    ["ahn'qiraj temple"]  = {"aq", "aq40"},
    ["temple of ahn'qiraj"] = {"aq", "aq40"},
    ["naxxramas"]         = {"nax", "naxx"},
    ["ruins of lordaeron"] = {"rol"},
    ["ramparts"]          = {"ramps", "hfr"},
    ["hellfire ramparts"] = {"ramps", "hfr", "ramparts"},
    ["blood furnace"]     = {"bf", "furnace"},
    ["shattered halls"]   = {"sh", "shh"},
    ["slave pens"]        = {"sp"},
    ["underbog"]          = {"ub"},
    ["steamvault"]        = {"sv"},
    ["mana-tombs"]        = {"mt", "tombs"},
    ["auchenai crypts"]   = {"ac", "crypts"},
    ["sethekk halls"]     = {"seth", "sethekk"},
    ["shadow labyrinth"]  = {"sl", "slabs", "slab"},
    ["mechanar"]          = {"mech"},
    ["botanica"]          = {"bot"},
    ["arcatraz"]          = {"arc"},
    ["escape from durnholde"] = {"oh", "ohf", "durnholde", "hillsbrad"},
    ["old hillsbrad foothills"] = {"oh", "ohf", "durnholde", "hillsbrad"},
    ["opening of the dark portal"] = {"bm", "morass"},
    ["black morass"]      = {"bm", "morass"},
    ["magister's terrace"] = {"mgt", "mrt", "terrace"},
    ["magisters' terrace"] = {"mgt", "mrt", "terrace"},
    ["karazhan"]          = {"kara", "kz"},
    ["gruul's lair"]      = {"gruul", "gl"},
    ["magtheridon's lair"] = {"mag", "maggy"},
    ["serpentshrine cavern"] = {"ssc"},
    ["tempest keep"]      = {"tk", "eye"},
    ["the eye"]           = {"tk", "eye"},
    ["hyjal summit"]      = {"mh", "hyjal"},
    ["battle for mount hyjal"] = {"mh", "hyjal"},
    ["black temple"]      = {"bt"},
    ["zul'aman"]          = {"za"},
    ["sunwell plateau"]   = {"swp", "sunwell"},
    ["the sunwell"]       = {"swp", "sunwell"},
    ["icecrown citadel"]  = {"icc"},
}
ns.INSTANCE_ABBRS = INSTANCE_ABBRS

-- Another language's instance names answer to the English short names: each
-- instance the clients list by id (ns.FOREVER_INSTANCES, English names) gets
-- its name in the client's language once, from the game ("bwl" for
-- Pechschwingenhort).
local localizedDone = false
local function AddLocalizedNames()
    local list, ZoneText = ns.FOREVER_INSTANCES, GetRealZoneText
    if not (list and ZoneText) then return end
    localizedDone = true
    for _, inst in ipairs(list) do
        local abbrs = inst.n and INSTANCE_ABBRS[slower(inst.n)]
        local name = abbrs and ZoneText(inst.id)
        local loc = type(name) == "string" and name ~= "" and slower(name)
        if abbrs and loc and not INSTANCE_ABBRS[loc] then INSTANCE_ABBRS[loc] = abbrs end
    end
end

function Database.InstanceAbbrs(instLower)
    if not instLower then return nil end
    if not localizedDone then AddLocalizedNames() end
    local hit = INSTANCE_ABBRS[instLower]
    if hit then return hit end
    local bare = (instLower:gsub("^the ", ""))
    local tail = instLower:match(":%s*(.+)$")
    local tailBare = tail and (tail:gsub("^the ", ""))
    return INSTANCE_ABBRS[bare] or (tail and INSTANCE_ABBRS[tail]) or (tailBare and INSTANCE_ABBRS[tailBare]) or nil
end

-- A lower-case word list naming an instance answers to its short names
-- too: a dungeon's quest row ("blackfathom deeps") to "bfd quest".
function Database.AddInstanceAbbrs(words)
    local n = #words
    for i = 1, n do
        local abbrs = Database.InstanceAbbrs(words[i])
        for a = 1, abbrs and #abbrs or 0 do
            local abbr, have = abbrs[a], false
            for k = 1, #words do
                if words[k] == abbr then have = true break end
            end
            if not have then words[#words + 1] = abbr end
        end
    end
    return words
end

-- A boss's wing as players say it, with the instance's shorthand joined
-- on ("smgy"), by the boss's name in lower case.
local SM_GY, SM_LIB, SM_ARM, SM_CATH = {"gy", "graveyard", "smgy"}, {"lib", "library", "smlib"},
    {"arm", "armory", "smarm"}, {"cath", "cathedral", "smcath"}
local DM_E, DM_W, DM_N = {"east", "dme"}, {"west", "dmw"}, {"north", "dmn", "tribute"}
local BRS_L, BRS_U = {"lower", "lbrs"}, {"upper", "ubrs"}
local STRAT_LIVE, STRAT_DEAD = {"live", "stratlive"}, {"dead", "ud", "undead", "stratud", "stratdead"}
local BOSS_WING_WORDS = {
    ["interrogator vishas"] = SM_GY, ["bloodmage thalnos"] = SM_GY, ["ironspine"] = SM_GY,
    ["azshir the sleepless"] = SM_GY, ["fallen champion"] = SM_GY,
    ["houndmaster loksey"] = SM_LIB, ["arcanist doan"] = SM_LIB,
    ["herod"] = SM_ARM,
    ["high inquisitor fairbanks"] = SM_CATH, ["scarlet commander mograine"] = SM_CATH,
    ["high inquisitor whitemane"] = SM_CATH,
    ["pusillin"] = DM_E, ["zevrim thornhoof"] = DM_E, ["hydrospawn"] = DM_E, ["lethtendris"] = DM_E,
    ["alzzin the wildshaper"] = DM_E,
    ["tendris warpwood"] = DM_W, ["illyanna ravenoak"] = DM_W, ["magister kalendris"] = DM_W,
    ["immol'thar"] = DM_W, ["prince tortheldrin"] = DM_W, ["lord hel'nurath"] = DM_W, ["tsu'zee"] = DM_W,
    ["guard mol'dar"] = DM_N, ["stomper kreeg"] = DM_N, ["guard fengus"] = DM_N, ["guard slip'kik"] = DM_N,
    ["captain kromcrush"] = DM_N, ["cho'rush the observer"] = DM_N, ["king gordok"] = DM_N,
    ["highlord omokk"] = BRS_L, ["shadow hunter vosh'gajin"] = BRS_L, ["war master voone"] = BRS_L,
    ["mother smolderweb"] = BRS_L, ["urok doomhowl"] = BRS_L, ["quartermaster zigris"] = BRS_L,
    ["halycon"] = BRS_L, ["gizrul the slavener"] = BRS_L, ["overlord wyrmthalak"] = BRS_L,
    ["bannok grimaxe"] = BRS_L, ["crystal fang"] = BRS_L, ["ghok bashguud"] = BRS_L, ["mor grayhoof"] = BRS_L,
    ["burning felguard"] = BRS_L, ["spirestone butcher"] = BRS_L, ["spirestone battle lord"] = BRS_L,
    ["spirestone lord magus"] = BRS_L,
    ["pyroguard emberseer"] = BRS_U, ["solakar flamewreath"] = BRS_U, ["goraluk anvilcrack"] = BRS_U,
    ["warchief rend blackhand"] = BRS_U, ["gyth"] = BRS_U, ["the beast"] = BRS_U, ["general drakkisath"] = BRS_U,
    ["lord valthalak"] = BRS_U, ["jed runewatcher"] = BRS_U,
    ["the unforgiven"] = STRAT_LIVE, ["timmy the cruel"] = STRAT_LIVE, ["malor the zealous"] = STRAT_LIVE,
    ["commander malor"] = STRAT_LIVE, ["cannon master willey"] = STRAT_LIVE, ["willey hopebreaker"] = STRAT_LIVE,
    ["archivist galford"] = STRAT_LIVE, ["instructor galford"] = STRAT_LIVE, ["balnazzar"] = STRAT_LIVE,
    ["hearthsinger forresten"] = STRAT_LIVE, ["fras siabi"] = STRAT_LIVE, ["postmaster malown"] = STRAT_LIVE,
    ["nerub'enkan"] = STRAT_DEAD, ["baroness anastari"] = STRAT_DEAD, ["maleki the pallid"] = STRAT_DEAD,
    ["magistrate barthilas"] = STRAT_DEAD, ["ramstein the gorger"] = STRAT_DEAD, ["baron rivendare"] = STRAT_DEAD,
    ["lord aurius rivendare"] = STRAT_DEAD, ["black guard swordsmith"] = STRAT_DEAD, ["stonespine"] = STRAT_DEAD,
}
Database.BOSS_WING_WORDS = BOSS_WING_WORDS

-- A wing's words by its first ("arm"): the shipped trash names wings so.
local WING_WORDS = {}
for _, words in pairs(BOSS_WING_WORDS) do WING_WORDS[words[1]] = words end
Database.WING_WORDS = WING_WORDS

-- The words a query names an instance by: every shorthand and wing word,
-- the instance names and boss names the client ships or the journal gave.
local SMALL_WORDS = { ["the"] = true, ["of"] = true, ["and"] = true, ["for"] = true }
local instanceWordLookup
-- Words a boss's name shares with places, classes and armor ("master",
-- "priest") are not the boss: "flight master" loaded the loot list (Cannon
-- Master Willey) and held the bar for it. Creatures' titles stay out: they
-- hold bosses' own names ("gruul", "illidan").
local EverydayWords
local function AddInstanceWords(phrase, isBoss)
    if type(phrase) ~= "string" then return end
    local everyday = isBoss and EverydayWords()
    for w in slower(phrase):gmatch("[%a']+") do
        if #w >= 2 and not SMALL_WORDS[w] and not (everyday and everyday[w]) then instanceWordLookup[w] = true end
    end
end
local function GetInstanceWordLookup()
    if instanceWordLookup then return instanceWordLookup end
    instanceWordLookup = {}
    for name, abbrs in pairs(INSTANCE_ABBRS) do
        AddInstanceWords(name)
        for i = 1, #abbrs do AddInstanceWords(abbrs[i]) end
    end
    for _, words in pairs(BOSS_WING_WORDS) do
        for i = 1, #words do instanceWordLookup[words[i]] = true end
    end
    for _, e in ipairs(ns.FOREVER_INSTANCES or {}) do AddInstanceWords(e.n) end
    for _, boss in ipairs(ns.STATIC_LOOT or {}) do AddInstanceWords(boss.boss, true) end
    return instanceWordLookup
end

-- A boss row or its instance, learned from the journal: its words too.
function Database.AddInstanceSearchWords(instName, bossName)
    GetInstanceWordLookup()
    AddInstanceWords(instName)
    AddInstanceWords(bossName, true)
end

function Database:IsInstanceSearchWord(word)
    return GetInstanceWordLookup()[word] == true
end

-- A short name alone ("sm", "rfk") and a wing word with one joined on
-- ("smgy"): typed whole, the instance is meant (Search.lua Shorthand).
local shorthands
function Database:IsInstanceShorthand(word)
    if not shorthands then
        shorthands = {}
        for _, abbrs in pairs(INSTANCE_ABBRS) do
            for i = 1, #abbrs do
                if not sfind(abbrs[i], " ", 1, true) then shorthands[abbrs[i]] = true end
            end
        end
        for _, words in pairs(BOSS_WING_WORDS) do
            for i = 1, #words do
                local w = words[i]
                for len = 2, #w - 1 do
                    if shorthands[ssub(w, 1, len)] then shorthands[w] = true break end
                end
            end
        end
    end
    return shorthands[word] == true
end

-- The query names an instance or a boss: its loot and bosses are wanted.
function Database:QueryNamesAnInstance(text)
    if not text then return false end
    local lookup = GetInstanceWordLookup()
    for word in slower(text):gmatch("%S+") do
        word = word:gsub("^%p+", ""):gsub("%p+$", "")
        if lookup[word] then return true end
    end
    return false
end

-- ==== gear words: armor types and classes =================================

-- Armor types by armor subclass id, so "sm cloth" finds the cloth there.
local ARMOR_KEYWORDS = { [1] = {"cloth"}, [2] = {"leather"}, [3] = {"mail"}, [4] = {"plate"}, [6] = {"shield", "shields"} }

-- Who wears and wields what, by class: 1.x and 2.x rules on Era, TBC and
-- Forever, the later ones elsewhere.
local W, PA, H, R, PR, S, M, WL, D = "WARRIOR", "PALADIN", "HUNTER", "ROGUE", "PRIEST", "SHAMAN", "MAGE", "WARLOCK", "DRUID"
local DK, MO, DH, EV = "DEATHKNIGHT", "MONK", "DEMONHUNTER", "EVOKER"
local CLASS_ID = { [W] = 1, [PA] = 2, [H] = 3, [R] = 4, [PR] = 5, [DK] = 6, [S] = 7, [M] = 8, [WL] = 9,
                   [MO] = 10, [D] = 11, [DH] = 12, [EV] = 13 }
local oldRules = ns.Caps and (ns.Caps.era or ns.Caps.tbc or ns.Caps.forever)
local ARMOR_CLASSES = oldRules and {
    [1] = { PR, M, WL }, [2] = { R, D, H, S }, [3] = { W, PA, H, S }, [4] = { W, PA }, [6] = { W, PA, S },
    [7] = { PA }, [8] = { D }, [9] = { S },
} or {
    [1] = { PR, M, WL }, [2] = { R, D, MO, DH }, [3] = { H, S, EV }, [4] = { W, PA, DK }, [6] = { W, PA, S },
    [7] = { PA }, [8] = { D }, [9] = { S }, [10] = { DK },
}
local WEAPON_CLASSES = oldRules and {
    [0] = { W, PA, H, S }, [1] = { W, PA, H, S }, [2] = { W, H, R }, [3] = { W, H, R },
    [4] = { W, PA, R, PR, S, D }, [5] = { W, PA, S, D }, [6] = { W, PA, H },
    [7] = { W, PA, H, R, M, WL }, [8] = { W, PA, H }, [10] = { W, H, PR, S, M, WL, D },
    [13] = { W, H, R, S, D }, [15] = { W, H, R, PR, S, M, WL, D }, [16] = { W, H, R },
    [18] = { W, H, R }, [19] = { PR, M, WL },
} or {
    [0] = { W, PA, H, R, S, DK, MO, DH, EV }, [1] = { W, PA, H, S, DK }, [2] = { H }, [3] = { H },
    [4] = { W, PA, R, PR, S, D, DK, MO, EV }, [5] = { W, PA, S, D, DK }, [6] = { W, PA, H, D, DK, MO },
    [7] = { W, PA, H, R, M, WL, DK, MO, DH, EV }, [8] = { W, PA, H, DK }, [9] = { DH },
    [10] = { W, H, PR, S, M, WL, D, MO, EV }, [13] = { W, H, R, S, D, MO, DH, EV },
    [15] = { W, H, R, PR, S, M, WL, D, EV }, [18] = { H }, [19] = { PR, M, WL },
}
local ENGLISH = { [W] = "warrior", [PA] = "paladin", [H] = "hunter", [R] = "rogue", [PR] = "priest",
    [DK] = "death knight", [S] = "shaman", [M] = "mage", [WL] = "warlock", [MO] = "monk", [D] = "druid",
    [DH] = "demon hunter", [EV] = "evoker" }
local SHORT = { [DK] = "dk", [DH] = "dh" }

-- word -> { armor = subclass } or { class = token, bit = mask bit, prefix = "classID-" }
local gearWords
local function GearWords()
    if gearWords then return gearWords end
    gearWords = {}
    for subclass, words in pairs(ARMOR_KEYWORDS) do
        for i = 1, #words do gearWords[words[i]] = { armor = subclass } end
    end
    local male, female = LOCALIZED_CLASS_NAMES_MALE, LOCALIZED_CLASS_NAMES_FEMALE
    for token, id in pairs(CLASS_ID) do
        local kind = { class = token, bit = 2 ^ (id - 1), prefix = id .. "-" }
        gearWords[ENGLISH[token]] = kind
        if SHORT[token] then gearWords[SHORT[token]] = kind end
        for _, names in ipairs({ male, female }) do
            local name = names and names[token]
            if name then gearWords[slower(name)] = kind end
        end
    end
    return gearWords
end

local everydayWords
EverydayWords = function()
    if everydayWords then return everydayWords end
    everydayWords = {}
    local function Add(phrase)
        if type(phrase) ~= "string" then return end
        for w in slower(phrase):gmatch("[%a']+") do everydayWords[w] = true end
    end
    for _, places in pairs(ns.STATIC_LOCATIONS or {}) do
        for i = 1, #places do Add(places[i].name) end
    end
    for word in pairs(GearWords()) do everydayWords[word] = true end
    return everydayWords
end

-- Every word that asks for loot by gear: an armor type, a class, an
-- instance or a boss. add(word) takes each.
-- A class alone is no ask for loot ("hunter trainer"): beside an instance,
-- an armor type or a slot those words load it ("sm rogue", "rogue mail").
function Database.AddGearAndInstanceSearchWords(add)
    for word, kind in pairs(GearWords()) do
        if not kind.class then add(word) end
    end
    for word in pairs(GetInstanceWordLookup()) do add(word) end
end

function Database.IsClassSearchWord(word)
    local kind = GearWords()[word]
    return kind ~= nil and kind.class ~= nil
end

function Database.IsArmorSearchWord(word)
    local kind = GearWords()[word]
    return kind ~= nil and kind.armor ~= nil
end

local function Has(list, token)
    for i = 1, #list do
        if list[i] == token then return true end
    end
    return false
end

-- The class wears or wields the item: its own class restriction, else
-- the rules above. A cloak is cloth anyone wears.
local function ClassUses(itemID, token, bit)
    local mask = ns.STATIC_LOOT_CLASSES and ns.STATIC_LOOT_CLASSES[itemID]
    if mask then return bband(mask, bit) ~= 0 end
    -- Its stats pick classes: a strength mace is no priest's.
    local fit = ns.STATIC_LOOT_FIT and ns.STATIC_LOOT_FIT[itemID]
    if fit and bband(fit, bit) == 0 then return false end
    local _, _, _, equipLoc, _, classID, subclassID = GetItemInfoInstant(itemID)
    if equipLoc == "INVTYPE_CLOAK" then return true end
    local list
    if classID == 4 then list = ARMOR_CLASSES[subclassID]
    elseif classID == 2 then list = WEAPON_CLASSES[subclassID] end
    return not list or Has(list, token)
end

local CLASS_TOKEN = {}
for token, id in pairs(CLASS_ID) do CLASS_TOKEN[id] = token end

-- The class wears or wields items of this item class and subclass (@upgrades).
function Database.ClassUsesSubclass(token, classID, subclassID)
    local list
    if classID == 4 then list = ARMOR_CLASSES[subclassID]
    elseif classID == 2 then list = WEAPON_CLASSES[subclassID] end
    return not list or Has(list, token)
end
Database.CLASS_ID = CLASS_ID

-- Shipped loot by class (no journal to ask): the filter menu's class.
function Database.LootForClass(itemID, classID)
    local token = CLASS_TOKEN[classID]
    if not token then return true end
    return ClassUses(itemID, token, 2 ^ (classID - 1))
end

-- A query word naming an armor type or class, against a loot row: nil
-- when it names neither, 0 when the item is not of it.
function Database.LootWordScore(data, word)
    local kind = GearWords()[word]
    if not kind then return nil end
    local itemID = data.itemID
    local _, _, _, _, _, classID, subclassID = GetItemInfoInstant(itemID)
    -- An item's kind, under a name holding the word (120): the bag's Silk
    -- Cloth before every cloth drop at "cloth".
    if kind.armor then return (classID == 4 and subclassID == kind.armor) and 115 or 0 end
    local mask = ns.STATIC_LOOT_CLASSES and ns.STATIC_LOOT_CLASSES[itemID]
    if mask then return bband(mask, kind.bit) ~= 0 and 110 or 0 end
    local specs = data._cachedSpecs
    if specs and specs[1] and specs[1] ~= "*" then
        local n = #kind.prefix
        for i = 1, #specs do
            if ssub(specs[i], 1, n) == kind.prefix then return 110 end
        end
        return 0
    end
    return ClassUses(itemID, kind.class, kind.bit) and 110 or 0
end
