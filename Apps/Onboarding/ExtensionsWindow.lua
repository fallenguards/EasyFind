-- The extensions window, opened from the chat lines' links (2026-12-05: "it
-- should be a popup window in middle of screen ... not sustainable the more
-- the num of extensions grow"): the tutorial's cards, three to a row, the
-- window as wide as its cards (MIN_W at least) and as tall as MAX_ROWS
-- rows; past that the bar, in the right margin, scrolls the rest. A search
-- over names and descriptions and a Not installed switch narrow the cards
-- inside the same box; a feedback line closes it (2026-12-09).
local EasyFind = EasyFind
local ns = EasyFind and EasyFind._ns
if not ns or select(2, ...).stale then return end

local Onboarding = ns.Onboarding
local Wizard = ns.Wizard
local L = ns.L
local Utils = ns.Utils

local CreateFrame = CreateFrame
local UIParent = UIParent
local mmax, mmin, mceil = math.max, math.min, math.ceil
local slower, sfind, sgmatch = string.lower, string.find, string.gmatch

local GOLD = ns.GOLD_COLOR
local TEXT_BODY = ns.TEXT_BODY
local TEXT_DIM = ns.TEXT_DIM
local PANEL_BG_ALPHA = 0.97
local PER_ROW, MAX_ROWS = 3, 3
local GAP = 10
local INSET = 4            -- room for a card's hover growth inside the clip
local PAD_X, PAD_TOP, PAD_BOTTOM = 22, 22, 18
local TITLE_GAP, BODY_GAP, TOOLS_GAP, FOOT_GAP = 6, 12, 10, 14
local TOOLS_H = 22
local CHECK_SIZE = 14
local BAR_ROOM = 14        -- the bar, inside PAD_X
local MIN_W = 340
local WHEEL = 40
local FEATURE_LINK = "easyfind:feature"

local frame

-- Every word of the query somewhere in its name, project or description.
local function Matches(e, words)
    if #words == 0 then return true end
    local hay = slower((e.title or "") .. " " .. (e.project or "") .. " " .. (e.blurb or "") .. " " .. (e.host or ""))
    for _, word in ipairs(words) do
        if not sfind(hay, word, 1, true) then return false end
    end
    return true
end
-- The options' Browse more narrows the same cards by the same words.
Onboarding.ExtensionMatches = Matches

local function Build()
    -- starts shown: hidden at once, before its first draw.
    local f = CreateFrame("Frame", "EasyFindExtensionsWindow", UIParent)
    f:Hide()
    f:SetPoint("CENTER")
    f:SetFrameStrata("FULLSCREEN_DIALOG")
    f:SetFrameLevel(220)
    f:EnableMouse(true)
    f:SetMovable(true)
    f:SetClampedToScreen(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", f.StopMovingOrSizing)
    ns.StyleWizardPanel(f, PANEL_BG_ALPHA)
    Utils.AttachEscClose(f, function() f:Hide() end)

    local closeBtn = ns.CreateCloseX(f)
    closeBtn:SetPoint("TOPRIGHT", f, "TOPRIGHT", -10, -10)
    closeBtn:SetScript("OnClick", function() f:Hide() end)

    local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    title:SetPoint("TOP", f, "TOP", 0, -PAD_TOP)
    title:SetText(L["FILTER_EXTENSIONS"])
    title:SetTextColor(Utils.RGB(GOLD, 1))
    ns.ShadeText(title)

    -- Top corners only: a LEFT or RIGHT point also pins the middle, which
    -- held the line to one row and cut it.
    local intro = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    intro:SetJustifyH("CENTER")
    intro:SetJustifyV("TOP")
    intro:SetWordWrap(true)
    intro:SetTextColor(Utils.RGB(TEXT_BODY, 1))
    intro._efOwnColor = true
    ns.ShadeText(intro)

    local tools = CreateFrame("Frame", nil, f)
    tools:SetHeight(TOOLS_H)

    local onlyNew = CreateFrame("CheckButton", nil, tools)
    onlyNew:SetHeight(TOOLS_H)
    Utils.SetCheckboxTextures(onlyNew, CHECK_SIZE)
    local onlyNewLabel = onlyNew:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    onlyNewLabel:SetPoint("LEFT", onlyNew:GetNormalTexture(), "RIGHT", 4, 0)
    onlyNewLabel:SetText(L["EXT_WINDOW_NOT_INSTALLED"])
    onlyNew:SetWidth(4 + CHECK_SIZE + 4 + onlyNewLabel:GetStringWidth() + 2)
    onlyNew:SetPoint("RIGHT", tools, "RIGHT", 0, 0)

    local searchShell = CreateFrame("Frame", nil, tools)
    searchShell:SetPoint("LEFT", tools, "LEFT", 0, 0)
    searchShell:SetPoint("RIGHT", onlyNew, "LEFT", -12, 0)
    searchShell:SetHeight(TOOLS_H)
    ns.CreateRingedWell(searchShell, 6)
    ns.PaintInputWell(searchShell)
    local searchIcon = searchShell.ringInset:CreateTexture(nil, "OVERLAY")
    searchIcon:SetSize(13, 13)
    searchIcon:SetPoint("LEFT", searchShell, "LEFT", 7, 0)
    searchIcon:SetAtlas("common-search-magnifyingglass")
    local searchBox = CreateFrame("EditBox", nil, searchShell)
    Utils.ReleaseFocusOnOutsideClick(searchBox)
    searchBox:SetFrameLevel(searchShell.ringInset:GetFrameLevel() + 2)
    searchBox:SetPoint("LEFT", searchIcon, "RIGHT", 6, 0)
    searchBox:SetPoint("RIGHT", searchShell, "RIGHT", -8, 0)
    searchBox:SetHeight(18)
    searchBox:SetAutoFocus(false)
    searchBox:SetFontObject("GameFontHighlightSmall")
    searchBox:SetMaxLetters(64)
    searchBox:ClearFocus()
    local placeholder = searchBox:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
    placeholder:SetPoint("LEFT", searchBox, "LEFT", 0, 0)
    placeholder:SetPoint("RIGHT", searchBox, "RIGHT", 0, 0)
    placeholder:SetJustifyH("LEFT")
    placeholder:SetWordWrap(false)
    placeholder:SetText(_G["SEARCH"] or "Search")
    Utils.StyleSearchHint(placeholder, searchIcon)

    local scroll = CreateFrame("ScrollFrame", nil, f)
    local grid = CreateFrame("Frame", nil, scroll)
    grid:SetSize(1, 1)
    scroll:SetScrollChild(grid)
    scroll:EnableMouseWheel(true)
    scroll:SetScript("OnMouseWheel", function(self, delta)
        local most = mmax(0, grid:GetHeight() - self:GetHeight())
        self:SetVerticalScroll(mmin(most, mmax(0, self:GetVerticalScroll() - delta * WHEEL)))
    end)
    local bar = Utils.CreateMinimalScrollBar(scroll, f, { moreBelow = true })
    bar:ClearAllPoints()
    bar:SetPoint("TOPRIGHT", scroll, "TOPRIGHT", BAR_ROOM, -2)
    bar:SetPoint("BOTTOMRIGHT", scroll, "BOTTOMRIGHT", BAR_ROOM, 2)

    local empty = scroll:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    empty:SetPoint("TOPLEFT", scroll, "TOPLEFT", 0, -24)
    empty:SetPoint("TOPRIGHT", scroll, "TOPRIGHT", 0, -24)
    empty:SetJustifyH("CENTER")
    empty:SetTextColor(Utils.RGB(TEXT_DIM, 1))
    empty._efOwnColor = true
    empty:SetText(L["EXT_WINDOW_NONE"])
    empty:Hide()

    local footer = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    footer:SetJustifyH("CENTER")
    footer:SetJustifyV("TOP")
    footer:SetWordWrap(true)
    footer:SetTextColor(Utils.RGB(TEXT_BODY, 1))
    footer._efOwnColor = true
    footer:SetText(L["EXT_WINDOW_FEEDBACK_FMT"]:format(ns.BlueChatLink(FEATURE_LINK, L["EXT_WINDOW_FEEDBACK_HERE"])))
    ns.ShadeText(footer)
    f:SetHyperlinksEnabled(true)
    f:SetScript("OnHyperlinkClick", function(_, link)
        if link == FEATURE_LINK then EasyFind:OpenFeatureRequest() end
    end)

    f._title, f._intro, f._tools, f._scroll, f._grid, f._bar = title, intro, tools, scroll, grid, bar
    f._search, f._placeholder, f._onlyNew, f._empty, f._footer = searchBox, placeholder, onlyNew, empty, footer
    f._cards, f._cardW, f._cardH, f._shown, f._words = {}, Wizard.CARD_W, Wizard.CARD_H, {}, {}
    return f
end

-- Each row's cards centered, so a short last row (or two cards) sits mid.
local function Lay(f, list)
    local cards, cardW, cardH = f._cards, f._cardW, f._cardH
    local rows = mceil(#list / PER_ROW)
    for i, e in ipairs(list) do
        local card = cards[i]
        if not card then
            card = Wizard.ExtensionCard(f._grid)
            cards[i] = card
        end
        local row, col = mceil(i / PER_ROW) - 1, (i - 1) % PER_ROW
        local inRow = mmin(PER_ROW, #list - row * PER_ROW)
        local rowW = cardW * inRow + GAP * (inRow - 1)
        local left = (f._grid:GetWidth() - rowW) / 2
        card:ClearAllPoints()
        card:SetPoint("TOPLEFT", f._grid, "TOPLEFT", left + col * (cardW + GAP), -INSET - row * (cardH + GAP))
        card:Set(e)
    end
    for i = #list + 1, #cards do cards[i]:Hide() end
    return rows > 0 and (rows * cardH + (rows - 1) * GAP + INSET * 2) or 0, rows
end

-- The cards the search and the switch leave, in the box the window opened
-- with: narrowing never resizes or moves the window.
local function Narrow(f)
    local words, shown = f._words, f._shown
    for i = #words, 1, -1 do words[i] = nil end
    for word in sgmatch(slower(f._search:GetText() or ""), "%S+") do words[#words + 1] = word end
    for i = #shown, 1, -1 do shown[i] = nil end
    local onlyNew = f._onlyNew:GetChecked()
    for _, e in ipairs(f._list) do
        if Matches(e, words) and not (onlyNew and e.addon and ns.ExtensionInstalled(e.addon)) then
            shown[#shown + 1] = e
        end
    end
    local gridH = Lay(f, shown)
    f._grid:SetHeight(mmax(1, gridH))
    f._empty:SetShown(#shown == 0)
    local scroll, boxH = f._scroll, f._scroll:GetHeight()
    scroll:SetVerticalScroll(0)
    if gridH > boxH then
        f._bar:Show()
        f._bar:UpdateThumb(gridH, boxH)
    else
        f._bar:Hide()
    end
end

local function Wire(f)
    f._search:SetScript("OnTextChanged", function(self)
        f._placeholder:SetShown((self:GetText() or "") == "")
        Narrow(f)
    end)
    f._search:SetScript("OnEscapePressed", function(self)
        if (self:GetText() or "") ~= "" then
            self:SetText("")
        else
            self:ClearFocus()
        end
    end)
    f._search:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
    f._onlyNew:SetScript("OnClick", function() Narrow(f) end)
    f:HookScript("OnHide", function() f._search:ClearFocus() end)
end

-- list: FIRST_PARTY entries (title, icon, blurb, addon, slug); intro: the
-- line under the title.
function Onboarding:ShowExtensions(list, intro)
    if not frame then
        frame = Build()
        Wire(frame)
    end
    local f = frame
    f._list = list
    local cols = mmax(1, mmin(#list, PER_ROW))
    local width = mmax(MIN_W, f._cardW * cols + GAP * (cols - 1) + INSET * 2 + PAD_X * 2)
    f:SetWidth(width)
    f._grid:SetWidth(width - PAD_X * 2)

    local y = PAD_TOP + f._title:GetStringHeight() + TITLE_GAP
    local introText = f._intro
    introText:ClearAllPoints()
    introText:SetPoint("TOPLEFT", f, "TOPLEFT", PAD_X, -y)
    introText:SetPoint("TOPRIGHT", f, "TOPRIGHT", -PAD_X, -y)
    introText:SetText(intro or "")
    y = y + introText:GetStringHeight() + BODY_GAP

    f._tools:ClearAllPoints()
    f._tools:SetPoint("TOPLEFT", f, "TOPLEFT", PAD_X, -y)
    f._tools:SetPoint("TOPRIGHT", f, "TOPRIGHT", -PAD_X, -y)
    y = y + TOOLS_H + TOOLS_GAP

    local rows = mceil(#list / PER_ROW)
    local boxRows = mmax(1, mmin(rows, MAX_ROWS))
    local boxH = boxRows * f._cardH + mmax(0, boxRows - 1) * GAP + INSET * 2
    local scroll = f._scroll
    scroll:ClearAllPoints()
    scroll:SetPoint("TOPLEFT", f, "TOPLEFT", PAD_X, -y)
    scroll:SetPoint("TOPRIGHT", f, "TOPRIGHT", -PAD_X, -y)
    scroll:SetHeight(boxH)
    y = y + boxH + FOOT_GAP

    local footer = f._footer
    footer:ClearAllPoints()
    footer:SetPoint("TOPLEFT", f, "TOPLEFT", PAD_X, -y)
    footer:SetPoint("TOPRIGHT", f, "TOPRIGHT", -PAD_X, -y)
    y = y + footer:GetStringHeight() + PAD_BOTTOM

    f._search:SetText("")
    f._placeholder:Show()
    f._onlyNew:SetChecked(false)
    Narrow(f)
    f:SetHeight(y)
    f:Show()
    f:Raise()
end
