local _, ns = ...

-- A provider's pages under its @scope (MINOR 15): "@feet" on @bis lists the
-- pages it starts; Tab or Enter makes one a pill (@bis @Feet) that Backspace
-- leaves. A page's word and nothing more shows its rows, no pill made; any
-- other text is a search (an item's name may start with the word).
local ScopePages = {}
ns.ScopePages = ScopePages

local Utils = ns.Utils
local sfind, slower = Utils.sfind, Utils.slower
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

-- The pages a word of theirs starts with text, into found; the first page
-- it names whole.
local function Match(scope, text)
    for i = #found, 1, -1 do found[i] = nil end
    if text == "" then return nil end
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
    return first
end

local function SetEntry(n, data)
    local e = entries[n] or {}
    entries[n] = e
    e.name, e.depth, e.isPathNode, e.isMatch, e.isPinned, e.isFlat, e.data = data.name, 0, false, true, false, true, data
    e.isSectionHeader = nil
end

-- The page whose word is all the text says, its rows drawn here. keep:
-- a redraw in place.
local function ShowWhole(scope, text, keep)
    text = text:match("^%s*(.-)%s*$")
    local page = not sfind(text, "@", 1, true) and Match(scope, Fold(text))
    if not page then return false end
    ns.RowsPage:ShowView(PageDef(scope, page), "", keep)
    return true
end

-- The scope a plain word leads a page of: one of its @ words, or one of
-- its page words (MINOR 28).
local function ScopeOf(word)
    local byAlias, byPageWord = ns.Filters.quickFilterByAlias, ns.Filters.pageWordScopes
    word = word and slower(word)
    return word and ((byAlias and byAlias[word]) or (byPageWord and byPageWord[word])) or nil
end

-- "bis neck" or "neck bis" with no pill: a scope's word and a page's.
function ScopePages:ShowPlain(text, keep)
    local first, rest = text:match("^%s*(%S+)%s+(.-)%s*$")
    local scope = ScopeOf(first)
    if scope and scope.pages and ShowWhole(scope, rest, keep) then return true end
    local head, last = text:match("^%s*(.-)%s+(%S+)%s*$")
    scope = ScopeOf(last)
    return scope ~= nil and scope.pages ~= nil and ShowWhole(scope, head, keep)
end

-- The page a word names whole, or the pages an @ word starts, drawn here;
-- false leaves the search to run.
function ScopePages:ShowView(scope, text, keep)
    local tag = text:match("^@(%S*)$")
    if not tag then return ShowWhole(scope, text, keep) end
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

-- Tab on a page's @ word or its start: the page it names, else the first it starts.
function ScopePages:AcceptTab(editBox)
    local scope = ns.Filters:GetQuickFilter()
    if not (scope and scope.pages and editBox) then return false end
    local text = editBox:GetText() or ""
    local word = text:sub(1, editBox:GetCursorPosition() or #text):match("^%s*@(%S+)$")
    if not word then return false end
    local page = Match(scope, Fold(word)) or found[1]
    return page ~= nil and ns.Filters:ApplyQuickFilter(PageDef(scope, page), "")
end
