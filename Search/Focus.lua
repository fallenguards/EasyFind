local _, ns = ...

local Search = ns.Search
local Focus = ns.SearchFocus

-- Back to the bar after a control on a row took the press (a slider, its
-- steppers, a value box): its text, selection and row stay as they were,
-- through the hold its focus handlers keep for the clipboard's round trip.
-- A fresh focus selected the whole query at each press (a CVar's arrows,
-- 2026-12-07), and a letter typed then replaced it.
function Focus:RefocusSearchEditBox()
    local searchFrame = Search:GetSearchFrame()
    local editBox = searchFrame and searchFrame.editBox
    if not editBox then return end
    local navFrame = Search:GetNavFrame()
    if navFrame and navFrame:IsKeyboardEnabled() then return end
    editBox.blockFocus = nil
    local held = editBox._efClipboardHold
    editBox._efClipboardHold = true
    editBox:SetFocus()
    editBox._efClipboardHold = held
end
