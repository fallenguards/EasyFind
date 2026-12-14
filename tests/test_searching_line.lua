-- The results window's Searching line (Search/Results/Render/Core.lua):
-- while the search's run, a provider or the login warm-up still has rows on
-- the way to a typed search, the footer says Searching with dots that move,
-- once that has lasted past its delay; a quick load shows nothing, an empty
-- list shows the window with the line alone, drawn without a new search (it
-- would cancel the run in flight), and the rows' arrival repaints.
local H = require("Harness")

local function FontString()
    local fs, text, shown = {}, nil, false
    function fs.SetText(_, t) text = t end
    function fs.GetText() return text end
    function fs.Show() shown = true end
    function fs.Hide() shown = false end
    function fs.IsShown() return shown end
    function fs.GetFont() return "font", 12, "" end
    function fs.GetStringHeight() return 10 end
    function fs.GetStringWidth() return 50 end
    function fs.GetWidth() return 200 end
    for _, m in ipairs({ "SetFont", "SetTextColor", "ClearAllPoints", "SetSize" }) do fs[m] = function() end end
    fs.points = {}
    function fs.SetPoint(_, point, _, _, x, y) fs.points[point] = { x, y } end
    return fs
end

local function Panel()
    local f, shown = {}, false
    function f.Show() shown = true end
    function f.Hide() shown = false end
    function f.IsShown() return shown end
    function f.GetWidth() return f.width or 300 end
    function f.GetHeight() return f.height or 0 end
    function f.SetHeight(_, h) f.height = h end
    function f.GetEffectiveScale() return 1 end
    f.points, f.widthsSet = {}, 0
    function f.ClearAllPoints() f.points = {} end
    function f.SetPoint(_, point, rel, relPoint) f.points[point] = { rel, relPoint } end
    function f.SetWidth() f.widthsSet = f.widthsSet + 1 end
    for _, m in ipairs({ "SetVerticalScroll", "SetBackdrop" }) do f[m] = function() end end
    return f
end

local function World(opts)
    opts = opts or {}
    local env = H.newEnv()
    env._G = env
    env.SEARCHING = opts.gameWord
    local clock = env._clock
    env.C_Timer.NewTicker = function(interval, fn)
        local t = {}
        function t.Cancel() t.cancelled = true end
        local function Fire()
            if t.cancelled then return end
            fn(t)
            if not t.cancelled then clock:after(interval, Fire) end
        end
        clock:after(interval, Fire)
        return t
    end
    env.EasyFind = { db = { fontSize = 1 } }
    local ns = H.newNs(env)
    local w = { env = env, typed = "bran", pending = opts.pending, running = opts.running, warming = false,
                newer = nil, refreshes = 0, redraws = 0 }
    local frame = Panel()
    frame.scrollChild, frame.scrollFrame = Panel(), Panel()
    frame.updateFooter, frame.updateFooterHover = FontString(), FontString()
    w.frame = frame
    local bar = Panel()
    bar:Show()
    w.bar = bar
    local Render = { MAX_BUTTON_POOL = 50, MAX_DEPTH = 5, Window = {}, HideUnusedResultRow = function() end }
    function Render.HideResults() frame:Hide() end
    w.Render = Render
    ns.ResultRender = Render
    ns.Search = {
        GetTypedQuery = function() return w.typed end,
        GetResultsFrame = function() return frame end,
        GetResultButtons = function() return {} end,
        GetSearchFrame = function() return bar end,
        IsAwaitingRun = function() return w.running end,
        IsSearchSettled = function() return w.settled end,
        RefreshActiveSearch = function()
            w.refreshes = w.refreshes + 1
            Render:ShowHierarchicalResults({})
        end,
    }
    ns.Results = {
        _collapsedNodes = {}, _SCRATCH = {},
        GetActiveTheme = function() return { resultsPadTop = 4, resultsPadBot = 4, textFaint = { 1, 1, 1 } } end,
        ScaleFont = function() end,
        IsGridShown = function() return false end,
        RefreshShownResults = function()
            w.redraws = w.redraws + 1
            Render:LayoutUpdateFooter(frame)
        end,
        HideGrids = function() end,
    }
    ns.ResultSecureAttributes, ns.ResultShortcuts, ns.ResultTooltips = {}, {}, {}
    ns.SearchHistory, ns.ResultIcons = {}, {}
    ns.SearchEngine = { HasPendingProviders = function() return w.pending end }
    ns.Database = { IsWarmingProviders = function() return w.warming end }
    ns.VersionCheck = { GetAvailableVersion = function() return w.newer end }
    ns.UPDATE_NOTICE_FONT_SCALE, ns.UPDATE_NOTICE_BOTTOM_PAD, ns.UPDATE_NOTICE_TOP_PAD = 0.85, 9, 1
    ns.UPDATE_NOTICE_SIDE_GAP = 3
    H.loadModule("Search/Results/Render/Core.lua", env, ns)
    function w.Advance(s) clock:advance(s) end
    function w.Footer() return frame.updateFooter:IsShown() and frame.updateFooter:GetText() or nil end
    return w
end

local tests = {}

function tests.aQuickLoad_saysNothing()
    local w = World({ pending = true })
    w.Render:ShowHierarchicalResults({})
    H.assertFalse(w.frame:IsShown(), "under the delay an empty list stays closed")
    w.Advance(0.2)
    w.pending = false
    w.Advance(1)
    H.assertEq(w.refreshes, 0, "landed inside the delay: no repaint, no line")
    H.assertNil(w.Footer())
end

function tests.aSlowLoad_opensTheLineAlone_dotsMove_thenRepaints()
    local w = World({ pending = true, gameWord = "Searching..." })
    w.Render:ShowHierarchicalResults({})
    w.Advance(0.35)
    H.assertEq(w.refreshes, 0, "the delay is up: the line is drawn without a new search")
    H.assertTrue(w.frame:IsShown(), "the window opens for the line")
    H.assertEq(w.Footer(), "Searching.")
    w.Advance(0.35)
    H.assertEq(w.Footer(), "Searching..")
    w.Advance(0.35)
    H.assertEq(w.Footer(), "Searching...")
    w.Advance(0.35)
    H.assertEq(w.Footer(), "Searching.")
    w.pending = false
    w.Advance(0.35)
    H.assertEq(w.refreshes, 1, "the rows in: the search paints again")
    H.assertFalse(w.frame:IsShown(), "still nothing found: the window closes")
    w.Advance(2)
    H.assertEq(w.refreshes, 1, "the ticker stopped")
end

-- After a reload the first search runs sliced for seconds and draws once,
-- at its end: the wait starts at its dispatch (Search:OnSearchTextChanged
-- asks IsSearching), and the line shows with nothing drawn yet.
function tests.aSlowRun_showsTheLineBeforeItDraws()
    local w = World({ running = true, gameWord = "Searching..." })
    H.assertFalse(w.Render:IsSearching(), "dispatched: under the delay")
    H.assertFalse(w.frame:IsShown())
    w.Advance(0.35)
    H.assertTrue(w.frame:IsShown(), "the delay is up: the window opens for the line")
    H.assertEq(w.Footer(), "Searching.")
    H.assertEq(w.refreshes, 0, "no new search: it would cancel the run in flight")
    w.Advance(0.35)
    w.Advance(0.35)
    H.assertEq(w.Footer(), "Searching...", "the dots move while the run goes on")
    -- The run's own paint: asked from inside it, the run is not on the way.
    w.running = false
    w.Render:ShowHierarchicalResults({})
    H.assertFalse(w.frame:IsShown(), "the run found nothing: the window closes")
    w.Advance(1)
    H.assertEq(w.refreshes, 0, "the run painted itself: no search after it")
end

function tests.rowsUp_theLineDrawsUnderThem_withoutASearch()
    local w = World({ running = true, gameWord = "Searching..." })
    w.frame:Show()
    w.Render:IsSearching()
    w.Advance(0.35)
    H.assertEq(w.redraws, 1, "the shown rows drawn again, with the line")
    H.assertEq(w.refreshes, 0, "no new search")
    H.assertEq(w.Footer(), "Searching.")
end

-- Rows long drawn and data changing behind them: the rerun and the
-- provider it waits on bring no line back (2026-12-14).
function tests.aSettledSearch_rerunForData_bringsNoLine()
    local w = World({ running = true, pending = true, gameWord = "Searching..." })
    w.settled = true
    w.frame:Show()
    H.assertFalse(w.Render:IsSearching())
    w.Advance(1)
    H.assertEq(w.redraws, 0, "nothing drawn again")
    H.assertNil(w.Footer())
end

function tests.theWarmUp_counts_anEmptyBar_neverDoes()
    local w = World()
    w.warming = true
    w.Render:ShowHierarchicalResults({})
    w.Advance(0.35)
    H.assertEq(w.Footer(), "Searching.", "the game's word missing: the English one")
    local idle = World()
    idle.warming, idle.typed = true, ""
    idle.Render:ShowHierarchicalResults({})
    idle.Advance(1)
    H.assertFalse(idle.frame:IsShown())
    H.assertEq(idle.refreshes, 0)
end

function tests.theUpdateNotice_waitsWhileSearching()
    local w = World({ pending = true, gameWord = "Recherche…" })
    w.newer = "9.9.9"
    w.Render:ShowHierarchicalResults({})
    w.Advance(0.35)
    H.assertEq(w.Footer(), "Recherche.", "a translation's own ellipsis gives way to the dots")
    H.assertFalse(w.frame.updateFooterHover:IsShown(), "the reminder's hover is not the line's")
    w.pending = false
    H.assertTrue(w.Render:LayoutUpdateFooter(w.frame) > 0)
    H.assertEq(w.Footer(), "UPDATE_AVAILABLE_HINT UPDATE_AVAILABLE_SOURCE")
end

-- The window's corner is half the bar's height, which the font size sets.
function tests.theLine_startsPastTheCornerCurve()
    local w = World({ running = true })
    w.bar:SetHeight(40)
    w.Render:IsSearching()
    w.Advance(0.35)
    local left = w.frame.updateFooter.points.BOTTOMLEFT
    H.assertEq(left[1], 23, "half the bar's height and the gap")
    H.assertEq(left[2], 9, "clear of the bottom edge")
    H.assertEq(w.frame.updateFooter.points.BOTTOMRIGHT[1], -23)
end

-- One x for the line: the window hangs from the bar's edges on every path,
-- the line alone included, and nothing sets its width.
function tests.theLineAlone_hangsFromTheBarsEdges()
    local w = World({ running = true })
    w.Render:IsSearching()
    w.Advance(0.35)
    H.assertEq(w.frame.points.TOPLEFT[1], w.bar)
    H.assertEq(w.frame.points.TOPLEFT[2], "BOTTOMLEFT")
    H.assertEq(w.frame.points.TOPRIGHT[1], w.bar)
    H.assertEq(w.frame.points.TOPRIGHT[2], "BOTTOMRIGHT")
    H.assertEq(w.frame.widthsSet, 0, "no width of its own")
end

-- Right after a reload the window, anchored to the bar's edges but not yet
-- laid out, reads 0 wide: rows sized from it piled their icons and numbers
-- at its left edge with no room for names (2026-12-14). Its width comes
-- from the bar, in the window's own scale.
function tests.theWindowsWidth_isTheBarsEvenBeforeItIsLaidOut()
    local w = World()
    w.bar.width = 420
    w.frame.width = 0
    H.assertEq(w.Render:ResultsWidth(w.frame), 420)
    function w.bar.GetEffectiveScale() return 1.2 end
    H.assertEq(w.Render:ResultsWidth(w.frame), 504, "the bar's width in the window's scale")
end

function tests.nothingSetsTheResultsWindowsWidth()
    local bad = {}
    local p = io.popen('git -C "' .. H.ADDON_ROOT .. '" ls-files "*.lua"')
    for rel in p:lines() do
        if not rel:match("^tests/") and not rel:match("^dev/") then
            local f = io.open(H.ADDON_ROOT .. "/" .. rel, "rb")
            if f then
                local n = 0
                for line in f:lines() do
                    n = n + 1
                    if line:find("resultsFrame:SetWidth(", 1, true) or line:find("GetResultsFrame():SetWidth(", 1, true)
                       or line:find("resultsFrame:SetSize(", 1, true) then
                        bad[#bad + 1] = rel .. ":" .. n
                    end
                    -- Read before the game lays the window out, its own width is 0.
                    if line:find("resultsFrame:GetWidth()", 1, true) and not line:find("if not bar then", 1, true) then
                        bad[#bad + 1] = rel .. ":" .. n .. " (reads the window's width: Render:ResultsWidth)"
                    end
                end
                f:close()
            end
        end
    end
    p:close()
    H.assertEq(#bad, 0, "the window's width is the bar's (Render:AnchorResultsFrame): " .. table.concat(bad, ", "))
end

local pass, fail, failures = H.runSuite("SearchingLine", tests)
return { pass = pass, fail = fail, failures = failures }
