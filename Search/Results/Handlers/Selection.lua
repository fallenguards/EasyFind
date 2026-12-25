local _, ns = ...

local Search = ns.Search
local Handlers = ns.ResultHandlers
local Icons = ns.ResultIcons
local Openers = ns.SearchOpeners
local Utils = ns.Utils

local ipairs = Utils.ipairs
local InCombatLockdown = InCombatLockdown
local C_Item = C_Item
local C_MountJournal = C_MountJournal
local C_PetJournal = C_PetJournal
local C_TransmogSets = C_TransmogSets

function Handlers:FinishResultSelection()
    Search:SetSelectingResult(true)
    Search:GetSearchFrame().editBox:SetText("")
    Search:GetSearchFrame().editBox:ClearFocus()
    Search:GetSearchFrame().editBox.placeholder:Show()
    -- A quick filter is part of the query, so clearing the query clears it too
    -- (ESC already does this). Leaving the '@' pill behind silently narrows the
    -- next search the user types. No refresh: the bar is being dismissed.
    Search:ClearQuickFilter(false)
    Search:HideQuickFilterSuggestions()
    Search:SetSelectingResult(false)
    if EasyFind.db.autoHide then
        self:Hide()
    else
        self:HideResults()
        if EasyFind.db.smartShow then
            Search:GetSearchFrame().smartShowFadeOut()
        end
    end
end

-- OpenProfessionUIToSkillLine wants a profession's CHILD skill line -- the
-- expansion page, e.g. 2912 for Midnight Herbalism -- never the parent (182).
-- Given the child it opens a fully populated window; given the parent it shows
-- the frame with no recipe dataProvider, so the list reads "no results with
-- your current filters" and closing it throws from StoreCollapses.
--
-- Derived, never captured: GetAllProfessionTradeSkillLines lists every child
-- line newest-expansion-first, and GetProfessionInfoBySkillLineID says which
-- profession each belongs to, so the first match for this profession IS the
-- current page. (Verified against the two hand-captured values this replaces:
-- Herbalism 2912 and Enchanting 2874 both sit at the front of that list.)
-- GetProfessionChildSkillLineID looks like the obvious call but returns 0
-- until a profession window has been opened, so it cannot be used to open one.
local function ResolveChildSkillLine(parentSkillLine)
    local ts = C_TradeSkillUI
    if not (parentSkillLine and ts and ts.GetAllProfessionTradeSkillLines
            and ts.GetProfessionInfoBySkillLineID) then
        return nil
    end
    local okParent, parentInfo = pcall(ts.GetProfessionInfoBySkillLineID, parentSkillLine)
    if not (okParent and type(parentInfo) == "table" and parentInfo.profession) then
        return nil
    end
    local okAll, allLines = pcall(ts.GetAllProfessionTradeSkillLines)
    if not (okAll and type(allLines) == "table") then return nil end
    -- That list is every expansion page in the GAME, not the ones this
    -- character has. Opening a page they never leveled gives a window with no
    -- recipes to provide -- which is the blank list, and why the two captured
    -- IDs worked (they name pages that character actually has). So take the
    -- newest page this character has SKILL in, and only fall back to the
    -- newest page at all if none of them report skill.
    local firstMatch
    for i = 1, #allLines do
        local lineID = allLines[i]
        if lineID and lineID ~= parentSkillLine then
            local okInfo, info = pcall(ts.GetProfessionInfoBySkillLineID, lineID)
            if okInfo and type(info) == "table" and info.profession == parentInfo.profession then
                firstMatch = firstMatch or lineID
                if (info.skillLevel or 0) > 0 then return lineID end
            end
        end
    end
    return firstMatch
end

-- Opening a profession COLD is the whole difficulty. Blizzard_Professions
-- loads on demand, and OpenProfessionUIToSkillLine triggers that load itself,
-- so the frame can show before its recipe list has a data provider: an empty
-- list reading "no results with your current filters", and StoreCollapses
-- throwing on close. Warm, the same skill line opens correctly -- which is how
-- we know the ID is right and the timing is not.
--
-- So load the addon first, then open, then verify the list actually got its
-- provider and re-issue once if it did not. Same shape as the recipe path's
-- cold-session retry.
local function ProfessionListHasData()
    local frame = _G["ProfessionsFrame"]
    local list = frame and frame.CraftingPage and frame.CraftingPage.RecipeList
    local scrollBox = list and list.ScrollBox
    if not (scrollBox and scrollBox.GetDataProvider) then return nil end
    local ok, provider = pcall(scrollBox.GetDataProvider, scrollBox)
    if not ok then return nil end
    return provider ~= nil
end

-- Load first so an open call is never also an addon load; the load half of
-- a combined call is what races the aim (page or recipe selection) away.
local function EnsureProfessionsLoaded()
    if C_AddOns and C_AddOns.LoadAddOn and C_AddOns.IsAddOnLoaded
       and not C_AddOns.IsAddOnLoaded("Blizzard_Professions") then
        pcall(C_AddOns.LoadAddOn, "Blizzard_Professions")
    end
end

local function OpenProfessionPage(openID)
    local openProf = _G["OpenProfessionUIToSkillLine"]
    if not openProf then return false end
    EnsureProfessionsLoaded()
    pcall(openProf, openID)
    -- One re-issue if the list came up without data, guarded by an explicit
    -- false (nil = we could not inspect it, so leave it alone). Recipe data
    -- is a server round trip, so a next-frame check would always see the
    -- provider still missing and re-issue into the first open's own init;
    -- check only after the reply has had time to land, and never re-open a
    -- window the user already closed.
    Utils.SafeAfter(0.35, function()
        local frame = _G["ProfessionsFrame"]
        if frame and frame:IsShown() and ProfessionListHasData() == false then
            pcall(openProf, openID)
        end
    end)
    return true
end

-- The recipe the window is actually displaying, via Blizzard's own accessor
-- (ProfessionsCrafting.lua reads the same path). nil = no window / no form /
-- nothing shown.
local function DisplayedRecipeID()
    local profFrame = _G["ProfessionsFrame"]
    local form = profFrame and profFrame.CraftingPage
        and profFrame.CraftingPage.SchematicForm
    if not (form and form.GetRecipeInfo) then return nil end
    local ok, info = pcall(form.GetRecipeInfo, form)
    return ok and type(info) == "table" and info.recipeID or nil
end

-- The replacement interface's version of a profession window, when on.
local function Replaced(name)
    local R = ns.SearchOpeners and ns.SearchOpeners.Replacement
    return R and R(name)
end

local function ReplacedShown(api, name)
    local ok, frame = pcall(api.GetFrame, name)
    return ok and frame ~= nil and frame:IsVisible()
end

local function OpenPageOrBook(openID)
    -- Its own windows stand in: never drive the client's under them.
    local book = Replaced("professionsBook")
    if book or Replaced("tradeSkill") then
        if book then pcall(book.Open, "professionsBook") end
        return
    end
    if openID and OpenProfessionPage(openID) then return end
    if _G["ToggleProfessionsBook"] then
        pcall(_G["ToggleProfessionsBook"])
    end
end

-- THE profession opener: every profession row funnels through here, one
-- verify-then-re-aim engine for every target kind. Verified fallbacks, never
-- fire-and-forget: each aim is checked after the cold-open window (addon
-- load + server recipe data) has had time to land, and re-aimed at most once.
--
-- Recipe rows: OpenRecipe opens the window AND selects the recipe -- but a
-- COLD first open also loads Blizzard_Professions and lands on the
-- character's default page, dropping a cross-page selection (a Classic
-- recipe on a character whose window defaults to a newer page). Warm, the
-- same call selects fine, so verify what the schematic form shows and
-- re-issue once.
--
-- Parent rows with a secure cast: the cast on the click's own dispatch is
-- the opener; if no profession window appeared (dud spell), fall back to the
-- insecure page open. Cast-less parent rows page-open immediately.
-- The classic clients' recipe: once its profession's window is up, the
-- recipe's headers unfolded, the list scrolled to it and the recipe
-- selected, its row lit. Trade skill and craft windows alike.
Handlers.CLASSIC_RECIPE_WINDOWS = {
    { frame = "TradeSkillFrame", line = "GetTradeSkillLine", count = "GetNumTradeSkills", info = "GetTradeSkillInfo",
      expand = "ExpandTradeSkillSubClass", select = "TradeSkillFrame_SetSelection", update = "TradeSkillFrame_Update",
      scroll = "TradeSkillListScrollFrame", rows = "TradeSkillSkill", shown = "TRADE_SKILLS_DISPLAYED",
      height = "TRADE_SKILL_HEIGHT" },
    { frame = "CraftFrame", line = "GetCraftDisplaySkillLine", name = "GetCraftName", count = "GetNumCrafts",
      info = "GetCraftInfo", expand = "ExpandCraftSkillLine", select = "CraftFrame_SetSelection",
      update = "CraftFrame_Update", scroll = "CraftListScrollFrame", rows = "Craft", shown = "CRAFTS_DISPLAYED",
      height = "CRAFT_SKILL_HEIGHT" },
}

function Handlers.FindClassicRecipe(win, profName, recipe)
    local frame = _G[win.frame]
    if not (frame and frame:IsShown() and _G[win.count] and _G[win.info]) then return nil end
    local line = _G[win.line] and _G[win.line]()
    if (not line or line == "" or line == "UNKNOWN") and win.name and _G[win.name] then line = _G[win.name]() end
    if line ~= profName then return nil end
    if _G[win.expand] then _G[win.expand](0) end
    for i = 1, _G[win.count]() or 0 do
        if _G[win.info](i) == recipe then return i end
    end
    return nil
end

function Handlers:SelectClassicRecipe(data)
    local tries = 0
    local function aim()
        tries = tries + 1
        for _, win in ipairs(Handlers.CLASSIC_RECIPE_WINDOWS) do
            local index = Handlers.FindClassicRecipe(win, data.classicProfession, data.name)
            if index then
                if _G[win.select] then _G[win.select](index) end
                local scroll = _G[win.scroll]
                local bar = scroll and _G[win.scroll .. "ScrollBar"]
                local shown, height = _G[win.shown] or 8, _G[win.height] or 16
                if bar then bar:SetValue(math.max(0, index - math.ceil(shown / 2)) * height) end
                if _G[win.update] then _G[win.update]() end
                local highlight = ns.RequestGuide()
                for n = 1, shown do
                    local row = _G[win.rows .. n]
                    if row and row:IsShown() and row:GetID() == index then
                        if highlight and highlight.HighlightFrame then highlight:HighlightFrame(row, nil, nil, true) end
                        break
                    end
                end
                return
            end
        end
        if tries < 15 then Utils.SafeAfter(0.2, aim) end
    end
    aim()
end

local function OpenProfessionTarget(data)
    local recipeID = data.professionRecipeID
    local openRecipe = C_TradeSkillUI and C_TradeSkillUI.OpenRecipe
    local tradeSkill = Replaced("tradeSkill")
    -- The replacement's window picks a recipe only while it shows: the
    -- profession opens inside the press first, as Create's does (Smelt
    -- Copper's click opened nothing with CUIF on, 2026-12-07).
    if recipeID and tradeSkill then
        local openSkill = C_TradeSkillUI and C_TradeSkillUI.OpenTradeSkill
        if openSkill and data.professionSkillLine and not Handlers.RecipeProfessionOpen(data) then
            openSkill(data.professionSkillLine)
        end
        local tries = 0
        local function pick()
            local ok, picked = pcall(tradeSkill.Open, "tradeSkill", "recipe:" .. recipeID)
            tries = tries + 1
            if not (ok and picked) and tries < 15 then Utils.SafeAfter(0.1, pick) end
        end
        pick()
        return
    end
    if recipeID and openRecipe then
        EnsureProfessionsLoaded()
        pcall(openRecipe, recipeID)
        -- Cold cross-page verify. No timer guessing: the wait target is
        -- observable -- the re-aim is safe exactly when the list has its
        -- data provider (init done, warm-equivalent), so poll fast and
        -- re-aim the moment it exists instead of after a fixed delay.
        -- One re-aim only; the remaining ticks just confirm.
        local tries, reAimed = 0, false
        local function verify()
            local profFrame = _G["ProfessionsFrame"]
            if profFrame and profFrame:IsShown() then
                if DisplayedRecipeID() == recipeID then return end
                if not reAimed and ProfessionListHasData() then
                    reAimed = true
                    pcall(openRecipe, recipeID)
                end
            end
            tries = tries + 1
            if tries < 15 then Utils.SafeAfter(0.1, verify) end
        end
        Utils.SafeAfter(0.1, verify)
        return
    end
    -- The shipped childSkillLine is whatever page the CAPTURING character
    -- had (Tailoring was captured on a Zandalari-capped alt), so the live
    -- resolver -- THIS character's newest leveled page -- outranks it and
    -- the captured value is only the no-API fallback.
    local openID = ResolveChildSkillLine(data.professionSkillLine) or data.professionOpenID
    if data.spellID then
        Utils.SafeAfter(0.8, function()
            local profFrame = _G["ProfessionsFrame"]
            if profFrame and profFrame:IsShown() then return end
            if tradeSkill and ReplacedShown(tradeSkill, "tradeSkill") then return end
            -- Archaeology's cast opens its own frame, not ProfessionsFrame.
            local archFrame = _G["ArchaeologyFrame"]
            if archFrame and archFrame:IsShown() then return end
            OpenPageOrBook(openID)
        end)
        return
    end
    OpenPageOrBook(openID)
end

-- Crafting from a recipe row, as its window's Create. The game crafts only
-- in an open profession, inside the player's press (measured).
local craft = { events = CreateFrame("Frame"), run = CreateFrame("Frame"), open = false }

-- Is the recipe's profession the one open now?
function Handlers.RecipeProfessionOpen(data)
    local ts = C_TradeSkillUI
    if not (craft.open and data and ts.GetBaseProfessionInfo) then return false end
    local base, child = ts.GetBaseProfessionInfo(), ts.GetChildProfessionInfo and ts.GetChildProfessionInfo()
    local want, page = data.professionSkillLine, data.professionOpenID or false
    local function Is(id) return id ~= nil and (id == want or id == page) end
    return Is(base and base.professionID) or Is(base and base.parentProfessionID) or Is(child and child.professionID)
end

craft.events:SetScript("OnEvent", function(_, event)
    craft.open = event == "TRADE_SKILL_SHOW"
end)
craft.events:RegisterEvent("TRADE_SKILL_SHOW")
craft.events:RegisterEvent("TRADE_SKILL_CLOSE")

-- The profession a craft opened: shut, its window back as it was.
local function EndUnseen()
    local u = craft.unseen
    if not u then return end
    craft.unseen = nil
    craft.run:UnregisterAllEvents()
    if craft.open then C_TradeSkillUI.CloseTradeSkill() end
    local f = u.frame
    if not f then return end
    f:SetAlpha(u.alpha)
    f:ClearAllPoints()
    for _, p in ipairs(u.points) do f:SetPoint(p[1], p[2], p[3], p[4], p[5]) end
end

-- A craft the server has not started within 3 s will not start.
local function AwaitStart(u)
    u.wait = u.wait + 1
    local token = u.wait
    Utils.SafeAfter(3, function()
        if craft.unseen == u and u.wait == token then EndUnseen() end
    end)
end

-- A close before the server takes a craft drops it, and one at a cast's
-- start drops the rest: the last start shuts it.
craft.run:SetScript("OnEvent", function(_, event, _, _, spellID)
    local u = craft.unseen
    if not u then return end
    if event ~= "TRADE_SKILL_CLOSE" then
        if issecretvalue and issecretvalue(spellID) or spellID ~= u.recipeID then return end
        if event == "UNIT_SPELLCAST_START" then
            u.left, u.wait = u.left - 1, u.wait + 1
            if u.left > 0 then return end
        elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
            return AwaitStart(u)
        end
    end
    EndUnseen()
end)

-- A closed profession opened inside the press, unseen: alpha 0 and off
-- screen (at alpha 0 it still takes clicks), as CUIF parks its page.
local function OpenUnseen(data)
    EndUnseen()
    -- Another profession up in its window: the player's, switched in sight.
    local inSight = craft.open
    C_TradeSkillUI.OpenTradeSkill(data.professionSkillLine)
    if not Handlers.RecipeProfessionOpen(data) then return false end
    if inSight then return true end
    local f = _G["ProfessionsFrame"]
    local u = { frame = f, left = 0, wait = 0 }
    if f then
        u.alpha, u.points = f:GetAlpha(), {}
        for i = 1, f:GetNumPoints() do u.points[i] = { f:GetPoint(i) } end
        f:SetAlpha(0)
        f:ClearAllPoints()
        f:SetPoint("TOPLEFT", UIParent, "TOPRIGHT", 6000, 0)
    end
    craft.unseen = u
    local run = craft.run
    run:RegisterUnitEvent("UNIT_SPELLCAST_START", "player")
    run:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player")
    run:RegisterUnitEvent("UNIT_SPELLCAST_FAILED", "player")
    run:RegisterUnitEvent("UNIT_SPELLCAST_INTERRUPTED", "player")
    run:RegisterEvent("TRADE_SKILL_CLOSE")
    return true
end

-- How many the bags make: the fewest of any required reagent's lots. nil
-- when a reagent comes in more than one kind (retail's qualities): which
-- to spend is the window's choice to make.
function Handlers.CraftableCount(recipeID)
    local ts = C_TradeSkillUI
    local ok, schematic = pcall(ts.GetRecipeSchematic, recipeID, false)
    local most
    if ok and type(schematic) == "table" and schematic.reagentSlotSchematics then
        for _, slot in ipairs(schematic.reagentSlotSchematics) do
            if slot.required and slot.reagentType == Enum.CraftingReagentType.Basic then
                if #slot.reagents > 1 then return nil end
                local reagent = slot.reagents[1]
                local have = reagent and reagent.itemID and C_Item.GetItemCount(reagent.itemID, false, false, true) or 0
                local lots = math.floor(have / math.max(1, slot.quantityRequired or 1))
                most = most and math.min(most, lots) or lots
            end
        end
    end
    if most then return most end
    local okCount, count = pcall(ts.GetCraftableCount, recipeID)
    return okCount and tonumber(count) or 0
end

-- A learned recipe of the newer profession window, out of a fight.
function Handlers.CanCraft(data)
    local recipeID = data and data.professionRecipeID
    return recipeID ~= nil and C_TradeSkillUI ~= nil and C_TradeSkillUI.CraftRecipe ~= nil
        and not InCombatLockdown() and C_SpellBook.IsSpellKnown(recipeID) == true
end

function Handlers:CraftRecipe(data, count)
    if not Handlers.CanCraft(data) then return end
    if not Handlers.RecipeProfessionOpen(data) and not OpenUnseen(data) then return end
    count = math.max(1, count or 1)
    C_TradeSkillUI.CraftRecipe(data.professionRecipeID, count)
    local u = craft.unseen
    if u then
        u.recipeID, u.left = data.professionRecipeID, count
        AwaitStart(u)
    end
end

-- Where a loot item drops: on retail its boss's journal page, on WoW
-- Forever directions to the instance (its link into chat when the
-- instance is not placed). useFast goes straight there; else the guide
-- walks it. The loot "open" action other extensions call lands here too.
function Handlers:OpenLootSource(data, useFast)
    if not (ns.Caps and ns.Caps.journal) then
        -- An extension's journal first (RegisterRowDecorator select), told
        -- the gesture that led here.
        local held = ns.ResultGestures and ns.ResultGestures.Held and ns.ResultGestures.Held() or "click"
        if ns.Extensions and ns.Extensions.DecoratorSelect(data, held) then return end
        for _, e in ipairs(ns.FOREVER_INSTANCES or {}) do
            if e.id == data.instanceID and EasyFind.API.HasAction("gps", "navigate") then
                EasyFind.API.CallAction("gps", "navigate", { name = data.lootInstanceName or e.n, mapID = e.m,
                    x = e.x, y = e.y, isDungeonEntrance = true, category = e.raid and "raid" or "dungeon" })
                return
            end
        end
        local lootLink = ns.Database and ns.Database:GetLootItemLink(data)
        if lootLink and ChatEdit_InsertLink then ChatEdit_InsertLink(lootLink) end
        return
    end
    -- The journal's loot filter synced first, so the item is in view there.
    if ns.Database then ns.Database:SyncEJLootFilter() end
    local tabIndex = data.lootSourceType == "Raid" and 5 or 4
    local ejDiffID = ns.Database and ns.Database:GetEJDifficultyID(data.lootSourceType)
    local guideData = {
        steps = {
            { buttonFrame = "EJMicroButton" },
            { waitForFrame = "EncounterJournal", tabIndex = tabIndex },
            { waitForFrame = "EncounterJournal", ejInstance = data.lootInstanceName, ejInstanceID = data.instanceID },
            { waitForFrame = "EncounterJournal", ejBoss = data.lootSourceName, ejEncounterID = data.encounterID },
            { waitForFrame = "EncounterJournal", ejLootTab = true, ejDifficultyID = ejDiffID },
            { waitForFrame = "EncounterJournal", ejLootItem = data.itemID, ejLootItemName = data.name },
        },
    }
    if useFast then
        self:DirectOpen(guideData)
    else
        EasyFind:StartGuide(guideData)
    end
end

function Handlers:SelectResult(data, forceGuide)
    if not data then return end
    -- The search UI is dormant in combat, so no user path reaches this;
    -- programmatic callers get a silent no-op. Even finishing a selection
    -- touches protected frames (hiding the results frame that ancestors
    -- secure rows), so nothing here is combat-safe.
    if InCombatLockdown() then return end
    -- A gesture the settings set to nothing on this kind of row.
    if ns.ResultGestures.Blocked(data) then return end
    -- A row that acts on its own page (a section's "Show 10 more"): the
    -- page stays, nothing is learned.
    if data.pageAction then
        data.pageAction(data)
        return
    end
    local useFast = not forceGuide

    -- Learn the pick before any branch can clear the typed query. EVERY
    -- destination row teaches, catalog, bank, and command rows included.
    -- The only exclusions are mechanical: noLearn marks rows learning can
    -- do nothing for (per-query inline answers, and match-time-injected
    -- launchers whose keys never resolve later), and quick-filter chips
    -- are mode switches whose copies would not survive as working rows.
    -- noPin deliberately does NOT exclude: unpinnable is not unlearnable
    -- (the snippet rows taught nothing for exactly that conflation).
    -- Unkeyable rows no-op inside RecordPick.
    if ns.Learned and not data.quickFilterDef and not data.noLearn then
        ns.Learned:RecordPick(data, Search.GetTypedQuery and Search:GetTypedQuery() or "")
    end

    if data.quickFilterDef then
        self:ApplyQuickFilter(data.quickFilterDef, "")
        return
    end

    -- An offer row: its filter on, the bar closed like any action's.
    if data.turnOnFilter then
        local filterKey = data.turnOnFilter
        self:FinishResultSelection()
        ns.Filters:TurnOnFilter(filterKey)
        return
    end

    -- A vendor's Shift lists what it sells, as a boss's lists its drops.
    if data.mapSearchResult and data.npcID and ns.ResultGestures.Held() == "shift"
       and ns.ItemSources and ns.ItemSources.WareCount(data) then
        ns.ItemSources:ShowWares(data)
        return
    end
    -- A creature's Shift lists its loot.
    if ns.CreatureLoot and ns.ResultGestures.Held() == "shift" and ns.CreatureLoot.Available(data) then
        ns.CreatureLoot:Show(data)
        return
    end
    -- A recipe's Shift lists its mats, as a boss's lists its drops.
    if data.professionRecipeID and ns.ResultGestures.Held() == "shift"
       and ns.RecipeMats and ns.RecipeMats.Available(data) then
        ns.RecipeMats:Show(data)
        return
    end
    -- A dungeon's page (Ctrl) opens in the bar, so above the dismiss below:
    -- under it the click closed the bar first (2026-12-09).
    if ns.InstancePage and ns.ResultGestures.KindOf(data) == "instance"
       and ns.ResultGestures.Does(data, "overview") and ns.InstancePage:Show(data) then
        return
    end
    -- A recipe the character cannot craft: the made item's sources (its
    -- reagents, who teaches it); an enchant makes none: its mats. A page in
    -- the bar, so above the dismiss below (the click closed the bar).
    if data.otherProfession then
        local item = data.professionMakes
        if item and ns.ItemSources then
            ns.ItemSources:Show({ itemID = item, name = C_Item.GetItemNameByID(item) or data.name })
        elseif not item and ns.RecipeMats and ns.RecipeMats.Available(data) then
            ns.RecipeMats:Show(data)
        end
        return
    end

    -- Catalog item. A click opens where it comes from; the gesture set to
    -- send its link (Shift) picks it onto the cursor in Rows/Interactions.
    -- This path handles Ctrl (try it on in the dressing room) and keyboard
    -- Enter. Never navigates: catalog rows keep the results open.
    -- Who holds an item, on any row its hint offers it (a bank row of an
    -- alt's too: Alt there fell through to nothing, 2026-11-26; a bag row
    -- of an item with no use, 2026-12-07).
    local kindKey = ns.ResultGestures.KindOf(data)
    if (kindKey == "catalog" or kindKey == "bag") and ns.ResultGestures.Does(data, "holders") and ns.Characters then
        ns.Characters.ShowHolders(data)
        return
    end
    if data.catalogItem then
        if ns.ResultGestures.Does(data, "sources") and ns.ItemSources then
            ns.ItemSources:Show(data)
            return
        end
        if Handlers:IsSourceCtrlHeld(data) then
            local link = C_Item and C_Item.GetItemInfo and select(2, C_Item.GetItemInfo(data.itemID))
            if link and DressUpItemLink then DressUpItemLink(link) end
            self:FinishResultSelection()
        end
        -- A plain click dismisses too, but from the row's OnMouseUp (after the
        -- cursor pickup); hiding the row here, on the press, would cancel it.
        return
    end

    -- A lookup row's action runs in the row's OnMouseUp, so it must return
    -- ABOVE the unconditional FinishResultSelection further down: that dismiss
    -- hides the row on the PRESS and the release never reaches it. Loot keeps
    -- falling through on Alt, which opens the Encounter Journal below.
    if Handlers:IsLookupRow(data) and not Handlers:IsSourceModifierHeld(data) then
        if ns.ResultGestures.Does(data, "sources") and ns.ItemSources then
            ns.ItemSources:Show(data)
            return
        end
        if Handlers:IsSourceCtrlHeld(data) and data.itemID then
            local link = C_Item and C_Item.GetItemInfo
                and select(2, C_Item.GetItemInfo(data.itemID))
            if link and DressUpItemLink then DressUpItemLink(link) end
            self:FinishResultSelection()
        end
        return
    end

    if data.searchCommand then
        -- Dismiss the bar like any other selection before running the command,
        -- so /reset etc. don't leave the (now empty) bar lingering on screen.
        -- Capture first: FinishResultSelection clears the search and can recycle
        -- this data table.
        local cmd = data.searchCommand
        self:FinishResultSelection()
        self:RunSearchBarCommand("/" .. cmd)
        return
    end

    -- A stored copy of an extension launcher (a shortkey's snapshot, an
    -- extension button's record) keeps the flag but not the run function:
    -- swap in the live entry so it opens the same way the row does.
    if not data.nativeRun and ns.FindApplicationEntry and not data.quicklistID and ns.ApplicationEntryID(data) then
        local live = ns.FindApplicationEntry(data)
        if live then data = live end
    end

    if data.nativeRun then
        local run = data.nativeRun
        self:FinishResultSelection()
        run()
        return
    end

    -- A person: a whisper, or with Shift an invite.
    if (data.socialName or data.socialBNet) and ns.Social then
        local shift = ns.ResultGestures.Held() == "shift"
        self:FinishResultSelection()
        ns.Social.Select(data, shift)
        return
    end

    if data.holidayDay and ns.Holidays then
        self:FinishResultSelection()
        ns.Holidays.Open(data)
        return
    end

    -- Copy rows (quick answers): the click cannot copy, so it arms the
    -- Ctrl+C chord for this row and keeps the results open, like the
    -- calculator card.
    if data.copyText then
        if ns.RowCopy then ns.RowCopy:ArmForData(data) end
        return
    end

    -- An extension's own rows (EasyFind.API.RegisterSearchProvider).
    if ns.Extensions and ns.Extensions.SelectRow(data, function() self:FinishResultSelection() end) then
        return
    end

    -- A single quicklist's button opens that list in the bar.
    if data.quicklistID and ns.Quicklists then
        local listID = data.quicklistID
        self:FinishResultSelection()
        ns.Quicklists:OpenSoon(listID)
        return
    end

    -- Pinned native command: storage keeps only strings, so the run
    -- callback is re-resolved by name. Secure ones carry slashCommand and
    -- already ran via the row's macrotext attribute instead.
    if data.category == "Command" and not data.slashCommand
        and ns.SearchCommands and ns.SearchCommands.ResolveNativeRun then
        local run = ns.SearchCommands:ResolveNativeRun(data.name)
        if run then
            self:FinishResultSelection()
            run()
            return
        end
    end

    if data.specSetIndex or data.loadoutConfigID then
        local specIndex, loadoutID = data.specSetIndex, data.loadoutConfigID
        self:FinishResultSelection()
        if ns.RunTalentSwap then ns.RunTalentSwap(specIndex, loadoutID) end
        return
    end

    if data.calculatorResult then
        self:ArmCalculatorResultForData(data)
        return
    end

    -- Titles are resolved BEFORE FinishResultSelection: that call clears the
    -- search and can recycle this data table (see the searchCommand branch),
    -- so titleID and the resolved achievement are captured while they are
    -- still guaranteed to belong to the row that was clicked.
    if data.titleID then
        local titleID = data.titleID
        local unearned = data.titleUnearned
        local altHeld = Handlers:IsSourceModifierHeld(data)
        local achID = ns.Database and ns.Database.GetTitleSourceAchievement
            and ns.Database:GetTitleSourceAchievement(titleID)
        self:FinishResultSelection()
        -- Alt opens the achievement that awards it, the same way Alt opens the
        -- owning UI everywhere else. An unearned title cannot be applied, so a
        -- plain click takes that route too rather than doing nothing.
        if achID and (altHeld or unearned) then
            self:OpenAchievementByID(achID)
        elseif not unearned and SetCurrentTitle then
            SetCurrentTitle(titleID)
        end
        -- Unearned with no source achievement (PvP ranks, quest and event
        -- titles have none): nothing to open. Deliberately NOT the Titles
        -- pane -- a title you have not earned is not listed there, so sending
        -- the player to it is a dead end. The row stays informational; the
        -- right-click Wowhead link is the way to look it up.
        return
    end

    -- A stackable consumable used from the row keeps the window open for
    -- the next click (BagActions: KeepOpenForRepeatUse / AfterRepeatUse);
    -- the settle check closes it when a cooldown started or the stack ran out.
    if useFast and self.KeepOpenForRepeatUse and self:KeepOpenForRepeatUse(data) then
        self:AfterRepeatUse(data)
        return
    end
    self:FinishResultSelection()

    -- the secure macrotext attribute set when the row was rendered. The
    -- click already ran the command; nothing else for SelectResult to do.
    if data.slashCommand then return end

    -- A boss, one deed a gesture (Alt and Shift both listed its loot,
    -- 2026-11-24): Shift its loot, Alt its dungeon's door on the map, a
    -- click its journal. With no journal an extension's takes the gestures
    -- it wants (RegisterRowDecorator select), the loot the click it leaves.
    if data.category == "Boss" and data.encounterID then
        local journal = ns.Caps and ns.Caps.journal
        if ns.ResultGestures.Held() == "shift" then
            EasyFind.API.ShowScope("loot", data.name)
            return
        end
        if Handlers:IsSourceModifierHeld(data) then
            if not journal and ns.Extensions and ns.Extensions.DecoratorSelect(data, "alt") then return end
            local door = data.gpsDest
            if door and door.mapID and ns.MapSearch then
                ns.MapSearch:HandleUISearchClick({ name = door.name, category = door.category, mapSearchResult = true,
                    isDungeonEntrance = true, entranceMapID = door.mapID, entranceX = door.x, entranceY = door.y })
                return
            end
        end
        if not journal then
            local gesture = Handlers:IsSourceCtrlHeld(data) and "ctrl" or "click"
            if not (ns.Extensions and ns.Extensions.DecoratorSelect(data, gesture)) then
                EasyFind.API.ShowScope("loot", data.name)
            end
            return
        end
    end


    -- Profession row: OpenProfessionTarget is the ONE owner of profession
    -- opening -- recipe aim, secure-cast verify, page fallback, and the
    -- cold-open re-aim engine all live there. Never open a profession
    -- surface from anywhere else; driving OpenProfessionUIToSkillLine on top
    -- of another opener double-initialized the list (StoreCollapses indexed
    -- a nil dataProvider on close).
    if data.professionSkillLine then
        OpenProfessionTarget(data)
        return
    end
    -- The classic clients': the row's cast opens the window.
    if data.classicProfession then
        if data.classicRecipe then Handlers:SelectClassicRecipe(data) end
        return
    end

    -- Transmogrification panel: load and show TransmogFrame
    if data.steps and data.steps[1] and data.steps[1].loadTransmog then
        if not TransmogFrame then
            Transmog_LoadUI()
        end
        if TransmogFrame then
            Openers:SecureShowUIPanel(TransmogFrame)
            self:ApplyTransmogBrowseMode()
        end
        return
    end

    -- Quick Keybind Mode: a plain click enters the overlay directly. Alt+click
    -- falls through to the settings-category step below, which opens Keybindings
    -- and highlights the button instead.
    if data.quickKeybindActivate and not Handlers:IsSourceModifierHeld(data)
       and Openers:ActivateQuickKeybindMode() then
        return
    end

    -- Blizzard Settings panel. Fast mode opens the named category
    -- directly; Guide walks the real path (Game Menu -> Options via the
    -- user's own clicks), then hands the open panel to the settings
    -- machinery for category/control navigation.
    local firstStep = data.steps and data.steps[1]
    if firstStep and (firstStep.settingsCategory or firstStep.open) then
        if forceGuide and firstStep.settingsCategory then
            local settingsStep = data.steps[1]
            EasyFind:StartGuide({
                name = data.name,
                steps = {
                    { buttonFrame = "MainMenuMicroButton" },
                    { gameMenuText = _G["GAMEMENU_OPTIONS"] or _G["OPTIONS"] or "Options" },
                    {
                        waitForFrame = "SettingsPanel",
                        settingsCategory = settingsStep.settingsCategory,
                        settingCategoryID = settingsStep.settingCategoryID,
                        settingVariable = settingsStep.settingVariable,
                    },
                },
            })
            return
        end
        if ns.BlizzOptionsSearch then
            ns.BlizzOptionsSearch:HandleStep(data.steps[1])
        end
        return
    end

    -- Outfit: default click equips via SecureActionButton. Alt+click
    -- suppresses that secure action in PreClick and opens the outfit list.
    if data.outfitID then
        if forceGuide or Handlers:IsSourceModifierHeld(data) then
            self:OpenOutfitInTransmog(data)
        end
        return
    end

    -- Housing decor: open the dashboard's catalog tab filtered to the item.
    -- Gate on recordID (a plain number the snapshot persists), not the entryID
    -- table, so a shortkey routes here even when the provider isn't loaded.
    if data.housingRecordID then
        local guideData = {
            name = data.name,
            steps = {
                { buttonFrame = "HousingMicroButton" },
                { waitForFrame = "HousingDashboardFrame", housingCatalogTab = true,
                  housingCatalogSearch = data.name,
                  housingCatalogRecordID = data.housingRecordID },
            },
        }
        if useFast then
            self:DirectOpen(guideData)
        else
            EasyFind:StartGuide(guideData)
        end
        return
    end

    -- Loot: the preview gesture dresses it, the plain click goes to its source.
    if data.itemID and data.category == "Loot" then
        local lootLink = ns.Database and ns.Database:GetLootItemLink(data)
        if Handlers:IsSourceCtrlHeld(data) and lootLink then
            if DressUpItemLink(lootLink) then
                return
            end
        end
        self:OpenLootSource(data, useFast)
        return
    end

    -- Appearance Set: Ctrl+click opens dressing room with full set, regular click navigates.
    -- For pinned entries saved before transmogSetID was persisted, recover the
    -- ID by looking up the set name in the live database.
    if data.category == "Appearance Set" and not data.transmogSetID and data.name and ns.Database then
        data.transmogSetID = ns.Database:GetTransmogSetIDByName(data.name)
    end
    if data.transmogSetID then
        if Handlers:IsSourceCtrlHeld(data) then
            self:DressUpAppearanceSet(data.transmogSetID)
            return
        end

        local setID = data.transmogSetID
        local GetBaseSetID = C_TransmogSets.GetBaseSetID
        local baseID = GetBaseSetID and GetBaseSetID(setID) or setID
        local guideData = {
            steps = {
                { buttonFrame = "CollectionsMicroButton" },
                { waitForFrame = "CollectionsJournal", tabIndex = 5 },
                { waitForFrame = "WardrobeCollectionFrame", wardrobeSetsTab = true },
                { waitForFrame = "WardrobeCollectionFrame", transmogSetID = baseID },
            },
        }
        if baseID ~= setID then
            guideData.steps[#guideData.steps + 1] = { waitForFrame = "WardrobeCollectionFrame", transmogVariantDropdown = true }
            guideData.steps[#guideData.steps + 1] = { waitForFrame = "WardrobeCollectionFrame", transmogVariantSetID = setID }
        end
        if useFast then
            self:DirectOpen(guideData)
        else
            EasyFind:StartGuide(guideData)
        end
        return
    end

    -- Appearance item: open Collections > Appearances > Items, page to the
    -- appearance's slot + page via GoToSourceID, and highlight its tile.
    if data.appearanceItemID then
        local guideData = {
            name = data.name,
            steps = {
                { buttonFrame = "CollectionsMicroButton" },
                { waitForFrame = "CollectionsJournal", tabIndex = 5, entry = "appearance:" .. data.appearanceItemID },
                { waitForFrame = "WardrobeCollectionFrame", wardrobeItemsTab = true },
                { waitForFrame = "WardrobeCollectionFrame",
                  appearanceSourceID = data.appearanceItemID,
                  appearanceVisualID = data.appearanceVisualID,
                  appearanceSlot = data.appearanceSlot },
            },
        }
        if useFast then
            self:DirectOpen(guideData)
        else
            EasyFind:StartGuide(guideData)
        end
        return
    end

    -- Mount: summon only when the mount is actually usable here. Alt+click
    -- opens Collections > Mounts; Ctrl+click uses Blizzard's mount preview.
    if data.mountID then
        if Handlers:IsSourceCtrlHeld(data) then
            if self:PreviewMountInDressUp(data) then return end
            self:OpenMountInJournal(data)
            return
        end
        if forceGuide then
            EasyFind:StartGuide(self:BuildMountJournalGuideData(data))
            return
        end
        if Handlers:IsSourceModifierHeld(data) or not Icons:IsMountSummonable(data) then
            self:OpenMountInJournal(data)
            return
        end
        if C_MountJournal and C_MountJournal.SummonByID then
            C_MountJournal.SummonByID(data.mountID)
        end
        return
    end

    -- Heirloom: create the item in the player's bags. Mirrors clicking
    -- a tile in the HeirloomsJournal: API hands you a fresh copy.
    if data.heirloomItemID then
        -- Alt (or guide mode): open Collections > Heirlooms instead of adding
        -- a copy to the bags.
        if forceGuide or Handlers:IsSourceModifierHeld(data) then
            local guideData = {
                name = data.name,
                buttonFrame = "CollectionsMicroButton",
                steps = {
                    { buttonFrame = "CollectionsMicroButton" },
                    { waitForFrame = "CollectionsJournal", tabIndex = 4, entry = "heirloom:" .. data.heirloomItemID },
                },
            }
            if forceGuide then EasyFind:StartGuide(guideData) else self:DirectOpen(guideData) end
            return
        end
        if C_Heirloom and C_Heirloom.CreateHeirloom then
            C_Heirloom.CreateHeirloom(data.heirloomItemID)
        end
        return
    end

    -- Gear set: equip via Equipment Manager. Skipped in combat, the
    -- API silently fails there, so no point trying.
    if data.gearSetID then
        if InCombatLockdown() then return end
        if C_EquipmentSet and C_EquipmentSet.UseEquipmentSet then
            C_EquipmentSet.UseEquipmentSet(data.gearSetID)
        end
        return
    end

    -- Toy: default click uses via the SecureActionButton type=toy
    -- attribute. Alt+click and unusable toys route to the ToyBox.
    if data.toyItemID then
        if forceGuide then
            EasyFind:StartGuide(self:BuildToyBoxGuideData(data))
        elseif data.isToyboxOnly or Handlers:IsSourceModifierHeld(data) then
            self:OpenToyInToyBox(data)
        end
        return
    end

    -- Talents: open Talents tab and highlight the matching node. Routed
    -- here (before the generic spellID branch) because talents share the
    -- spellID field with abilities but should never cast.
    if data.category == "Talent" and (data.talentNodeID or data.talentTab) then
        -- Talent entries already carry the full step chain (micro button
        -- -> Talents tab -> node); Guide walks it, fast mode drives the
        -- panel directly.
        if forceGuide and data.steps then
            EasyFind:StartGuide(data)
        else
            self:OpenTalentInTalentsTab(data)
        end
        return
    end

    if data.spellID then
        if (forceGuide or Handlers:IsSourceModifierHeld(data) or Icons:IsSpellbookOnlyAbility(data))
           and not data.professionAbility then
            -- Guide never opens the panel itself: the micro button is
            -- highlighted for the user's own click, then the reveal
            -- steers inside the open spellbook.
            self:OpenAbilityInSpellbook(data, forceGuide)
        end
        return
    end

    -- Pet: normal click summons. Guide and Alt+click route to the pet
    -- in Collections > Pet Journal instead; Alt uses DirectOpen so it
    -- skips the step-by-step guide and only highlights the destination.
    if data.petID or data.speciesID then
        -- An uncollected pet has nothing to summon, so a plain click reveals it
        -- in the Pet Journal instead -- the same fall-through an uncollected
        -- mount takes (its hint says "Click: Pet Journal" to match).
        if forceGuide or Handlers:IsSourceModifierHeld(data)
           or not Icons:IsPetSummonable(data) then
            local guideData = self:BuildPetJournalGuideData(data)
            if useFast then
                self:DirectOpen(guideData)
            else
                EasyFind:StartGuide(guideData)
            end
            return
        end

        if C_PetJournal then
            local guid = self:ResolvePetGUID(data)
            if guid and C_PetJournal.SummonPetByGUID then
                C_PetJournal.SummonPetByGUID(guid)
                if guid ~= data.petID then data.petID = guid end
            end
        end
        return
    end

    -- A dungeon or raid: the GPS, its page, or the map, by gesture.
    if ns.ResultGestures.KindOf(data) == "instance" then
        local action = ns.ResultGestures.ActionFor(data, ns.ResultGestures.Held())
        if action == "gps" then
            EasyFind.API.CallAction("gps", "navigate", data, { popout = true })
            return
        end
        if action == "none" then return end
    end

    if data.mapSearchResult then
        if ns.MapSearch and ns.MapSearch.HandleUISearchClick then
            ns.MapSearch:HandleUISearchClick(data, forceGuide)
        end
        return
    end

    -- Bag item: usable items (consumables, equippables) fire /use via the
    -- SecureActionButton on click: no bag Search needed. Non-usable items
    -- open the bag(s) containing them and highlight the slot.
    if data.itemID and data.category == "Bag" then
        if useFast then
            local actionKind = self:GetBagItemActionKind(data)
            if Handlers:IsSourceCtrlHeld(data) and actionKind == "equip"
               and data.bagItemLink and DressUpItemLink then
                if DressUpItemLink(data.bagItemLink) then return end
            end
            local showInBags = Handlers:IsSourceModifierHeld(data)
            -- Skip bag-open for anything the secure click will already act
            -- on: explicit Use spells, equippable gear, AND broad item
            -- types that "use" via right-click without a Use:tooltip line
            -- (Consumable / Container / Quest). Without the type fallback,
            -- right-click-openable containers like lockboxes still hit
            -- the bag-open path, so the bag visibly pops AND the
            -- container opens -- the user only wants the latter.
            if not showInBags and actionKind ~= "show" then
                return
            end
            self:OpenBagItemLocation(data)
            return
        end
        if not data.steps or #data.steps == 0 then return end
    end

    -- Macro: default click runs the macro (handled by the row's secure
    -- macro attribute). Alt+click opens MacroFrame for editing:
    -- PreClick clears the secure type when Alt is held so the macro
    -- guide via forceGuide=true.
    if data.macroIndex then
        if useFast then
            if Handlers:IsSourceModifierHeld(data) then
                Search:OpenMacroFrameAt(data.macroIndex, data.macroIsChar)
            end
            return
        end
        if data.steps then EasyFind:StartGuide(data) end
        return
    end

    if useFast and data.steps then
        -- Portrait menu can't be automated (secure frame restriction)
        local mustGuide = false
        for _, step in ipairs(data.steps) do
            if step.portraitMenu or step.portraitMenuOption then
                mustGuide = true
                break
            end
        end

        if mustGuide then
            EasyFind:StartGuide(data)
        else
            self:DirectOpen(data)
        end
    elseif data.steps then
        EasyFind:StartGuide(data)
    end
end
