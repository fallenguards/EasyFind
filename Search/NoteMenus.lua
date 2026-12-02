local _, ns = ...
local L = ns.L

-- Unit notes from the core: the key a player's note is filed under, the
-- tag a unit becomes, and "Make note" on the right-click menus of players
-- and NPCs, which opens that note in the Notes companion (made when there
-- is none). The client's menu system runs additions like this one
-- securely (Menu.ModifyMenu).

local issecret = _G.issecretvalue or function() return false end
local sformat = string.format

local function Realm(realm)
    if type(realm) == "string" and realm ~= "" and not issecret(realm) then return (realm:gsub("%s", "")) end
    return ns.NormalizedRealmName() or ""
end

-- First name and realm, no spaces: a Forever surname ("First Surname") is
-- left out, so one player keeps one key however a client shows the name.
function ns.NotesPlayerKey(name, realm)
    if type(name) ~= "string" or name == "" or issecret(name) then return nil end
    local base, inName = name:match("^([^%-]+)%-(.+)$")
    base = (base or name):match("^(%S+)")
    if not base then return nil end
    return base .. "-" .. Realm(inName or realm)
end

-- A unit as a note tag: a player by key, a creature by its NPC id; nil
-- for yourself, pets and names the client keeps secret.
function ns.NotesUnitEntry(unit)
    if not (unit and UnitExists(unit)) or UnitIsUnit(unit, "player") then return nil end
    if UnitIsPlayer(unit) then
        local full = GetUnitName(unit, true)
        if type(full) ~= "string" or issecret(full) then return nil end
        local key = ns.NotesPlayerKey(full)
        local _, classFile = UnitClass(unit)
        return key and { type = "player", id = key, name = GetUnitName(unit, false) or full, class = classFile } or nil
    end
    local guid = UnitGUID(unit)
    if type(guid) ~= "string" or issecret(guid) then return nil end
    local npcID = tonumber(guid:match("Creature%-%d+%-%d+%-%d+%-%d+%-(%d+)%-"))
    if not npcID then return nil end
    local name = UnitName(unit)
    if type(name) ~= "string" or issecret(name) then name = nil end
    return { type = "npc", id = npcID, name = name or sformat(L["NOTES_NPC_FMT"], npcID) }
end

local UNIT_MENUS = {
    "PLAYER", "PARTY", "RAID_PLAYER", "RAID", "FRIEND", "FRIEND_OFFLINE", "ENEMY_PLAYER",
    "GUILD", "GUILD_OFFLINE", "COMMUNITIES_GUILD_MEMBER", "COMMUNITIES_WOW_MEMBER",
    "CHAT_ROSTER", "TARGET", "FOCUS", "BOSS", "RECENT_ALLY", "RECENT_ALLY_OFFLINE",
}

-- The unit a menu is about as a tag, or nil (yourself, a name the client
-- keeps secret).
local function MenuUnit(contextData)
    if not contextData then return nil end
    local unit = contextData.unit
    if unit and UnitExists(unit) then return ns.NotesUnitEntry(unit) end
    local name = contextData.name
    if type(name) ~= "string" or name == "" or issecret(name) then return nil end
    local key = ns.NotesPlayerKey(name, contextData.server)
    if not key or key == ns.NotesPlayerKey(ns.PlayerName(), ns.RealmName()) then return nil end
    return { type = "player", id = key, name = name:match("^([^%-]+)") or name }
end

-- A unit's menu the game lays out from secret values (in a fight, a name or
-- a frame it keeps secret): an addon's entry there makes that layout ours,
-- and it errors on them (a battleground's unit frames, 2026-12-02). Our
-- addons add nothing to such a menu.
function ns.UnitMenuRestricted(owner, contextData)
    if InCombatLockdown() then return true end
    local unit = contextData and contextData.unit
    if contextData and issecret(contextData.name) or unit and issecret(UnitName(unit)) then return true end
    return owner ~= nil and owner.GetLeft ~= nil and issecret(owner:GetLeft())
end

local function AddMakeNote(owner, root, contextData)
    if ns.UnitMenuRestricted(owner, contextData) then return end
    if not (EasyFind.db and EasyFind.db.notesPlayerMenu ~= false) then return end
    if not (ns.IsCompanionLoadable and ns.IsCompanionLoadable("EasyFind_Notes")) then return end
    local entry = MenuUnit(contextData)
    if not entry then return end
    local has = EasyFind.API.HasAction("notes", "findUnitNote") and EasyFind.API.CallAction("notes", "findUnitNote", entry)
    root:CreateDivider()
    root:CreateButton(has and L["NOTES_OPEN_NOTE"] or L["NOTES_MAKE_NOTE"], function()
        EasyFind.API.CallAction("notes", "openUnitNote", entry)
    end)
end

if Menu and Menu.ModifyMenu then
    for i = 1, #UNIT_MENUS do
        Menu.ModifyMenu("MENU_UNIT_" .. UNIT_MENUS[i], AddMakeNote)
    end
end

-- The note click on an item (bags, bank, character, loot) or a spell in
-- the spellbook opens its note, made when there is none, shown on its
-- tooltip as a portrait's is: the right button with these keys held, Ctrl
-- unless another is picked in the Notes settings (another addon may hold
-- that click), or none. The game has no action of its own for any of
-- them; never Shift alone, its socketing click.
local NOTE_CLICKS = { "CTRL", "ALT", "CTRL-SHIFT", "CTRL-ALT", "ALT-SHIFT", "off" }
ns.NOTE_CLICKS = NOTE_CLICKS

function ns.NoteClick()
    local saved = EasyFind.db and EasyFind.db.notesClick
    for i = 1, #NOTE_CLICKS do
        if NOTE_CLICKS[i] == saved then return saved end
    end
    return NOTE_CLICKS[1]
end

-- "Ctrl+Right-click", the keys in the client's own words; nil for none.
local KEY_TEXT = { CTRL = "CTRL_KEY_TEXT", ALT = "ALT_KEY_TEXT", SHIFT = "SHIFT_KEY_TEXT" }
function ns.NoteClickText(click)
    click = click or ns.NoteClick()
    if click == "off" then return nil end
    local words = {}
    for key in click:gmatch("[^-]+") do
        local word = _G[KEY_TEXT[key]] or key
        words[#words + 1] = word:sub(1, 1) .. word:sub(2):lower()
    end
    words[#words + 1] = L["NOTES_RIGHT_CLICK"]
    return table.concat(words, "+")
end

-- button: the one a click handler was given, else the client's own answer.
local function NoteClicked(button)
    local click = ns.NoteClick()
    button = button or (GetMouseButtonClicked and GetMouseButtonClicked())
    if click == "off" or button ~= "RightButton" then return false end
    return (IsControlKeyDown() and true or false) == (click:find("CTRL", 1, true) ~= nil)
        and (IsShiftKeyDown() and true or false) == (click:find("SHIFT", 1, true) ~= nil)
        and (IsAltKeyDown() and true or false) == (click:find("ALT", 1, true) ~= nil)
end

-- For our other addons that pass the click on themselves.
function EasyFind:IsNoteClick(button) return NoteClicked(button) end

-- bound: the hover-note key, which the menus' setting does not turn off.
local function OpenObjectNote(entry, bound)
    if not bound and not (EasyFind.db and EasyFind.db.notesPlayerMenu ~= false) then return end
    if not (ns.IsCompanionLoadable and ns.IsCompanionLoadable("EasyFind_Notes")) then return end
    EasyFind.API.CallAction("notes", "openUnitNote", entry)
end

if hooksecurefunc then
    hooksecurefunc("HandleModifiedItemClick", function(link)
        if type(link) ~= "string" or issecret(link) or not NoteClicked() then return end
        local id = tonumber(link:match("|Hitem:(%d+)"))
        if id then OpenObjectNote({ type = "item", id = id, name = link:match("%[(.-)%]") or tostring(id) }) end
    end)
end

-- For our other addons (ClassicUI Forever's spellbook): the note on a
-- "spell" or "item" by id, made when there is none, as the note click.
function EasyFind:OpenObjectNote(kind, id, name)
    if (kind ~= "spell" and kind ~= "item") or type(id) ~= "number" then return end
    OpenObjectNote({ type = kind, id = id, name = name or tostring(id) })
end

-- The note for what the game tooltip shows now (the hover-note key): a
-- spell on a bar or in the spellbook, an item, a player or an NPC.
function ns.OpenHoveredNote()
    local tip = GameTooltip
    if not (tip and tip:IsShown()) then return end
    local data = tip.GetPrimaryTooltipData and tip:GetPrimaryTooltipData()
    local kinds = Enum and Enum.TooltipDataType or {}
    local id = data and data.id
    if type(id) == "number" and not issecret(id) then
        if data.type == kinds.Spell then
            local name = C_Spell and C_Spell.GetSpellName and C_Spell.GetSpellName(id)
            return OpenObjectNote({ type = "spell", id = id, name = name or tostring(id) }, true)
        elseif data.type == kinds.Item then
            local name = C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(id)
            return OpenObjectNote({ type = "item", id = id, name = name or tostring(id) }, true)
        end
    end
    local okS, spellName, spellID = pcall(tip.GetSpell, tip)
    if okS and type(spellID) == "number" and not issecret(spellID) then
        return OpenObjectNote({ type = "spell", id = spellID, name = spellName or tostring(spellID) }, true)
    end
    local okI, itemName, link = pcall(tip.GetItem, tip)
    local itemID = okI and type(link) == "string" and not issecret(link) and tonumber(link:match("|Hitem:(%d+)"))
    if itemID then return OpenObjectNote({ type = "item", id = itemID, name = itemName or tostring(itemID) }, true) end
    local okU, _, unit = pcall(tip.GetUnit, tip)
    local entry = okU and type(unit) == "string" and not issecret(unit) and ns.NotesUnitEntry(unit)
    if entry then OpenObjectNote(entry, true) end
end

-- The spellbook's entries take their methods from its item mixin when they
-- are made, which is when the book first shows: hooked as it loads.
local spellBookHooked = false
local function HookSpellBook()
    local mixin = _G.SpellBookItemMixin
    if spellBookHooked or not (mixin and mixin.OnModifiedIconClick and hooksecurefunc) then return end
    spellBookHooked = true
    ns.SpellBookNoteHook = mixin
    hooksecurefunc(mixin, "OnModifiedIconClick", function(self, button)
        if not NoteClicked(button) then return end
        local info = self.spellBookItemInfo
        local id = info and info.spellID
        if type(id) == "number" then
            OpenObjectNote({ type = "spell", id = id, name = info.name or tostring(id) })
        end
    end)
end
do
    local watch = CreateFrame("Frame")
    watch:RegisterEvent("ADDON_LOADED")
    watch:SetScript("OnEvent", function(self, _, name)
        if name ~= "Blizzard_PlayerSpells" then return end
        HookSpellBook()
        self:UnregisterAllEvents()
    end)
    if C_AddOns and C_AddOns.IsAddOnLoaded and C_AddOns.IsAddOnLoaded("Blizzard_PlayerSpells") then
        HookSpellBook()
        watch:UnregisterAllEvents()
    end
end

-- The tooltip of an item or spell the note click makes a note for says
-- so, where that click reaches us: bag and bank items, the character's
-- slots, loot, the spellbook and the messenger's links. Action bars cast on
-- a modified right-click, so they get no hint.
local function NoteClickOwner(owner)
    if not owner then return false end
    if owner._efNoteClicks then return true end
    local modified = owner.OnModifiedClick
    local bag, bank = _G.ContainerFrameItemButtonMixin, _G.BankPanelItemButtonMixin
    if modified and ((bag and modified == bag.OnModifiedClick) or (bank and modified == bank.OnModifiedClick)) then
        return true
    end
    local name = owner.GetName and owner:GetName()
    if type(name) == "string" and not issecret(name) and name:match("^Character%a+Slot$") then return true end
    local parent = owner.GetParent and owner:GetParent()
    if parent and parent.Item == owner and parent.GetSlotIndex then return true end
    return owner.spellBookItemInfo ~= nil or (parent and parent.spellBookItemInfo ~= nil) or false
end

local function AddNoteClickHint(tooltip, kind, id)
    local db = EasyFind.db
    if not (db and db.notesClickHint ~= false and db.notesPlayerMenu ~= false) then return end
    if tooltip ~= GameTooltip or type(id) ~= "number" or issecret(id) then return end
    if not (ns.IsCompanionLoadable and ns.IsCompanionLoadable("EasyFind_Notes")) then return end
    if not NoteClickOwner(tooltip:GetOwner()) then return end
    local click = ns.NoteClickText()
    if not click then return end
    local API = EasyFind.API
    local has = API.HasAction("notes", "findUnitNote") and API.CallAction("notes", "findUnitNote", { type = kind, id = id })
    local c = _G.GREEN_FONT_COLOR
    tooltip:AddLine(sformat(has and L["NOTES_HINT_OPEN_FMT"] or L["NOTES_HINT_MAKE_FMT"], click),
        c and c.r or 0.1, c and c.g or 1, c and c.b or 0.1)
end

if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum and Enum.TooltipDataType then
    TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, function(tooltip, data)
        AddNoteClickHint(tooltip, "item", data and data.id)
    end)
    if Enum.TooltipDataType.Spell then
        TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Spell, function(tooltip, data)
            AddNoteClickHint(tooltip, "spell", data and data.id)
        end)
    end
end
