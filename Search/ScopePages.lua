local _, ns = ...

-- A provider's pages under its @scope (MINOR 15): "@feet" on @bis lists the
-- pages it starts; Space or Tab makes one a pill (@bis @Feet) that Backspace
-- leaves. A plain word is a search, never a page (an item's name may start so).
local ScopePages = {}
ns.ScopePages = ScopePages

local Utils = ns.Utils
local sfind = Utils.sfind
local L = ns.L

local found = {}
local entries = {}

local function Fold(s) return ns.CharacterData.Fold(s) end

local function Valid(page)
    return type(page) == "table" and type(page.title) == "string" and type(page.words) == "table"
        and type(page.words[1]) == "string" and type(page.rows) == "function"
end

-- One def per page, so its pill and Backspace find the same one.
local function PageDef(scope, page)
    local defs = scope.pageDefs
    if not defs then
        defs = {}
        scope.pageDefs = defs
    end
    local word = Fold(page.words[1])
    local def = defs[word]
    if not def then
        def = { key = "scopePage", canonical = word, nestedParent = true, categoryLookup = {}, bucketLookup = {},
                parentDef = scope, rowsCategory = scope.pagesCategory }
        def.rowsPage = function() return scope.pageRows(def.page) end
        def.offer = { category = "Quick Filter", noPin = true, noLearn = true, noMenu = true, quickFilterDef = def }
        defs[word] = def
    end
    def.page, def.token, def.label = page, "@" .. page.title, page.title
    local offer = def.offer
    offer.name, offer.nameLower, offer.searchCommandDesc, offer.glyph = page.title, Fold(page.title), def.token,
        scope.pagesGlyph
    return def
end

-- The pages a word of theirs starts with text, into found; the page it
-- names whole when no other page's word starts with it too, and the
-- first page it names whole.
local function Match(scope, text)
    for i = #found, 1, -1 do found[i] = nil end
    if text == "" then return nil, nil end
    local first
    for _, page in ipairs(scope.pages()) do
        if Valid(page) then
            local starts, whole = false, false
            for _, word in ipairs(page.words) do
                word = Fold(word)
                if sfind(word, text, 1, true) == 1 then
                    starts = true
                    if #word == #text then whole = true end
                end
            end
            if starts then found[#found + 1] = page end
            if whole and not first then first = page end
        end
    end
    return #found == 1 and first or nil, first
end

local function SetEntry(n, data)
    local e = entries[n] or {}
    entries[n] = e
    e.name, e.depth, e.isPathNode, e.isMatch, e.isPinned, e.isFlat, e.data = data.name, 0, false, true, false, true, data
    e.isSectionHeader = nil
end

-- The pages an @ word starts, drawn here; false leaves the search to run.
function ScopePages:ShowView(scope, text)
    local tag = text:match("^@(%S*)$")
    if not tag then return false end
    Match(scope, Fold(tag))
    if tag == "" then
        for _, page in ipairs(scope.pages()) do
            if Valid(page) then found[#found + 1] = page end
        end
    end
    local n = #found
    for i = 1, n do SetEntry(i, PageDef(scope, found[i]).offer) end
    if n == 0 then
        n = 1
        SetEntry(1, { name = _G["BROWSE_NO_RESULTS"] or L["CHAR_NO_MATCH"], category = "Quick Filter",
                      noPin = true, noLearn = true, noMenu = true, lookupRow = true })
    end
    for i = n + 1, #entries do entries[i] = nil end
    ns.Results:ShowHierarchicalResults(entries)
    return true
end

local function Open(scope, page, rest)
    return ns.Filters:ApplyQuickFilter(PageDef(scope, page), rest or "")
end

-- Space after a page's @ word ("@feet "): its pill, the rest the text.
function ScopePages:AcceptTyped(editBox)
    local scope = ns.Filters:GetQuickFilter()
    if not (scope and scope.pages and editBox) then return false end
    local word, rest = (editBox:GetText() or ""):match("^%s*@(%S+)%s+(.-)%s*$")
    if not word then return false end
    local _, first = Match(scope, Fold(word))
    return first ~= nil and Open(scope, first, rest)
end

-- Tab on a page's @ word or its start: the first page it starts.
function ScopePages:AcceptTab(editBox)
    local scope = ns.Filters:GetQuickFilter()
    if not (scope and scope.pages and editBox) then return false end
    local text = editBox:GetText() or ""
    local word = text:sub(1, editBox:GetCursorPosition() or #text):match("^%s*@(%S+)$")
    if not word then return false end
    local _, first = Match(scope, Fold(word))
    local page = first or found[1]
    return page ~= nil and Open(scope, page, "")
end
