-- The player's own casts and channels, in the player column under the energy
-- bar (replaces Blizzard's player cast bar, which overlapped the block).
-- Same secret-safe technique as the target cast bar: the game's duration
-- object drives the bar; name and remaining time go to widget setters.
local ADDON, ns = ...
local PC = {}
ns.modules.PlayerCast = PC

local Call, IsSecret, Num, Present = ns.Call, ns.IsSecret, ns.Num, ns.Present
local C = ns.modules.Console

local bar, label, timeText
local dur                 -- duration object of the running cast (maybe nil)
local startMS, endMS      -- readable timestamps (fallback)
local channel = false
PC.active = false
PC.timing = "none"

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
    row:SetAlpha(0)            -- shown only while casting (alpha, safe in combat)
    PC.bar, PC.label, PC.time = bar, label, timeText
end
table.insert(ns.builders, build)

local function index(t, k) return t[k] end

-- Remaining time text, from the duration object (secret allowed) or readable numbers.
local function tick()
    if not PC.active then return end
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
    if not bar then return end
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
    tick()
    C.me.castRow:SetAlpha(1)
end

-- Sample cast for the edit mode.
function PC.SetTest(on)
    if not bar then return end
    PC.testing = on and true or false
    if on then
        label:SetText("Cannibalisme")
        timeText:SetText("6.2")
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

ns.Listen("BUILT", function()
    PC.ApplyBlizzard()
    PC.Update()
end)
