local _, ns = ...

local Text = ns.ResultText
local L = ns.L
local sformat = ns.Utils.sformat
local mfloor = math.floor

local KEY_ABBREV = {
    SHIFT = "S", CTRL = "C", ALT = "A", META = "M",
    PAGEDOWN = "PgDn", PAGEUP = "PgUp",
    HOME = "Home", END = "End",
    DELETE = "Del", INSERT = "Ins",
    BACKSPACE = "BkSp", SPACE = "Spc",
    ESCAPE = "Esc", ENTER = "Ent",
    PRINTSCREEN = "PrtSc",
    MOUSEWHEELUP = "MWU", MOUSEWHEELDOWN = "MWD",
    BUTTON3 = "MB3", BUTTON4 = "MB4", BUTTON5 = "MB5",
}
function Text:AbbrevBinding(binding)
    if not binding or binding == "" then return _G["NOT_BOUND"] or "Not Bound" end
    local out = {}
    for part in binding:gmatch("[^%-]+") do
        local up = part:upper()
        local short = KEY_ABBREV[up]
        if not short then
            -- NUMPAD0-9 -> Num0, NUMPADDIVIDE -> Num/, etc.
            local n = up:match("^NUMPAD(%d)$")
            if n then short = "Num" .. n end
        end
        out[#out + 1] = short or part
    end
    return table.concat(out, "-")
end

-- Set a FontString's text and append "..." when the rendered string
-- exceeds the FontString's anchor-bounded width. Used for result-row
-- titles and any other single-line label that must clip cleanly
-- instead of overflowing into the next row's space (WoW doesn't
-- auto-add ellipses for anchor-clipped FontStrings).
local function applyClip(fs)
    local text = fs._unclippedText
    if not text or text == "" then
        fs:SetText("")
        return
    end
    fs:SetText(text)
    -- Use anchor-derived bounds (GetLeft / GetRight) instead of
    -- GetWidth(): GetWidth() on an L+R anchored FontString can return
    -- the natural string width when the text overflows.
    local left, right = fs:GetLeft(), fs:GetRight()
    local maxW
    if left and right and right > left then
        maxW = right - left
    else
        maxW = fs:GetWidth() or 0
    end
    if not maxW or maxW <= 0 then return end
    local getW = fs.GetUnboundedStringWidth
    local strW = getW and fs:GetUnboundedStringWidth() or fs:GetStringWidth() or 0
    if strW <= maxW then return end
    -- A colored title (|cffa335ee...|r, or the named |cnIQ4: form) clips
    -- inside its wrapper: the escape stays whole and the |r stays last.
    local open, inner = text:match("^(|c%x%x%x%x%x%x%x%x)(.-)|r$")
    if not open then open, inner = text:match("^(|cn[^:|]+:)(.-)|r$") end
    local body = open and inner or text
    -- The longest cut that fits, halving: a width grows with its text.
    local lo, hi, best = 1, #body - 1, 1
    while lo <= hi do
        local cut = mfloor((lo + hi) / 2)
        fs:SetText(open and (open .. body:sub(1, cut) .. "...|r") or (body:sub(1, cut) .. "..."))
        local w = getW and fs:GetUnboundedStringWidth() or fs:GetStringWidth() or 0
        if w <= maxW then best, lo = cut, cut + 1 else hi = cut - 1 end
    end
    fs:SetText(open and (open .. body:sub(1, best) .. "...|r") or (body:sub(1, best) .. "..."))
end

-- The bound read in the frame a row's right-side widget was re-anchored
-- is still last frame's: every title set this frame is clipped once more
-- next frame, in one pass.
local reclip, reclipQueued = {}, false
local function FlushReclip()
    reclipQueued = false
    for i = 1, #reclip do
        local fs = reclip[i]
        reclip[i] = nil
        if fs._unclippedText then applyClip(fs) end
    end
end

-- A title the clip passes leave as set: a color inside it the cut cannot
-- keep whole. A plain SetText would be undone by the next re-clip.
function Text:SetUnclippedText(fs, text)
    if not fs then return end
    fs._unclippedText = nil
    fs:SetText(text or "")
end

function Text:SetClippedText(fs, text)
    if not fs then return end
    fs._unclippedText = text or ""
    applyClip(fs)
    if C_Timer and C_Timer.After then
        reclip[#reclip + 1] = fs
        if not reclipQueued then
            reclipQueued = true
            C_Timer.After(0, FlushReclip)
        end
    end
    -- Re-clip on parent-frame size changes so a later layout pass (e.g.
    -- when the row's right-side widget shows / hides / re-anchors after
    -- the row's title was already set) doesn't leave the title clipped
    -- against the previous bound. Idempotent: re-clipping uses the
    -- stored original text, never the already-trimmed string.
    if not fs._sizeHookInstalled then
        fs._sizeHookInstalled = true
        local parent = fs:GetParent()
        if parent and parent.HookScript then
            parent:HookScript("OnSizeChanged", function()
                if fs._unclippedText then applyClip(fs) end
            end)
        end
    end
end


-- A map row's kind by its category: the client's own names, else ours.
local MAP_KIND_GLOBALS = {
    zone = "ZONE", dungeon = "LFG_TYPE_DUNGEON", raid = "RAID", delve = "DELVE_LABEL",
    flightmaster = "MINIMAP_TRACKING_FLIGHTMASTER", mailbox = "MINIMAP_TRACKING_MAILBOX",
    innkeeper = "MINIMAP_TRACKING_INNKEEPER", auctionhouse = "MINIMAP_TRACKING_AUCTIONEER",
    repairvendor = "MINIMAP_TRACKING_REPAIR", stablemaster = "MINIMAP_TRACKING_STABLEMASTER",
    trainer = "MINIMAP_TRACKING_TRAINER_CLASS", barber = "MINIMAP_TRACKING_BARBER",
    transmogrifier = "MINIMAP_TRACKING_TRANSMOGRIFIER", battlemasters = "MINIMAP_TRACKING_BATTLEMASTER",
    pvpquest = "MINIMAP_TRACKING_BATTLEMASTER", upgradevendor = "ITEM_UPGRADE", bank = "BANK",
    vendor = "MERCHANT", voidstorage = "VOID_STORAGE", rare = "ITEM_QUALITY3_DESC",
    craftingorders = "PROFESSIONS_CRAFTING_ORDERS_TAB_NAME",
}
local MAP_KIND_STRINGS = {
    npc = "MAP_KIND_NPC", boat = "MAP_KIND_BOAT", zeppelin = "MAP_KIND_ZEPPELIN",
    portal = "MAP_KIND_PORTAL", tram = "MAP_KIND_TRAM", treasure = "MAP_KIND_TREASURE",
}

local function MapKind(data)
    local cat = data.category
    if cat == "zone" and Enum and Enum.UIMapType and data.zoneMapType == Enum.UIMapType.Continent then
        return _G["CONTINENT"]
    end
    -- A creature by its title or type and its level, not just "NPC"; one
    -- found by what it sells by its title alone.
    if cat == "npc" then
        local kind = not data.soldName and data.npcKind or data.npcTitle
        if kind then return kind end
    end
    local g = MAP_KIND_GLOBALS[cat]
    if g and _G[g] then return _G[g] end
    local key = MAP_KIND_STRINGS[cat] or (cat and cat:find("^prof_") and "MAP_KIND_PROF_TRAINER")
    return key and L[key] or nil
end

-- A map row's subtext: its kind and zone, or what it sells.
local function MapSubtext(data)
    local typeLabel = MapKind(data)
    -- Use only the immediate parent zone, not the full continent path.
    -- pathPrefix can be "Continent > Region > Zone"; take the last segment.
    local zone = data.zoneName or data.pathPrefix
    if zone then
        local lastSep = zone:find(">[^>]*$")
        if lastSep then
            zone = zone:sub(lastSep + 1):match("^%s*(.-)%s*$")
        end
    end
    -- A vendor whose stock holds what was typed: its kind, where, the item.
    if data.soldName and typeLabel and zone and zone ~= "" then
        return sformat(L["NPC_SUBTEXT_SELLS_FMT"], typeLabel, zone, data.soldName)
    end
    -- A weapon master (its name is its kind): where, the weapons it teaches.
    if data.teachesText and data.teachesText ~= "" then
        if zone and zone ~= "" then return sformat(L["NPC_SUBTEXT_TEACHES_FMT"], zone, data.teachesText) end
        return data.teachesText
    end
    if data.matchNote then
        return (zone and zone ~= "") and (data.matchNote .. ", " .. zone) or data.matchNote
    end
    local text = zone or _G["WORLD_MAP"] or "Map"
    if typeLabel and zone and zone ~= "" then
        text = typeLabel .. ": " .. zone
    elseif typeLabel then
        text = typeLabel
    end
    -- An instance some character is saved to says who, and until when.
    if (data.category == "dungeon" or data.category == "raid") and ns.Characters and ns.Characters.SavedSubtext then
        local saved = ns.Characters.SavedSubtext(data.name, data.instanceID)
        if saved then return text .. ", " .. saved end
    end
    return text
end

function Text:GetFlatSubtext(data)
    if not data then return "" end
    if data.calculatorResult then return L["SUBTEXT_EXPRESSION"] end
    if ns.IsApplicationLauncher and ns.IsApplicationLauncher(data) then
        return L["SUBTEXT_APP"]
    end
    if data.snippetsLauncher then return L["SUBTEXT_SNIPPETS_MENU"] end
    -- Its value is drawn apart (Render.SecretValue).
    if data.secretFormat then return "" end
    if data.searchCommandDesc then return data.searchCommandDesc end
    if data.holidayStart then return ns.Holidays.Line(data) end
    if data.eventStart then return ns.Holidays.EventLine(data) end
    if data.addonName then return ns.AddOns.Line(data) end
    if data.quickFilterAliasText then return data.quickFilterAliasText end
    if data.quickFilterDef then return data.quickFilterDef.label or L["QUICK_FILTER"] end
    -- An addon's setting: the addon, then the page it is on.
    if data.addon then
        local path = data.path
        local last = path and path[#path]
        if last and #path > 1 and last ~= data.addon then return data.addon .. ": " .. last end
        return data.addon
    end
    -- A boss names its kind with its instance: "Dungeon boss: Uldaman".
    if data.category == "Boss" and data.instanceName then
        return sformat(L[data.isRaidBoss and "SUBTEXT_RAID_BOSS" or "SUBTEXT_DUNGEON_BOSS"], data.instanceName)
    end
    if data.path and #data.path > 0 then
        return data.path[#data.path]
    end
    if data.mapSearchResult then
        local text = MapSubtext(data)
        -- A list of a kind of place (repair, ammo) comes nearest first:
        -- each row says how far, ahead of the rest so it is never cut.
        if data.nearYards then
            -- In the GPS's unit when it is loaded.
            local yd = math.floor(data.nearYards + 0.5)
            local far = ns.GPS and ns.GPS.DistanceText and ns.GPS.DistanceText(yd) or sformat(L["GPS_UNIT_YD"], yd)
            return far .. ", " .. text
        end
        return text
    end
    if data.mountID then return _G["MOUNT"] or "Mount" end
    if data.toyItemID then return _G["TOY"] or "Toy" end
    if data.petID then return _G["PET"] or "Pet" end
    if data.outfitID then return _G["TRANSMOG_OUTFIT_NAME_DEFAULT"] or "Outfit" end
    if data.heirloomItemID then return _G["ITEM_QUALITY7_DESC"] or "Heirloom" end
    if data.transmogSetID then return L["SUBTEXT_APPEARANCE_SET"] end
    if data.appearanceItemID then return L["SUBTEXT_APPEARANCE_ITEM"] end
    if data.itemID and data.category == "Loot" then
        if not data.lootInstanceName then return _G["LOOT"] or "Loot" end
        return sformat(L[data.lootSourceType == "Raid" and "SUBTEXT_RAID_LOOT" or "SUBTEXT_DUNGEON_LOOT"],
            data.lootInstanceName)
    end
    -- Naming the holders is the whole point of a stored-item result: the item
    -- is not reachable from here, so what the row answers is who has it.
    if data.storedSubtext then return data.storedSubtext end
    -- A row on an item's sources page: what the source is to the item.
    if data.sourceNote then return data.sourceNote end
    if data.category == "Ability" and data.treeName and data.treeName ~= "" then
        return sformat(L["SUBTEXT_TREE_ABILITY"], data.treeName)
    end
    -- Recipe rows show their PROFESSION name (e.g. "Inscription"), which
    -- disambiguates same-named recipes across professions. Parent profession
    -- rows have no professionRecipeID and keep the generic category, since
    -- their main text is already the profession name.
    if data.professionRecipeID or data.classicRecipe then
        return data.professionName or data.category or ""
    end
    -- An extension's row with no category of its own: its provider's name, never its key.
    local provider = ns.Extensions and ns.Extensions.ProviderOf and ns.Extensions.ProviderOf(data)
    if provider and provider.category == provider.key then return provider.label or "" end
    return data.category or ""
end

-- A stored-item row names its holders already.
local HOLDER_ROWS = { Bag = true, Bank = true, Warband = true, Gear = true, ["Guild Bank"] = true, Mail = true }
local altsOwned, ownedStamp = {}, nil
local GetItemCount = C_Item and C_Item.GetItemCount or _G["GetItemCount"]

-- "Owned: 40, 28 on alts": the played character's own live, the others'
-- summed from their last scans (Alt lists each); ownCounted: alts alone.
function Text:OwnedText(data)
    local itemID = data.itemID
    if not itemID or HOLDER_ROWS[data.category] or data.storedHolders or not ns.StoredItemCounts then return nil end
    local byChar, stamp = ns.StoredItemCounts(itemID)
    if stamp ~= ownedStamp then
        wipe(altsOwned)
        ownedStamp = stamp
    end
    local alts = altsOwned[itemID]
    if alts == nil then
        local currentKey = ns.CurrentCharacterKey()
        alts = 0
        for charKey, c in pairs(byChar or {}) do
            if charKey ~= currentKey and c.name then
                alts = alts + (c.bags or 0) + (c.bank or 0) + (c.mail or 0) + (c.guild or 0)
            end
        end
        altsOwned[itemID] = alts
    end
    local onAlts = alts > 0 and sformat(L["SUBTEXT_ON_ALTS_FMT"], alts) or nil
    if data.ownCounted then return onAlts end
    -- The game counts bags and bank; the mail is from its last visit.
    local me = byChar and byChar[ns.CurrentCharacterKey()]
    local mine = (GetItemCount and GetItemCount(itemID, true) or 0) + (me and me.mail or 0)
    if mine > 0 then return sformat(L["SUBTEXT_OWNED_FMT"], onAlts and (mine .. ", " .. onAlts) or tostring(mine)) end
    return onAlts and sformat(L["SUBTEXT_OWNED_FMT"], onAlts) or nil
end

-- The subtext a row shows: the flat one, who owns its item or the key
-- that casts it, then a decorator's part.
function Text:GetShownSubtext(data)
    local subtext = self:GetFlatSubtext(data)
    -- An item row a typed level range kept: the level its item asks for.
    local asks = data and ns.LevelRange and ns.LevelRange.Note(data)
    if asks then subtext = subtext ~= "" and (subtext .. ", " .. asks) or asks end
    local owned = data and self:OwnedText(data)
    if owned then subtext = subtext ~= "" and (subtext .. ", " .. owned) or owned end
    -- On @skillups, a recipe the bags can make now: how many.
    if data and data.professionRecipeID and ns.SkillUps and ns.SkillUps.OnPage() and ns.ResultHandlers.CanCraft(data) then
        local count = ns.ResultHandlers.CraftableCount(data.professionRecipeID)
        if count and count > 0 then subtext = subtext .. ", " .. sformat(L["SUBTEXT_MAKES_FMT"], count) end
    end
    -- An ability on the bars: the key that casts it.
    if data and data.category == "Ability" and data.spellID and ns.Keys then
        local key = ns.Keys.SpellKey(data.spellID, data.spellName)
        if key then
            local text = sformat(L["SUBTEXT_KEY_FMT"], key)
            subtext = subtext ~= "" and (subtext .. ", " .. text) or text
        end
    end
    local part = data and ns.Extensions and ns.Extensions.DecoratorSubtext and ns.Extensions.DecoratorSubtext(data)
    if not part then return subtext end
    return subtext ~= "" and (subtext .. ", " .. part) or part
end
