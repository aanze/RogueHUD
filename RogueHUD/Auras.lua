-- The player's debuffs on the target and Slice and Dice on the player.
-- Enemy auras are hidden from addons in combat: only the game's own aura
-- container can draw them. Lua never reads the aura data on that path.
local ADDON, ns = ...
local A = {}
ns.modules.Auras = A

local Call, IsSecret, Num, Present = ns.Call, ns.IsSecret, ns.Num, ns.Present
local C = ns.modules.Console

local BLEED_SIZE, GAP = 44, 5
-- Hemorrhage, Rupture, Garrote and Death Mark can all be up at once.
local BLEED_MAX, CC_MAX = 4, 2
local SND_SIZE = 30
-- Second row under the target's icons: my other debuffs (poisons, green)
-- first, then the debuffs others put on the target (grey), one flow.
local OTHER_GAP, MYPOISON_MAX, OTHERS_MAX = 3, 3, 7
-- Rogue debuffs that the green group already shows (poisons, all ranks,
-- and Expose Armor): kept out of the grey group by spell id.
local MY_OTHER_IDS = { 2818, 2819, 11353, 11354, 25349,          -- Deadly Poison
                       3409, 11201,                              -- Crippling Poison
                       5760, 8692, 11398,                        -- Mind-numbing Poison
                       13218, 13222, 13223, 13224,               -- Wound Poison
                       8647, 8649, 8650, 11197, 11198 }          -- Expose Armor

A.status = { bleeds = "absent", cc = "absent", snd = "absent" }

-- Builds one icon inside a native aura button (Blizzard_CustomAuraButton).
-- The game's layout only places the buttons: it never sizes them (the flow
-- layout's elementWidth / elementHeight are used for spacing only), so an
-- unsized button is 0 x 0 and everything anchored to it is invisible. The
-- size is therefore set here, first. The icon is bound right after, before
-- any optional part, so a failing extra cannot leave a button without icon.
-- Child frames inherit DisableUntrustedLayoutScriptsTemplate when the client
-- has it (aura buttons forbid untrusted layout scripts).
local SAFE = "DisableUntrustedLayoutScriptsTemplate"
local function childFrame(kind, parent, template)
    local list = template and { template .. ", " .. SAFE, template } or { SAFE }
    for _, t in ipairs(list) do
        local ok, f = pcall(CreateFrame, kind, nil, parent, t)
        if ok and f then return f end
    end
    local ok, f = pcall(CreateFrame, kind, nil, parent)
    if ok and f then return f end
    return nil
end

local initFailed = {}
A.initFailed = initFailed
local function note(kind, step, err)
    initFailed[kind] = initFailed[kind] or {}
    local t = initFailed[kind]
    if not t[step] then
        t[step] = IsSecret(err) and "secret" or tostring(err)
        if ns.Diag then ns.Diag.Error("aura button " .. kind .. " " .. step, err) end
    end
end
local function try(kind, step, fn, ...)
    local ok, err = pcall(fn, ...)
    if not ok then note(kind, step, err) end
    return ok
end

local function styleButton(button, kind, size)
    local COL = C.COLORS
    try(kind, "size", button.SetSize, button, size, size)
    try(kind, "mouse", button.EnableMouse, button, false)
    local bg = button:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints()
    if kind == "cc" then bg:SetColorTexture(0.063, 0.118, 0.204, 0.82)
    elseif kind == "poison" then bg:SetColorTexture(0.063, 0.125, 0.071, 0.85)
    elseif kind == "other" then bg:SetColorTexture(0.082, 0.09, 0.11, 0.85)
    elseif kind == "snd" then bg:SetColorTexture(COL.back[1], COL.back[2], COL.back[3], COL.back[4])
    else bg:SetColorTexture(0.235, 0.055, 0.047, 0.82) end
    local icon = button:CreateTexture(nil, "ARTWORK")
    icon:SetPoint("TOPLEFT", 1, -1)
    icon:SetPoint("BOTTOMRIGHT", -1, 1)
    icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    try(kind, "icon", button.SetIcon, button, icon)
    local border = {}
    for i = 1, 4 do border[i] = button:CreateTexture(nil, "OVERLAY", nil, 7) end
    local r, g, b, a
    if kind == "cc" then r, g, b, a = 0.494, 0.651, 0.839, 0.7
    elseif kind == "poison" then r, g, b, a = 0.486, 0.761, 0.416, 0.7
    elseif kind == "other" then r, g, b, a = 0.553, 0.569, 0.608, 0.6
    elseif kind == "snd" then r, g, b, a = COL.line[1], COL.line[2], COL.line[3], COL.line[4]   -- same as the cooldown icons
    else r, g, b, a = 0.788, 0.278, 0.239, 0.75 end
    for i = 1, 4 do border[i]:SetColorTexture(r, g, b, a) end
    -- 1 px top highlight, as on every icon of the block.
    local top = button:CreateTexture(nil, "OVERLAY", nil, 6)
    top:SetTexture(C.WHITE)
    top:SetPoint("TOPLEFT", 1, -1) top:SetPoint("TOPRIGHT", -1, -1)
    top:SetHeight(1)
    top:SetVertexColor(1, 1, 1) top:SetAlpha(0.14)
    button.topLine = top
    border[1]:SetPoint("TOPLEFT") border[1]:SetPoint("TOPRIGHT") border[1]:SetHeight(1)
    border[2]:SetPoint("BOTTOMLEFT") border[2]:SetPoint("BOTTOMRIGHT") border[2]:SetHeight(1)
    border[3]:SetPoint("TOPLEFT") border[3]:SetPoint("BOTTOMLEFT") border[3]:SetWidth(1)
    border[4]:SetPoint("TOPRIGHT") border[4]:SetPoint("BOTTOMRIGHT") border[4]:SetWidth(1)
    -- Clockwise sweep, reversed: the elapsed part goes dark as the effect runs out.
    local cd = childFrame("Cooldown", button, "CooldownFrameTemplate")
    local textParent = button
    if cd then
        cd:SetAllPoints(icon)
        Call(cd.SetReverse, cd, true)
        Call(cd.SetDrawEdge, cd, false)
        Call(cd.SetHideCountdownNumbers, cd, true)
        Call(cd.SetSwipeColor, cd, 0.016, 0.02, 0.027, 0.84)
        if not try(kind, "cooldown", button.SetDurationCooldown, button, cd) then Call(cd.Hide, cd) end
        -- Text above the sweep.
        local top = childFrame("Frame", button)
        if top then
            top:SetAllPoints()
            Call(top.SetFrameLevel, top, cd:GetFrameLevel() + 2)
            textParent = top
        end
    else
        note(kind, "cooldown", "no Cooldown frame")
    end
    local small = size < 30
    local fsize = (kind == "snd" or small) and (small and 11 or 12) or 15
    local dur = textParent:CreateFontString(nil, "OVERLAY")
    if not pcall(dur.SetFont, dur, C.FONT, fsize, "OUTLINE") then dur:SetFontObject("NumberFontNormalSmall") end
    dur:SetPoint("BOTTOMRIGHT", button, "BOTTOMRIGHT", -2, 1)
    local count = textParent:CreateFontString(nil, "OVERLAY")
    if not pcall(count.SetFont, count, C.FONT, small and 10 or 11, "OUTLINE") then count:SetFontObject("NumberFontNormalSmall") end
    count:SetPoint("TOPLEFT", button, "TOPLEFT", 2, -1)
    if not pcall(button.SetDurationText, button, dur, {}) then
        if not try(kind, "text", button.SetDurationText, button, dur) then dur:Hide() end
    end
    if not try(kind, "count", button.SetApplicationCount, button, count) then count:Hide() end
end

-- The game calls this through securecallfunction, which reports but swallows
-- errors: the outcome is kept here.
A.initCount = {}
local function initializer(kind, size)
    return function(button)
        A.initCount[kind] = (A.initCount[kind] or 0) + 1
        local ok, err = pcall(styleButton, button, kind, size)
        if not ok then note(kind, "style", err) end
    end
end

-- One native container with a single aura group. Returns nil when the client
-- lacks the frame type or any required method.
-- The container type and its sort enum live in Blizzard_AuraContainer; it is
-- loaded on demand if the game has not loaded it already.
A.load = {}
local function loadContainerAddon()
    if not C_AddOns then A.load.api = false return end
    A.load.api = true
    local loaded = Call(C_AddOns.IsAddOnLoaded, "Blizzard_AuraContainer")
    A.load.before = ns.Bool(loaded)
    if A.load.before == true then return end
    local ok, r1, r2 = pcall(C_AddOns.LoadAddOn, "Blizzard_AuraContainer")
    A.load.ok = ok
    A.load.result = IsSecret(r1) and "secret" or tostring(r1)
    A.load.reason = IsSecret(r2) and "secret" or (r2 ~= nil and tostring(r2) or nil)
end

-- Creation order: frame, disabled, anchored and levelled (the buttons are
-- made inside AddAuraGroup and take the container's level then), group added;
-- the unit is set and the container enabled once the block is built.
A.containers = {}
-- groups: list of { key, filter, filters (candidate filters), max, kind,
-- size, gap, index }; one flow, in list order.
local function makeContainer(name, parent, filter, ids, max, size, kind, anchor, groups)
    groups = groups or { { key = "rhud" .. name, filter = filter, max = max, kind = kind, size = size, gap = GAP,
        filters = { includeSpellIDs = ids, isFromPlayerOrPlayerPet = true } } }
    local info = { kind = kind, filter = filter }
    A.containers[name] = info
    loadContainerAddon()
    info.sortEnum = AuraContainerSortMethod ~= nil
    if not AuraContainerSortMethod then info.err = "AuraContainerSortMethod absent" return nil end
    local ok, f = pcall(CreateFrame, "AuraContainer", nil, parent, "CustomAuraContainerTemplate")
    if not ok or not f then info.err = "CreateFrame: " .. (IsSecret(f) and "secret" or tostring(f)) return nil end
    for _, m in ipairs({ "AddAuraGroup", "SetUnit", "SetEnabled" }) do
        if type(f[m]) ~= "function" then
            info.err = "missing method " .. m
            Call(f.Hide, f)
            return nil
        end
    end
    Call(f.SetEnabled, f, false)
    Call(f.EnableMouse, f, false)
    Call(f.SetSize, f, size, size)
    anchor(f)
    Call(f.SetFrameLevel, f, (Num(Call(parent.GetFrameLevel, parent)) or 1) + 5)
    info.groups = {}
    for i, g in ipairs(groups) do
        local added, err = pcall(f.AddAuraGroup, f, g.key, g.filter, {
            maxFrameCount = g.max,
            candidateFilters = g.filters,
            sortMethod = AuraContainerSortMethod.ExpirationOnly,
            layout = { elementWidth = g.size, elementHeight = g.size, elementSpacing = g.gap,
                groupSpacing = g.gap, layoutIndex = i },
            initializeFrame = initializer(g.kind, g.size),
        })
        if not added then
            info.err = "AddAuraGroup " .. g.key .. ": " .. (IsSecret(err) and "secret" or tostring(err))
            if i == 1 then
                Call(f.SetEnabled, f, false)
                Call(f.Hide, f)
                return nil
            end
        else
            info.groups[#info.groups + 1] = g.key
        end
    end
    info.created = true
    info.frame = f
    info.group = info.groups[1]
    return f
end

---------------------------------------------------------------------------
-- Target: bleeds packed from the left (4 slots reserved), crowd control after.
-- One group cannot be ordered by spell: within the bleeds group the order is
-- by expiration (soonest first), not Hemorrhage / Rupture / Garrote.
---------------------------------------------------------------------------
local bleeds, cc, others

---------------------------------------------------------------------------
-- Slice and Dice: fixed slot nearest the centre on the player's icon row.
-- A dim placeholder sits under the native container; the live icon covers it.
---------------------------------------------------------------------------
local snd, sndHolder, sndFallback

-- Target icon size: 44 px when bleeds + crowd control fit the column, smaller
-- otherwise (fixed at build: the buttons are sized by their initializer).
-- Second-row icon size: 10 icons across the column, at most 26 px.
function A.OtherIconSize(width)
    local fit = math.floor((width + OTHER_GAP) / (MYPOISON_MAX + OTHERS_MAX)) - OTHER_GAP
    return math.max(16, math.min(26, fit))
end

-- Which groups of the second row are on (settings; out of combat only).
function A.ApplyOthers()
    local info = A.containers.others
    local f = info and info.frame
    if not f then return true end
    if ns.InCombat() then return false end
    local db = ns.db
    local mine, theirs = db.foePoisons ~= false, db.foeOthers ~= false
    for _, key in ipairs(info.groups) do
        local on = (key == "rhudmypoisons" and mine) or (key == "rhudothers" and theirs)
        Call(f.SetAuraGroupEnabled, f, key, on and true or false)
    end
    local any = mine or theirs
    Call(f.SetEnabled, f, any)
    if any then Call(f.Show, f) Call(f.UpdateAllAuras, f) else Call(f.Hide, f) end
    return true
end

function A.TargetIconSize(width)
    local n = BLEED_MAX + CC_MAX
    local fit = math.floor((width + GAP) / n) - GAP
    return math.max(20, math.min(BLEED_SIZE, fit))
end

-- Slice and Dice at the row's icon size (out of combat: the container's
-- buttons are protected). The container is as tall as the row's icons.
function A.SetSndSize(size)
    if not sndHolder or ns.InCombat() then return false end
    A.sndSize = size
    sndHolder:SetSize(size, size)
    local info = A.containers.snd
    local f = info and info.frame
    if f then
        Call(f.SetSize, f, size, size)
        local n = ns.Num(Call(f.GetAuraGroupFrameCount, f, info.group)) or 0
        for i = 1, n do
            local b = Call(f.GetAuraGroupFrame, f, info.group, i)
            if b then pcall(b.SetSize, b, size, size) end
        end
    end
    return true
end

local function build()
    local foe, me = C.foe, C.me
    local size = A.TargetIconSize(ns.db.width or 300)
    A.targetIconSize = size
    bleeds = makeContainer("bleeds", foe.icons, "HARMFUL|PLAYER", ns.BLEED_IDS, BLEED_MAX, size, "bleed",
        function(f) f:SetPoint("TOPLEFT", foe.icons, "TOPLEFT", 0, 0) end)
    if bleeds then A.status.bleeds = "natif" end
    cc = makeContainer("cc", foe.icons, "HARMFUL|PLAYER", ns.CC_IDS, CC_MAX, size, "cc",
        function(f) f:SetPoint("TOPLEFT", foe.icons, "TOPLEFT", BLEED_MAX * (size + GAP), 0) end)
    if cc then A.status.cc = "natif" end

    -- Second row: my poisons (any of my debuffs that is not a bleed or a
    -- crowd control), then everybody else's debuffs.
    local osize = A.OtherIconSize(ns.db.width or 300)
    A.otherIconSize = osize
    local mineOnly, notOthers = {}, {}
    for id in pairs(ns.BLEED_IDS) do mineOnly[id] = true notOthers[id] = true end
    for id in pairs(ns.CC_IDS) do mineOnly[id] = true notOthers[id] = true end
    for _, id in ipairs(MY_OTHER_IDS) do notOthers[id] = true end
    others = makeContainer("others", foe.icons, nil, nil, nil, osize, "other",
        function(f) f:SetPoint("TOPLEFT", foe.icons, "BOTTOMLEFT", 0, -4) end, {
            { key = "rhudmypoisons", filter = "HARMFUL|PLAYER", max = MYPOISON_MAX, kind = "poison", size = osize, gap = OTHER_GAP,
              filters = { excludeSpellIDs = mineOnly, isFromPlayerOrPlayerPet = true } },
            -- Not "isFromPlayerOrPlayerPet = false": measured in game (1.1.2),
            -- that filter shows nothing; others' auras do not carry false.
            { key = "rhudothers", filter = "HARMFUL", max = OTHERS_MAX, kind = "other", size = osize, gap = OTHER_GAP,
              filters = { excludeSpellIDs = notOthers } },
        })
    A.status.others = others and "natif" or "absent"

    -- Same size as the cooldown icons of the row (Cooldowns.IconSize).
    local CDM = ns.modules.Cooldowns
    local sndSize = CDM and CDM.IconSize and CDM.IconSize() or SND_SIZE
    A.sndSize = sndSize
    sndHolder = C.Icon(me.icons, sndSize, true)
    sndHolder:SetPoint("TOPRIGHT", me.icons, "TOPRIGHT", 0, 0)
    sndHolder.icon:SetTexture(ns.SpellTexture(ns.SPELLS.snd.ids[1]) or 136243)
    Call(sndHolder.icon.SetDesaturated, sndHolder.icon, true)
    sndHolder.icon:SetAlpha(0.35)
    if sndHolder.cd then Call(sndHolder.cd.SetReverse, sndHolder.cd, true) end
    snd = makeContainer("snd", sndHolder, "HELPFUL|PLAYER", ns.SND_IDS, 1, sndSize, "snd",
        function(f) f:SetPoint("TOPLEFT", sndHolder, "TOPLEFT", 0, 0) end)
    if snd then
        A.status.snd = "natif"
    else
        sndFallback = true
        A.status.snd = "lecture"
    end
    A.sndHolder = sndHolder
end
table.insert(ns.builders, build)

local function enable(f, unit)
    if not f then return end
    Call(f.SetUnit, f, unit)
    Call(f.SetEnabled, f, true)
    Call(f.UpdateAllAuras, f)
end

-- The container only listens to UNIT_AURA for its unit: target changes and
-- combat transitions need a full refresh, and the target's UNIT_AURA also
-- asks for one (at most every 0.2 s) in case an incremental update is missed.
local function refreshTarget()
    if bleeds then Call(bleeds.UpdateAllAuras, bleeds) end
    if cc then Call(cc.UpdateAllAuras, cc) end
    if others then Call(others.UpdateAllAuras, others) end
end
A.RefreshTarget = refreshTarget
local lastTargetRefresh = 0

-- Fallback for Slice and Dice: the player's own aura when the game lets us read it.
-- Measured (RogueProbe, 1.60.1): out of combat GetPlayerAuraBySpellID returns
-- one value (the aura or nil); in combat it returns NO value at all (not a
-- secret, not nil), so "nothing returned" means hidden, not "no aura".
local function counted(ok, ...)
    if not ok then return -1 end
    return select("#", ...), (...)
end
local function readSnd()
    if not (sndFallback and sndHolder) then return end
    local get = C_UnitAuras and C_UnitAuras.GetPlayerAuraBySpellID
    if type(get) ~= "function" then return end
    local aura
    for id in pairs(ns.SND_IDS) do
        local n, a = counted(pcall(get, id))
        if n < 1 or IsSecret(a) then return end   -- hidden or failed: leave the slot as it is
        if a ~= nil then aura = a break end
    end
    local icon, cd = sndHolder.icon, sndHolder.cd
    if not aura then
        icon:SetAlpha(0.35)
        Call(icon.SetDesaturated, icon, true)
        if cd then cd:Clear() end
        return
    end
    icon:SetAlpha(1)
    Call(icon.SetDesaturated, icon, false)
    if not cd then return end
    -- Duration object first (works with hidden numbers), then readable numbers.
    local inst = ns.RawField(aura, "auraInstanceID")
    if Present(inst) and C_UnitAuras.GetAuraDuration and cd.SetCooldownFromDurationObject then
        local d = Call(C_UnitAuras.GetAuraDuration, "player", inst)
        if Present(d) and pcall(cd.SetCooldownFromDurationObject, cd, d) then return end
    end
    local exp, dur = Num(ns.RawField(aura, "expirationTime")), Num(ns.RawField(aura, "duration"))
    if exp and dur and dur > 0 then pcall(cd.SetCooldown, cd, exp - dur, dur) else cd:Clear() end
end

ns.Listen("BUILT", function()
    enable(bleeds, "target")
    enable(cc, "target")
    enable(others, "target")
    A.ApplyOthers()
    enable(snd, "player")
    readSnd()
end)

-- Journal (diag.targetDebuffs), out of combat only (auras are readable
-- then): every harmful aura on the target with whether it is ours, and how
-- many icons each group of the second row shows. Answers "are the group's
-- debuffs given by the game, and does the row show them?".
local lastSnap, lastSig = 0, nil
function A.SnapTargetDebuffs(reason)
    if ns.InCombat() or not ns.Diag or not ns.Diag.Root then return end
    local d = ns.Diag.Root()
    if type(d) ~= "table" or ns.Bool(Call(UnitExists, "target")) ~= true then return end
    local list, sig = {}, {}
    local get = C_UnitAuras and C_UnitAuras.GetAuraDataByIndex
    for i = 1, 16 do
        local ok, a = pcall(get, "target", i, "HARMFUL")
        if not ok then list.err = IsSecret(a) and "secret" or tostring(a) break end
        if a == nil or IsSecret(a) or type(a) ~= "table" then break end
        local id = Num(ns.RawField(a, "spellId"))
        local mine = ns.RawField(a, "isFromPlayerOrPlayerPet")
        local src = ns.RawField(a, "sourceUnit")
        list[#list + 1] = { id = id, mine = IsSecret(mine) and "secret" or mine,
            src = IsSecret(src) and "secret" or (src ~= nil and tostring(src) or "nil") }
        sig[#sig + 1] = tostring(id) .. tostring(mine)
    end
    local shown = {}
    local info = A.containers.others
    local f = info and info.frame
    if f then
        for _, key in ipairs(info.groups or {}) do
            local n, denied = 0, 0
            local count = Num(Call(f.GetAuraGroupFrameCount, f, key)) or 0
            for i = 1, count do
                local b = Call(f.GetAuraGroupFrame, f, key, i)
                local ok, v = pcall(function() return b:IsShown() end)
                if not ok or IsSecret(v) then denied = denied + 1 elseif v then n = n + 1 end
            end
            shown[key] = { shown = n, denied = denied, on = ns.Bool(Call(f.IsAuraGroupEnabled, f, key)) }
        end
        shown.container = { enabled = ns.Bool(Call(f.IsEnabled, f)), visible = ns.Bool(Call(f.IsVisible, f)) }
    end
    local key = table.concat(sig, ",")
    local now = GetTime()
    if key == lastSig and now - lastSnap < 10 then return end
    lastSig, lastSnap = key, now
    d.targetDebuffs = d.targetDebuffs or {}
    if ns.Diag.Push then
        ns.Diag.Push(d.targetDebuffs, 20, { t = ns.Diag.Since(), reason = reason, auras = list, rows = shown,
            group = ns.Bool(Call(IsInGroup)) })
    end
end

ns.On("PLAYER_TARGET_CHANGED", function()
    refreshTarget()
    if C_Timer and C_Timer.After then C_Timer.After(0.3, function() A.SnapTargetDebuffs("target") end) end
end)
ns.On("UNIT_AURA", function()
    local now = GetTime()
    if now - lastTargetRefresh < 0.2 then return end
    lastTargetRefresh = now
    refreshTarget()
    if C_Timer and C_Timer.After then C_Timer.After(0.3, function() A.SnapTargetDebuffs("aura") end) end
end, "target")
ns.On("PLAYER_REGEN_DISABLED", function() refreshTarget() end)
ns.On("UNIT_AURA", function() readSnd() end, "player")
ns.On("PLAYER_REGEN_ENABLED", function() readSnd() refreshTarget() end)

-- Status words for the internal codes in A.status ("natif": the game's own
-- aura container, "lecture": our own reading, "absent": nothing).
local STATUS_WORDS = { natif = "native", lecture = "read by the addon", absent = "absent" }
function A.Describe()
    local L = ns.L
    local s = A.status
    local function word(code) return L[STATUS_WORDS[code] or tostring(code)] end
    local sndName = ns.SpellName(ns.SPELLS.snd.ids[1]) or L["Slice and Dice"]
    local text = L("bleeds: %s, crowd control: %s, %s: %s", word(s.bleeds), word(s.cc), sndName, word(s.snd))
    if next(initFailed) then text = text .. " " .. L["(icon dressing partly failed, see /rhud diag)"] end
    return text
end
