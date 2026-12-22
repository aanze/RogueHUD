-- Target cast bar with the gold "Kick" tag when Kick is ready.
local ADDON, ns = ...
local CB = {}
ns.modules.CastBar = CB

local Call, IsSecret, Num, Bool, Present = ns.Call, ns.IsSecret, ns.Num, ns.Bool, ns.Present
local C = ns.modules.Console
local L = ns.L

-- Current target cast, read by Reminders too.
-- active: a cast or channel is going; notInt: raw "not interruptible" (maybe secret).
ns.cast = { active = false, channel = false, notInt = nil }
local cast = ns.cast

local bar, tag, label
local testUntil                -- /nb test preview running
local timing = "none"          -- "duration", "numbers", "name" (last method that worked)
local startMS, endMS           -- readable fallback timing

local function build()
    local row = C.foe.castRow
    local COL = C.COLORS
    bar = C.Bar(row, { COL.steel[1], COL.steel[2], COL.steel[3], 0.42 }, false)
    bar:SetAllPoints(row)
    label = C.Font(bar, 12, COL.bone, "LEFT")
    label:SetPoint("LEFT", bar, "LEFT", 10, 0)
    label:SetPoint("RIGHT", bar, "RIGHT", -96, 0)
    tag = CreateFrame("Frame", nil, bar)
    tag:SetPoint("TOPRIGHT", bar, "TOPRIGHT", 0, 0)
    tag:SetPoint("BOTTOMRIGHT", bar, "BOTTOMRIGHT", 0, 0)
    tag:SetWidth(90)
    tag.bg = C.Fill(tag, "ARTWORK", COL.gold)
    tag.bg:SetAllPoints()
    tag.text = C.Font(tag, 12, { 0.09, 0.075, 0.04 }, "CENTER")
    tag.text:SetShadowOffset(0, 0)
    tag.text:SetPoint("CENTER")
    tag.text:SetText(L["KICK"])
    tag:Hide()
    bar:Hide()
    CB.bar, CB.tag = bar, tag
end
table.insert(ns.builders, build)

-- On the low row (12 high, when the target's resource is shown) the texts
-- are a size smaller.
function CB.Fit()
    if not bar then return end
    local size = (C.ROW.fcastH or C.SUB_H) < C.SUB_H and 11 or 12
    if CB.fontSize == size then return end
    CB.fontSize = size
    pcall(label.SetFont, label, C.FONT, size, "")
    pcall(tag.text.SetFont, tag.text, C.FONT, size, "")
end
ns.Listen("LAYOUT", function() CB.Fit() end)

-- Readable progress for the fallback path.
local function onUpdate()
    if not (startMS and endMS) or endMS <= startMS then return end
    local now = GetTime() * 1000
    if cast.channel then
        bar:SetValue(endMS - now)
    else
        bar:SetValue(now - startMS)
    end
end

local function applyTiming(unit, isChannel, s, e)
    startMS, endMS = nil, nil
    bar:SetScript("OnUpdate", nil)
    Call(bar.ClearTimerDuration, bar)
    -- 1) Duration object straight into the bar (works with secret timings).
    local getter = isChannel and UnitChannelDuration or UnitCastingDuration
    if getter and bar.SetTimerDuration then
        local dur = Call(getter, unit)
        if Present(dur) then
            local dirs, interp = Enum and Enum.StatusBarTimerDirection, Enum and Enum.StatusBarInterpolation
            local dir = dirs and (isChannel and dirs.RemainingTime or dirs.ElapsedTime)
            local ok
            if dir ~= nil and interp and interp.Immediate ~= nil then
                ok = pcall(bar.SetTimerDuration, bar, dur, interp.Immediate, dir)
            else
                ok = pcall(bar.SetTimerDuration, bar, dur)
            end
            if ok then timing = "duration" return end
        end
    end
    -- 2) Readable millisecond timestamps (out of combat, or if not hidden).
    s, e = Num(s), Num(e)
    if s and e and e > s then
        startMS, endMS = s, e
        bar:SetMinMaxValues(0, e - s)
        onUpdate()
        bar:SetScript("OnUpdate", onUpdate)
        timing = "numbers"
        return
    end
    -- 3) Name only: a full, static bar.
    bar:SetMinMaxValues(0, 1)
    bar:SetValue(1)
    timing = "name"
end

-- The tag names the interrupt the centre slot suggests (Kick, Gouge or
-- Kidney Shot); hidden when nothing is ready or nothing may be interrupted.
function CB.UpdateKick()
    if not tag then return end
    local R = ns.modules.Reminders
    local choice = R and R.InterruptChoice and R.InterruptChoice()
    local id = choice and choice ~= "none" and ns.SPELLS[choice] and ns.SPELLS[choice].known
    if not id then tag:Hide() return end
    local name = ns.SpellName(id)
    tag.text:SetText(name and name:upper() or L["KICK"])
    local w = Call(tag.text.GetStringWidth, tag.text)
    tag:SetWidth(math.max(90, (Num(w) or 80) + 16))
    local n = cast.notInt
    if IsSecret(n) then
        -- The game picks the opacity: 0 when not interruptible.
        if not (tag.SetAlphaFromBoolean and pcall(tag.SetAlphaFromBoolean, tag, n, 0, 1)) then tag:Hide() return end
    else
        tag:SetAlpha(1)
    end
    tag:Show()
end

---------------------------------------------------------------------------
-- Interrupted: the bar freezes full in the blood colour with "INTERRUPTED"
-- and fades out over FADE seconds (alpha only, safe in combat). A cast that
-- ends normally just disappears.
---------------------------------------------------------------------------
local FADE = 0.6
local BLOOD = { 0.55, 0.06, 0.05, 0.95 }
local fadeFrom, fader
CB.interrupted = false

local function endFade()
    fadeFrom = nil
    CB.interrupted = false
    if fader then fader:Hide() end
    if bar then bar:SetAlpha(1) end
end

local function fadeTick()
    if not fadeFrom then fader:Hide() return end
    local age = GetTime() - fadeFrom
    if age >= FADE then
        endFade()
        if not cast.active then bar:Hide() end
        return
    end
    bar:SetAlpha(1 - age / FADE)
end

function CB.Interrupted()
    if not bar then return end
    if not fader then
        fader = CreateFrame("Frame", nil, bar)
        fader:Hide()
        fader:SetScript("OnUpdate", fadeTick)
    end
    -- Freeze: no more timer or readable progress; the bar is shown full.
    bar:SetScript("OnUpdate", nil)
    Call(bar.ClearTimerDuration, bar)
    startMS, endMS = nil, nil
    bar:SetMinMaxValues(0, 1)
    bar:SetValue(1)
    bar:SetStatusBarColor(BLOOD[1], BLOOD[2], BLOOD[3], BLOOD[4])
    label:SetText(L["INTERRUPTED"])
    tag:Hide()
    cast.active, cast.channel, cast.notInt = false, false, nil
    CB.interrupted = true
    fadeFrom = GetTime()
    bar:SetAlpha(1)
    bar:Show()
    fader:Show()
    ns.Send("CAST_CHANGED")
end

function CB.Update()
    if not bar then return end
    local unit = "target"
    -- Returns follow the classic layout: the channel's 7th / the cast's 8th value is notInterruptible.
    local found, name, s, e, notInt, isChannel = false
    local cname, _, _, cs, ce, _, cNotInt = Call(UnitChannelInfo, unit)
    if Present(cname) then
        found, name, s, e, notInt, isChannel = true, cname, cs, ce, cNotInt, true
    else
        local n, _, _, ss, se, _, _, nNotInt = Call(UnitCastingInfo, unit)
        if Present(n) then found, name, s, e, notInt, isChannel = true, n, ss, se, nNotInt, false end
    end
    if not found then
        -- A channel that stops well before its readable end was cut short.
        local cutShort = cast.active and cast.channel and endMS and GetTime() * 1000 < endMS - 250
        cast.active, cast.channel, cast.notInt = false, false, nil
        if cutShort then CB.Interrupted() return end
        if fadeFrom then CB.UpdateKick() ns.Send("CAST_CHANGED") return end   -- let the fade finish
        bar:SetScript("OnUpdate", nil)
        Call(bar.ClearTimerDuration, bar)
        bar:Hide()
        CB.UpdateKick()
        ns.Send("CAST_CHANGED")
        return
    end
    if fadeFrom then endFade() end       -- a new cast replaces the fading one
    cast.active, cast.channel, cast.notInt = true, isChannel, notInt
    if not pcall(label.SetText, label, name) then label:SetText("") end
    applyTiming(unit, isChannel, s, e)
    -- Grey when not interruptible (readable) or let the game choose (secret).
    local COL = C.COLORS
    if not IsSecret(notInt) and notInt then
        bar:SetStatusBarColor(0.922, 0.902, 0.863, 0.14)
    else
        bar:SetStatusBarColor(COL.steel[1], COL.steel[2], COL.steel[3], 0.42)
    end
    bar:Show()
    CB.UpdateKick()
    ns.Send("CAST_CHANGED")
end

function CB.Timing() return timing end

local function onEvent(event)
    if not ns.built or testUntil then return end
    if ns.Diag then ns.Diag.CastEvent(event) end
    if event == "PLAYER_TARGET_CHANGED" and fadeFrom then
        endFade()
        bar:Hide()
    end
    if event == "UNIT_SPELLCAST_INTERRUPTED" or event == "UNIT_SPELLCAST_CHANNEL_INTERRUPTED" then
        CB.Interrupted()
        return
    end
    CB.Update()
end
for _, e in ipairs({ "UNIT_SPELLCAST_START", "UNIT_SPELLCAST_STOP", "UNIT_SPELLCAST_FAILED",
    "UNIT_SPELLCAST_INTERRUPTED", "UNIT_SPELLCAST_CHANNEL_START", "UNIT_SPELLCAST_CHANNEL_STOP",
    "UNIT_SPELLCAST_CHANNEL_UPDATE", "UNIT_SPELLCAST_DELAYED", "UNIT_SPELLCAST_INTERRUPTIBLE",
    "UNIT_SPELLCAST_NOT_INTERRUPTIBLE", "UNIT_SPELLCAST_SUCCEEDED" }) do
    ns.On(e, onEvent, "target")
end
ns.On("PLAYER_TARGET_CHANGED", onEvent)
ns.Listen("BUILT", function() onEvent("BUILT") end)

---------------------------------------------------------------------------
-- Preview (/nb test): a cast with the Kick tag, interrupted after 4 s.
---------------------------------------------------------------------------
local testSerial = 0
-- duration: preview length (default 10 s); static: no interrupt effect (edit mode).
function CB.SetTest(on, duration, static)
    if not bar then return end
    testSerial = testSerial + 1
    if not on then
        testUntil = nil
        endFade()
        CB.Update()
        return
    end
    testUntil = GetTime() + (duration or 10)
    local COL = C.COLORS
    endFade()
    bar:SetScript("OnUpdate", nil)
    Call(bar.ClearTimerDuration, bar)
    bar:SetMinMaxValues(0, 1)
    bar:SetValue(0.6)
    bar:SetStatusBarColor(COL.steel[1], COL.steel[2], COL.steel[3], 0.42)
    label:SetText(L["Shadow Bolt"])      -- sample cast name (preview only)
    tag:SetAlpha(1)
    tag:Show()
    bar:SetAlpha(1)
    bar:Show()
    local serial = testSerial
    if C_Timer and C_Timer.After then
        C_Timer.After(4, function()
            if serial == testSerial and testUntil and not static then CB.Interrupted() end
        end)
    end
end
-- Kick may come off cooldown during a cast.
ns.OnTick(function()
    if testUntil and GetTime() > testUntil then CB.SetTest(false) end
    if cast.active and not testUntil then CB.UpdateKick() end
end)
