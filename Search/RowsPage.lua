local _, ns = ...

-- An extension's rows as a page in the bar, in the order it hands them
-- (API.ShowRows, MINOR 14): a quest chain's parts, numbered, which a
-- ranking would reorder. The rows stay the provider's: its click,
-- tooltip, hint and menu. Typing narrows them by name and subtext.
local RowsPage = {}
ns.RowsPage = RowsPage

local Utils = ns.Utils
local slower, sfind, sformat = Utils.slower, Utils.sfind, Utils.sformat

local def = { key = "rowsPage", canonical = "rows", token = "", label = "", nestedParent = true,
              categoryLookup = {}, bucketLookup = {} }
local entries, words = {}, {}

-- The provider's own rows, named and given its category here (a row held
-- back from search has neither yet).
local function Prepare(category, rows)
    for i = 1, #rows do
        local row = rows[i]
        row.category = category
        if not row.nameLower and type(row.name) == "string" then row.nameLower = slower(row.name) end
    end
end

-- parent: the page Backspace and the pill step back to.
function RowsPage:Show(category, title, rows, parent)
    Prepare(category, rows)
    def.rowsPage = rows
    def.token = "@" .. title
    def.label = title
    def.parentDef = parent
    ns.Filters:ApplyQuickFilter(def, "")
end

local function Matches(row)
    if #words == 0 then return true end
    local note = type(row.searchCommandDesc) == "string" and slower(row.searchCommandDesc)
    for w = 1, #words do
        if not (sfind(row.nameLower or "", words[w], 1, true) or (note and sfind(note, words[w], 1, true))) then
            return false
        end
    end
    return true
end

-- A heading's fold for the session, by page title and heading; its own
-- folded the first state.
local folds = {}
local drawn = {}

local function SetEntry(n, row)
    local e = entries[n] or {}
    entries[n] = e
    e.name, e.depth, e.isPathNode, e.isMatch, e.isPinned, e.isFlat, e.data = row.name, 0, false, true, false, true, row
    e.isSectionHeader, e.section, e.toggle, e.collapsed = nil, nil, nil, nil
end

local ToggleSection

local function SetHeader(n, name, key, folded)
    local e = entries[n] or {}
    entries[n] = e
    e.name, e.depth, e.isPathNode, e.isMatch, e.isPinned, e.isFlat, e.data = name, 0, false, false, false, true, nil
    e.isSectionHeader, e.section, e.toggle, e.collapsed = true, key, ToggleSection, folded
end

-- A folded heading counts its matching rows.
local function CloseSection(at, heading, count, folded)
    if at and folded then entries[at].name = sformat("%s (%d)", heading, count) end
end

-- view.rowsPage: the rows, or a function giving them (a scope's page). A
-- row { heading = text, folded = true } starts a section of the rows after
-- it; a heading shows while its section has a match. keep: a redraw in place.
function RowsPage:ShowView(view, text, keep)
    local rows = view.rowsPage
    if type(rows) == "function" then
        rows = rows()
        Prepare(view.rowsCategory, rows)
    end
    if not rows then return end
    drawn.view, drawn.text = view, text
    for w = #words, 1, -1 do words[w] = nil end
    for word in slower(text or ""):gmatch("%S+") do words[#words + 1] = word end
    local n = 0
    local heading, key, folded, at, count
    for i = 1, #rows do
        local row = rows[i]
        if type(row.heading) == "string" then
            CloseSection(at, heading, count, folded)
            heading, key, at, count = row.heading, (view.label or "") .. "\n" .. row.heading, nil, 0
            folded = folds[key]
            if folded == nil then folded = row.folded == true end
        elseif Matches(row) then
            if heading and not at then
                n = n + 1
                at = n
                SetHeader(n, heading, key, folded)
            end
            count = (count or 0) + 1
            if not (heading and folded) then
                n = n + 1
                SetEntry(n, row)
            end
        end
    end
    CloseSection(at, heading, count, folded)
    for i = n + 1, #entries do entries[i] = nil end
    ns.Results:ShowHierarchicalResults(entries, keep)
end

-- The page again where it stands, the selection where it was.
function ToggleSection(entry)
    folds[entry.section] = not entry.collapsed
    if not drawn.view then return end
    local Search = ns.Search
    local selected = Search and Search.GetSelectedIndex and Search:GetSelectedIndex() or 0
    RowsPage:ShowView(drawn.view, drawn.text, true)
    if selected > 0 then
        Search:SetSelectedIndex(selected)
        if ns.Results.UpdateSelectionHighlight then ns.Results:UpdateSelectionHighlight() end
    end
end
