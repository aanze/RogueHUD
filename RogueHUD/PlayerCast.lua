-- The player's own casts and channels, in the player column under the energy
-- bar (replaces Blizzard's player cast bar, which overlapped the block).
-- Same secret-safe technique as the target cast bar: the game's duration
-- object drives the bar; name and remaining time go to widget setters.
local ADDON, ns = ...
local PC = {}
ns.modules.PlayerCast = PC

local Call, IsSecret, Num, Present = ns.Call, ns.IsSecret, ns.Num, ns.Present
local C = ns.modules.Console
local L = ns.L

local bar, label, timeText
local dur                 -- duration object of the running cast (maybe nil)
local startMS, endMS      -- readable timestamps (fallback)
local channel = false
PC.active = false
PC.timing = "none"
PC.series = nil           -- crafting several in a row: { n = crafts left, finishAt = GetTime() of the last one's end }

-- How many crafts are left, this one included, when the game repeats a
-- recipe (Create All, or a number in the box). Forever names it
-- C_TradeSkillUI.GetRemainingRecasts; older clients GetTradeskillRepeatCount.
-- Every name present is asked, the biggest readable answer counts.
PC.REPEAT_APIS = { "GetRemainingRecasts", "GetRecipeRepeatCount" }
function PC.RepeatCount()
    local n = 0
    local function take(fn)
        if type(fn) ~= "function" then return end
        local v = Num(Call(fn))
        if v and v > n then n = v end
    end
    local T = _G.C_TradeSkillUI
    if type(T) == "table" then
        for _, name in ipairs(PC.REPEAT_APIS) do take(T[name]) end
    end
    take(_G.GetTradeskillRepeatCount)
    return n
end

local function build()
    local row = C.me.castRow
    local COL = C.COLORS
    bar = C.Bar(row, { 0.663, 0.784, 0.933, 0.7 }, false)
    bar:SetAllPoints(row)
    label = C.Font(bar, 10, COL.bone, "LEFT", "OUTLINE")
    label:SetPoint("LEFT", bar, "LEFT", 6, 0)
    label:SetPoint("RIGHT", bar, "RIGHT", -40, 0)
    timeText = C.Font(bar, 10, COL.bone, "RIGHT", "OUTLINE")
    timeText:SetPoint("RIGHT", bar, "RIGHT", -6, 0)
    -- Crafting in a row: "60 left", gold, left of the time (which then
    -- counts down the whole series).
    PC.count = C.Font(bar, 10, COL.gold or COL.bone, "RIGHT", "OUTLINE")
    PC.count:SetPoint("RIGHT", timeText, "LEFT", -8, 0)
    PC.count:SetText("")
    row:SetAlpha(0)            -- shown only while casting (alpha, safe in combat)
    PC.bar, PC.label, PC.time = bar, label, timeText
end
table.insert(ns.builders, build)

local function index(t, k) return t[k] end

-- Remaining time text, from the duration object (secret allowed) or readable numbers.
local function seriesText()
    local sr = PC.series
    if not sr then return false end
    local left = sr.finishAt - GetTime()
    if left < 0 then left = 0 end
    PC.count:SetFormattedText(L["%d left"], sr.n)
    timeText:SetFormattedText("%d:%02d", math.floor(left / 60), math.floor(left % 60))
    return true
end

local function tick()
    if not PC.active then return end
    if PC.series then
        if not channel and startMS and endMS then bar:SetValue(GetTime() * 1000 - startMS) end
        seriesText()
        return
    end
    if dur then
        local okI, fn = pcall(index, dur, "GetRemainingDuration")
        if okI and type(fn) == "function" then
            local ok, v = pcall(fn, dur)
            if ok and Present(v) and pcall(timeText.SetFormattedText, timeText, "%.1f", v) then return end
        end
    end
    if startMS and endMS then
        local left = (endMS - GetTime() * 1000) / 1000
        if left < 0 then left = 0 end
        timeText:SetFormattedText("%.1f", left)
        if not channel then bar:SetValue(GetTime() * 1000 - startMS) else bar:SetValue(endMS - GetTime() * 1000) end
        return
    end
    timeText:SetText("")
end

local function hide()
    PC.active, dur, startMS, endMS = false, nil, nil, nil
    PC.series = nil
    if not bar then return end
    PC.count:SetText("")
    Call(bar.ClearTimerDuration, bar)
    C.me.castRow:SetAlpha(0)
    timeText:SetText("")
end

function PC.Update()
    if not bar or PC.testing then return end
    if ns.db.playerCast == false then hide() return end
    local name, s, e, isChannel
    local cname, _, _, cs, ce = Call(UnitChannelInfo, "player")
    if Present(cname) then
        name, s, e, isChannel = cname, cs, ce, true
    else
        local n, _, _, ss, se = Call(UnitCastingInfo, "player")
        if Present(n) then name, s, e, isChannel = n, ss, se, false end
    end
    if not name then hide() return end
    PC.active, channel = true, isChannel
    if not pcall(label.SetText, label, name) then label:SetText("") end
    dur, startMS, endMS = nil, nil, nil
    Call(bar.ClearTimerDuration, bar)
    local getter = isChannel and UnitChannelDuration or UnitCastingDuration
    local d = getter and Call(getter, "player")
    local done = false
    if Present(d) and bar.SetTimerDuration then
        local dirs, interp = Enum and Enum.StatusBarTimerDirection, Enum and Enum.StatusBarInterpolation
        local dir = dirs and (isChannel and dirs.RemainingTime or dirs.ElapsedTime)
        if dir ~= nil and interp and interp.Immediate ~= nil then
            done = pcall(bar.SetTimerDuration, bar, d, interp.Immediate, dir)
        else
            done = pcall(bar.SetTimerDuration, bar, d)
        end
        if done then dur = d PC.timing = "duration" end
    end
    if not done then
        s, e = Num(s), Num(e)
        if s and e and e > s then
            startMS, endMS = s, e
            bar:SetMinMaxValues(0, e - s)
            PC.timing = "numbers"
        else
            bar:SetMinMaxValues(0, 1) bar:SetValue(1)
            PC.timing = "name"
        end
    end
    -- A series of crafts: worked out again at the start of every craft
    -- (crafts left x this craft's time). Out of combat, so readable.
    PC.series = nil
    PC.count:SetText("")
    if not isChannel then
        local n = PC.RepeatCount()
        local ns_, ne_ = Num(s), Num(e)
        if n >= 2 and ns_ and ne_ and ne_ > ns_ then
            PC.series = { n = n, finishAt = GetTime() + n * (ne_ - ns_) / 1000 }
        end
    end
    tick()
    C.me.castRow:SetAlpha(1)
end

-- Sample cast for the edit mode.
function PC.SetTest(on)
    if not bar then return end
    PC.testing = on and true or false
    if on then
        label:SetText(L["Cannibalize"])      -- sample cast name (edit mode only)
        timeText:SetText("6.2")
        PC.count:SetText("")
        bar:SetMinMaxValues(0, 1) bar:SetValue(0.6)
        C.me.castRow:SetAlpha(1)
    else
        PC.Update()
    end
end

for _, e in ipairs({ "UNIT_SPELLCAST_START", "UNIT_SPELLCAST_STOP", "UNIT_SPELLCAST_FAILED",
    "UNIT_SPELLCAST_INTERRUPTED", "UNIT_SPELLCAST_CHANNEL_START", "UNIT_SPELLCAST_CHANNEL_STOP",
    "UNIT_SPELLCAST_CHANNEL_UPDATE", "UNIT_SPELLCAST_DELAYED", "UNIT_SPELLCAST_SUCCEEDED" }) do
    ns.On(e, function() if ns.built then PC.Update() end end, "player")
end
ns.OnTick(tick)

---------------------------------------------------------------------------
-- Blizzard's player cast bar (PlayerCastingBarFrame on this client). The
-- game's own switch, CastingBarMixin:SetAndUpdateShowCastbar, is used out of
-- combat so it can be turned back on live; on a client without it the frame
-- is parked under a hidden parent and only a /reload brings it back.
---------------------------------------------------------------------------
PC.blizzard = "untouched"     -- "untouched", "off" (switch), "parked" (reparented)
local hider
local function blizzardBar()
    return _G.PlayerCastingBarFrame or _G.CastingBarFrame
end

function PC.ApplyBlizzard()
    return ns.OutOfCombat("blizzardCast", function()
        local f = blizzardBar()
        if not f then return end
        local want = ns.db.playerCast ~= false
        if want then
            if PC.blizzard ~= "untouched" then return end
            if type(f.SetAndUpdateShowCastbar) == "function" and pcall(f.SetAndUpdateShowCastbar, f, false) then
                PC.blizzard = "off"
            else
                if not hider then hider = CreateFrame("Frame") hider:Hide() end
                if pcall(f.SetParent, f, hider) then PC.blizzard = "parked" end
            end
        elseif PC.blizzard == "off" then
            if pcall(f.SetAndUpdateShowCastbar, f, true) then PC.blizzard = "untouched" end
        end
    end)
end

-- The game turns its bar back on by itself: OverlayPlayerCastingBarMixin:
-- EndReplacingPlayerBar (Blizzard_UIPanels_Game/Shared/CastingBarFrame.lua,
-- forever branch) calls SetAndUpdateShowCastbar(true) when a window that
-- borrowed the player's cast (professions) closes. Seen in game: the game's
-- bar came back over the gamepad bar while crafting. Switch it off again,
-- from our own code on the next frame, never from inside the game's call.
PC.reenabled = 0
local watched = false
local function watchBlizzard(f)
    if watched or type(hooksecurefunc) ~= "function" or type(f.SetAndUpdateShowCastbar) ~= "function" then return end
    watched = true
    hooksecurefunc(f, "SetAndUpdateShowCastbar", function(_, show)
        if show ~= true or PC.blizzard ~= "off" or ns.db.playerCast == false then return end
        PC.blizzard = "untouched"
        PC.reenabled = PC.reenabled + 1
        local D = ns.Diag
        local root = D and D.Root and D.Root()
        if root then
            root.castBar = root.castBar or {}
            D.Push(root.castBar, 20, { t = D.Since and D.Since() or 0, ev = "game turned its cast bar back on", combat = D.InCombat and D.InCombat() })
        end
        C_Timer.After(0, PC.ApplyBlizzard)
    end)
end

ns.Listen("BUILT", function()
    local f = blizzardBar()
    if f then watchBlizzard(f) end
    PC.ApplyBlizzard()
    PC.Update()
end)
