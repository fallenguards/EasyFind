-- EasyFind_Onboarding companion file; see TutorialWizard.lua for the load
-- contract.
local EasyFind = EasyFind
local ns = EasyFind and EasyFind._ns
if not ns or select(2, ...).stale then return end

local Onboarding = ns.Onboarding
local L = ns.L
local Utils = ns.Utils

local CreateFrame = CreateFrame
local UIParent = UIParent
local GetItemInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
local mmax, mmin, mceil, mfloor = math.max, math.min, math.ceil, math.floor

local GOLD     = ns.GOLD_COLOR
local TEXT_BODY = ns.TEXT_BODY
local TEXT_DIM  = ns.TEXT_DIM
local PANEL_BG_ALPHA = 0.97

-- Width follows the widest content line between these bounds; no
-- hardcoded panel width that drifts from what the body actually holds.
local WN_MIN_W = 340
local WN_MAX_W = 470
local WN_PAD_X = 22
local WN_PAD_TOP = 22
local WN_PAD_BOTTOM = 18
local WN_TITLE_GAP = 6
local WN_BODY_GAP = 18
local WN_BTN_GAP = 14
local WN_BTN_MIN_W = 130
local WN_BTN_H = 22
local WN_BTN_TEXT_PAD = 24
local WN_BODY_MAX_H = 280   -- the text box's cap: past it, the bar scrolls the rest
local WN_WHEEL = 28
local WN_FOLD_H = 18        -- the "Extension updates" row
local WN_FOLD_ICON = 14
local WN_FOLD_INDENT = 14
local WN_FOLD_PEEK = 70     -- opened with less of the section than this in view: scrolled to it

-- The body names an item to make the drag-to-link example concrete. Read
-- the name from the API rather than writing it into each locale: this is
-- the one string in the popup the client can translate for us. 6948 is the
-- Hearthstone, which every character carries.
local HEARTHSTONE_ITEM_ID = 6948
local BULLET = "|cffFFD100\226\128\162|r"

-- Each updated extension's news (ns.ExtensionNews): its store name and
-- version over a line each, all under the one "Extension updates" row.
local function ExtensionSections()
    local out = {}
    for _, n in ipairs(ns.ExtensionNews or {}) do
        out[#out + 1] = BULLET .. " |cffffffff" .. n.title .. " v" .. n.version .. "|r"
        for line in n.text:gmatch("[^\n]+") do out[#out + 1] = "    |cff999999-|r " .. line end
    end
    return table.concat(out, "\n")
end
Onboarding._ExtensionSections = ExtensionSections   -- tests

local function BodyText()
    local name = GetItemInfo and GetItemInfo(HEARTHSTONE_ITEM_ID)
    return Utils.sformat(L["WHATSNEW_BODY"], name or "Hearthstone")
end

local frame

-- The body is a stack of feature blocks parsed from the localized text:
-- a feature starts at a gold bullet line (its title) and runs to the next
-- one. A title line may carry a {showme:<id>} token; when a Show me
-- script with that id is registered (ShowMeScripts.lua) the title gets a
-- "Show me" button beside it, and the popup steps aside while it plays.
local SHOWME_TOKEN = "{showme:([%w_]+)}"
local WN_BLOCK_GAP = 10
local WN_TITLE_BODY_GAP = 4

local function ParseFeatures(text)
    local features, current = {}, nil
    for line in (text .. "\n"):gmatch("(.-)\n") do
        if line:sub(1, #BULLET) == BULLET then
            local showme = line:match(SHOWME_TOKEN)
            line = line:gsub("%s*{showme:[%w_]+}", "")
            current = { title = line, lines = {}, showme = showme }
            features[#features + 1] = current
        else
            if not current then
                current = { lines = {} }
                features[#features + 1] = current
            end
            current.lines[#current.lines + 1] = line
        end
    end
    return features
end

local function EnsureBlock(blocks, i)
    local b = blocks.pool[i]
    if b then return b end
    b = {}
    b.title = blocks:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    b.title:SetJustifyH("LEFT")
    b.title:SetTextColor(Utils.RGB(TEXT_BODY, 1))
    b.body = blocks:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    b.body:SetJustifyH("LEFT")
    b.body:SetJustifyV("TOP")
    b.body:SetSpacing(4)
    b.body:SetTextColor(Utils.RGB(TEXT_BODY, 1))
    b.btn = ns.CreateModernButton(blocks, L["WHATSNEW_SHOW_ME"], 60, 18)
    b.btn:SetSize(mceil(b.btn._label:GetStringWidth()) + 16, 18)
    b.btn:SetScript("OnClick", function(self)
        local id = self._showme
        local f = frame
        if not (id and ns.ShowMe and f) then return end
        -- The show needs the screen: the popup steps aside and comes
        -- back when the show ends, for any reason.
        -- A show still running (its end would bring the popup back mid-
        -- show) ends first.
        if ns.ShowMe:IsPlaying() then ns.ShowMe:Stop() end
        f._reshow = true
        f:Hide()
        ns.ShowMe:Play(id, function()
            if f._reshow then
                f._reshow = nil
                f:Show()
            end
        end)
    end)
    blocks.pool[i] = b
    return b
end

-- Lays the feature blocks out for the container's current width and
-- returns the stack's height.
-- The body's inline colors were picked for a dark window: on a light
-- theme its white, gray and gold go to the theme's own text (2026-10-27:
-- the feature titles were white on light blue).
local function Hex(c)
    return string.format("%02x%02x%02x", mfloor(c[1] * 255 + 0.5), mfloor(c[2] * 255 + 0.5), mfloor(c[3] * 255 + 0.5))
end
local function ForTheme(text)
    local theme = ns.Results and ns.Results.GetActiveTheme and ns.Results:GetActiveTheme()
    if not (text and theme and theme.lightTheme) then return text end
    return (text:gsub("|c[fF][fF]([%x][%x][%x][%x][%x][%x])", function(rgb)
        rgb = rgb:lower()
        if rgb == "ffffff" then return "|cff" .. Hex(theme.pathColorHover) end
        if rgb == "999999" then return "|cff" .. Hex(theme.textFaint) end
        if rgb == "ffd100" then return "|cff" .. Hex(theme.accent) end
    end))
end

-- From pool block `first` on, `indent` in, starting y down. Returns where
-- it ends.
local function RenderFeatures(blocks, features, first, indent, y)
    for i, feat in ipairs(features) do
        local b = EnsureBlock(blocks, first + i - 1)
        local hasTitle = feat.title ~= nil
        b.title:ClearAllPoints()
        b.title:SetText(ForTheme(feat.title) or "")
        b.title:SetShown(hasTitle)
        local offer = hasTitle and feat.showme and ns.ShowMe and ns.ShowMe:Has(feat.showme)
        b.btn._showme = offer and feat.showme or nil
        b.btn:SetShown(offer and true or false)
        if hasTitle then
            b.title:SetPoint("TOPLEFT", blocks, "TOPLEFT", indent, -y)
            b.btn:ClearAllPoints()
            b.btn:SetPoint("LEFT", b.title, "RIGHT", 10, 0)
            y = y + mceil(b.title:GetStringHeight()) + WN_TITLE_BODY_GAP
        end
        b.body:ClearAllPoints()
        b.body:SetPoint("TOPLEFT", blocks, "TOPLEFT", indent, -y)
        b.body:SetPoint("RIGHT", blocks, "RIGHT", 0, 0)
        b.body:SetText(ForTheme(table.concat(feat.lines, "\n")))
        b.body:SetShown(#feat.lines > 0)
        if #feat.lines > 0 then y = y + mceil(b.body:GetStringHeight()) end
        y = y + WN_BLOCK_GAP
    end
    return y
end

-- EasyFind's news, then the row that opens and closes every updated
-- extension's at once. Returns the height, and where that row is.
local function RenderBody(f, open)
    local blocks, fold = f._blocks, f._fold
    local used, foldAt = #f._features, nil
    local y = RenderFeatures(blocks, f._features, 1, 0, 0)
    fold:SetShown(#f._updates > 0)
    if #f._updates > 0 then
        foldAt = y
        fold:ClearAllPoints()
        fold:SetPoint("TOPLEFT", blocks, "TOPLEFT", 0, -y)
        fold:SetPoint("RIGHT", blocks, "RIGHT", 0, 0)
        ns.SetQuestLogToggle(fold.icon, not open)
        y = y + WN_FOLD_H + WN_BLOCK_GAP
        if open then
            y = RenderFeatures(blocks, f._updates, used + 1, WN_FOLD_INDENT, y)
            used = used + #f._updates
        end
    end
    for i = used + 1, #blocks.pool do
        local b = blocks.pool[i]
        b.title:Hide()
        b.body:Hide()
        b.btn:Hide()
    end
    y = mmax(1, y - WN_BLOCK_GAP)
    blocks:SetHeight(y)
    return y, foldAt
end

-- The text's box as tall as what shows, up to its cap, and the window
-- around it.
local function Fit(f)
    local bodyH, foldAt = RenderBody(f, f._open)
    local boxH = mmin(bodyH, WN_BODY_MAX_H)
    local scroll, bar = f._scroll, f._bar
    scroll:SetHeight(boxH)
    local at = mmin(scroll:GetVerticalScroll(), bodyH - boxH)
    if f._open and foldAt and foldAt + WN_FOLD_PEEK > at + boxH then at = mmin(foldAt, bodyH - boxH) end
    scroll:SetVerticalScroll(at)
    bar:SetShown(bodyH > boxH)
    if bodyH > boxH then bar:UpdateThumb(bodyH, boxH) end
    -- 10 = body->changelog gap, 16 = link height.
    f:SetHeight(f._bodyTop + boxH + 10 + 16 + WN_BTN_GAP + WN_BTN_H + WN_PAD_BOTTOM)
end

-- The window's top edge stays where it is: the row stays under the mouse.
local function ToggleUpdates(fold)
    local f = fold.window
    f._open = not f._open
    local left, top = f:GetLeft(), f:GetTop()
    if left and top then
        f:ClearAllPoints()
        f:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", left, top)
    end
    Fit(f)
end

function Onboarding:ShowWhatsNew(version)
    if frame and frame:IsShown() then return end

    if not frame then
        local f = CreateFrame("Frame", "EasyFindWhatsNew", UIParent)
        f:SetSize(WN_MAX_W, 280)
        f:SetPoint("CENTER")
        f:SetFrameStrata("FULLSCREEN_DIALOG")
        f:SetFrameLevel(220)
        f:EnableMouse(true)
        f:SetMovable(true)
        f:SetClampedToScreen(true)
        f:RegisterForDrag("LeftButton")
        f:SetScript("OnDragStart", f.StartMoving)
        f:SetScript("OnDragStop", f.StopMovingOrSizing)
        frame = f

        ns.StyleWizardPanel(f, PANEL_BG_ALPHA)

        local closeBtn = ns.CreateCloseX(f)
        closeBtn:SetPoint("TOPRIGHT", f, "TOPRIGHT", -10, -10)
        closeBtn:SetScript("OnClick", function() f:Hide() end)

        local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
        title:SetPoint("TOP", f, "TOP", 0, -WN_PAD_TOP)
        title:SetText(L["WHATSNEW_TITLE"])
        title:SetTextColor(Utils.RGB(GOLD, 1))
        f._title = title

        local verText = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        verText:SetPoint("TOP", title, "BOTTOM", 0, -WN_TITLE_GAP)
        verText:SetTextColor(Utils.RGB(TEXT_DIM, 1))
        f._verText = verText

        -- The text in a box that fits it up to WN_BODY_MAX_H; past that it
        -- stays that tall and the bar, or the wheel, scrolls the rest.
        local scroll = CreateFrame("ScrollFrame", nil, f)
        scroll:SetPoint("TOPLEFT", f, "TOPLEFT", WN_PAD_X, 0)
        scroll:SetPoint("TOPRIGHT", f, "TOPRIGHT", -WN_PAD_X, 0)
        scroll:SetHeight(1)
        local blocks = CreateFrame("Frame", nil, scroll)
        blocks:SetSize(WN_MAX_W - WN_PAD_X * 2, 1)
        blocks.pool = {}
        scroll:SetScrollChild(blocks)
        scroll:EnableMouseWheel(true)
        scroll:SetScript("OnMouseWheel", function(self, delta)
            local most = mmax(0, blocks:GetHeight() - self:GetHeight())
            self:SetVerticalScroll(mmin(most, mmax(0, self:GetVerticalScroll() - delta * WN_WHEEL)))
        end)
        f._scroll, f._blocks = scroll, blocks

        local fold = CreateFrame("Button", nil, blocks)
        fold:SetHeight(WN_FOLD_H)
        fold.window = f
        fold.icon = fold:CreateTexture(nil, "ARTWORK")
        fold.icon:SetSize(WN_FOLD_ICON, WN_FOLD_ICON)
        fold.icon:SetPoint("LEFT", fold, "LEFT", 0, 0)
        fold.label = fold:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        fold.label:SetPoint("LEFT", fold.icon, "RIGHT", 6, 0)
        fold.label:SetTextColor(Utils.RGB(TEXT_BODY, 1))
        fold:SetScript("OnEnter", function(self) self.label:SetTextColor(Utils.RGB(GOLD, 1)) end)
        fold:SetScript("OnLeave", function(self) self.label:SetTextColor(Utils.RGB(TEXT_BODY, 1)) end)
        fold:SetScript("OnClick", ToggleUpdates)
        f._fold = fold
        local bar = Utils.CreateMinimalScrollBar(scroll, f, { moreBelow = true })
        bar:ClearAllPoints()
        bar:SetPoint("TOPRIGHT", scroll, "TOPRIGHT", 14, -2)
        bar:SetPoint("BOTTOMRIGHT", scroll, "BOTTOMRIGHT", 14, 2)
        f._bar = bar

        -- Permanent footer: "See full changelog" is a copy target for the
        -- GitHub changelog URL (addons cannot open browsers, and only a
        -- hardware Ctrl+C reaches the clipboard): hovering shows the chord
        -- hint, Ctrl over it arms the shared row copy, a click arms it too.
        local changelogLink = CreateFrame("Button", nil, f)
        local changelogText = changelogLink:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        changelogText:SetPoint("CENTER")
        changelogText:SetText(L["WHATSNEW_CHANGELOG_LINK"])
        changelogText:SetTextColor(Utils.RGB(GOLD, 1))
        changelogLink:SetSize(changelogText:GetStringWidth() + 8, 16)
        changelogLink:SetPoint("TOP", scroll, "BOTTOM", 0, -10)
        local copyHint = changelogLink:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        copyHint:SetPoint("LEFT", changelogText, "RIGHT", 6, 0)
        copyHint:Hide()
        changelogLink._efCopyText = ns.GITHUB_CHANGELOG_URL
        changelogLink._efCopyHint = copyHint
        changelogLink:SetScript("OnEnter", function(self)
            changelogText:SetTextColor(1, 1, 1)
            copyHint:SetText("Ctrl+C")
            copyHint:SetTextColor(Utils.RGB(TEXT_DIM, 1))
            copyHint:Show()
            if ns.RowCopy then ns.RowCopy:OnRowHover(self) end
        end)
        changelogLink:SetScript("OnLeave", function()
            changelogText:SetTextColor(Utils.RGB(GOLD, 1))
            copyHint:Hide()
            if ns.RowCopy then ns.RowCopy:OnRowHover(nil) end
        end)
        changelogLink:SetScript("OnClick", function(self)
            if ns.RowCopy then ns.RowCopy:ArmFor(self) end
        end)
        if ns.RowCopy and ns.RowCopy.RegisterHoverScanner then
            ns.RowCopy:RegisterHoverScanner(function()
                if changelogLink:IsVisible() and changelogLink:IsMouseOver() then
                    return changelogLink
                end
                return nil
            end)
        end
        f:HookScript("OnHide", function()
            if ns.RowCopy then ns.RowCopy:OnRowHover(nil) end
        end)
        f._changelogLink = changelogLink

        local okBtn = ns.CreateModernButton(f, L["WHATSNEW_GOT_IT"], WN_BTN_MIN_W, WN_BTN_H)
        okBtn:SetPoint("TOP", changelogLink, "BOTTOM", 0, -WN_BTN_GAP)
        okBtn:SetScript("OnClick", function() f:Hide() end)
        f._okBtn = okBtn

        okBtn:SetSize(mmax(WN_BTN_MIN_W,
            mceil(okBtn._label:GetStringWidth()) + WN_BTN_TEXT_PAD), WN_BTN_H)
    end

    local extOnly = version == "ext"
    local versionLabel = (not extOnly and version) or ns.version or "?"
    frame._verText:SetText("v" .. versionLabel)

    -- The extensions' news starts closed, unless it is all there is.
    local updates = ExtensionSections()
    frame._features = extOnly and {} or ParseFeatures(BodyText())
    frame._updates = updates ~= "" and ParseFeatures(updates) or {}
    frame._open = extOnly
    frame._fold.label:SetText(L["WHATSNEW_EXT_UPDATES"] .. " (" .. #frame._updates .. ")")
    -- As wide as all of it needs, closed or open.
    local blocks = frame._blocks
    RenderBody(frame, true)
    local probe = { frame._title, frame._verText }
    for i = 1, #frame._features + #frame._updates do
        probe[#probe + 1] = blocks.pool[i].title
        probe[#probe + 1] = blocks.pool[i].body
    end
    local contentW = Utils.MaxContentWidth(probe)
    frame:SetWidth(mmax(WN_MIN_W, mmin(WN_MAX_W, mceil(contentW) + WN_PAD_X * 2)))

    local titleH = frame._title:GetStringHeight()
    local verH = frame._verText:GetStringHeight()
    local bodyTopOffset = WN_PAD_TOP + titleH + WN_TITLE_GAP + verH + WN_BODY_GAP
    local scroll = frame._scroll
    scroll:ClearAllPoints()
    scroll:SetPoint("TOPLEFT", frame, "TOPLEFT", WN_PAD_X, -bodyTopOffset)
    scroll:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -WN_PAD_X, -bodyTopOffset)
    blocks:SetWidth(frame:GetWidth() - WN_PAD_X * 2)
    frame._bodyTop = bodyTopOffset
    scroll:SetVerticalScroll(0)
    Fit(frame)
    frame:Show()
end
