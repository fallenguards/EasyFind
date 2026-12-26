-- The strip above a result list's first row: a button for each action an
-- extension registered for whole lists (API.RegisterListAction) that has
-- words for this list, its extension's icon before it. No action, no
-- strip and no height.
local _, ns = ...

local Utils = ns.Utils
local L = ns.L
local mmin, mmax, mceil = Utils.mmin, Utils.mmax, math.ceil
local sformat, tconcat = Utils.sformat, Utils.tconcat

local Strip = { rows = {}, defs = {}, texts = {}, cells = {}, names = {}, n = 0, gen = 0, scoped = false }
ns.ListActionStrip = Strip

local INSET, GAP, BUTTON_H, ICON, ICON_GAP, LABEL_PAD = 12, 6, 20, 14, 4, 20
local TIP_NAMES = 10

-- The list's rows and each action's words for them. Returns a number that
-- changes when the buttons do: the render's skip check reads it.
function Strip.Collect(hierarchical)
    local Extensions = ns.Extensions
    local actions = Extensions and Extensions.ListActions
    local rows, defs, texts = Strip.rows, Strip.defs, Strip.texts
    local n, changed = 0, false
    if actions and #actions > 0 then
        local count = 0
        for i = 1, #hierarchical do
            local entry = hierarchical[i]
            if entry.data and not entry.isPinned then
                count = count + 1
                rows[count] = entry.data
            end
        end
        for i = #rows, count + 1, -1 do rows[i] = nil end
        -- A scope's list or a page's, as against a plain search.
        local scoped = ns.Filters:GetQuickFilter() ~= nil
        Strip.scoped = scoped
        for i = 1, #actions do
            local def = actions[i]
            local ok, text = Extensions.Run(def.label, rows, scoped)
            if ok and type(text) == "string" and text ~= "" then
                n = n + 1
                if defs[n] ~= def or texts[n] ~= text then changed = true end
                defs[n], texts[n] = def, text
            end
        end
    end
    for i = n + 1, Strip.n do defs[i], texts[i] = nil, nil end
    if changed or n ~= Strip.n then Strip.gen = Strip.gen + 1 end
    Strip.n = n
    return Strip.gen
end

function Strip.Click(button)
    local def = Strip.defs[button.efIndex]
    if def then ns.Extensions.Run(def.onClick, Strip.rows) end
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

local function Cell(frame, i)
    local cell = Strip.cells[i]
    if cell then return cell end
    local button = ns.CreateModernButton(frame, "", 80, BUTTON_H)
    button.efIndex = i
    button:SetScript("OnClick", Strip.Click)
    Utils.AttachDelayedTooltip(button, "ANCHOR_TOP", Strip.Tip)
    local icon = frame:CreateTexture(nil, "ARTWORK")
    icon:SetSize(ICON, ICON)
    cell = { button = button, icon = icon }
    Strip.cells[i] = cell
    return cell
end

function Strip.Hide()
    if Strip.frame then Strip.frame:Hide() end
end

-- Lays the buttons out from `top` down the results frame, a new line when
-- one does not fit; returns the height the rows start under.
function Strip.Layout(resultsFrame, top)
    local n = Strip.n
    if n == 0 then
        Strip.Hide()
        return 0
    end
    local frame = Strip.frame
    if not frame then
        frame = CreateFrame("Frame", nil, resultsFrame)
        Strip.frame = frame
    end
    local room = mmax(1, ns.ResultRender:ResultsWidth(resultsFrame) - INSET * 2)
    local x, line = 0, 0
    for i = 1, n do
        local cell = Cell(frame, i)
        local button, icon = cell.button, cell.icon
        local owner = ns.Extensions.Get(Strip.defs[i].extension)
        Utils.SetIconTexture(icon, owner and owner.icon)
        if owner and owner.iconCoords then icon:SetTexCoord(unpack(owner.iconCoords)) end
        -- Measured on the whole words; the button cuts them when the
        -- window is narrower.
        button._label:SetText(Strip.texts[i])
        local lead = ICON + ICON_GAP
        local width = mmin(room - lead, mceil(button._label:GetStringWidth() or 0) + LABEL_PAD)
        if x > 0 and x + lead + width > room then x, line = 0, line + 1 end
        local y = -line * (BUTTON_H + GAP)
        icon:ClearAllPoints()
        icon:SetPoint("LEFT", frame, "TOPLEFT", x, y - BUTTON_H / 2)
        button:ClearAllPoints()
        button:SetPoint("TOPLEFT", frame, "TOPLEFT", x + lead, y)
        button:SetSize(width, BUTTON_H)
        button:SetText(Strip.texts[i])
        icon:Show()
        button:Show()
        x = x + lead + width + GAP * 2
    end
    for i = n + 1, #Strip.cells do
        Strip.cells[i].button:Hide()
        Strip.cells[i].icon:Hide()
    end
    local height = (line + 1) * BUTTON_H + line * GAP
    frame:ClearAllPoints()
    frame:SetPoint("TOPLEFT", resultsFrame, "TOPLEFT", INSET, -top)
    frame:SetPoint("TOPRIGHT", resultsFrame, "TOPRIGHT", -INSET, -top)
    frame:SetHeight(height)
    frame:Show()
    return height + GAP
end
