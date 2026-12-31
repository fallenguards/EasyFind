-- The line along the results' bottom: how many rows the list has, and at
-- its right the actions extensions registered for whole lists
-- (API.RegisterListAction) that have words for this one. No action, or
-- hidden in the options (hideListActions): no line and no height.
local _, ns = ...

local Utils = ns.Utils
local L = ns.L
local mmin, mmax, mceil = Utils.mmin, Utils.mmax, math.ceil
local sformat, tconcat = Utils.sformat, Utils.tconcat

local Strip = { rows = {}, defs = {}, texts = {}, cells = {}, names = {}, lineOf = {}, lineW = {},
                n = 0, gen = 0, total = 0, height = 0, scoped = false }
ns.ListActionStrip = Strip

local FONT = "GameFontNormalSmall"
local SIDE = 8                        -- window edge to the last action's box
local ICON, ICON_GAP = 14, 4
local PAD_X, PAD_Y = 7, 5             -- the box around an action's icon and words
local BETWEEN, LINE_GAP = 10, 2
local RULE_INSET, RULE_GAP = 3, 4     -- the dividing line's ends, the space above and under it
local UNDER = 4
local TIP_NAMES = 10

-- What an action does, where EasyFind has its icon (def.kind).
local KIND_ICONS = { checklist = ns.NOTES_ICON_TEX, route = ns.GPS_ICON_TEX }

-- The extension such a click needs. A player without it still sees the
-- action, which opens that extension's page; recommendations off, none.
local KIND_NEEDS = { checklist = "EasyFind_Notes", route = "EasyFind_GPS" }
local function Lacked(def)
    local addon = KIND_NEEDS[def.kind]
    return addon and not ns.ExtensionInstalled(addon) and addon or nil
end

-- Two that save the same checklist: the list's own extension shows, else
-- the one that takes more of it.
local function Better(def, takes, held, heldTakes, owner)
    if owner and (def.extension == owner) ~= (held.extension == owner) then return def.extension == owner end
    return (takes or 0) > (heldTakes or 0)
end

-- A count that repeats the line's own is left out of an action's words.
local function Words(def, text, takes, total)
    if def.kind == "checklist" then
        text = L["LIST_SAVE_CHECKLIST"]
        if takes and takes ~= total then text = text .. " (" .. takes .. ")" end
        return text
    end
    if total < 2 then return text end
    text = text:gsub("%s*%(" .. total .. "%)$", "")
    text = text:gsub("（" .. total .. "）$", "")
    return text
end

-- The list's rows and each action's words for them. Returns a number that
-- changes when the line does: the render's skip check reads it.
local newDefs, newTexts = {}, {}
function Strip.Collect(hierarchical)
    local Extensions = ns.Extensions
    local actions = Extensions and Extensions.ListActions
    local rows, defs, texts = Strip.rows, Strip.defs, Strip.texts
    local n, total = 0, 0
    if actions and #actions > 0 and not EasyFind.db.hideListActions then
        local count = 0
        for i = 1, #hierarchical do
            local entry = hierarchical[i]
            if entry.data and not entry.isPinned then
                count = count + 1
                rows[count] = entry.data
                if not entry.isSectionHeader then total = total + 1 end
            end
        end
        for i = #rows, count + 1, -1 do rows[i] = nil end
        -- A scope's list or a page's, as against a plain search.
        local scope = ns.Filters:GetQuickFilter()
        local owner = scope and scope.extension
        Strip.scoped = scope ~= nil
        local listAt, listTakes
        for i = 1, #actions do
            local def = actions[i]
            local lacked = Lacked(def)
            local ok, text, takes
            if not lacked or ns.ExtensionOffered(lacked) then
                ok, text, takes = Extensions.Run(def.label, rows, Strip.scoped)
            end
            if ok and type(text) == "string" and text ~= "" then
                if type(takes) ~= "number" then takes = nil end
                local at = n + 1
                if def.kind == "checklist" then
                    if listAt and not Better(def, takes, newDefs[listAt], listTakes, owner) then
                        at = nil
                    else
                        at = listAt or at
                        listAt, listTakes = at, takes
                    end
                end
                if at then
                    n = mmax(n, at)
                    newDefs[at], newTexts[at] = def, Words(def, text, takes, total)
                end
            end
        end
    end
    local changed = n ~= Strip.n or (n > 0 and total ~= Strip.total)
    for i = 1, n do
        if defs[i] ~= newDefs[i] or texts[i] ~= newTexts[i] then changed = true end
        defs[i], texts[i], newDefs[i], newTexts[i] = newDefs[i], newTexts[i], nil, nil
    end
    for i = n + 1, Strip.n do defs[i], texts[i] = nil, nil end
    if changed then Strip.gen = Strip.gen + 1 end
    Strip.n, Strip.total = n, total
    return Strip.gen
end

function Strip.Click(button)
    local def = Strip.defs[button.efIndex]
    if not def then return end
    local lacked = Lacked(def)
    if lacked then return ns.ShowExtensionPageOf(lacked) end
    ns.Extensions.Run(def.onClick, Strip.rows)
end

-- A hover's words: the action's own sentence over the names of the rows
-- it takes, the first TIP_NAMES and a count of the rest.
function Strip.Tip(button)
    local def = Strip.defs[button.efIndex]
    if not (def and def.tooltip) then return nil end
    local ok, tip = ns.Extensions.Run(def.tooltip, Strip.rows, Strip.scoped)
    if not ok then return nil end
    local text, taken = tip, nil
    if type(tip) == "table" then text, taken = tip.text, tip.rows end
    if type(text) ~= "string" or text == "" then text = nil end
    local offer = Lacked(def) and ns.ExtensionOffered(Lacked(def))
    if offer then
        local get = sformat(L["LIST_GET_FMT"], offer.project)
        text = text and text .. " " .. get or get
    end
    local names, n = Strip.names, 0
    for i = 1, type(taken) == "table" and #taken or 0 do
        local name = type(taken[i]) == "table" and taken[i].name
        if type(name) == "string" and name ~= "" then
            n = n + 1
            if n <= TIP_NAMES then names[n] = name end
        end
    end
    for i = #names, mmin(n, TIP_NAMES) + 1, -1 do names[i] = nil end
    if n == 0 then return text end
    return text, tconcat(names, "\n"), n > TIP_NAMES and sformat(L["IMPORT_PREVIEW_MORE_FMT"], n - TIP_NAMES) or nil
end

-- An action's look: a row's subtext at rest, a row's hover under the mouse.
local function Paint(button)
    local theme = ns.Results:GetActiveTheme()
    local c = button.efOver and theme.pathColorHover or theme.pathColor
    button._label:SetTextColor(c[1], c[2], c[3], 1)
    if button.efOver then
        local r, g, b, a = ns.RowHighlight()
        if not r then r, g, b, a = unpack(theme.selectionColor) end
        ns.SetRoundedRectFill(button.wash, r, g, b, a, true)
    end
    button.wash:SetShown(button.efOver)
end

local function Enter(button)
    button.efOver = true
    Paint(button)
end

local function Leave(button)
    button.efOver = false
    Paint(button)
end

local function Text(parent)
    local text = parent:CreateFontString(nil, "OVERLAY", FONT)
    text:SetWordWrap(false)
    text:SetJustifyH("LEFT")
    text._efOwnColor = true
    return text
end

local function Cell(frame, i)
    local cell = Strip.cells[i]
    if cell then return cell end
    local wash = CreateFrame("Frame", nil, frame)
    ns.CreateRoundedRectBorder(wash)
    ns.SetRoundedRectBorderShown(wash, true)
    ns.SetRoundedRectRingShown(wash, false)
    ns.SetRoundedRectBarHeight(wash, 10)
    wash:Hide()
    local button = CreateFrame("Button", nil, frame)
    button:SetFrameLevel(wash:GetFrameLevel() + 1)
    wash:SetAllPoints(button)
    button.efIndex, button.wash, button.efOver = i, wash, false
    local icon = button:CreateTexture(nil, "ARTWORK")
    icon:SetSize(ICON, ICON)
    icon:SetPoint("LEFT", button, "LEFT", PAD_X, 0)
    -- Held by the box on both sides: a window too narrow cuts the words.
    local label = Text(button)
    label:SetPoint("LEFT", icon, "RIGHT", ICON_GAP, 0)
    label:SetPoint("RIGHT", button, "RIGHT", 1 - PAD_X, 0)
    button._label = label
    button:SetScript("OnClick", Strip.Click)
    button:SetScript("OnEnter", Enter)
    button:SetScript("OnLeave", Leave)
    button:SetScript("OnHide", Leave)
    Utils.AttachDelayedTooltip(button, "ANCHOR_BOTTOM", Strip.Tip)
    cell = { button = button, icon = icon }
    Strip.cells[i] = cell
    return cell
end

local function Line(resultsFrame)
    local frame = CreateFrame("Frame", nil, resultsFrame)
    frame.rule = frame:CreateTexture(nil, "ARTWORK")
    frame.rule:SetHeight(1)
    frame.rule:SetPoint("TOPLEFT", frame, "TOPLEFT", RULE_INSET, -RULE_GAP)
    frame.rule:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -RULE_INSET, -RULE_GAP)
    frame.count = Text(frame)
    Strip.frame = frame
    return frame
end

function Strip.Hide()
    Strip.height = 0
    if Strip.frame then Strip.frame:Hide() end
end

local function PaintIcon(icon, def, theme)
    local own = KIND_ICONS[def.kind]
    if own then
        local c = theme.chromeGlyph or theme.pathColor
        Utils.SetIconTexture(icon, own)
        icon:SetVertexColor(c[1], c[2], c[3], 1)
        return
    end
    local owner = ns.Extensions.Get(def.extension)
    Utils.SetIconTexture(icon, owner and owner.icon)
    if owner and owner.iconCoords then icon:SetTexCoord(unpack(owner.iconCoords)) end
    icon:SetVertexColor(1, 1, 1, 1)
end

-- Sizes the line for this list, its actions against the right edge and on
-- another line when one does not fit. Returns the height it takes.
function Strip.Layout(resultsFrame)
    local n = Strip.n
    if n == 0 then
        Strip.Hide()
        return 0
    end
    local frame = Strip.frame or Line(resultsFrame)
    local theme = ns.Results:GetActiveTheme()
    local room = mmax(1, ns.ResultRender:ResultsWidth(resultsFrame) - SIDE * 2)
    local lineOf, lineW = Strip.lineOf, Strip.lineW
    local lead = PAD_X * 2 + ICON + ICON_GAP
    local lines, boxH = 1, ICON + PAD_Y
    lineW[1] = 0
    for i = 1, n do
        local cell = Cell(frame, i)
        local button, label = cell.button, cell.button._label
        PaintIcon(cell.icon, Strip.defs[i], theme)
        ns.Results:SetScaledFont(label, FONT)
        label:SetText(Strip.texts[i])
        boxH = mmax(boxH, mceil(label:GetStringHeight() or 0) + PAD_Y * 2)
        -- Whole words: a cut label measures only what it shows.
        local width = mceil((label.GetUnboundedStringWidth or label.GetStringWidth)(label) or 0)
        width = mmin(room, width + lead)
        local gap = lineW[lines] > 0 and BETWEEN or 0
        if gap > 0 and lineW[lines] + gap + width > room then
            lines, gap = lines + 1, 0
            lineW[lines] = 0
        end
        lineW[lines] = lineW[lines] + gap + width
        lineOf[i], button.efWidth = lines, width
    end
    local count = frame.count
    ns.Results:SetScaledFont(count, FONT)
    count:SetText(sformat(L["LIST_COUNT_FMT"], Strip.total))
    local faint = theme.textFaint or theme.pathColor
    count:SetTextColor(faint[1], faint[2], faint[3], 1)
    count:SetShown(Strip.total > 1 and PAD_X + mceil(count:GetStringWidth() or 0) + BETWEEN + lineW[1] <= room)

    local top = RULE_GAP * 2 + 1
    count:ClearAllPoints()
    count:SetPoint("LEFT", frame, "TOPLEFT", SIDE + PAD_X, -(top + boxH / 2))
    local line, x = 0, 0
    for i = 1, n do
        local button = Strip.cells[i].button
        if lineOf[i] ~= line then
            line = lineOf[i]
            x = SIDE + room - lineW[line]
        end
        button:ClearAllPoints()
        button:SetPoint("TOPLEFT", frame, "TOPLEFT", x, -(top + (line - 1) * (boxH + LINE_GAP)))
        button:SetSize(button.efWidth, boxH)
        Paint(button)
        button:Show()
        x = x + button.efWidth + BETWEEN
    end
    for i = n + 1, #Strip.cells do Strip.cells[i].button:Hide() end
    local rule = theme.separatorColor
    frame.rule:SetColorTexture(rule[1], rule[2], rule[3], rule[4] or 1)
    ns.ShadeText(frame)
    Strip.height = top + lines * boxH + (lines - 1) * LINE_GAP + UNDER
    frame:SetHeight(Strip.height)
    frame:Show()
    return Strip.height
end

-- Along the window's bottom, over the notice there when one shows (under:
-- its height). Returns the height the line takes.
function Strip.Place(resultsFrame, under)
    if Strip.height == 0 then return 0 end
    local frame = Strip.frame
    frame:ClearAllPoints()
    frame:SetPoint("BOTTOMLEFT", resultsFrame, "BOTTOMLEFT", 0, under)
    frame:SetPoint("BOTTOMRIGHT", resultsFrame, "BOTTOMRIGHT", 0, under)
    return Strip.height
end
