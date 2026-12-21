-- « Kill marks »: our own kill markers on the target (so DoesItDie's own
-- drawings can be switched off).
--   1. bleed slice: what the player's bleeds will still remove, at the
--      leading edge of the target's health fill;
--   2. skull in the kill slot when the bleeds will kill (remaining bleed
--      damage x (1 - margin) >= health);
--   3. execute marker at "health = estimated Eviscerate damage" for the
--      current combo points, lit (marker zone + « execute » mark in the
--      kill slot, and Eviscerate over the centre slot) when the health is
--      at or under it.
-- The target's health is secret: every "is it lethal" decision is made by a
-- StatusBar (ns.SecretGate), never in Lua. The technique is the one
-- documented for consumers in DoesItDiePlus's API.md ("Drawing it: the health
-- is secret"); no code of that addon is used.
--
-- Data: DoesItDiePlus's DoT API when loaded and able to track the target
-- (UsefulPlatesAndTooltips_API.Get("DoT"): GetRemainingDamage, GetDoTs,
-- CanTrack, RegisterCallback -> "DOTS_CHANGED") unless the setting
-- « Use our own numbers » is on; otherwise our own numbers, worked
-- out with its method (KillModel.lua, adapted code, see its header).
-- Estimates know nothing of crits, armour or misses: a safety margin is
-- taken off before announcing a kill (db.killMarginMeasured for numbers at
-- DoesItDie's level, db.killMargin for a bare description).
local ADDON, ns = ...
local K = {}
ns.modules.Kill = K

local Call, IsSecret, Num, Str, Present = ns.Call, ns.IsSecret, ns.Num, ns.Str, ns.Present
local L = ns.L
local C = ns.modules.Console
local COL = C.COLORS

---------------------------------------------------------------------------
-- ns.SecretGate: shows its content iff  secret value <= plain threshold.
-- A clipping window; inside, a very long StatusBar anchored at the window's
-- right edge with max = the secret value and value = the threshold. Its fill
-- ends inside the window only when threshold >= value (clamped full), and
-- the content is anchored to the fill's end: visible exactly then.
---------------------------------------------------------------------------
ns.GATE_LENGTH = 10000
function ns.SecretGate(parent, contentWidth, length)
    local g = CreateFrame("Frame", nil, parent)
    g:EnableMouse(false)
    Call(g.SetClipsChildren, g, true)
    g.bar = CreateFrame("StatusBar", nil, g)
    g.bar:EnableMouse(false)
    g.bar:SetStatusBarTexture(C.WHITE)
    g.bar:SetStatusBarColor(0, 0, 0, 0)
    g.bar:SetPoint("TOPRIGHT", g, "TOPRIGHT", 0, 0)
    g.bar:SetPoint("BOTTOMRIGHT", g, "BOTTOMRIGHT", 0, 0)
    g.bar:SetWidth(length or ns.GATE_LENGTH)       -- a wider window needs a longer bar to stay as sharp
    g.bar:SetMinMaxValues(0, 1)
    g.bar:SetValue(0)
    g.content = CreateFrame("Frame", nil, g.bar)
    g.content:EnableMouse(false)
    local fill = g.bar:GetStatusBarTexture()
    g.content:SetPoint("TOPRIGHT", fill, "TOPRIGHT", 0, 0)
    g.content:SetPoint("BOTTOMRIGHT", fill, "BOTTOMRIGHT", 0, 0)
    g.content:SetWidth(contentWidth or 24)
    -- secretValue may be hidden; threshold is a plain number (nil: never).
    function g.Update(self, secretValue, threshold)
        if not Present(secretValue) or type(threshold) ~= "number" or threshold <= 0 then
            self.bar:SetMinMaxValues(0, 1)
            self.bar:SetValue(0)
            self.threshold = nil
            return
        end
        pcall(self.bar.SetMinMaxValues, self.bar, 0, secretValue)
        pcall(self.bar.SetValue, self.bar, threshold)
        self.threshold = threshold
    end
    return g
end

---------------------------------------------------------------------------
-- Names above the centre slot (rotation step, reminders, interrupt): each
-- in a gate of its own, the other way round: shown while the target's
-- health is ABOVE the threshold of the Eviscerate overlay, so that its name
-- takes their place with nothing to cover them (until 1.4.2 a dark plate
-- did, judged ugly in game). K.SlotName(parent, size, colour) returns the
-- font string, at the names' place; K.NameGates(hp, threshold) sets them
-- all (no threshold: all shown).
---------------------------------------------------------------------------
K.NAME_GATE = { w = 340, h = 28, len = 60000 }
K.nameGates = {}
function K.SlotName(parent, size, color)
    local g = ns.SecretGate(parent, K.NAME_GATE.w, K.NAME_GATE.len)
    g:SetSize(K.NAME_GATE.w, K.NAME_GATE.h)
    g:SetPoint("BOTTOM", C.core, "TOP", 0, 4)
    g.bar:SetValue(1)
    local fs = C.Font(g.content, size, color, "CENTER")
    fs:SetPoint("BOTTOM", g.content, "BOTTOM", 0, 4)
    fs.gate = g
    K.nameGates[#K.nameGates + 1] = g
    return fs
end
function K.NameGates(hp, threshold)
    -- A little above the overlay's own threshold: the two never overlap
    -- (both gates slide over a narrow band of health).
    local from = threshold and threshold * (1 + 1.1 * (220 + K.NAME_GATE.w) / K.NAME_GATE.len) or nil
    for _, g in ipairs(K.nameGates) do
        local bar = g.bar
        bar:SetMinMaxValues(0, 1)
        bar:SetValue(1)
        if from and Present(hp) and not (pcall(bar.SetMinMaxValues, bar, 0, from) and pcall(bar.SetValue, bar, hp)) then
            bar:SetMinMaxValues(0, 1)
            bar:SetValue(1)
        end
    end
    K.nameFrom = from
end

---------------------------------------------------------------------------
-- Spell description numbers (language-independent)
---------------------------------------------------------------------------
local function numbers(id)
    local fn = (C_Spell and C_Spell.GetSpellDescription) or GetSpellDescription
    local d = Str(Call(fn, id))
    local out = {}
    if not d then return out end
    d = d:gsub("\194\160", " "):gsub("(%d)[,%. ](%d%d%d)%f[^%d]", "%1%2")
    for n in d:gmatch("%d+%.?%d*") do out[#out + 1] = tonumber(n) end
    return out
end
K.Numbers = numbers

-- "k  a  b" for k = 1..5 (points, min, max), or "k  amount  seconds".
local function perPoint(nums, width)
    for i = 1, #nums do
        local ok = true
        for k = 1, 5 do
            if nums[i + (k - 1) * width] ~= k then ok = false break end
        end
        if ok then
            local out = {}
            for k = 1, 5 do
                local j = i + (k - 1) * width
                out[k] = { nums[j + 1], nums[j + 2] }
            end
            return out
        end
    end
    return nil
end
K.PerPoint = perPoint

-- Eviscerate base damage per rank (classic values: min, max for 1..5 points),
-- used when the description cannot be read unambiguously.
K.EVIS_TABLE = {
    [2098] = { { 6, 10 }, { 12, 16 }, { 18, 22 }, { 24, 28 }, { 30, 34 } },
    [6760] = { { 14, 22 }, { 25, 33 }, { 36, 44 }, { 47, 55 }, { 58, 66 } },
    [6761] = { { 25, 35 }, { 44, 54 }, { 63, 73 }, { 82, 92 }, { 101, 111 } },
    [6762] = { { 41, 55 }, { 71, 85 }, { 101, 115 }, { 131, 145 }, { 161, 175 } },
    [8623] = { { 60, 80 }, { 104, 124 }, { 148, 168 }, { 192, 212 }, { 236, 256 } },
    [8624] = { { 93, 123 }, { 159, 189 }, { 225, 255 }, { 291, 321 }, { 357, 387 } },
    [11299] = { { 144, 184 }, { 245, 285 }, { 346, 386 }, { 447, 487 }, { 548, 588 } },
    [11300] = { { 199, 259 }, { 350, 410 }, { 501, 561 }, { 652, 712 }, { 803, 863 } },
}

K.read = {}
-- Average Eviscerate damage for cp points, or nil.
function K.Evis(cp)
    if not cp or cp < 1 then return nil end
    local id = ns.SPELLS.evis and ns.SPELLS.evis.known
    if not id then return nil end
    if K.read.evisId ~= id then
        local t = perPoint(numbers(id), 3)
        if t then K.read.evis, K.read.evisSource = t, "description"
        elseif K.EVIS_TABLE[id] then K.read.evis, K.read.evisSource = K.EVIS_TABLE[id], "table (description ambiguous)"
        else K.read.evis, K.read.evisSource = nil, "none" end
        K.read.evisId = id
        K.Diag("evis read", { id = id, source = K.read.evisSource })
    end
    local p = K.read.evis and K.read.evis[math.min(cp, 5)]
    if not (p and p[1] and p[2]) then return nil end
    return (p[1] + p[2]) / 2
end

-- Rupture total for cp points and its duration, from the description
-- ("k  amount  seconds" per point); Garrote: one damage figure.
function K.RuptureTotal(cp)
    local id = ns.SPELLS.rupture and ns.SPELLS.rupture.known
    if not (id and cp and cp >= 1) then return nil end
    local t = perPoint(numbers(id), 3)
    local p = t and t[math.min(cp, 5)]
    if p and p[1] and p[2] and p[2] > 0 then return p[1], p[2] end
    return nil, nil
end
function K.GarroteTotal()
    local id = ns.SPELLS.garrote and ns.SPELLS.garrote.known
    if not id then return nil end
    local best, n = nil, 0
    for _, v in ipairs(numbers(id)) do
        if v >= 40 then best = v n = n + 1 end      -- damage figures; seconds and points are small
    end
    if n == 1 then return best, 18 end
    return nil
end

---------------------------------------------------------------------------
-- Data sources
---------------------------------------------------------------------------
function K.Api()
    local root = _G.UsefulPlatesAndTooltips_API
    local api
    if type(root) == "table" and type(root.Get) == "function" then
        local ok, a = pcall(root.Get, "DoT")
        if ok and type(a) == "table" then api = a end
    end
    api = api or (type(_G.UsefulPlatesAndTooltips_DoTAPI) == "table" and _G.UsefulPlatesAndTooltips_DoTAPI) or nil
    if api and type(api.GetRemainingDamage) == "function" then return api end
    return nil
end

local function targetGuid() return Str(Call(UnitGUID, "target")) end

---------------------------------------------------------------------------
-- The target's identity for our own bleed model (0.11.17). Its GUID when the
-- client shows it; in some places (seen in an instance) the client hides it
-- even out of combat, and every bleed cast was then ignored (no GUID, no
-- record): no slice, no skull. Then a stand-in: the target's nameplate token
-- ("plate:nameplate7", the same unit for as long as its plate is shown),
-- else one key per target change.
---------------------------------------------------------------------------
K.stand = { n = 0 }
ns.On("PLAYER_TARGET_CHANGED", function() K.stand.n = K.stand.n + 1 end)
local function plateToken()
    local NP = C_NamePlate
    local plate = NP and Call(NP.GetNamePlateForUnit, "target")
    if not plate or IsSecret(plate) or type(plate) ~= "table" then return nil end
    local tok = Str(ns.RawField(plate, "namePlateUnitToken"))
    if not tok then
        local uf = ns.RawField(plate, "UnitFrame")
        tok = type(uf) == "table" and Str(ns.RawField(uf, "unit")) or nil
    end
    return tok
end
function K.TargetId()
    local guid = targetGuid()
    if guid then return guid end
    if ns.Bool(Call(UnitExists, "target")) ~= true then return nil end
    local tok = plateToken()
    if tok then return "plate:" .. tok end
    return "target:" .. K.stand.n
end

---------------------------------------------------------------------------
-- Learned maximum health
--
-- The bleed slice is the one kill marker whose *visible* rectangle is a
-- status bar's own fill: a hatched band as wide as bleed / max health.
-- Every other marker (skull, execute mark, Eviscerate) only anchors
-- plain-sized art to the end of an invisible secret bar (ns.SecretGate),
-- which the client draws without trouble. A fill whose own width comes from
-- the secret max health is laid out but never drawn: in combat the slice was
-- simply absent while IsVisible, GetEffectiveAlpha and the frame levels all
-- read fine (0.8.0 - 0.11.12; the 1 px pale edge, a plain width, was the only
-- part that ever showed). The preview, on plain numbers, drew it every time.
--
-- So the slice needs a plain max health. UnitHealthMax is readable out of
-- combat: learn it there, keyed by creature id AND level - the same creature
-- comes at several levels, and a wrong max gives a wrong width, which is
-- worse than drawing nothing.
---------------------------------------------------------------------------
local function maxStore()
    local db = NightbladeDB
    if type(db) ~= "table" then return nil end
    if type(db.maxHP) ~= "table" then db.maxHP = {} end
    return db.maxHP
end

-- "<creature id>:<level>" for the current target, or nil when anything needed
-- is missing or hidden. Players and their pets are left out: their max health
-- is not a property of a creature id.
local function targetKey()
    local guid = targetGuid()
    if not guid then return nil end
    local kind, _, _, _, _, npc = strsplit("-", guid)
    if kind ~= "Creature" and kind ~= "Vehicle" then return nil end
    npc = tonumber(npc)
    if not npc then return nil end
    local level = Num(Call(UnitLevel, "target"))
    if not level or level <= 0 then return nil end      -- "??" or hidden: never store
    return npc .. ":" .. level
end
K.TargetKey = targetKey

-- Out of combat the target's max health is readable: keep it for later.
local function unlearned(why, extra)
    local guid = targetGuid() or "?"
    if K.unlearnedFor == guid .. why then return end
    K.unlearnedFor = guid .. why
    local e = { why = why }
    if extra then for k, v in pairs(extra) do e[k] = v end end
    K.Diag("max not learned", e)
end

function K.LearnMax()
    if ns.InCombat() then return end
    if not ns.HostileTarget() then return end
    local key = targetKey()
    if not key then
        local guid, level = Call(UnitGUID, "target"), Call(UnitLevel, "target")
        unlearned("key", { guid = IsSecret(guid) and "secret" or type(guid), level = IsSecret(level) and "secret" or tostring(level) })
        return
    end
    local raw = Call(UnitHealthMax, "target")
    local max = Num(raw)
    if not max or max <= 1 then unlearned("max", { key = key, max = IsSecret(raw) and "secret" or tostring(raw) }) return end
    local store = maxStore()
    if not store or store[key] == max then return end
    store[key] = max
    K.Diag("max learned", { key = key, max = max })
end

-- The plain max health of the current target, or nil and why (then: nothing
-- is drawn, rather than a slice of the wrong width).
function K.KnownMax()
    local key = targetKey()
    if not key then return nil, "unreadable key" end
    local store = maxStore()
    local v = store and store[key]
    if type(v) ~= "number" or v <= 1 then return nil, "never seen out of combat" end
    return v, nil
end

-- "DoesItDiePlus" when its DoT tracking can follow the target and the
-- setting « Use our own numbers » is off; else our own numbers
-- ("parity": DoesItDiePlus's method, KillModel.lua).
function K.Source()
    local api = K.Api()
    if api and not ns.db.killOwnNumbers then
        local can = true
        if type(api.CanTrack) == "function" then
            local ok, v = pcall(api.CanTrack, "target")
            can = ok and v == true
        end
        if can then return "DoesItDiePlus", api end
    end
    return "parity", nil
end

-- Remaining bleed damage on the target (plain number), and its source.
function K.Bleed(now)
    now = now or GetTime()
    local src, api = K.Source()
    if api then
        local ok, d = pcall(api.GetRemainingDamage, "target")
        if ok and type(d) == "number" then return d, src end
    end
    return (K.Model.Total(K.TargetId(), now)), "parity"
end

-- The name shown in the bar, and the window sized to it.
function K.TagText()
    local tag = K.tag
    if not tag then return end
    local id = ns.SPELLS.evis and ns.SPELLS.evis.known
    local name = (id and ns.SpellName(id)) or L["Eviscerate"]
    if name == tag.label then return end
    tag.label = name
    tag.text:SetText(name)
    local w = (Num(Call(tag.text.GetStringWidth, tag.text)) or 94) + K.TAG_PAD
    tag:SetWidth(w)
    tag.content:SetWidth(w)
end

-- Rupture known active: DoesItDiePlus's list when it is there, else our
-- own model (nil when neither can tell).
function K.RuptureActive(now)
    now = now or GetTime()
    local api = K.Api()
    if api and type(api.GetDoTs) == "function" then
        local ok, list = pcall(api.GetDoTs, "target")
        if ok and type(list) == "table" then
            for _, d in ipairs(list) do
                local key = d.spellID and ns.SPELL_KEY[d.spellID]
                if key == "rupture" and type(d.expiresAt) == "number" and d.expiresAt > now then return true end
            end
        end
    end
    if K.Model and K.Model.Has(K.TargetId(), "rupture", now) then return true end
    return nil
end

-- Eviscerate estimate (KillModel.lua): value, "measured" | "description".
function K.Execute(cp) return K.Model.Execute(cp) end

function K.ResetMeasures()
    K.Model.Reset()
    if ns.modules.Parity then ns.modules.Parity.Reset() end
    K.Diag("measures reset")
    K.Update()
end

-- « Number source », per element (settings window).
function K.SourceText()
    local bleed = K.Source()
    local _, learned = K.Model.Ratio(ns.SPELLS.evis and ns.SPELLS.evis.known)
    local b = bleed == "DoesItDiePlus" and "DoesItDiePlus" or L["our calculations (DoesItDie's method)"]
    local e = learned and L["our calculations, adjusted to the damage meter"] or L["spell descriptions"]
    return L("Number source: bleeds: %s; Eviscerate: %s", b, e)
end

ns.On("PLAYER_REGEN_ENABLED", function()
    K.Diag("fight sources", { bleeds = K.source or "?", execute = K.evisSource or "?" })
end)

-- Learning the max health: on every chance to read it out of combat.
ns.On("PLAYER_TARGET_CHANGED", function() K.LearnMax() end)
ns.On("PLAYER_REGEN_ENABLED", function() K.LearnMax() end)
ns.On("UNIT_MAXHEALTH", function() K.LearnMax() end, "target")

---------------------------------------------------------------------------
-- Drawing
---------------------------------------------------------------------------
local slice, skull, execBox, marker, zone, tag, sug, sugName
-- The spell's name in the bar when Eviscerate kills: a window as wide as the
-- text, so a longer gate (the content slides in over window / length of the
-- health: 0.3 % here, like the 24 px marks on the standard length).
K.TAG_GATE, K.TAG_PAD = 40000, 16
K.SKULL = C.MEDIA .. "kill-skull"
K.EXEC = C.MEDIA .. "kill-exec"
K.HATCH = C.MEDIA .. "hatch-wide"

-- The target health bar's width: the setting (what the layout uses), or the
-- frame's own answer when it is a real size.
function K.BarWidth()
    local w = Num(Call(C.foe.hp.GetWidth, C.foe.hp))
    if not w or w < 10 then w = tonumber(ns.db and ns.db.width) or 300 end
    return w
end

local function sizeNow()
    local s = tonumber(ns.db.killSize) or 24
    if s < 14 then s = 14 elseif s > 40 then s = 40 end
    return s
end

local function build()
    local foe, bar = C.foe, C.foe.hp
    local fill = bar.fill
    local base = Num(Call(bar.GetFrameLevel, bar)) or 2
    -- 1. Bleed slice: inside the fill, at its leading (right) edge.
    slice = CreateFrame("Frame", nil, bar)
    slice:EnableMouse(false)
    Call(slice.SetClipsChildren, slice, true)
    slice:SetFrameLevel(base + 1)
    -- The window is the health bar itself (a fixed rectangle). The slice
    -- starts at the fill's edge and grows back into the fill, so nothing can
    -- pass that edge; the window only cuts what would pass the bar's start
    -- (bleeds larger than the health left). Up to 0.9.3 the window ended ON
    -- the fill's edge, a rectangle that depends on the hidden health: in
    -- combat nothing was drawn.
    slice:SetAllPoints(bar)
    slice.bar = CreateFrame("StatusBar", nil, slice)
    slice.bar:EnableMouse(false)
    slice.bar:SetStatusBarTexture(C.WHITE)
    slice.bar:SetReverseFill(true)
    slice.bar:SetPoint("TOPRIGHT", fill, "TOPRIGHT", 0, 0)
    slice.bar:SetPoint("BOTTOMRIGHT", fill, "BOTTOMRIGHT", 0, 0)
    -- Two right-hand anchors give it no width of its own: without one it is
    -- zero pixels wide and nothing is drawn (0.8.0 - 0.9.1 in game). The
    -- real width (the health bar's) is set in K.Layout.
    slice.bar:SetWidth(K.BarWidth())
    slice.bar:SetMinMaxValues(0, 1)
    slice.bar:SetValue(0)
    slice.edge = slice.bar:CreateTexture(nil, "OVERLAY")
    slice.edge:SetTexture(C.WHITE)
    slice.edge:SetWidth(1)
    local sf = slice.bar:GetStatusBarTexture()
    slice.edge:SetPoint("TOPLEFT", sf, "TOPLEFT", 0, 0)
    slice.edge:SetPoint("BOTTOMLEFT", sf, "BOTTOMLEFT", 0, 0)
    -- Diagonal hatching: a second status bar on the same range and value,
    -- whose own texture is the hatch (the game shows the part the fill
    -- covers). A tiled texture laid on the fill's rectangle did not draw in
    -- combat (0.9.2 - 0.9.4: only the pale line showed).
    slice.hatchBar = CreateFrame("StatusBar", nil, slice)
    slice.hatchBar:EnableMouse(false)
    slice.hatchBar:SetStatusBarTexture(K.HATCH)
    slice.hatchBar:SetReverseFill(true)
    slice.hatchBar:SetPoint("TOPRIGHT", fill, "TOPRIGHT", 0, 0)
    slice.hatchBar:SetPoint("BOTTOMRIGHT", fill, "BOTTOMRIGHT", 0, 0)
    slice.hatchBar:SetWidth(K.BarWidth())
    slice.hatchBar:SetMinMaxValues(0, 1)
    slice.hatchBar:SetValue(0)
    slice.hatchBar:SetFrameLevel(base + 2)
    -- 0.11.14: the hatch for a max health the client hides (always, as it
    -- turned out: 0.11.13 never learned a single one). In game, art anchored
    -- to a secret position draws (the pale edge, the skull, the Eviscerate
    -- name); a rectangle whose SIZE comes from a secret does not. So: a veil
    -- and a hatch of a plain width (the bar's) whose right edge is the health
    -- fill's end, cut by a mask of a plain width whose left edge is the
    -- slice's start (where the pale edge sits). Nothing here has a secret
    -- size; the two secret positions make the band.
    local layer = CreateFrame("Frame", nil, slice)
    layer:EnableMouse(false)
    layer:SetAllPoints(slice)
    layer:SetFrameLevel(base + 2)
    slice.layer = layer
    slice.veil = layer:CreateTexture(nil, "ARTWORK", nil, 0)
    slice.veil:SetTexture(C.WHITE)
    slice.hatch = layer:CreateTexture(nil, "ARTWORK", nil, 1)
    slice.hatch:SetTexture(K.HATCH)
    for _, t in ipairs({ slice.veil, slice.hatch }) do
        t:SetPoint("TOPRIGHT", fill, "TOPRIGHT", 0, 0)
        t:SetPoint("BOTTOMRIGHT", fill, "BOTTOMRIGHT", 0, 0)
        t:SetWidth(K.BarWidth())
    end
    local okM, mask = pcall(layer.CreateMaskTexture, layer)
    if okM and mask then
        mask:SetTexture(C.WHITE, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
        mask:SetPoint("TOPLEFT", sf, "TOPLEFT", 0, 0)
        mask:SetPoint("BOTTOMLEFT", sf, "BOTTOMLEFT", 0, 0)
        mask:SetWidth(K.BarWidth() * 2)
        Call(slice.veil.AddMaskTexture, slice.veil, mask)
        Call(slice.hatch.AddMaskTexture, slice.hatch, mask)
        slice.mask = mask
    end
    layer:Hide()
    K.slice = slice

    -- 3. Execute marker: a transparent bar over the health bar, the marker at
    --    the end of its fill (value = estimate, max = the secret max health).
    marker = CreateFrame("StatusBar", nil, bar)
    marker:EnableMouse(false)
    marker:SetAllPoints(bar)
    marker:SetFrameLevel(base + 3)
    marker:SetStatusBarTexture(C.WHITE)
    marker:SetStatusBarColor(0, 0, 0, 0)
    marker:SetMinMaxValues(0, 1)
    marker:SetValue(0)
    marker.line = marker:CreateTexture(nil, "OVERLAY")
    marker.line:SetTexture(C.WHITE)
    marker.line:SetWidth(2)
    local mf = marker:GetStatusBarTexture()
    marker.line:SetPoint("TOP", mf, "TOPRIGHT", 0, 0)
    marker.line:SetPoint("BOTTOM", mf, "BOTTOMRIGHT", 0, 0)
    -- Gold, inside the bar, under a small gold chevron above it: up to 0.9.6
    -- it was a pale line overflowing the bar, taken in game for a glitch.
    marker.line:SetVertexColor(COL.gold[1], COL.gold[2], COL.gold[3])
    marker.line:SetAlpha(0.9)
    marker.cap = marker:CreateTexture(nil, "OVERLAY", nil, 1)
    marker.cap:SetTexture(C.MEDIA .. "caret")             -- points down
    marker.cap:SetSize(10, 10)
    marker.cap:SetPoint("BOTTOM", mf, "TOPRIGHT", 0, -2)
    marker.cap:SetVertexColor(COL.gold[1], COL.gold[2], COL.gold[3])
    -- Lit zone: a gate over the zone [bar start .. marker], content = glow.
    zone = ns.SecretGate(marker, 4000)
    zone:SetPoint("TOPLEFT", bar, "TOPLEFT", 0, 0)
    zone:SetPoint("BOTTOMRIGHT", mf, "BOTTOMRIGHT", 1, 0)
    zone.glow = zone.content:CreateTexture(nil, "OVERLAY")
    zone.glow:SetTexture(C.WHITE)
    zone.glow:SetAllPoints()
    Call(zone.glow.SetBlendMode, zone.glow, "ADD")
    zone.glow:SetVertexColor(1, 0.78, 0.36) zone.glow:SetAlpha(0.28)
    zone.line = zone.content:CreateTexture(nil, "OVERLAY", nil, 1)
    zone.line:SetTexture(C.WHITE)
    zone.line:SetWidth(2)
    zone.line:SetPoint("TOPRIGHT") zone.line:SetPoint("BOTTOMRIGHT")
    zone.line:SetVertexColor(COL.gold[1], COL.gold[2], COL.gold[3])
    -- In the bar itself, at its centre (percent on one side, points on the
    -- other): the spell's name in gold, pulsing, on a soft shadow. Same
    -- condition as the lit zone; a fixed window, so nothing here depends on
    -- a rectangle tied to the hidden health.
    tag = ns.SecretGate(marker, 110, K.TAG_GATE)
    tag:SetFrameLevel(base + 4)
    tag:SetPoint("TOP", bar, "TOP", 0, 0)
    tag:SetPoint("BOTTOM", bar, "BOTTOM", 0, 0)
    tag:SetWidth(110)
    tag.shade = tag.content:CreateTexture(nil, "BACKGROUND")
    tag.shade:SetTexture(C.MEDIA .. "glow-soft")
    tag.shade:SetVertexColor(0, 0, 0)
    tag.shade:SetAlpha(0.8)
    tag.shade:SetPoint("TOPLEFT", tag.content, "TOPLEFT", -6, 8)
    tag.shade:SetPoint("BOTTOMRIGHT", tag.content, "BOTTOMRIGHT", 6, -8)
    tag.text = C.Font(tag.content, 14, COL.gold, "CENTER", "OUTLINE")
    tag.text:SetPoint("CENTER", tag.content, "CENTER", 0, 0)
    tag.content:SetScript("OnUpdate", function(self)
        self:SetAlpha(0.72 + 0.28 * math.sin(GetTime() * 6))
    end)
    K.marker, K.zone, K.tag = marker, zone, tag

    -- 2. Kill slot: the skull (bleeds) and the « execute » mark, side by side.
    local slot = foe.killSlot
    skull = ns.SecretGate(slot, 24)
    skull.icon = skull.content:CreateTexture(nil, "OVERLAY")
    skull.icon:SetTexture(K.SKULL)
    skull.icon:SetAllPoints()
    execBox = ns.SecretGate(slot, 24)
    execBox.icon = execBox.content:CreateTexture(nil, "OVERLAY")
    execBox.icon:SetTexture(K.EXEC)
    execBox.icon:SetAllPoints()
    skull.content:SetScript("OnUpdate", function(self)          -- discreet pulse
        self:SetAlpha(0.75 + 0.25 * math.sin(GetTime() * 4))
    end)
    K.skull, K.exec = skull, execBox

    -- Eviscerate over the centre slot when it kills: two gates (icon,
    -- name), children of the centre column so the slot's own alpha does
    -- not hide them. The icon is opaque and covers the rotation step or
    -- reminder; the name has no plate since 1.4.3: the names it replaces
    -- sit behind gates of their own (K.SlotName) and step out.
    local core = C.core
    sug = ns.SecretGate(core, 400)
    sug:SetFrameLevel(core.slot:GetFrameLevel() + 60)
    sug:SetAllPoints(core.slot)
    sug.bg = sug.content:CreateTexture(nil, "BACKGROUND")
    sug.bg:SetTexture(C.WHITE) sug.bg:SetAllPoints() sug.bg:SetVertexColor(0.035, 0.043, 0.059)
    sug.icon = sug.content:CreateTexture(nil, "ARTWORK")
    sug.icon:SetPoint("TOPRIGHT", -2, -2)
    sug.icon:SetSize(1, 1)
    sug.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    sug.ring = {}
    for i = 1, 4 do sug.ring[i] = sug.content:CreateTexture(nil, "OVERLAY") sug.ring[i]:SetTexture(C.WHITE) sug.ring[i]:SetVertexColor(COL.gold[1], COL.gold[2], COL.gold[3]) end
    sugName = ns.SecretGate(core, 600, K.NAME_GATE.len)
    sugName:SetFrameLevel(core.slot:GetFrameLevel() + 60)
    sugName:SetPoint("BOTTOM", core, "TOP", 0, 4)
    sugName:SetSize(220, 26)
    sugName.text = C.Font(sugName.content, 19, COL.gold, "CENTER")
    sugName.text:SetPoint("BOTTOMRIGHT", sugName.content, "BOTTOMRIGHT", -110, 4)
    K.sug, K.sugName = sug, sugName
    K.Layout()
    K.Skin()
end
table.insert(ns.builders, build)

-- Sizes (kill slot, icons) and the suggestion's geometry.
function K.Layout()
    if not skull then return end
    local s = sizeNow()
    local slot = C.foe.killSlot
    slot:SetSize(s * 2 + 4, s)
    slice.bar:SetWidth(K.BarWidth())
    slice.hatchBar:SetWidth(K.BarWidth())
    slice.veil:SetWidth(K.BarWidth()) slice.hatch:SetWidth(K.BarWidth())
    if slice.mask then slice.mask:SetWidth(K.BarWidth() * 2) end
    skull:ClearAllPoints() skull:SetPoint("LEFT", slot, "LEFT", 0, 0) skull:SetSize(s, s)
    skull.content:SetWidth(s)
    execBox:ClearAllPoints() execBox:SetPoint("LEFT", skull, "RIGHT", 4, 0) execBox:SetSize(s, s)
    execBox.content:SetWidth(s)
    local slotSize = C.SlotSize()
    sug.content:SetWidth(slotSize)
    sug.icon:SetSize(slotSize - 4, slotSize - 4)
    local r = sug.ring
    r[1]:SetPoint("TOPLEFT", sug.content, "TOPLEFT") r[1]:SetPoint("TOPRIGHT", sug.content, "TOPRIGHT") r[1]:SetHeight(2)
    r[2]:SetPoint("BOTTOMLEFT", sug.content, "BOTTOMLEFT") r[2]:SetPoint("BOTTOMRIGHT", sug.content, "BOTTOMRIGHT") r[2]:SetHeight(2)
    r[3]:SetPoint("TOPLEFT", sug.content, "TOPLEFT") r[3]:SetPoint("BOTTOMLEFT", sug.content, "BOTTOMLEFT") r[3]:SetWidth(2)
    r[4]:SetPoint("TOPRIGHT", sug.content, "TOPRIGHT") r[4]:SetPoint("BOTTOMRIGHT", sug.content, "BOTTOMRIGHT") r[4]:SetWidth(2)
    sugName.content:SetWidth(220)
end

function K.Skin()
    if not slice then return end
    local s = ns.modules.Bars and ns.modules.Bars.Skin() or "satin"
    -- A darker, red-tinted slice inside the fill; a faint line where it starts.
    -- A light dark veil, dark hatching on top, a pale line where it starts.
    slice.bar:SetStatusBarColor(0.1, 0.01, 0.01, 0.18)
    slice.hatchBar:SetStatusBarColor(0.07, 0.012, 0.012, 0.8)
    slice.veil:SetVertexColor(0.1, 0.01, 0.01, 0.18)
    slice.hatch:SetVertexColor(0.07, 0.012, 0.012, 0.8)
    slice.edge:SetVertexColor(1, 0.9, 0.82) slice.edge:SetAlpha(0.7)
end

---------------------------------------------------------------------------
-- Update
---------------------------------------------------------------------------
local last = {}
function K.Update()
    if not slice or K.testing then return end
    local db = ns.db
    local hostile = ns.HostileTarget()
    local hp, max = Call(UnitHealth, "target"), Call(UnitHealthMax, "target")
    -- Margins: DoesItDie-level numbers (its API, or ours with its method)
    -- take the smaller one.
    local mDesc = (tonumber(db.killMargin) or 10) / 100
    local mMeas = (tonumber(db.killMarginMeasured) or 5) / 100
    local bleed, src = 0, "parity"
    if hostile then bleed, src = K.Bleed() end
    K.source = src
    local margin = mMeas
    -- 1. slice: on a learned plain max, a status bar fill (the preview's
    -- way); otherwise the masked hatch on the secret max (see build()).
    local plainMax, noMax
    local want = hostile and db.killSlice ~= false and bleed > 0
    if want then plainMax, noMax = K.KnownMax() end
    if want and (plainMax or slice.mask) then
        -- The range only when it changes, then the value eased like the
        -- health bar (1.0.2): SetMinMaxValues re-lays the fill at once, and
        -- a slice set at once while the health glides made the slice's far
        -- end jump each time both changed together (a burst, a tick).
        local key = plainMax and ("plain:" .. plainMax) or ("secret:" .. tostring(K.TargetId()))
        local Bz = ns.modules.Bars
        local ease = slice.rangeKey == key and C.foe.hp.animated and Bz and Bz.Smooth
        if not ease then
            pcall(slice.bar.SetMinMaxValues, slice.bar, 0, plainMax or max)
            if plainMax then slice.hatchBar:SetMinMaxValues(0, plainMax) end
            slice.rangeKey = key
            slice.bar:SetValue(bleed)
            if plainMax then slice.hatchBar:SetValue(bleed) end
        else
            Bz.Smooth(slice.bar, bleed)
            if plainMax then Bz.Smooth(slice.hatchBar, bleed) end
        end
        if plainMax then
            slice.bar:SetStatusBarColor(0.1, 0.01, 0.01, 0.18)
            slice.hatchBar:Show() slice.layer:Hide()
        else
            slice.bar:SetStatusBarColor(0, 0, 0, 0)
            slice.hatchBar:Hide() slice.layer:Show()
        end
        K.sliceMode = plainMax and "plain" or "masked"
        slice:Show()
        if noMax then
            local token = (targetKey() or "?") .. "/" .. noMax
            if K.noMaxNoted ~= token then
                K.noMaxNoted = token
                K.Diag("no max", { reason = noMax, key = targetKey() or "?", bleed = math.floor(bleed), drawn = "masked" })
            end
        else
            K.noMaxNoted = nil
        end
        if not K.sliceNoted then
            K.sliceNoted = true
            -- Once per fight, for the journal: what the client says it draws.
            local function n(o, m) local v = o and Call(o[m], o) if v == nil then return "nil" end return IsSecret(v) and "secret" or v end
            local sf = slice.bar:GetStatusBarTexture()
            K.Diag("slice drawn", { mode = K.sliceMode, bleed = math.floor(bleed), max = plainMax or "secret", combat = ns.InCombat(), maxSecret = IsSecret(max),
                shown = n(slice, "IsShown"), visible = n(slice, "IsVisible"), alpha = n(slice, "GetEffectiveAlpha"),
                windowW = n(slice, "GetWidth"), barW = n(slice.bar, "GetWidth"), fillW = n(sf, "GetWidth"),
                level = n(slice, "GetFrameLevel"), hpLevel = n(C.foe.hp, "GetFrameLevel"), hatch = n(slice.hatchBar:GetStatusBarTexture(), "GetTexture"),
                hatchShown = n(slice.hatchBar, "IsVisible"), hatchLevel = n(slice.hatchBar, "GetFrameLevel") })
        end
    else
        slice:Hide()
        slice.rangeKey = nil
        K.sliceMode = nil
        if not ns.InCombat() then K.sliceNoted = nil end
    end
    -- 2. skull
    local bleedKill = (hostile and db.killSkull ~= false and bleed > 0) and bleed * (1 - margin) or nil
    skull:Update(hp, bleedKill)
    -- 3. execute
    local Rot = ns.modules.Rotation
    local cp = Rot and Rot.CP and Rot.CP() or nil
    local evis, evisSrc
    if hostile and db.killExec ~= false then evis, evisSrc = K.Execute(cp) end
    K.evisSource = evisSrc
    margin = (evisSrc == "measured") and mMeas or mDesc
    if evis then
        pcall(marker.SetMinMaxValues, marker, 0, max)
        marker:SetValue(evis)
        marker:Show()
    else
        marker:Hide()
    end
    -- Lit when Eviscerate can be cast now, or lacks only energy (0.11.11:
    -- up to 0.11.10 a lack of energy switched it off, so the prompt came at
    -- the next energy tick, or never when the energy went to another
    -- builder). Waiting for energy: lit, but dimmed like the rotation's
    -- energy wait. Not usable for another reason (no points...): off.
    local evisId = ns.SPELLS.evis and ns.SPELLS.evis.known
    local usable, noEnergy
    if evisId then usable, noEnergy = Call(C_Spell and C_Spell.IsSpellUsable, evisId) end
    local refused = not IsSecret(usable) and usable == false
    K.evisWait = refused and not IsSecret(noEnergy) and noEnergy == true or false
    K.evisUsable = not refused or K.evisWait
    local execThreshold = (evis and K.evisUsable) and evis * (1 - margin) or nil
    zone:Update(hp, execThreshold)
    if execThreshold then K.TagText() end
    tag:Update(hp, execThreshold)
    execBox:Update(hp, execThreshold)
    -- Suggestion over the centre slot (in combat, setting on, advice on).
    local suggest = execThreshold and db.killSuggest ~= false and db.advice ~= "aucun" and ns.InCombat() and execThreshold or nil
    -- 1.4.0, Instinct: the slot shows a long finisher (Rupture, Death Mark)
    -- chosen by the pseudo-spell "finisher"; when the mob will not live
    -- long enough for it, Eviscerate. The same gate as the suggestion above
    -- (both lay Eviscerate over the slot): its threshold is the larger of
    -- the two, so there is never a second overlay.
    local instinct
    K.instinct = nil
    if hostile and db.advice ~= "aucun" and ns.InCombat() and K.evisUsable then
        instinct = K.InstinctThreshold(cp, margin)
    end
    local overlay = suggest
    if instinct and instinct > (suggest or 0) then overlay = instinct end
    K.overlay = overlay and (overlay == suggest and "kill" or "instinct") or nil
    suggest = overlay
    sug:Update(hp, suggest)
    sugName:Update(hp, suggest)
    K.NameGates(hp, suggest)
    if suggest then
        local id = ns.SPELLS.evis.known
        local wait = K.evisWait
        sug.icon:SetTexture(ns.SpellTexture(id) or 134400)
        Call(sug.icon.SetDesaturated, sug.icon, wait)
        sug.icon:SetAlpha(wait and 0.42 or 1)
        sugName.text:SetText(ns.SpellName(id) or L["Eviscerate"])
        local c = wait and COL.mute or COL.gold
        sugName.text:SetTextColor(c[1], c[2], c[3], 1)
    end
    K.state = { bleed = bleed, bleedKill = bleedKill, cp = cp, evis = evis, exec = execThreshold, suggest = suggest, source = src, wait = K.evisWait,
                instinct = instinct, overlay = K.overlay }
    -- Diagnostics: the plain thresholds handed to the gates, when they change
    -- (the decision itself is made by the gates on the hidden health).
    local sig = string.format("%s|%d|%d|%s|%s|%d", src, math.floor(bleedKill or 0), math.floor(execThreshold or 0), tostring(cp), tostring(K.evisWait),
        math.floor(instinct or 0))
    if sig ~= last.sig then
        last.sig = sig
        K.Diag("thresholds", { source = src, bleed = math.floor(bleed), bleedKill = bleedKill and math.floor(bleedKill) or "off",
            cp = cp or "?", evis = evis and math.floor(evis) or "off", exec = execThreshold and math.floor(execThreshold) or "off",
            energy = K.evisWait and "waiting" or nil, refused = (refused and not K.evisWait) and true or nil,
            instinct = instinct and math.floor(instinct) or nil, finisher = instinct and K.instinct and K.instinct.key or nil })
    end
end

-- 1.4.0, Instinct's Eviscerate overlay: the plain threshold under which the
-- target's hidden health shows Eviscerate over a long finisher, or nil when
-- the slot shows no such finisher. max(Eviscerate's kill estimate at these
-- points, our expected damage on that mob over N seconds), N = the mark's
-- duration for Death Mark, 8 s for Rupture; the expected damage (bleed
-- ticks in N s + white swings x N, our own model) is multiplied in a group
-- by the caution setting, the others' damage being unknown.
K.INSTINCT_RUPTURE_SECS = 8
function K.InstinctThreshold(cp, margin, now)
    K.instinct = nil
    local U = ns.modules.RotationUI
    local key = U and U.Finisher and U.Finisher()
    if not key then return nil end
    if not (ns.SPELLS.evis and ns.SPELLS.evis.known) then return nil end
    now = now or GetTime()
    local M = K.Model
    local secs = key == "deathmark" and M.DM.duration or K.INSTINCT_RUPTURE_SECS
    local expected = M.BleedWithin(K.TargetId(), secs, now) + (M.WhiteDps() or 0) * secs
    local group = ns.Bool(Call(IsInGroup)) == true
    local Rot = ns.modules.Rotation
    local mult = group and (Rot and Rot.db and Rot.db.caution or 3) or 1
    expected = expected * mult
    local evis = (cp and cp >= 1) and K.Execute(cp) or nil
    local kill = evis and evis * (1 - (margin or 0)) or 0
    local t = math.max(kill, expected)
    K.instinct = { key = key, secs = secs, expected = expected, kill = kill, group = group, mult = mult, threshold = t }
    if t <= 0 then return nil end
    return t
end

function K.Diag(ev, extra)
    local db = NightbladeDB and NightbladeDB.diag
    if not db then return end
    db.kill = db.kill or {}
    local e = { t = GetTime(), ev = ev }
    if extra then for k, v in pairs(extra) do e[k] = v end end
    -- The thresholds change at every combo point: their own ring, so they do
    -- not push the rare entries (bleed cast, slice drawn) out of the journal.
    local ring, cap = db.kill, 60
    if ev == "thresholds" then
        db.killThresholds = db.killThresholds or {}
        ring, cap = db.killThresholds, 200
    end
    if #ring >= cap then table.remove(ring, 1) end
    ring[#ring + 1] = e
end

-- Preview (/nb test): bleeds, then bleeds killing, then execute, 3 s each.
function K.SetTest(on, phase)
    if not slice then return end
    K.testing = on and true or false
    slice.rangeKey = nil
    if not on then K.Update() return end
    phase = phase or 1
    local hp = 50
    -- The masked hatch (the one combat uses), here on plain numbers.
    slice.bar:SetMinMaxValues(0, 100) slice.bar:SetValue(phase == 1 and 20 or 60) slice:Show()
    slice.bar:SetStatusBarColor(0, 0, 0, 0)
    slice.hatchBar:Hide()
    if slice.mask then slice.layer:Show() else slice.hatchBar:SetMinMaxValues(0, 100) slice.hatchBar:SetValue(phase == 1 and 20 or 60) slice.hatchBar:Show() end
    skull:Update(hp, phase == 2 and 60 or 10)
    marker:SetMinMaxValues(0, 100) marker:SetValue(phase == 3 and 55 or 35) marker:Show()
    zone:Update(hp, phase == 3 and 55 or 35)
    K.TagText()
    tag:Update(hp, phase == 3 and 55 or 35)
    execBox:Update(hp, phase == 3 and 55 or 35)
    K.testPhase = phase
    -- Proof for the journal, with the preview's plain numbers: where the real
    -- client put each piece (the gate works when the skull's content ends at
    -- the window's right edge in phase 2 and far to its left otherwise).
    C_Timer.After(0.2, function()
        if not K.testing or K.testPhase ~= phase then return end
        local function n(o, m) return o and Num(Call(o[m], o)) or "nil" end
        local sf = slice.bar:GetStatusBarTexture()
        K.Diag("preview geometry", {
            phase = phase,
            barW = n(C.foe.hp, "GetWidth"), fillW = n(C.foe.hp.fill, "GetWidth"),
            sliceW = n(slice, "GetWidth"), sliceBarW = n(slice.bar, "GetWidth"), sliceFillW = n(sf, "GetWidth"),
            skullLeft = n(skull, "GetLeft"), skullRight = n(skull, "GetRight"),
            skullContentLeft = n(skull.content, "GetLeft"), skullContentRight = n(skull.content, "GetRight"),
            skullClips = tostring((Call(skull.DoesClipChildren, skull))),
            skullVisible = tostring((Call(skull.content.IsVisible, skull.content))),
            slotLeft = n(C.foe.killSlot, "GetLeft"), slotAlpha = n(C.foe.killSlot, "GetEffectiveAlpha"),
            markerFillW = n(marker:GetStatusBarTexture(), "GetWidth"),
        })
    end)
end

local function refresh() if ns.built then K.Update() end end
ns.On("UNIT_HEALTH", refresh, "target")
ns.On("UNIT_MAXHEALTH", function() if slice then slice.rangeKey = nil end refresh() end, "target")
ns.On("PLAYER_TARGET_CHANGED", refresh)
ns.On("UNIT_POWER_UPDATE", refresh, "player")
ns.On("PLAYER_REGEN_DISABLED", refresh)
ns.On("PLAYER_REGEN_ENABLED", refresh)
ns.Listen("BUILT", function()
    local api = K.Api()
    if api and type(api.RegisterCallback) == "function" then
        pcall(api.RegisterCallback, "Nightblade", function(_, unit) if unit == "target" then refresh() end end)
    end
    refresh()
end)
ns.Listen("LAYOUT", function() K.Layout() K.Skin() end)
local acc = 0
ns.OnTick(function()
    acc = acc + 1
    if acc >= 5 then acc = 0 refresh() end         -- own estimates decay with time: twice a second
end)
