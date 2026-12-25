local _, ns = ...

-- A creature's loot as a page in the bar, as a vendor's wares: what it
-- drops, what it is skinned for and what its pockets hold, each with its
-- chance, the likeliest first (the item sources data read the other way;
-- Forever, Era, TBC). Shift on a creature's row opens it. Typing narrows
-- the rows.
local CreatureLoot = {}
ns.CreatureLoot = CreatureLoot

local type = ns.Utils.type

local def = { key = "creatureLoot", canonical = "loot", token = "", label = "", nestedParent = true,
              categoryLookup = {}, bucketLookup = {} }
local none = { { depth = 0, isPathNode = false, isMatch = false, isPinned = false, isFlat = true,
                 isSectionHeader = true } }

-- A creature the player's side can fight, on a client whose data has loot.
function CreatureLoot.Available(data)
    local Npcs, Caps = ns.Npcs, ns.Caps
    if not (data and data.mapSearchResult and data.npcID and type(data.name) == "string") then return false end
    return Caps ~= nil and Caps.sourceData and Npcs ~= nil and Npcs.Fights ~= nil and Npcs.Fights(data.npcID) or false
end

function CreatureLoot:Show(data)
    def.creatureLoot = { npcID = data.npcID, name = data.name }
    def.sections = nil
    def.token = "@" .. data.name
    def.label = data.name
    ns.Filters:ApplyQuickFilter(def, "")
end

-- The data is read in here, on the player's Shift, never at login.
local function Sections(npcID)
    local out = {}
    local data = ns.RequestSourceData and ns.RequestSourceData() and ns.SourceData
    local known = data and data.Loot and data.Loot(npcID)
    if known then ns.ItemSources.AddExtension(out, nil, { sections = known }) end
    return out
end

-- Its sections in the look of an item's sources page; a creature with
-- nothing known says so.
function CreatureLoot:ShowView(view, text)
    local creature = view.creatureLoot
    if not creature then return end
    if not view.sections then view.sections = Sections(creature.npcID) end
    if #view.sections == 0 then
        none[1].name = (_G["LOOT"] or "Loot") .. ": " .. (_G["NONE"] or "None")
        ns.Results:ShowHierarchicalResults(none)
        return
    end
    ns.ItemSources.ShowSections(view.sections, creature.name, text)
end
