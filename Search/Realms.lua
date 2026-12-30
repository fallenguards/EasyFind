local _, ns = ...

-- A character named in the bar: "Name Realm" or "Name-Realm", the realm one
-- of the player's region. The client lists only the realms connected to the
-- player's own, so retail's others are named here.
local Realms = {}
ns.Realms = Realms

local Utils = ns.Utils
local slower, sfind = Utils.slower, Utils.sfind

local US, KR, EU, TW = 1, 2, 3, 4
local NAMES = {
    [US] = "Aegwynn,Aerie Peak,Agamaggan,Aggramar,Akama,Alexstrasza,Alleria,Altar of Storms,Alterac Mountains,Aman'Thul,"
        .. "Andorhal,Anetheron,Antonidas,Anub'arak,Anvilmar,Arathor,Archimonde,Area 52,Argent Dawn,Arthas,Arygos,Auchindoun,"
        .. "Azgalor,Azjol-Nerub,Azralon,Azshara,Azuremyst,Baelgun,Balnazzar,Barthilas,Black Dragonflight,Blackhand,Blackrock,"
        .. "Blackwater Raiders,Blackwing Lair,Blade's Edge,Bladefist,Bleeding Hollow,Blood Furnace,Bloodhoof,Bloodscalp,"
        .. "Bonechewer,Borean Tundra,Boulderfist,Bronzebeard,Burning Blade,Burning Legion,Caelestrasz,Cairne,Cenarion Circle,"
        .. "Cenarius,Cho'gall,Chromaggus,Coilfang,Crushridge,Daggerspine,Dalaran,Dalvengyr,Dark Iron,Darkspear,Darrowmere,"
        .. "Dath'Remar,Dawnbringer,Deathwing,Demon Soul,Dentarg,Destromath,Dethecus,Detheroc,Doomhammer,Draenor,Dragonblight,"
        .. "Dragonmaw,Drak'Tharon,Drak'thul,Draka,Drakkari,Dreadmaul,Drenden,Dunemaul,Durotan,Duskwood,Earthen Ring,Echo Isles,"
        .. "Eitrigg,Eldre'Thalas,Elune,Emerald Dream,Eonar,Eredar,Executus,Exodar,Farstriders,Feathermoon,Fenris,Firetree,"
        .. "Fizzcrank,Frostmane,Frostmourne,Frostwolf,Galakrond,Gallywix,Garithos,Garona,Garrosh,Ghostlands,Gilneas,Gnomeregan,"
        .. "Goldrinn,Gorefiend,Gorgonnash,Greymane,Grizzly Hills,Gul'dan,Gundrak,Gurubashi,Hakkar,Haomarush,Hellscream,Hydraxis,"
        .. "Hyjal,Icecrown,Illidan,Jaedenar,Jubei'Thos,Kael'thas,Kalecgos,Kargath,Kel'Thuzad,Khadgar,Khaz Modan,Khaz'goroth,"
        .. "Kil'jaeden,Kilrogg,Kirin Tor,Korgath,Korialstrasz,Kul Tiras,Laughing Skull,Lethon,Lightbringer,Lightning's Blade,"
        .. "Lightninghoof,Llane,Lothar,Madoran,Maelstrom,Magtheridon,Maiev,Mal'Ganis,Malfurion,Malorne,Malygos,Mannoroth,Medivh,"
        .. "Misha,Mok'Nathal,Moon Guard,Moonrunner,Mug'thol,Muradin,Nagrand,Nathrezim,Nazgrel,Nazjatar,Nemesis,Ner'zhul,"
        .. "Nesingwary,Nordrassil,Norgannon,Onyxia,Perenolde,Proudmoore,Quel'Thalas,Quel'dorei,Ragnaros,Ravencrest,Ravenholdt,"
        .. "Rexxar,Rivendare,Runetotem,Sargeras,Saurfang,Scarlet Crusade,Scilla,Sen'jin,Sentinels,Shadow Council,Shadowmoon,"
        .. "Shadowsong,Shandris,Shattered Halls,Shattered Hand,Shu'halo,Silver Hand,Silvermoon,Sisters of Elune,Skullcrusher,"
        .. "Skywall,Smolderthorn,Spinebreaker,Spirestone,Staghelm,Steamwheedle Cartel,Stonemaul,Stormrage,Stormreaver,Stormscale,"
        .. "Suramar,Tanaris,Terenas,Terokkar,Thaurissan,The Forgotten Coast,The Scryers,The Underbog,The Venture Co,"
        .. "Thorium Brotherhood,Thrall,Thunderhorn,Thunderlord,Tichondrius,Tol Barad,Tortheldrin,Trollbane,Turalyon,"
        .. "Twisting Nether,Uldaman,Uldum,Undermine,Ursin,Uther,Vashj,Vek'nilash,Velen,Warsong,Whisperwind,Wildhammer,Windrunner,"
        .. "Winterhoof,Wyrmrest Accord,Ysera,Ysondre,Zangarmarsh,Zul'jin,Zuluhed",
    [EU] = "Aegwynn,Aerie Peak,Agamaggan,Aggra (Português),Aggramar,Ahn'Qiraj,Al'Akir,Alexstrasza,Alleria,Alonsus,Aman'Thul,"
        .. "Ambossar,Anachronos,Anetheron,Antonidas,Anub'arak,Arak-arahm,Arathi,Arathor,Archimonde,Area 52,Argent Dawn,Arthas,"
        .. "Arygos,Aszune,Auchindoun,Azjol-Nerub,Azshara,Azuremyst,Baelgun,Balnazzar,Blackhand,Blackmoore,Blackrock,Blade's Edge,"
        .. "Bladefist,Bloodfeather,Bloodhoof,Bloodscalp,Blutkessel,Boulderfist,Bronze Dragonflight,Bronzebeard,Burning Blade,"
        .. "Burning Legion,Burning Steppes,C'Thun,Chamber of Aspects,Chants éternels,Cho'gall,Chromaggus,Colinas Pardas,"
        .. "Confrérie du Thorium,Conseil des Ombres,Crushridge,Culte de la Rive noire,Daggerspine,Dalaran,Dalvengyr,Darkmoon Faire,"
        .. "Darksorrow,Darkspear,Das Konsortium,Das Syndikat,Deathwing,Defias Brotherhood,Dentarg,Der Mithrilorden,"
        .. "Der Rat von Dalaran,Der abyssische Rat,Destromath,Dethecus,Die Aldor,Die Arguswacht,Die Nachtwache,Die Silberne Hand,"
        .. "Die Todeskrallen,Die ewige Wacht,Doomhammer,Draenor,Dragonblight,Dragonmaw,Drak'thul,Drek'Thar,Dun Modr,Dun Morogh,"
        .. "Dunemaul,Durotan,Earthen Ring,Echsenkessel,Eitrigg,Eldre'Thalas,Elune,Emerald Dream,Emeriss,Eonar,Eredar,Executus,"
        .. "Exodar,Festung der Stürme,Forscherliga,Frostmane,Frostmourne,Frostwhisper,Frostwolf,Garona,Garrosh,Genjuros,"
        .. "Ghostlands,Gilneas,Gorgonnash,Grim Batol,Gul'dan,Hakkar,Haomarush,Hellfire,Hellscream,Hyjal,Illidan,Jaedenar,"
        .. "Kael'thas,Karazhan,Kargath,Kazzak,Kel'Thuzad,Khadgar,Khaz Modan,Khaz'goroth,Kil'jaeden,Kilrogg,Kirin Tor,Kor'gall,"
        .. "Krag'jin,Krasus,Kul Tiras,Kult der Verdammten,La Croisade écarlate,Laughing Skull,Les Clairvoyants,Les Sentinelles,"
        .. "Lightbringer,Lightning's Blade,Lordaeron,Los Errantes,Lothar,Madmortem,Magtheridon,Mal'Ganis,Malfurion,Malorne,Malygos,"
        .. "Mannoroth,Marécage de Zangar,Mazrigos,Medivh,Minahonda,Moonglade,Mug'thol,Nagrand,Nathrezim,Naxxramas,Nazjatar,"
        .. "Nefarian,Nemesis,Neptulon,Ner'zhul,Nera'thor,Nethersturm,Nordrassil,Norgannon,Nozdormu,Onyxia,Outland,Perenolde,"
        .. "Pozzo dell'Eternità,Proudmoore,Quel'Thalas,Ragnaros,Rajaxx,Rashgarroth,Ravencrest,Ravenholdt,Rexxar,Runetotem,"
        .. "Sanguino,Sargeras,Saurfang,Scarshield Legion,Sen'jin,Shadowsong,Shattered Halls,Shattered Hand,Shattrath,Shen'dralar,"
        .. "Silvermoon,Sinstralis,Skullcrusher,Spinebreaker,Sporeggar,Steamwheedle Cartel,Stormrage,Stormreaver,Stormscale,"
        .. "Sunstrider,Suramar,Sylvanas,Taerar,Talnivarr,Tarren Mill,Teldrassil,Temple noir,Terenas,Terokkar,Terrordar,"
        .. "The Maelstrom,The Sha'tar,The Venture Co,Theradras,Thrall,Throk'Feroth,Thunderhorn,Tichondrius,Tirion,Todeswache,"
        .. "Trollbane,Turalyon,Twilight's Hammer,Twisting Nether,Tyrande,Uldaman,Ulduar,Uldum,Un'Goro,Varimathras,Vashj,Vek'lor,"
        .. "Vek'nilash,Vol'jin,Wildhammer,Wrathbringer,Xavius,Ysera,Ysondre,Zenedar,Zirkel des Cenarius,Zul'jin,Zuluhed,"
        .. "Азурегос,Борейская тундра,Вечная Песня,Галакронд,Голдринн,Гордунни,Гром,Дракономор,Король-лич,Пиратская Бухта,"
        .. "Подземье,Разувий,Ревущий фьорд,Свежеватель Душ,Седогрив,Страж Смерти,Термоштепсель,Ткач Смерти,Черный Шрам,"
        .. "Ясеневый лес",
    [KR] = "가로나,굴단,노르간논,달라란,데스윙,듀로탄,렉사르,말퓨리온,불타는 군단,세나리우스,스톰레이지,아즈샤라,알렉스트라자,"
        .. "와일드해머,윈드러너,줄진,하이잘,헬스크림",
    [TW] = "世界之樹,亞雷戈斯,冰霜之刺,冰風崗哨,地獄吼,夜空之歌,天空之牆,寒冰皇冠,尖石,屠魔山谷,巨龍之喉,憤怒使者,"
        .. "戰歌,日落沼澤,暗影之月,水晶之刺,狂熱之刃,眾星之子,米奈希爾,聖光之願,血之谷,語風,銀翼要塞,阿薩斯,雲蛟衛",
}

local PLAIN = {
    ["à"] = "a", ["á"] = "a", ["â"] = "a", ["ã"] = "a", ["ä"] = "a", ["ç"] = "c", ["é"] = "e", ["è"] = "e", ["ê"] = "e",
    ["É"] = "e", ["í"] = "i", ["ó"] = "o", ["ö"] = "o", ["ú"] = "u", ["ü"] = "u", ["ё"] = "е", ["Ё"] = "е",
}
-- Two-byte letters: Cyrillic capitals lowered, accents off.
local function Letter(pair)
    local plain = PLAIN[pair]
    if plain then return plain end
    local lead, tail = pair:byte(1, 2)
    if lead == 0xD0 and tail >= 0x90 and tail <= 0x9F then return string.char(0xD0, tail + 0x20) end
    if lead == 0xD0 and tail >= 0xA0 and tail <= 0xAF then return string.char(0xD1, tail - 0x20) end
end

-- One spelling for a realm however it is typed.
local function Key(realm)
    return (slower(realm):gsub("[%s%-'%(%)]", ""):gsub("[\195\208\209][\128-\191]", Letter))
end

-- As a name carries it after a dash: no spaces, no dashes.
local function Normalized(realm)
    return (realm:gsub("[%s%-]", ""))
end

local known
local function Known()
    if known then return known end
    local own = ns.NormalizedRealmName()
    if not own then return nil end
    known = {}
    local names = ns.Caps.retail and GetCurrentRegion and NAMES[GetCurrentRegion()] or ""
    for realm in names:gmatch("[^,]+") do known[Key(realm)] = Normalized(realm) end
    -- The client's own spelling of the realms it lists wins.
    known[Key(own)] = own
    local connected = GetAutoCompleteRealms and GetAutoCompleteRealms()
    for i = 1, type(connected) == "table" and #connected or 0 do known[Key(connected[i])] = connected[i] end
    return known
end

-- The name and realm of "Name Realm" or "Name-Realm", the realm spelled as
-- the game spells it; nil for any other text.
function Realms.Split(text)
    if type(text) ~= "string" then return nil end
    local name, realm = text:match("^%s*([^%s%-]+)[%s%-]+(.-)%s*$")
    if not name or realm == "" or #name < 2 or sfind(name, "[%d%p]") then return nil end
    -- Forever's names are two words and its realm is never typed.
    if ns.Caps.forever then return nil end
    local list = Known()
    realm = list and list[Key(realm)]
    if not realm then return nil end
    return name:sub(1, 1):upper() .. slower(name:sub(2)), realm
end
