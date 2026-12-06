local _, ns = ...

-- The calendar's holidays as rows ("darkmoon", "brewfest"): each one's
-- next days, with how long until it starts or ends. A click opens the
-- calendar on its day; "next holiday" answers the soonest.
local Holidays = {}
ns.Holidays = Holidays

local Database, Utils, L = ns.Database, ns.Utils, ns.L
local sformat, slower = Utils.sformat, Utils.slower
local C_Calendar, C_DateAndTime, C_ChatInfo = C_Calendar, C_DateAndTime, C_ChatInfo

local MONTHS_AHEAD = 12
local CATEGORY = "Holiday"
-- The calendar's other entries a player keeps: his own events, his guild's
-- and his communities' (raid resets and lockouts are not his to look up).
local EVENT_CATEGORY = "Calendar Event"
local EVENT_TYPES = { PLAYER = true, GUILD_EVENT = true, GUILD_ANNOUNCEMENT = true, COMMUNITY_EVENT = true }
-- The game's art for a holiday is a calendar cell's, not an icon.
local GLYPH = { tex = "Interface\\Icons\\INV_Holiday_Christmas_Present_01" }
local EVENT_GLYPH = { tex = "Interface\\Icons\\INV_Letter_09" }

-- The names the world calls a holiday by ("christmas" finds the Feast of
-- Winter Veil), in every language, by the holiday's calendar art (file ids,
-- the same on every client and locale). Search words only, never shown.
local ART = {
    [235482] = "winterveil", [235483] = "winterveil", [235484] = "winterveil", [235485] = "winterveil",
    [235460] = "hallowsend", [235461] = "hallowsend", [235462] = "hallowsend",
    [235475] = "noblegarden", [235476] = "noblegarden", [235477] = "noblegarden",
    [235466] = "love", [235467] = "love", [235468] = "love",
    [235469] = "lunar", [235470] = "lunar", [235471] = "lunar",
    [235439] = "brewfest", [235440] = "brewfest", [235441] = "brewfest", [235442] = "brewfest",
    [235472] = "midsummer", [235473] = "midsummer", [235474] = "midsummer",
    [235463] = "harvest", [235464] = "harvest", [235465] = "harvest",
    [307364] = "dead", [307365] = "dead", [840588] = "dead", [840589] = "dead",
    [235481] = "pirates",
    [235443] = "children", [235444] = "children", [235445] = "children",
    [235446] = "darkmoon", [235447] = "darkmoon", [235448] = "darkmoon", [235449] = "darkmoon", [235450] = "darkmoon",
    [235451] = "darkmoon", [235452] = "darkmoon", [235453] = "darkmoon", [235454] = "darkmoon", [235455] = "darkmoon",
    [235457] = "fireworks",
}
local ALIASES = {
    winterveil = { "christmas", "xmas", "santa", "presents", "weihnachten", "noël", "noel", "navidad", "natale", "natal",
                   "рождество", "크리스마스", "圣诞", "聖誕" },
    hallowsend = { "halloween", "trick or treat", "pumpkin", "хэллоуин", "할로윈", "万圣节", "萬聖節" },
    noblegarden = { "easter", "eggs", "bunny", "ostern", "pâques", "paques", "pascua", "pasqua", "páscoa", "pascoa",
                    "пасха", "부활절", "复活节", "復活節" },
    love = { "valentine", "valentines", "valentine's day", "valentinstag", "saint-valentin", "san valentín",
             "san valentin", "san valentino", "dia dos namorados", "день святого валентина", "발렌타인", "情人节", "情人節" },
    lunar = { "lunar new year", "chinese new year", "new year", "neujahr", "nouvel an", "año nuevo", "capodanno",
              "ano novo", "новый год", "설날", "春节", "春節" },
    brewfest = { "oktoberfest", "beer", "bier", "bière", "biere", "cerveza", "birra", "cerveja", "пиво", "맥주", "啤酒" },
    midsummer = { "summer solstice", "solstice", "bonfire", "sonnenwende", "solsticio", "solstizio", "solstício",
                  "солнцестояние", "하지", "夏至" },
    harvest = { "thanksgiving", "harvest", "erntedank", "moisson", "cosecha", "raccolto", "colheita", "урожай",
                "추수", "感恩节", "感恩節" },
    dead = { "day of the dead", "dia de los muertos", "día de muertos", "tag der toten", "jour des morts",
             "giorno dei morti", "dia dos mortos", "день мёртвых", "망자의 날", "亡灵节", "亡靈節" },
    pirates = { "talk like a pirate", "pirate", "pirat", "pirata", "пират", "해적", "海盗", "海盜" },
    children = { "children's day", "kids", "orphan", "kindertag", "enfants", "niños", "bambini", "crianças",
                 "дети", "어린이", "儿童", "兒童" },
    darkmoon = { "carnival", "fair", "circus", "jahrmarkt", "foire", "feria", "fiera", "feira", "ярмарка",
                 "축제", "马戏", "馬戲" },
    fireworks = { "fireworks", "fourth of july", "4th of july", "independence day", "feuerwerk", "feux d'artifice",
                  "fuegos artificiales", "fuochi d'artificio", "fogos de artifício", "фейерверк", "불꽃놀이", "烟花", "煙火" },
}

-- A calendar date as a count of days: noon, clear of any clock change.
local function DayNumber(date)
    return math.floor(time({ year = date.year, month = date.month, day = date.monthDay, hour = 12 }) / 86400)
end

local function DateText(date)
    if FormatShortDate then return FormatShortDate(date.monthDay, date.month) end
    return sformat("%d/%d", date.month, date.monthDay)
end

-- In a chat lockdown (a boss fight) the calendar's answers are secret and
-- no compare takes them: it is read once the lockdown ends.
local function Locked()
    return C_ChatInfo and C_ChatInfo.InChatMessagingLockdown and C_ChatInfo.InChatMessagingLockdown()
end

local function Days(count)
    return sformat(_G["D_DAYS"] or "%d Days", count)
end

-- "Now, ends in 3 Days (11/26)" or "Starts in 12 Days (12/1)".
function Holidays.Line(row)
    local now = C_DateAndTime and C_DateAndTime.GetCurrentCalendarTime and C_DateAndTime.GetCurrentCalendarTime()
    if not (now and row.holidayStart and row.holidayEnd) then return "" end
    local today, first, last = DayNumber(now), DayNumber(row.holidayStart), DayNumber(row.holidayEnd)
    if today < first then return sformat(L["HOLIDAY_STARTS_FMT"], Days(first - today), DateText(row.holidayStart)) end
    if today >= last then return L["HOLIDAY_ENDS_TODAY"] end
    return sformat(L["HOLIDAY_ENDS_FMT"], Days(last - today), DateText(row.holidayEnd))
end

-- "Today, 8:00 PM" or "In 3 Days (12/8), 8:00 PM".
function Holidays.EventLine(row)
    local now = C_DateAndTime and C_DateAndTime.GetCurrentCalendarTime and C_DateAndTime.GetCurrentCalendarTime()
    local s = row.eventStart
    if not (now and s) then return "" end
    local clock = GameTime_GetFormattedTime and GameTime_GetFormattedTime(s.hour or 0, s.minute or 0, true)
        or sformat("%02d:%02d", s.hour or 0, s.minute or 0)
    local ahead = DayNumber(s) - DayNumber(now)
    if ahead <= 0 then return sformat(L["CALENDAR_EVENT_TODAY_FMT"], clock) end
    return sformat(L["CALENDAR_EVENT_LATER_FMT"], Days(ahead), DateText(s), clock)
end

local listed, asked, heldByLockdown = {}, false, false

-- The holiday running now that ends first, else the next to start:
-- "Darkmoon Faire: Starts in 12 Days (12/1)".
function Holidays.Next()
    local now = C_DateAndTime and C_DateAndTime.GetCurrentCalendarTime and C_DateAndTime.GetCurrentCalendarTime()
    if not now or #listed == 0 then return nil end
    local today, best, bestDay = DayNumber(now), nil, nil
    for i = 1, #listed do
        local row = listed[i]
        local first = DayNumber(row.holidayStart)
        if first > today and (not bestDay or first < bestDay) then best, bestDay = row, first end
    end
    return best and (best.name .. ": " .. Holidays.Line(best)) or nil
end

local function Words()
    local kw = { "holiday", "holidays", "event", "events", "calendar" }
    local own = _G["CALENDAR_FILTER_HOLIDAYS"]
    if own then kw[#kw + 1] = slower(own) end
    return kw
end

-- Each holiday from today on, at its first day found, and each event
-- likewise. The game answers for the month its calendar is set to and
-- little past it (two months of thirteen by offset: no Hallow's End,
-- 2026-11-21), so each month is set in turn, read in one go, and the
-- calendar put back on the month it was.
local function ReadMonths(today, shown)
    local found, seen, events, seenEvent = {}, {}, {}, {}
    for ahead = 0, MONTHS_AHEAD do
        local count = today.month - 1 + ahead
        local year, month = today.year + math.floor(count / 12), count % 12 + 1
        C_Calendar.SetAbsMonth(month, year)
        local info = C_Calendar.GetMonthInfo(0)
        for day = ahead == 0 and today.monthDay or 1, info and info.numDays or 0 do
            for index = 1, C_Calendar.GetNumDayEvents(0, day) or 0 do
                local event = C_Calendar.GetDayEvent(0, day, index)
                local kind, title = event and event.calendarType, event and event.title
                if kind == "HOLIDAY" and title and title ~= "" and not seen[title] and event.startTime and event.endTime then
                    seen[title] = true
                    found[#found + 1] = { title = title, first = event.startTime, last = event.endTime,
                                          year = year, month = month, day = day, art = event.iconTexture }
                elseif EVENT_TYPES[kind] and title and title ~= "" and not seenEvent[title] and event.startTime then
                    seenEvent[title] = true
                    events[#events + 1] = { title = title, first = event.startTime, year = year, month = month, day = day }
                end
            end
        end
    end
    C_Calendar.SetAbsMonth(shown.month, shown.year)
    return found, events
end

-- The holidays' walk of the months serves the events when they are made
-- in the same frame (the providers run in that order); once, never later.
local read = {}
local function Read(today, shown, reuse)
    local now = GetTime and GetTime() or 0
    if reuse and read.events and read.at == now then
        local events = read.events
        read.events = nil
        return nil, events
    end
    local found, events = ReadMonths(today, shown)
    read.events, read.at = events, now
    return found, events
end

local function CalendarReady()
    return ns.Caps.calendar and C_Calendar and C_Calendar.GetMonthInfo and C_Calendar.GetNumDayEvents
        and C_Calendar.GetDayEvent and C_Calendar.SetAbsMonth and C_DateAndTime
        and C_DateAndTime.GetCurrentCalendarTime
end

-- Every holiday from today on, once each at its next days.
function Database:PopulateDynamicHolidays()
    if Locked() then
        heldByLockdown = true
        return false
    end
    Database.RemoveEntriesByCategory(CATEGORY)
    if self.ResetSearchCache then self:ResetSearchCache() end
    wipe(listed)
    if not CalendarReady() then return true end
    local today, shown = C_DateAndTime.GetCurrentCalendarTime(), C_Calendar.GetMonthInfo(0)
    if not (today and shown) then return false end
    local rows, words = self.uiSearchData, Words()
    local found = Read(today, shown)
    for i = 1, #found do
        Utils.SliceCheckpoint()
        local event = found[i]
        local lower = slower(event.title)
        local kw = { lower }
        for w = 1, #words do kw[#kw + 1] = words[w] end
        local also = ALIASES[ART[event.art] or ""]
        for a = 1, also and #also or 0 do kw[#kw + 1] = also[a] end
        local row = {
            name = event.title, nameLower = lower, category = CATEGORY, keywords = kw, keywordsLower = kw,
            glyph = GLYPH, noPin = true,
            holidayStart = { year = event.first.year, month = event.first.month, monthDay = event.first.monthDay },
            holidayEnd = { year = event.last.year, month = event.last.month, monthDay = event.last.monthDay },
            -- The day to open: today while it runs, else its first.
            holidayDay = { year = event.year, month = event.month, monthDay = event.day },
        }
        rows[#rows + 1] = row
        listed[#listed + 1] = row
    end
    -- Nothing yet: the game sends its calendar once asked.
    if #listed == 0 and not asked and C_Calendar.OpenCalendar then
        asked = true
        C_Calendar.OpenCalendar()
        return false
    end
    return true
end

-- Every event from today on, once each at its next day: "Raid Night: In 2
-- Days (12/8), 8:00 PM". A click opens it in the calendar, as a holiday.
function Database:PopulateDynamicCalendarEvents()
    if Locked() then
        heldByLockdown = true
        return false
    end
    Database.RemoveEntriesByCategory(EVENT_CATEGORY)
    if self.ResetSearchCache then self:ResetSearchCache() end
    if not CalendarReady() then return true end
    local today, shown = C_DateAndTime.GetCurrentCalendarTime(), C_Calendar.GetMonthInfo(0)
    if not (today and shown) then return false end
    local rows = self.uiSearchData
    local _, events = Read(today, shown, true)
    for i = 1, #events do
        Utils.SliceCheckpoint()
        local event = events[i]
        local lower = slower(event.title)
        local kw = { lower, "event", "events", "calendar" }
        local at = event.first
        rows[#rows + 1] = {
            name = event.title, nameLower = lower, category = EVENT_CATEGORY, keywords = kw, keywordsLower = kw,
            glyph = EVENT_GLYPH, noPin = true,
            eventStart = { year = at.year, month = at.month, monthDay = at.monthDay, hour = at.hour, minute = at.minute },
            holidayDay = { year = event.year, month = event.month, monthDay = event.day },
        }
    end
    return true
end

local function ReadAfterLockdown()
    if heldByLockdown and not Locked() and Database.MarkDynamicCategoryDirty then
        heldByLockdown = false
        Database:MarkDynamicCategoryDirty("holidays")
        Database:MarkDynamicCategoryDirty("calendarEvents")
    end
end

-- The calendar's first answer brings the rows; a read of its months may
-- send this news again, so an empty calendar is asked a few times only.
local watcher, emptyReads = CreateFrame("Frame"), 0
Utils.RegisterEventIfValid(watcher, "CALENDAR_UPDATE_EVENT_LIST")
Utils.RegisterEventIfValid(watcher, "ADDON_RESTRICTION_STATE_CHANGED")
watcher:SetScript("OnEvent", function(_, event)
    if event == "ADDON_RESTRICTION_STATE_CHANGED" then
        -- After the dispatch: no restriction reads active during it.
        if heldByLockdown then Utils.SafeAfter(0.5, ReadAfterLockdown) end
        return
    end
    if #listed > 0 then
        emptyReads = 0
    elseif emptyReads < 4 and Database.MarkDynamicCategoryDirty then
        emptyReads = emptyReads + 1
        Database:MarkDynamicCategoryDirty("holidays")
        Database:MarkDynamicCategoryDirty("calendarEvents")
    end
end)

-- The calendar window on the holiday's month, its day selected and the
-- holiday itself opened there, as a click on it in its cell: the game's
-- mark on a selected day alone is faint (2026-11-21).
-- A day's button in the shown month, counted as the window counts them.
local function DayButton(month, monthDay)
    local firstWeekday = _G["CALENDAR_FIRST_WEEKDAY"] or 1
    local index = monthDay + month.firstWeekday - firstWeekday
    if month.firstWeekday < firstWeekday then index = index + 7 end
    return _G["CalendarDayButton" .. index]
end

-- The days a row stands for, lit with the calendar's own hover art
-- pulsing slowly (2026-12-05: "there's literally already a highlight
-- animation in wow for calendar day spots", "they're hard to see. can we
-- have them pulse slowly"); all let go once one is hovered, the window
-- turns to another month or closes. Our own texture on each day, a copy
-- of the button's own highlight where it lies (the art, its cut, its box):
-- the button's highlight and selection stay the calendar's.
local GLOW_LOW, GLOW_HIGH, GLOW_SECS = 0.2, 0.9, 0.9
-- A hover counts once the cursor has moved this far from where it stood as
-- the days lit: a cell that opens under a still cursor is not a hover.
local MOVED = 6
local lit, glows, hooked, litMonth, litAt = {}, {}, {}, {}, {}
local watch = CreateFrame("Frame")
local function Unlight()
    for button in pairs(lit) do
        glows[button].pulse:Stop()
        glows[button]:Hide()
        lit[button] = nil
    end
    watch:UnregisterEvent("CALENDAR_UPDATE_EVENT_LIST")
end
local function Hovered(button)
    if not lit[button] then return end
    local x, y = GetCursorPosition()
    if (x - litAt.x) ^ 2 + (y - litAt.y) ^ 2 < MOVED * MOVED then return end
    Unlight()
end
local function Glow(button)
    local glow = glows[button]
    if glow then return glow end
    local own = button:GetHighlightTexture()
    glow = button:CreateTexture(nil, "OVERLAY")
    glow:SetTexture(own:GetTexture())
    glow:SetTexCoord(own:GetTexCoord())
    glow:SetBlendMode("ADD")
    glow:SetAllPoints(own)
    local pulse = glow:CreateAnimationGroup()
    pulse:SetLooping("BOUNCE")
    local fade = pulse:CreateAnimation("Alpha")
    fade:SetFromAlpha(GLOW_LOW)
    fade:SetToAlpha(GLOW_HIGH)
    fade:SetDuration(GLOW_SECS)
    fade:SetSmoothing("IN_OUT")
    glow.pulse = pulse
    glows[button] = glow
    return glow
end
watch:SetScript("OnEvent", function()
    local month = C_Calendar.GetMonthInfo(0)
    if not (month and month.month == litMonth.month and month.year == litMonth.year) then Unlight() end
end)
-- The grid's cells the row's days fall in: the shown month's, and the
-- months' either side it shows (Winter Veil's 1st and 2nd of January).
local GRID_CELLS = 42   -- the calendar's six weeks
local function Cells(row, month)
    local from, to = row.holidayStart or row.holidayDay, row.holidayEnd or row.holidayDay
    local firstWeekday = _G["CALENDAR_FIRST_WEEKDAY"] or 1
    local one = 1 + month.firstWeekday - firstWeekday
    if month.firstWeekday < firstWeekday then one = one + 7 end
    local base = DayNumber({ year = month.year, month = month.month, monthDay = 1 })
    local lo, hi = DayNumber(from), DayNumber(to)
    local cells = {}
    for i = 1, GRID_CELLS do
        local d = base + i - one
        if d >= lo and d <= hi then cells[#cells + 1] = i end
    end
    return cells
end
Holidays._Cells = Cells   -- tests

local function Light(month, row)
    Unlight()
    litMonth.month, litMonth.year = month.month, month.year
    litAt.x, litAt.y = GetCursorPosition()
    local cells = Cells(row, month)
    for c = 1, #cells do
        local button = _G["CalendarDayButton" .. cells[c]]
        if button then
            if not hooked[button] then
                hooked[button] = true
                button:HookScript("OnEnter", Hovered)
            end
            local glow = Glow(button)
            glow:Show()
            glow.pulse:Play()
            lit[button] = true
        end
    end
    watch:RegisterEvent("CALENDAR_UPDATE_EVENT_LIST")
    local frame = _G["CalendarFrame"]
    if frame and not hooked[frame] then
        hooked[frame] = true
        frame:HookScript("OnHide", Unlight)
    end
end

function Holidays.Open(row)
    local day = row.holidayDay
    if not (day and Calendar_LoadUI and Calendar_LoadUI()) or InCombatLockdown() or Locked() then return end
    local frame = _G["CalendarFrame"]
    if not frame then return end
    if not frame:IsShown() then ns.SearchOpeners:SecureShowUIPanel(frame) end
    C_Calendar.SetAbsMonth(day.month, day.year)
    local update, click = _G["CalendarFrame_Update"], _G["CalendarDayButton_Click"]
    if update then update() end
    local month = C_Calendar.GetMonthInfo(0)
    if not (month and click) then return end
    local button = DayButton(month, day.monthDay)
    if not button then return end
    click(button)
    Light(month, row)
    if not C_Calendar.OpenEvent then return end
    for i = 1, C_Calendar.GetNumDayEvents(0, day.monthDay) or 0 do
        local event = C_Calendar.GetDayEvent(0, day.monthDay, i)
        if event and event.title == row.name then
            C_Calendar.OpenEvent(0, day.monthDay, i)
            return
        end
    end
end
