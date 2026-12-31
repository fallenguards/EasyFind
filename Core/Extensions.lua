local _, ns = ...

local L = ns.L
local API = EasyFind.API

-- EasyFind's own extensions that load on demand: their tiles stand before
-- their addon has loaded; each fills in the rest from its own files
-- (EasyFind.API.RegisterExtension with the same id) when it loads.
API.RegisterExtension({
    id = "icons", addon = "EasyFind_Icons",
    name = L["ICON_SEARCH_APP"], description = L["APP_DESC_ICONS"],
    icon = ns.ICON_SEARCH_ICON_TEX,
    keywords = { "icons", "icon search" },
})

-- Notes' settings kept in EasyFind's save: its page shows them before the
-- extension loads, and the extension's own page, which takes the page over
-- when it loads, places each where it belongs through ns.NotesControl (it
-- had lost them, the tooltip hint's too, 2026-11-23). One control each;
-- switches of a kind share a row (2026-11-30: "why so many rows for the
-- same thing").
local NOTES_SAVE_SWITCHES = { { "notesHereFilter", "NOTES_OPT_HERE" }, { "notesTooltips", "NOTES_OPT_TOOLTIPS" },
                              { "notesChatNames", "NOTES_OPT_CHAT_NAMES" }, { "notesPlayerMenu", "NOTES_OPT_PLAYER_MENU" },
                              { "notesClickHint", "NOTES_OPT_CLICK_HINT" }, { "notesShopOffer", "NOTES_OPT_SHOP_OFFER" },
                              { "notesPriceLines", "NOTES_OPT_PRICE_LINES" }, { "notesPriceTotal", "NOTES_OPT_PRICE_TOTAL" },
                              { "notesSurfaceHere", "NOTES_OPT_SURFACE" } }
-- The switches that share a row: the row's label, then each one's key,
-- its tick's label and its tooltip.
local NOTES_SHARED_ROWS = {
    showOn = { "NOTES_OPT_SHOW_ON", { "notesTooltips", "NOTES_OPT_ON_TOOLTIPS", "NOTES_OPT_TOOLTIPS_TT" },
               { "notesChatNames", "NOTES_OPT_ON_CHAT_NAMES", "NOTES_OPT_CHAT_NAMES_TT" },
               { "notesSurfaceHere", "NOTES_OPT_ON_BAR", "NOTES_OPT_SURFACE_TT" } },
    prices = { "NOTES_OPT_PRICES", { "notesPriceLines", "NOTES_OPT_PRICES_LINES", "NOTES_OPT_PRICE_LINES_TT" },
               { "notesPriceTotal", "NOTES_OPT_PRICES_TOTAL", "NOTES_OPT_PRICE_TOTAL_TT" } },
}

local function NotesSwitchChanged()
    if API.HasAction("notes", "refresh") then API.CallAction("notes", "refresh") end
    if ns.Notes and ns.Notes.PricesChanged then ns.Notes.PricesChanged() end
end

-- These settings as a new install has them: the notes page's reset.
function ns.NotesResetSwitches()
    local db = EasyFind.db
    for _, o in ipairs(NOTES_SAVE_SWITCHES) do db[o[1]] = nil end
    db.notesClick, db.notesPriceSource = nil, nil
    NotesSwitchChanged()
end

local function NotesSwitchGet(key)
    return function() return EasyFind.db[key] ~= false end
end

local function NotesSwitchSet(key)
    return function(on)
        EasyFind.db[key] = on
        NotesSwitchChanged()
    end
end

-- The note click's choices: each click by its words, then none.
local function NoteClickChoices()
    local choices = {}
    for i, click in ipairs(ns.NOTE_CLICKS) do
        choices[i] = { value = click, label = ns.NoteClickText(click) or _G["OFF"] or "Off" }
    end
    return choices
end

local function NoteClickSet(click)
    if click == ns.NOTE_CLICKS[1] then EasyFind.db.notesClick = nil else EasyFind.db.notesClick = click end
end

local function NotesSwitch(key, label)
    return function(page, kit)
        return kit.Checkbox(page, L[label], NotesSwitchGet(key), NotesSwitchSet(key), L[label .. "_TT"])
    end
end

-- A shared row; where the kit has none (an older window), nil.
local function NotesShared(name)
    return function(page, kit)
        if not kit.Checks then return nil end
        local def, items = NOTES_SHARED_ROWS[name], {}
        for i = 2, #def do
            local key = def[i][1]
            items[#items + 1] = { label = L[def[i][2]], tooltip = L[def[i][3]], get = NotesSwitchGet(key),
                                  set = NotesSwitchSet(key) }
        end
        return kit.Checks(page, L[def[1]], items)
    end
end

-- One control each, for a page to place: fn(page, kit) -> its frame, or nil.
ns.NotesControl = {
    here = NotesSwitch("notesHereFilter", "NOTES_OPT_HERE"),
    menus = NotesSwitch("notesPlayerMenu", "NOTES_OPT_PLAYER_MENU"),
    hint = NotesSwitch("notesClickHint", "NOTES_OPT_CLICK_HINT"),
    shopOffer = NotesSwitch("notesShopOffer", "NOTES_OPT_SHOP_OFFER"),
    showOn = NotesShared("showOn"),
    prices = NotesShared("prices"),
    click = function(page, kit)
        return kit.Choice(page, L["NOTES_OPT_CLICK"], NoteClickChoices(), ns.NoteClick, NoteClickSet,
            L["NOTES_OPT_CLICK_TT"], ns.NOTE_CLICKS[1])
    end,
    -- Shopping list prices from: what the extensions offer, else the first with one.
    priceSource = function(page, kit)
        local offered = ns.PriceChoices and ns.PriceChoices() or {}
        if #offered == 0 then return nil end
        local any = ns.PRICE_ANY
        local choices = { { value = any, label = L["NOTES_PRICES_ANY"] } }
        for _, c in ipairs(offered) do choices[#choices + 1] = c end
        return kit.Choice(page, L["NOTES_OPT_PRICE_SOURCE"], choices,
            function() return EasyFind.db.notesPriceSource or any end,
            function(v)
                if v == any then EasyFind.db.notesPriceSource = nil else EasyFind.db.notesPriceSource = v end
                NotesSwitchChanged()
            end, nil, any)
    end,
}

-- The page's sections past the window's own, in order: a heading, then its
-- controls by name, a section's dropdowns before its switches. The
-- extension's page weaves its own controls in.
ns.NOTES_SECTIONS = {
    { "NOTES_SEC_MAKING", "click", "menus", "hint" },
    { "NOTES_SEC_SHOWN", "showOn" },
    { "NOTES_SEC_LIST", "here" },
    { "NOTES_SEC_SHOPPING", "prices", "priceSource", "shopOffer" },
}

-- Every control in one column under anchor, for a page with no sections
-- of its own (the Notes extension before its sectioned page); returns the last.
function ns.NotesSaveSwitches(page, kit, anchor)
    local first = true
    for _, section in ipairs(ns.NOTES_SECTIONS) do
        for i = 2, #section do
            local control = ns.NotesControl[section[i]](page, kit)
            if control then
                control:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, first and -8 or -2)
                anchor, first = control, false
            end
        end
    end
    return anchor
end

-- The same settings as the settings search's rows: a tick in a shared
-- row is named under its row, so its row is where the window opens.
function ns.NotesSaveSwitchRows()
    local shared, rows = {}, {}
    for _, def in pairs(NOTES_SHARED_ROWS) do
        for i = 2, #def do shared[def[i][1]] = ns.SettingsRows.Under(L[def[1]], L[def[i][2]]) end
    end
    for i, o in ipairs(NOTES_SAVE_SWITCHES) do
        rows[i] = { name = shared[o[1]] or L[o[2]], control = { kind = "check", tooltip = L[o[2] .. "_TT"],
                    get = NotesSwitchGet(o[1]), set = NotesSwitchSet(o[1]) } }
    end
    rows[#rows + 1] = { name = L["NOTES_OPT_CLICK"], control = { kind = "choice", tooltip = L["NOTES_OPT_CLICK_TT"],
                        choices = NoteClickChoices(), get = ns.NoteClick, set = NoteClickSet } }
    return rows
end

-- EasyFind's own page for the notes, while the extension is not loaded.
local function BuildNotesSettings(page, kit)
    local anchor, first = kit.Title(page, L["APP_NOTES"], L["NOTES_OPT_HINT"]), true
    local function Place(control, gap)
        control:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", first and -8 or 0, gap)
        anchor, first = control, false
    end
    for _, section in ipairs(ns.NOTES_SECTIONS) do
        if kit.Section then Place(kit.Section(page, L[section[1]]), first and -4 or -10) end
        for i = 2, #section do
            local control = ns.NotesControl[section[i]](page, kit)
            if control then Place(control, -2) end
        end
    end
    local open = kit.Button(page, L["NOTES_OPT_OPEN"], 140, 22)
    open:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 8, -12)
    open:SetScript("OnClick", function() API.OpenExtension("notes") end)
end

API.RegisterExtension({
    id = "notes", addon = "EasyFind_Notes", loadInCombat = true,
    name = L["APP_NOTES"], description = L["APP_DESC_NOTES"],
    icon = ns.NOTES_ICON_TEX, iconCoords = ns.NOTES_ICON_COORDS, experimental = L["NOTES_EXP_TT"],
    keywords = { "notes" }, settings = BuildNotesSettings, resetSettings = ns.NotesResetSwitches,
})

-- Their search results, the same way: the rows come with the addon.
API.RegisterSearchProvider({
    key = "notes", category = "Notes", extension = "notes",
    label = L["APP_NOTES"], icon = ns.NOTES_ICON_TEX, iconCoords = ns.NOTES_ICON_COORDS,
    words = { "note", "notes" }, lowResults = true, eager = true, aliases = { "note", "notes" },
    hint = { click = L["HINT_OPEN"] },
    -- A note's link: the addon makes the key and the row the reader sees.
    link = {
        key = function(row) return row.noteID and API.CallAction("notes", "linkKey", row.noteID) or nil end,
        resolve = function(tail) return API.CallAction("notes", "linkRow", tail) end,
    },
    options = {
        ns.Extensions.DbOption("notesHereFilter", L["NOTES_OPT_HERE"], L["NOTES_OPT_HERE_TT"]),
        ns.Extensions.DbOption("notesTooltips", L["NOTES_OPT_TOOLTIPS"], L["NOTES_OPT_TOOLTIPS_TT"]),
        ns.Extensions.DbOption("notesChatNames", L["NOTES_OPT_CHAT_NAMES"], L["NOTES_OPT_CHAT_NAMES_TT"]),
        ns.Extensions.DbOption("notesPlayerMenu", L["NOTES_OPT_PLAYER_MENU"], L["NOTES_OPT_PLAYER_MENU_TT"]),
        ns.Extensions.DbOption("notesClickHint", L["NOTES_OPT_CLICK_HINT"], L["NOTES_OPT_CLICK_HINT_TT"]),
        ns.Extensions.DbOption("notesShopOffer", L["NOTES_OPT_SHOP_OFFER"], L["NOTES_OPT_SHOP_OFFER_TT"]),
        ns.Extensions.DbOption("notesPriceLines", L["NOTES_OPT_PRICE_LINES"], L["NOTES_OPT_PRICE_LINES_TT"],
            function() if ns.Notes and ns.Notes.PricesChanged then ns.Notes.PricesChanged() end end),
        ns.Extensions.DbOption("notesPriceTotal", L["NOTES_OPT_PRICE_TOTAL"], L["NOTES_OPT_PRICE_TOTAL_TT"],
            function() if ns.Notes and ns.Notes.PricesChanged then ns.Notes.PricesChanged() end end),
        ns.Extensions.DbOption("notesSurfaceHere", L["NOTES_OPT_SURFACE"], L["NOTES_OPT_SURFACE_TT"]),
    },
})

-- The windows that can wear their own look, as pages of the theme studio.
ns.AddThemeSurface("notes", L["APP_NOTES"], { addon = "EasyFind_Notes" })

-- EasyFind's own extensions on CurseForge: the upgrade notice below names
-- them, a click on one gives its page's address. A page waits for its
-- project's slug; bundled = { first, split }: it came inside EasyFind
-- from the first version until the split one, name its short name.
-- The tutorial's cards: title, icon, blurb, and games (the clients it
-- runs on, by Caps key; none for every client). min: the oldest version
-- of it this EasyFind works with; an older one is told to update. hosts:
-- the addons it works with (any one on, it is offered), host its name.
local PAGE = "https://www.curseforge.com/wow/addons/"
local PAGE_LINK = "easyfind:page:"
local EXTENSIONS_LINK = "easyfind:extensions"
local OFFERS_LINK = "easyfind:offers"
local FIRST_EXTENSIONS = "4.0.0"
local TEX = "Interface\\AddOns\\EasyFind\\textures\\"
local CLASSICS_AND_FOREVER = { "era", "tbc", "mists", "forever" }
local FIRST_PARTY = {
    { addon = "EasyFind_MapSearch", project = "EasyFind: Map Search Tab and Utilities Extension",
      slug = "easyfind-map-search-tab-and-utilities-extension", title = L["TUT_FEATURE_MAP"],
      icon = TEX .. "ext-mapsearch", blurb = L["EXT_CARD_MAP_SEARCH"] },
    { addon = "EasyFind_GPS", project = "EasyFind: GPS Navigation Extension", slug = "easyfind-gps-navigation-extension",
      name = L["APP_GPS"], bundled = { "4.0.0", "4.0.2" }, min = "1.6.0",
      title = L["APP_GPS"], icon = TEX .. "gps-icon", blurb = L["EXT_CARD_GPS"] },
    { addon = "EasyFind_Notes", project = "EasyFind: Notes Extension", slug = "easyfind-notes-extension",
      name = L["APP_NOTES"], bundled = { "4.0.0", "5.0.0" },
      title = L["APP_NOTES"], icon = TEX .. "notes-icon", blurb = L["EXT_CARD_NOTES"] },
    { addon = "EasyFind_Chat", project = "EasyFind: Chat Extension", slug = "easyfind-chat-extension",
      name = L["APP_CHAT"], bundled = { "4.0.0", "4.0.2" },
      title = L["APP_CHAT"], icon = TEX .. "ext-chat", blurb = L["EXT_CARD_CHAT"] },
    { addon = "EasyFind_Questie", project = "EasyFind: Questie Extension", slug = "easyfind-questie-extension",
      title = "Questie", icon = TEX .. "ext-questie", blurb = L["EXT_CARD_QUESTIE"], games = CLASSICS_AND_FOREVER,
      host = "Questie", hosts = { "Questie" } },
    { addon = "EasyFind_Fishing", project = "EasyFind: Fishing Extension", slug = "easyfind-fishing-extension",
      title = _G["PROFESSIONS_FISHING"] or "Fishing", icon = TEX .. "ext-fishing", blurb = L["EXT_CARD_FISHING"],
      games = { "era", "tbc", "forever", "retail" } },
    { addon = "EasyFind_HandyNotes", project = "EasyFind: HandyNotes Extension", slug = "easyfind-handynotes-extension",
      title = "HandyNotes", icon = TEX .. "ext-handynotes", blurb = L["EXT_CARD_HANDYNOTES"], games = { "retail", "forever" },
      host = "HandyNotes", hosts = { "HandyNotes" } },
    { addon = "EasyFind_Auctionator", project = "EasyFind: Auctionator Extension", slug = "easyfind-auctionator-extension",
      title = "Auctionator", icon = TEX .. "ext-auctionator", blurb = L["EXT_CARD_AUCTIONATOR"],
      host = "Auctionator", hosts = { "Auctionator" } },
    { addon = "EasyFind_DungeonJournal", project = "EasyFind: DungeonJournal Extension", slug = "easyfind-dungeonjournal-extension",
      title = "DungeonJournal", icon = TEX .. "ext-dungeonjournal", blurb = L["EXT_CARD_DUNGEONJOURNAL"], games = { "era", "forever" },
      host = "DungeonJournal", hosts = { "ForeverDungeonJournal" } },
    { addon = "EasyFind_ClassicBestiary", project = "EasyFind: Classic Bestiary Extension", slug = "easyfind-classic-bestiary-extension",
      title = "Classic Bestiary", icon = TEX .. "ext-bestiary", blurb = L["EXT_CARD_BESTIARY"], games = { "era", "forever" },
      host = "Classic Bestiary", hosts = { "ClassicBestiary" } },
    { addon = "EasyFind_Spoken", project = "EasyFind: Spoken Extension", slug = "easyfind-spoken-extension",
      title = "Spoken", icon = TEX .. "ext-spoken", blurb = L["EXT_CARD_SPOKEN"], games = { "era", "tbc", "forever" },
      host = "Spoken", hosts = { "Spoken", "Spoken_Quests", "Spoken_Places", "Spoken_Readables", "Spoken_Bosses", "Spoken_NPCs" } },
    { addon = "EasyFind_ATT", project = "EasyFind: ALL THE THINGS Extension", slug = "easyfind-all-the-things-extension",
      title = "ALL THE THINGS", icon = TEX .. "ext-att", blurb = L["EXT_CARD_ATT"],
      host = "ALL THE THINGS", hosts = { "AllTheThings" } },
    { addon = "EasyFind_Pawn", project = "EasyFind: Pawn Extension", slug = "easyfind-pawn-extension",
      title = "Pawn", icon = TEX .. "ext-pawn", blurb = L["EXT_CARD_PAWN"],
      host = "Pawn", hosts = { "Pawn" }, games = { "retail", "forever" } },
    { addon = "EasyFind_TSM", project = "EasyFind: TradeSkillMaster Extension", slug = "easyfind-tsm-extension",
      title = "TradeSkillMaster", icon = TEX .. "ext-tsm", blurb = L["EXT_CARD_TSM"],
      host = "TradeSkillMaster", hosts = { "TradeSkillMaster" } },
    { addon = "EasyFind_RestedXP", project = "EasyFind: RestedXP Extension", slug = "easyfind-restedxp-extension",
      title = "RestedXP", icon = TEX .. "ext-restedxp", blurb = L["EXT_CARD_RESTEDXP"],
      host = "RestedXP", hosts = { "RXPGuides" } },
    { addon = "EasyFind_AuctionMaster", project = "EasyFind: AuctionMaster Extension", slug = "easyfind-auctionmaster-extension",
      title = "AuctionMaster", icon = TEX .. "ext-auctionmaster", blurb = L["EXT_CARD_AUCTIONMASTER"],
      host = "AuctionMaster", hosts = { "AuctionMaster" }, games = { "retail", "mists", "forever" } },
    { addon = "EasyFind_CVarBrowser", project = "EasyFind: CVar Browser Extension", slug = "easyfind-cvar-browser-extension",
      title = "CVar Browser", icon = TEX .. "ext-cvars", blurb = L["EXT_CARD_CVARS"] },
    { addon = "EasyFind_ForeverLevelingBiS", project = "EasyFind: Forever Leveling BiS Extension",
      slug = "easyfind-forever-leveling-bis-extension",
      title = "Forever Leveling BiS", icon = TEX .. "ext-bis", blurb = L["EXT_CARD_FOREVERBIS"], games = { "forever" },
      host = "Forever Leveling BiS", hosts = { "ForeverLevelingBiS" } },
}
-- Another addon doing an extension's job: its line says what ours does
-- inside EasyFind (2026-12-05: "focus on why our native version is better").
local REPLACES = {
    { addon = "ShortestPathForever", host = "Shortest Path", key = "EXT_NUDGE_SHORTEST_PATH_FMT", offer = "EasyFind_GPS" },
}
ns.FirstPartyExtensions = FIRST_PARTY

-- Whether an extension's games take in this client.
function ns.ExtensionRunsHere(e)
    if not e.games then return true end
    local Caps = ns.Caps
    for _, g in ipairs(e.games) do
        if Caps and Caps[g] then return true end
    end
    return false
end

-- The copy an older EasyFind came with (its Version in the bundled range),
-- which a hand-extracted update leaves in place: never loaded or counted.
local function OldCopy(addon)
    if not C_AddOns.DoesAddOnExist(addon) then return false end
    for _, e in ipairs(FIRST_PARTY) do
        local b = e.bundled
        if e.addon == addon and b then
            local v = C_AddOns.GetAddOnMetadata(addon, "Version")
            return v ~= nil and ns.CompareVersion(v, b[1]) >= 0 and ns.CompareVersion(v, b[2]) < 0
        end
    end
    return false
end
ns.OldExtensionCopy = OldCopy

local function Installed(addon) return C_AddOns.DoesAddOnExist(addon) and not OldCopy(addon) end
ns.ExtensionInstalled = Installed

-- The extensions a player upgrading from that version had inside EasyFind.
local function Went(from)
    local out = {}
    for _, e in ipairs(FIRST_PARTY) do
        local b = e.bundled
        if b and ns.CompareVersion(from, b[1]) >= 0 and ns.CompareVersion(from, b[2]) < 0 then out[#out + 1] = e end
    end
    return out
end

-- "a", "a and b", "a, b and c".
local function Join(list)
    if #list < 2 then return list[1] or "" end
    return L["EXT_AND_FMT"]:format(table.concat(list, ", ", 1, #list - 1), list[#list])
end

-- Tips in chat (2026-12-09): one pitch at a fixed rate trains players to
-- ignore it, then to turn every tip off. One tip line a day, reloads
-- included: an extension suggested for what the player does (an addon it
-- works with on, a /console typed), else the [Extensions] reminder. Each
-- extension's suggestion at most SUGGEST_MAX times, SUGGEST_GAPS apart, and
-- never again once its page is opened, it is installed or the player says
-- so; the reminder weekly once the window was opened, never with nothing
-- left to get. db.extSuggest[addon] = { n, at, off }; db.extTipAt,
-- extRemindAt, extWindowAt: time()s; db.extConsoleUsed.
local SUGGEST_MAX = 3
local SUGGEST_GAPS = { 7 * 86400, 30 * 86400 }   -- after the first, after the second
local TIP_APART = 20 * 3600                       -- once a day for a daily player
local REMIND_SEEN_APART = 7 * 86400
local SUGGEST_LINK = "easyfind:nosuggest:"
local suggest = {}
local issecret = _G.issecretvalue or function() return false end

local function SuggestState(addon)
    local db = EasyFind.db
    if type(db.extSuggest) ~= "table" then db.extSuggest = {} end
    local s = db.extSuggest[addon]
    if type(s) ~= "table" then
        s = { n = 0 }
        db.extSuggest[addon] = s
    end
    return s
end

local function Suggestable(e)
    local all = EasyFind.db and EasyFind.db.extSuggest
    local s = type(all) == "table" and all[e.addon]
    if type(s) ~= "table" then return true end
    local n = tonumber(s.n) or 0
    if s.off or n >= SUGGEST_MAX then return false end
    local gap = SUGGEST_GAPS[n]
    return not gap or time() - (tonumber(s.at) or 0) >= gap
end

local function TippedToday()
    return time() - (tonumber(EasyFind.db.extTipAt) or 0) < TIP_APART
end

local function Tell(line)
    EasyFind.db.extTipAt = time()
    print(ns.CHAT_LOGO .. line)
end

local function Suggested(list)
    for _, e in ipairs(list) do
        local s = SuggestState(e.addon)
        s.n, s.at = (tonumber(s.n) or 0) + 1, time()
    end
end

-- A suggestion's line: its text, then its own way out, which turns off
-- the extensions it names.
local function SuggestLine(text, list)
    local addons = {}
    for i, e in ipairs(list) do addons[i] = e.addon end
    return text .. " " .. ns.BlueChatLink(SUGGEST_LINK .. table.concat(addons, ","), L["EXT_SUGGEST_STOP"])
end

-- The way out clicked: those never suggested again, and every line that
-- carries it gone from chat at once.
function ns.StopSuggesting(link)
    if type(link) ~= "string" or link:sub(1, #SUGGEST_LINK) ~= SUGGEST_LINK then return false end
    for addon in link:sub(#SUGGEST_LINK + 1):gmatch("[^,]+") do SuggestState(addon).off = true end
    local needle = "|H" .. link .. "|h"
    local function Carries(message)
        return not issecret(message) and type(message) == "string" and message:find(needle, 1, true) ~= nil
    end
    for i = 1, NUM_CHAT_WINDOWS or 10 do
        local frame = _G["ChatFrame" .. i]
        if frame and frame.RemoveMessagesByPredicate then frame:RemoveMessagesByPredicate(Carries) end
    end
    return true
end

-- A page link clicked in chat: the address to copy (no browser from here).
-- Looked at, it is not suggested again.
function ns.ShowExtensionPage(slug)
    for _, e in ipairs(FIRST_PARTY) do
        if e.copyName and e.copyName == slug and not e.slug then
            -- Before a project address exists, offer the exact name to copy.
            ns.ShowThemedDialog({ text = e.project, hasEditBox = true, readOnly = true,
                editBoxDefault = e.project, single = true, acceptText = _G["OKAY"] or "Okay" })
            return
        end
        if e.slug == slug then
            SuggestState(e.addon).off = true
            ns.ShowThemedDialog({ text = e.project .. "\n" .. L["EXT_PAGE_COPY"], hasEditBox = true, readOnly = true,
                editBoxDefault = PAGE .. slug, single = true, acceptText = _G["OKAY"] or "Okay" })
            return
        end
    end
end

-- An extension of ours a window may recommend where it would help. Nil
-- when the player has it, hides recommendations or closed its line.
function ns.ExtensionOffered(addon)
    local db = EasyFind.db
    if (db and db.hideExtensionTips) or Installed(addon) then return nil end
    local state = db and type(db.extSuggest) == "table" and db.extSuggest[addon]
    if type(state) == "table" and state.hidden then return nil end
    for _, e in ipairs(FIRST_PARTY) do
        if e.addon == addon and e.slug then return e end
    end
end

-- Its words in the link blue, a click on them its page's address to copy.
function ns.ExtensionTipLink(addon, label)
    local e = ns.ExtensionOffered(addon)
    if not e then return nil end
    local c = ns.LINK_COLOR or { 0.44, 0.84, 1.0 }
    local function Hex(v) return math.floor(v * 255 + 0.5) end
    return string.format("|cff%02x%02x%02x|H%s%s|h%s|h|r", Hex(c[1]), Hex(c[2]), Hex(c[3]), PAGE_LINK, e.slug, label)
end

-- A recommendation line's x: no window of ours recommends that extension again.
function ns.DismissExtensionTip(addon)
    SuggestState(addon).hidden = true
end

-- A click on such a link in a window of ours: true when it was one.
function ns.ExtensionTipClick(link)
    local slug = type(link) == "string" and link:sub(1, #PAGE_LINK) == PAGE_LINK and link:sub(#PAGE_LINK + 1)
    if not slug or slug == "" then return false end
    ns.ShowExtensionPage(slug)
    return true
end

-- Whether one of the addons an extension works with is on.
local function HostOn(e)
    for _, host in ipairs(e.hosts or {}) do
        if C_AddOns.IsAddOnLoaded(host) then return true end
    end
    return false
end

-- The extensions window (EasyFind_Onboarding): the cards in the middle of
-- the screen, never a menu at the cursor (2026-12-05: "i HATE the
-- window-in-place in chat").
local function ShowWindow(list, intro)
    if #list > 0 and ns.RequestOnboarding() and ns.Onboarding.ShowExtensions then
        ns.Onboarding:ShowExtensions(list, intro)
    end
end

-- Every extension for this game on CurseForge, the ones for the player's
-- addons first: the extensions window's cards and the options' Browse more.
function ns.ExtensionCatalog()
    local yours, rest = {}, {}
    for _, e in ipairs(FIRST_PARTY) do
        if (e.slug or e.copyName) and ns.ExtensionRunsHere(e) then
            local list = HostOn(e) and yours or rest
            list[#list + 1] = e
        end
    end
    for _, e in ipairs(rest) do yours[#yours + 1] = e end
    return yours
end

-- The [Extensions] link: the catalog in the extensions window.
function ns.ShowExtensionPages()
    EasyFind.db.extWindowAt = time()
    ShowWindow(ns.ExtensionCatalog(), L["TUT_EXT_INTRO"])
end

-- A player upgrading past a split is told once, in chat: which of the
-- extensions they had went (Chat and GPS after 4.0.1, Notes after 4.3.0),
-- a link to each not installed, then the [Extensions] link; from before
-- 4.0.0, the link alone. Noted at the upgrade, told at the next login out
-- of combat.
function ns.NoteUpgrade(from)
    if ns.CompareVersion(from, FIRST_EXTENSIONS) < 0 or #Went(from) > 0 then EasyFind.db.extensionsNoticeFrom = from end
end

-- Main marks a new installation seen. An upgrade without the tab
-- gets its own line even when the player skipped several releases.
-- installed(addon): the game's answer; a preview passes its own.
local function TellMapTabSplit(installed)
    if EasyFindDB.mapTabSplitSeen or InCombatLockdown() then return end
    EasyFindDB.mapTabSplitSeen = true
    if (installed or Installed)("EasyFind_MapSearch") then return end
    for _, e in ipairs(FIRST_PARTY) do
        if e.addon == "EasyFind_MapSearch" then
            local link = ns.BlueChatLink(PAGE_LINK .. (e.slug or e.copyName), e.project)
            print(ns.CHAT_LOGO .. L["MAP_EXT_MOVED"]:format(link))
            return
        end
    end
end
ns.TellMapTabSplit = TellMapTabSplit

-- installed(addon): the game's answer; a preview passes its own.
local function TellExtensions(installed)
    local db = EasyFind.db
    local from = db and db.extensionsNoticeFrom
    if not from or InCombatLockdown() then return end
    db.extensionsNoticeFrom = nil
    installed = installed or Installed
    local pages = ns.BlueChatLink(EXTENSIONS_LINK, L["FILTER_EXTENSIONS"])
    local went = Went(from)
    local msg
    if ns.CompareVersion(from, FIRST_EXTENSIONS) < 0 or #went == 0 then
        msg = L["EXT_NEW_FMT"]:format(ns.version, pages)
    else
        local names, missing = {}, {}
        for _, e in ipairs(went) do
            names[#names + 1] = e.name
            if e.slug and not installed(e.addon) then missing[#missing + 1] = ns.BlueChatLink(PAGE_LINK .. e.slug, e.project) end
        end
        msg = L[#went == 1 and "EXT_WENT_ONE_FMT" or "EXT_WENT_MANY_FMT"]:format(ns.version, Join(names))
        if #missing > 0 then
            msg = msg .. " " .. L[#missing == 1 and "EXT_GET_ONE_FMT" or "EXT_SPLIT_GET_FMT"]:format(Join(missing))
        end
        msg = msg .. " " .. L["EXT_OTHERS_FMT"]:format(pages)
    end
    print(ns.CHAT_LOGO .. msg)
end
ns.TellExtensions = TellExtensions

-- Asked for an extension that went, none installed: where to get it.
function ns.TellExtensionGone(addon)
    for _, e in ipairs(FIRST_PARTY) do
        if e.addon == addon and e.name then
            local msg = L["EXT_WENT_ONE_FMT"]:format(ns.version, e.name)
            if e.slug then msg = msg .. " " .. L["EXT_GET_ONE_FMT"]:format(ns.BlueChatLink(PAGE_LINK .. e.slug, e.project)) end
            print(ns.CHAT_LOGO .. msg)
            return
        end
    end
end

-- An extension of ours older than this EasyFind works with (min on its
-- entry): a line each session, with its page, until it is updated.
local function TellOutdated()
    for _, e in ipairs(FIRST_PARTY) do
        local v = e.min and C_AddOns.IsAddOnLoaded(e.addon) and C_AddOns.GetAddOnMetadata(e.addon, "Version")
        if v and ns.CompareVersion(v, e.min) < 0 then
            print(ns.CHAT_LOGO .. L["EXT_OUTDATED_FMT"]:format(ns.BlueChatLink(PAGE_LINK .. e.slug, e.project), v))
        end
    end
end
ns.TellOutdatedExtensions = TellOutdated

-- An extension's news in its .toc, there before one that loads on demand
-- is in: "## X-EasyFind-News: 1.10.0 First line ;; second line", another
-- language's in X-EasyFind-News-<locale>.
local NEWS_FIELD = "X-EasyFind-News"
local function TocNews(e)
    if not Installed(e.addon) or (e.hosts and not HostOn(e)) then return nil end
    local State = C_AddOns.GetAddOnEnableState
    if State and State(e.addon, UnitGUID("player")) == 0 then return nil end
    local Field = C_AddOns.GetAddOnMetadata
    local news = Field(e.addon, NEWS_FIELD .. "-" .. GetLocale()) or Field(e.addon, NEWS_FIELD)
    local version, text = (news or ""):match("^%s*(%d%S*)%s+(.+)$")
    if not version then return nil end
    return { version = version, title = e.project, text = (text:gsub("%s*;;%s*", "\n")) }
end

-- The news of each extension the player has, a new version's told once.
-- Returns this login's; ns.ExtensionNews keeps each NEWS_KEPT long, for the
-- What's New opened later. fresh: a new install, nothing to tell.
local NEWS_KEPT = 14 * 86400
ns.ExtensionNews = {}
function ns.GatherExtensionNews(fresh)
    local db = EasyFind.db
    db.extensionNews, db.extensionNewsAt = db.extensionNews or {}, db.extensionNewsAt or {}
    local seen, at, new, kept = db.extensionNews, db.extensionNewsAt, {}, {}
    local function Take(id, news)
        local isNew = not fresh and (seen[id] == nil or ns.CompareVersion(seen[id], news.version) < 0)
        seen[id] = news.version
        if isNew then
            at[id] = time()
            new[#new + 1] = news
        end
        if time() - (tonumber(at[id]) or 0) < NEWS_KEPT then kept[#kept + 1] = news end
    end
    for _, id in ipairs(ns.Extensions.order) do
        local wn = ns.Extensions.byID[id].whatsNew
        if type(wn) == "table" and type(wn.version) == "string" and type(wn.text) == "string" then
            Take(id, { title = wn.title or ns.Extensions.byID[id].name, version = wn.version, text = wn.text })
        end
    end
    for _, e in ipairs(FIRST_PARTY) do
        local news = TocNews(e)
        if news then Take(e.addon, news) end
    end
    ns.ExtensionNews = kept
    return new
end

-- The login line (picks of 2026-11-25 and 12-05): an addon of the
-- player's that an extension works with, the extension not installed: one
-- such, its own line; more, one line whose link lists them, never a line
-- each. None, the thanks line. Not before the tutorial; off with the tips switch.
local function PageLink(e) return ns.BlueChatLink(PAGE_LINK .. e.slug, e.project) end
local function ByAddon(addon)
    for _, e in ipairs(FIRST_PARTY) do
        if e.addon == addon then return e end
    end
end

-- One of ours by its folder: its page's link box.
function ns.ShowExtensionPageOf(addon)
    local e = ByAddon(addon)
    if e then ns.ShowExtensionPage(e.slug or e.copyName) end
end

-- The extensions to offer: { e, host, key } each. all: every one as if it
-- applied (the dev preview).
local function Offers(all)
    local out = {}
    for _, r in ipairs(REPLACES) do
        local e = ByAddon(r.offer)
        if e and (all or (C_AddOns.IsAddOnLoaded(r.addon) and not Installed(e.addon))) then
            out[#out + 1] = { e = e, host = r.host, key = r.key }
        end
    end
    for _, e in ipairs(FIRST_PARTY) do
        if e.slug and e.host and (all or (ns.ExtensionRunsHere(e) and HostOn(e) and not Installed(e.addon))) then
            out[#out + 1] = { e = e, host = e.host, key = "EXT_NUDGE_FMT" }
        end
    end
    return out
end

-- The line suggesting these offers, with its way out: one's own text;
-- several, one line whose link lists them (all: the preview's, every one).
local function OfferLine(offers, all)
    local list = {}
    for i, o in ipairs(offers) do list[i] = o.e end
    local text
    if #offers == 1 then
        text = L[offers[1].key]:format(offers[1].host, PageLink(offers[1].e))
    else
        local link = ns.BlueChatLink(OFFERS_LINK .. (all and ":all" or ""), L["EXT_NUDGE_LOOK"])
        text = L["EXT_NUDGE_MANY_FMT"]:format(link)
    end
    return SuggestLine(text, list), list
end

-- Each offer's own line.
function ns.ExtensionNudgeLines(all)
    local out = {}
    for _, o in ipairs(Offers(all)) do out[#out + 1] = OfferLine({ o }) end
    return out
end

-- The line for several (all: the preview's, every one).
function ns.ExtensionOffersLine(all)
    return (OfferLine(Offers(all), all))
end

-- The several's link: their extensions in the window.
function ns.ShowExtensionOffers(all)
    local list = {}
    for _, o in ipairs(Offers(all)) do list[#list + 1] = o.e end
    ShowWindow(list, L["EXT_WINDOW_YOURS"])
end
ns.OFFERS_LINK = OFFERS_LINK

function ns.ExtensionReminderLine()
    return L["EXT_REMIND_FMT"]:format(ns.BlueChatLink(EXTENSIONS_LINK, L["FILTER_EXTENSIONS"]))
end

local function ReminderDue()
    local db = EasyFind.db
    if db.extWindowAt and time() - (tonumber(db.extRemindAt) or 0) < REMIND_SEEN_APART then return false end
    for _, e in ipairs(FIRST_PARTY) do
        if e.slug and ns.ExtensionRunsHere(e) and not Installed(e.addon) then return true end
    end
    return false
end

-- /console typed or run from a macro: CVar Browser suggested a few seconds
-- on, out of a fight, or at a later day's tip. Hooked on ConsoleExec, as
-- the chat box runs commands from a cached copy of the slash table; only
-- when the client's /console handler called it, never an addon's own call.
local SUGGEST_DELAY = 3
local CONSOLE_OFFER = "EasyFind_CVarBrowser"
local function ConsoleLine(e) return SuggestLine(L["EXT_SUGGEST_CONSOLE_FMT"]:format(PageLink(e)), { e }) end
function ns.ExtensionConsoleLine() return ConsoleLine(ByAddon(CONSOLE_OFFER)) end

local function ConsoleOffer()
    local e = ByAddon(CONSOLE_OFFER)
    return e and e.slug and not Installed(e.addon) and Suggestable(e) and e or nil
end

-- The day's tip: a suggestion due for an addon, then for /console, else the
-- reminder.
local function TellTip()
    local db = EasyFind.db
    if not db or db.hideExtensionTips or not db.tutorialDone or TippedToday() then return end
    local due = {}
    for _, o in ipairs(Offers(false)) do
        if Suggestable(o.e) then due[#due + 1] = o end
    end
    local cvars = db.extConsoleUsed and ConsoleOffer()
    if #due > 0 then
        local line, list = OfferLine(due)
        Suggested(list)
        Tell(line)
    elseif cvars then
        Suggested({ cvars })
        Tell(ConsoleLine(cvars))
    elseif ReminderDue() then
        db.extRemindAt = time()
        Tell(ns.ExtensionReminderLine())
    end
end
ns.TellExtensionTip = TellTip

local function OnConsole()
    local db = EasyFind.db
    if suggest.pending or not (db and db.tutorialDone) or db.hideExtensionTips then return end
    local e = ConsoleOffer()
    if not e then return end
    local stack = debugstack(2, 6, 0) or ""
    if not (stack:find("SlashCommands", 1, true) or stack:find("ChatFrame", 1, true)) then return end
    db.extConsoleUsed = true
    if TippedToday() then return end
    suggest.pending = true
    C_Timer.After(SUGGEST_DELAY, function()
        suggest.pending = nil
        if TippedToday() or InCombatLockdown() then return end
        Suggested({ e })
        Tell(ConsoleLine(e))
    end)
end
ns.ExtensionConsoleUsed = OnConsole   -- tests
if _G.ConsoleExec then hooksecurefunc("ConsoleExec", OnConsole) end

-- The day's tip comes some minutes into play, out of a fight and an
-- instance: at login it is lost among every addon's lines (2026-12-09).
local TIP_AFTER_MIN, TIP_AFTER_MAX, TIP_RETRY = 300, 1200, 30
local function TipWhenFree()
    if InCombatLockdown() or IsInInstance() then
        C_Timer.After(TIP_RETRY, TipWhenFree)
        return
    end
    TellTip()
end

local noticeWatch = CreateFrame("Frame")
noticeWatch:Hide()
noticeWatch:RegisterEvent("PLAYER_LOGIN")
noticeWatch:SetScript("OnEvent", function(self)
    self:UnregisterAllEvents()
    C_Timer.After(10, function()
        TellMapTabSplit()
        TellExtensions()
        TellOutdated()
    end)
    C_Timer.After(math.random(TIP_AFTER_MIN, TIP_AFTER_MAX), TipWhenFree)
end)
