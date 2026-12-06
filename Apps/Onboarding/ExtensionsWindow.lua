-- The extensions window, opened from the chat lines' links (2026-12-05: "it
-- should be a popup window in middle of screen ... not sustainable the more
-- the num of extensions grow"): the tutorial's cards, three to a row, the
-- window as wide as its cards (MIN_W at least) and as tall as MAX_ROWS
-- rows; past that the bar, in the right margin, scrolls the rest.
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

local GOLD = ns.GOLD_COLOR
local TEXT_BODY = ns.TEXT_BODY
local PANEL_BG_ALPHA = 0.97
local PER_ROW, MAX_ROWS = 3, 3
local GAP = 10
local INSET = 4            -- room for a card's hover growth inside the clip
local PAD_X, PAD_TOP, PAD_BOTTOM = 22, 22, 22
local TITLE_GAP, BODY_GAP = 6, 16
local BAR_ROOM = 14        -- the bar, inside PAD_X
local MIN_W = 340
local WHEEL = 40

local frame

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

    local intro = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    intro:SetPoint("TOP", title, "BOTTOM", 0, -TITLE_GAP)
    intro:SetPoint("LEFT", f, "LEFT", PAD_X, 0)
    intro:SetPoint("RIGHT", f, "RIGHT", -PAD_X, 0)
    intro:SetJustifyH("CENTER")
    intro:SetTextColor(Utils.RGB(TEXT_BODY, 1))
    intro._efOwnColor = true
    ns.ShadeText(intro)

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

    f._title, f._intro, f._scroll, f._grid, f._bar = title, intro, scroll, grid, bar
    f._cards, f._cardW, f._cardH = {}, Wizard.CARD_W, Wizard.CARD_H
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

-- list: FIRST_PARTY entries (title, icon, blurb, addon, slug); intro: the
-- line under the title.
function Onboarding:ShowExtensions(list, intro)
    if not frame then frame = Build() end
    local f = frame
    local cols = mmax(1, mmin(#list, PER_ROW))
    local width = mmax(MIN_W, f._cardW * cols + GAP * (cols - 1) + INSET * 2 + PAD_X * 2)
    f:SetWidth(width)
    f._grid:SetWidth(width - PAD_X * 2)
    f._intro:SetText(intro or "")
    local gridH, rows = Lay(f, list)
    f._grid:SetHeight(mmax(1, gridH))
    local boxRows = mmin(rows, MAX_ROWS)
    local boxH = boxRows * f._cardH + mmax(0, boxRows - 1) * GAP + INSET * 2
    local top = PAD_TOP + f._title:GetStringHeight() + TITLE_GAP + f._intro:GetStringHeight() + BODY_GAP
    local scroll = f._scroll
    scroll:ClearAllPoints()
    scroll:SetPoint("TOPLEFT", f, "TOPLEFT", PAD_X, -top)
    scroll:SetPoint("TOPRIGHT", f, "TOPRIGHT", -PAD_X, -top)
    scroll:SetHeight(boxH)
    scroll:SetVerticalScroll(0)
    if gridH > boxH then
        f._bar:Show()
        f._bar:UpdateThumb(gridH, boxH)
    else
        f._bar:Hide()
    end
    f:SetHeight(top + boxH + PAD_BOTTOM)
    f:Show()
    f:Raise()
end
