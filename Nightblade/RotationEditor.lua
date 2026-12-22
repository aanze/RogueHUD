-- Settings › Rotation tab: the list of rotations (active dot, select, new,
-- duplicate, rename, delete, from a template), the selected rotation's
-- steps (grip to drag, ▲▼, number, icon, name + hint, condition, Wait /
-- Skip, delete), branch rows, the spell picker (any castable spell of the
-- spellbook since 1.8.0), the
-- rule window where a line's condition is composed (1.7.0),
-- the « Then » block, « Play this one », « Reset the template ». Every
-- change goes through Rotation.lua and is saved at once. Texts go through
-- ns.L when shown, the Rotation.lua tables' texts included (English keys).
local ADDON, ns = ...
local E = {}
ns.modules.RotationEditor = E

local Call, Num = ns.Call, ns.Num
local C = ns.modules.Console
local W = ns.modules.Widgets
local COL = C.COLORS
local L = ns.L

local frame, rowsBox
E.sel = nil                 -- selected rotation index (defaults to the active one)
E.picker = false
local pool = { rot = {}, step = {}, branch = {}, pick = {}, loop = {}, loopPick = {} }
E.pool = pool

local function Rot() return ns.modules.Rotation end
local function Book() return ns.modules.Spellbook end
local function sel()
    local R = Rot().db
    if not E.sel or not R.list[E.sel] then E.sel = R.active end
    return E.sel, R.list[E.sel]
end
-- The pseudo-spell "finisher" (loop lines only, 1.4.0): its own name, the
-- icons of the spells it chooses between (1.4.9; Eviscerate's alone read as
-- "this line casts Eviscerate"), known when one of them is.
local function spellName(key)
    if key == "finisher" then return L["Finisher (auto)"] end
    return Rot().SpellName(key)
end
local function spellIcon(key)
    if key == "finisher" then key = "evis" end
    return Book().Texture(key)
end
local function known(key)
    if key == "finisher" then
        for _, k in ipairs({ "rupture", "deathmark", "evis" }) do if ns.SPELLS[k].known then return true end end
        return false
    end
    return Book().Known(key) ~= nil
end
-- The small text under a spell's name: its rank, as the spellbook gives it
-- (1.8.3: the rotation spells had a fixed word of ours there).
local function hintText(key) return Book().Rank(key) or "" end

-- 1.4.9: a line's icon, or for the pseudo-spell "finisher" the spells it
-- chooses between, in the order it tries them (those the rogue knows).
-- o: the row or button holding o.icon; x: where the first icon starts;
-- size: a lone icon's size (three of them are drawn smaller). Returns
-- where the icons end.
local FINISHER_ICONS = { "rupture", "deathmark", "evis" }
local function layIcons(o, key, x, size)
    local keys = { key }
    if key == "finisher" then
        keys = {}
        for _, k in ipairs(FINISHER_ICONS) do if ns.SPELLS[k] and ns.SPELLS[k].known then keys[#keys + 1] = k end end
        if #keys == 0 then keys[1] = "evis" end
    end
    if #keys > 1 then size = 15 end
    o.icons = o.icons or { o.icon }
    for i = 1, math.max(#keys, #o.icons) do
        local t = o.icons[i]
        if i <= #keys then
            if not t then
                t = o:CreateTexture(nil, "ARTWORK")
                t:SetTexCoord(0.08, 0.92, 0.08, 0.92)
                o.icons[i] = t
            end
            t:SetSize(size, size)
            t:ClearAllPoints()
            t:SetPoint("LEFT", o, "LEFT", x + (i - 1) * (size + 2), 0)
            t:SetTexture(spellIcon(keys[i]))
            t:Show()
        elseif t then
            t:Hide()
        end
    end
    return x + #keys * (size + 2) - 2
end

-- The spells of a menu: the known rotation spells, then the spellbook's
-- others (1.8.0). saved: the line's own spell, listed even when it is no
-- longer known.
local function spellOptions(saved)
    local out, seen = {}, {}
    local function add(k)
        if seen[k] then return end
        seen[k] = true
        out[#out + 1] = { k, spellName(k) }
    end
    for _, k in ipairs(Rot().SPELLS) do if known(k) then add(k) end end
    for _, line in ipairs(Book().lines) do
        for _, sp in ipairs(line.spells) do add(sp.key) end
    end
    if saved then add(saved) end
    return out
end

---------------------------------------------------------------------------
-- Construction (once, inside the settings content)
---------------------------------------------------------------------------
function E.Build(parent, x, y, width)
    frame = CreateFrame("Frame", nil, parent)
    frame:SetPoint("TOPLEFT", parent, "TOPLEFT", x, -y)
    frame:SetSize(width, 400)
    frame:SetScript("OnHide", E.CloseRule)
    E.frame, E.width = frame, width
    local top = 0
    frame.head = W.Header(frame, L["Rotation"])
    frame.head:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, -top)
    top = top + 28
    frame.enable = W.Check(frame, L["Rotations on (also: click the name under the block, or a key binding)"],
        function() return Rot().db.enabled end, function(v) Rot().SetEnabled(v) end)
    frame.enable:SetWidth(width)
    frame.enable:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, -top)
    top = top + 24
    frame.showLabel = W.Check(frame, L["Show the rotation's name under the block"],
        function() return ns.db.rotationLabel ~= false end,
        function(v) ns.db.rotationLabel = v and true or false ns.modules.RotationUI.Label() end)
    frame.showLabel:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, -top)
    top = top + 24
    frame.autoPick = W.Check(frame, L["Pick the rotation by target"],
        function() return Rot().db.autoPick end, function(v) ns.modules.RotationAuto.SetEnabled(v) E.Refresh() end)
    frame.autoPick:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, -top)
    top = top + 24
    -- 1.4.0: Instinct taking over an ignored sequence; its caution in a group.
    frame.takeover = W.Check(frame, L["Instinct takes over an ignored rotation"],
        function() return Rot().db.takeover ~= false end, function(v) Rot().SetTakeover(v) E.Refresh() end)
    frame.takeover:SetWidth(width)
    frame.takeover:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, -top)
    top = top + 24
    frame.cautionLabel = W.Label(frame, L["Caution in a group (Instinct)"], 12)
    frame.cautionLabel:SetPoint("TOPLEFT", frame, "TOPLEFT", 22, -(top + 4))
    frame.caution = W.Stepper(frame, Rot().CAUTION.min, Rot().CAUTION.max, 1, "×%d",
        function() return Rot().db.caution end, function(v) Rot().SetCaution(v) end)
    frame.caution:SetPoint("TOPLEFT", frame, "TOPLEFT", 240, -top)
    top = top + 26
    frame.cautionNote = W.Label(frame, L["In a group the others' damage is unknown: the damage expected before a long finisher is multiplied by this."], 11, COL.mute)
    Call(frame.cautionNote.SetWidth, frame.cautionNote, width - 22)
    Call(frame.cautionNote.SetWordWrap, frame.cautionNote, true)
    frame.cautionNote:SetPoint("TOPLEFT", frame, "TOPLEFT", 22, -top)
    top = top + 34
    frame.listTitle = W.Label(frame, L["My rotations"], 12, COL.gold)
    frame.listTitle:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, -top)
    E.listTop = top + 20
    -- Buttons under the list (placed by Refresh).
    frame.bar = CreateFrame("Frame", nil, frame)
    frame.bar:SetSize(width, 24)
    frame.bNew = W.Button(frame.bar, L["New"], 92, 22, function() E.sel = Rot().New() Rot().Edited(E.sel) E.Refresh() end)
    frame.bNew:SetPoint("LEFT", frame.bar, "LEFT", 0, 0)
    frame.bDup = W.Button(frame.bar, L["Duplicate"], 92, 22, function() E.sel = Rot().Duplicate(sel()) or E.sel E.Refresh() end)
    frame.bDup:SetPoint("LEFT", frame.bNew, "RIGHT", 6, 0)
    frame.bRen = W.Button(frame.bar, L["Rename"], 92, 22, function() Call(frame.name.SetFocus, frame.name) Call(frame.name.HighlightText, frame.name) end)
    frame.bRen:SetPoint("LEFT", frame.bDup, "RIGHT", 6, 0)
    frame.bDel = W.Button(frame.bar, L["Delete"], 92, 22, function()
        if Rot().Delete(sel()) then E.sel = 1 end
        E.Refresh()
    end)
    frame.bDel:SetPoint("LEFT", frame.bRen, "RIGHT", 6, 0)
    -- Templates.
    frame.tplTitle = W.Label(frame, L["Start from a template"], 12, COL.gold)
    frame.tpl = {}
    for i, key in ipairs(Rot().TEMPLATE_ORDER) do
        local b = W.Button(frame, L[Rot().TEMPLATE_NAMES[key]], 120, 22, function()
            E.sel = Rot().FromTemplate(key) E.Refresh()
        end)
        frame.tpl[i] = b
    end
    -- Selected rotation: name, play it.
    frame.name = W.EditBox(frame, 220, function(text)
        local i = sel()
        Rot().Rename(i, text)
        E.Refresh()
    end)
    frame.play = W.Button(frame, L["Play this one"], 120, 22, function() Rot().SetActive(sel()) E.Refresh() end)
    frame.badge = W.Label(frame, L["Played in combat"], 11, COL.gold)
    -- Automatic choice: target kinds this rotation is used against.
    frame.autoTitle = W.Label(frame, L["Use automatically against:"], 12, COL.gold)
    frame.chips = {}
    for k, kind in ipairs(Rot().KINDS) do
        local text = kind == "melee" and L["Melee (creatures)"] or kind == "caster" and L["Casters (creatures)"]
            or (L[ns.modules.RotationAuto.KindName(kind)]:gsub("^%l", string.upper))
        local chip = W.Button(frame, text, k <= 2 and 124 or 84, 20, function()
            local i, r = sel()
            ns.modules.RotationAuto.SetKind(i, kind, not (r.auto and r.auto[kind]))
            E.Refresh()
        end)
        chip.kind = kind
        frame.chips[k] = chip
    end
    frame.autoNote = W.Label(frame, L["A target kind goes to one rotation only: ticking it here removes it from the others."], 11, COL.mute)
    rowsBox = CreateFrame("Frame", nil, frame)
    rowsBox:SetSize(width, 10)
    -- No steps (1.4.0): legal as pure priorities, said in one line.
    frame.empty = W.Label(frame, "", 11, COL.mute)
    Call(frame.empty.SetWidth, frame.empty, width - 22)
    Call(frame.empty.SetWordWrap, frame.empty, true)
    -- Add a step.
    frame.add = W.Button(frame, L["+ Add a step"], 170, 22, function() E.picker = not E.picker E.Refresh() end)
    -- Then.
    frame.afterTitle = W.Label(frame, L["Then"], 12, COL.gold)
    -- Three choices, each with a one-line explanation.
    frame.after = {}
    local AFTER = {
        { "repeat", "Resume at step", "The sequence starts again at this step." },
        { "free", "Free play", "The slot empties; only the \"ready\" reminders stay (kiting)." },
        { "loop", "Priority loop", "After the sequence, at every moment: the first line whose condition is true and whose spell is ready." },
    }
    for k, a in ipairs(AFTER) do
        local c = W.Check(frame, L[a[2]], function() local _, r = sel() return r.after.mode == a[1] end,
            function() Rot().SetAfter(sel(), a[1]) E.Refresh() end)
        c:SetWidth(170)
        c.note = W.Label(frame, L[a[3]], 11, COL.mute)
        Call(c.note.SetWidth, c.note, E.width - 22)
        Call(c.note.SetWordWrap, c.note, true)
        c.mode = a[1]
        frame.after[k] = c
    end
    frame.afterFrom = W.Menu(frame, function()
        local _, r = sel()
        local out = {}
        for n, st in ipairs(r.steps) do
            out[#out + 1] = { n, n .. " · " .. (st.br and L["branch"] or spellName(st.s)) }
        end
        return out
    end, 200, function() local _, r = sel() return r.after.from end,
        function(v) Rot().SetAfter(sel(), nil, v) E.Refresh() end)
    -- The priority loop's lines (shown when that choice is selected).
    frame.loopBox = CreateFrame("Frame", nil, frame)
    frame.loopBox:SetSize(E.width, 10)
    frame.loopAdd = W.Button(frame, L["+ Add a line"], 170, 22, function() E.loopPicker = not E.loopPicker E.Refresh() end)
    frame.loopNote = W.Label(frame, L["Finisher (auto): Rupture if it is missing, Death Mark when a bleed is on, else Eviscerate; Eviscerate over them when the target will not live long enough."], 11, COL.mute)
    Call(frame.loopNote.SetWidth, frame.loopNote, width - 22)
    Call(frame.loopNote.SetWordWrap, frame.loopNote, true)
    frame.reset = W.Button(frame, L["Reset the template"], 170, 22, function() Rot().ResetTemplate(sel()) E.Refresh() end)
    frame.note = W.Label(frame, L["Changes apply at once; the active sequence starts over."], 11, COL.mute)
    frame.stepPicker, frame.linePicker = E.BuildPicker("step"), E.BuildPicker("loop")
    return frame
end

---------------------------------------------------------------------------
-- The rule window (1.7.0): one line's condition, composed as one or two
-- clauses. It works on a copy; OK hands it to Rot.SetStep / Rot.SetLoop.
---------------------------------------------------------------------------
local RULE_W, RULE_PAD, RULE_ROW = 470, 12, 32
local rule                  -- the window: kind, n, rot, line (what it edits), draft (the clauses), durs (1.9.0: the durations edited, by effect)
local SECONDS = { 1, 2, 3, 4, 5, 6, 8, 10, 15 }

-- The line being edited is still where it was, in the rotation shown.
local function ruleValid()
    local _, r = sel()
    if r ~= rule.rot then return false end
    return (rule.kind == "loop" and r.after.loop or r.steps)[rule.n] == rule.line
end
function E.CloseRule() if rule then rule:Hide() end end

-- A new clause on a subject, with usual values to start from.
local function freshClause(on)
    if on == "stealth" then return { on = "stealth", v = true } end
    if on == "effect" then return { on = "effect", e = "rupture", t = "off" } end
    if on == "spell" then
        local s = rule.line.s
        if not Rot().IsSpell(s) then s = rule.line.a end       -- a branch, or "finisher"
        local list = spellOptions()
        return { on = "spell", s = s or (list[1] and list[1][1]) or Rot().SPELLS[1], t = "ready" }
    end
    return { on = "cp", op = "ge", v = 2 }
end

local function subjectOptions(n)
    local out = {}
    if n == 1 and not rule.line.br and #rule.draft < 2 then out[1] = { "always", L["always"] } end
    out[#out + 1] = { "cp", L["combo points"] }
    out[#out + 1] = { "stealth", L["stealth"] }
    out[#out + 1] = { "spell", L["a spell of mine"] }
    out[#out + 1] = { "effect", L["an effect I place"] }
    return out
end
-- The duration of a clause's effect as the window shows it (1.9.0): the one
-- being edited, else the one in use; nil when it has none.
local function ruleDuration(k)
    if not k or k.on ~= "effect" then return nil end
    return rule.durs[k.e] or (Rot().EffectDuration(k.e))
end
local function detailOptions(k)
    if k.on == "cp" then return { { "ge", L["at least"] }, { "le", L["at most"] }, { "eq", L["exactly"] } } end
    if k.on == "stealth" then return { { true, L["in stealth"] }, { false, L["out of stealth"] } } end
    local out = {}
    if k.on == "effect" then
        for _, e in ipairs(Rot().EffectList(k.e)) do
            local d = ruleDuration({ on = "effect", e = e })
            out[#out + 1] = { e, Rot().EffectName(e, true), nil, d and Rot().DurationText(d) or nil, line = e == "stun" }
        end
        return out
    end
    return spellOptions(k.s)
end
-- Numbers of a menu, plus the saved one when it is not among them.
local function numbers(list, v)
    local out, seen = {}, false
    for _, x in ipairs(list) do
        if not seen and v and v <= x then
            if v < x then out[#out + 1] = v end
            seen = true
        end
        out[#out + 1] = x
    end
    if v and not seen then out[#out + 1] = v end
    return out
end
-- "At least 0" and "at most 5" are always true: not offered.
local POINTS = { ge = { 1, 2, 3, 4, 5 }, le = { 0, 1, 2, 3, 4 }, eq = { 0, 1, 2, 3, 4, 5 } }
local function valueOptions(k)
    local out = {}
    if k.on == "cp" then
        for _, v in ipairs(numbers(POINTS[k.op], k.v)) do out[#out + 1] = { v, tostring(v) } end
    elseif k.on == "spell" then
        out = { { "ready", L["is ready"] }, { "cd", L["is on cooldown"] }, { "usable", L["is usable"] } }
    elseif k.on == "effect" then
        out = { { "on", L["is running"] }, { "off", L["is over"] } }
        for _, v in ipairs(numbers(SECONDS, k.t == "lt" and k.v or nil)) do
            out[#out + 1] = { v, L("ends in less than %d s", v), L("ends in < %d s", v) }
        end
    end
    return out
end

local function setSubject(n, on)
    if on == "always" then table.remove(rule.draft, n)
    elseif not rule.draft[n] or rule.draft[n].on ~= on then rule.draft[n] = freshClause(on) end
end
local function setDetail(k, v)
    if k.on == "cp" then
        k.op = v
        if v == "ge" and k.v == 0 then k.v = 1 elseif v == "le" and k.v == 5 then k.v = 4 end
    elseif k.on == "stealth" then k.v = v
    elseif k.on == "spell" then k.s = v
    else k.e = v end
end
local function setValue(k, v)
    if k.on == "cp" then k.v = v
    elseif k.on == "spell" then k.t = v
    elseif type(v) == "number" then k.t, k.v = "lt", v
    else k.t, k.v = v, nil end
end

-- Height of a wrapped text, estimated when the client cannot say.
local function textHeight(fs, width)
    local h = Num(Call(fs.GetStringHeight, fs))
    if h and h > 0 then return h end
    local _, breaks = (fs:GetText() or ""):gsub("\n", "")
    return (math.max(1, math.ceil((Num(Call(fs.GetStringWidth, fs)) or 0) / width)) + breaks) * 14
end

-- The line under an effect's clause: how long it lasts, one box or five (by
-- combo points). A value that is not the spell's own is gold; Reset puts the
-- spell's own back. Returns whether the line is there.
local function refreshLasts(row, k)
    local value = ruleDuration(k)
    row:SetShown(value ~= nil)
    if not value then return false end
    local base = Rot().BaseDuration(k.e) or value
    local five = type(value) == "table"
    row.label:SetText(five and L["lasts (s), by points"] or L["lasts (s)"])
    for i, box in ipairs(row.boxes) do
        box:SetShown(five or i == 1)
        if five or i == 1 then
            local v = five and value[i] or value
            local own = type(base) == "table" and base[i] or base
            local col = v == own and COL.bone or COL.gold
            box:SetText(string.format("%g", v))
            box:SetTextColor(col[1], col[2], col[3], 1)
        end
    end
    row.reset:ClearAllPoints()
    row.reset:SetPoint("LEFT", row.boxes[five and 5 or 1], "RIGHT", 6, 0)
    row.reset:SetShown(not Rot().SameDuration(value, base))
    return true
end

local function refreshRule()
    local draft, line = rule.draft, rule.line
    local y = 34
    rule.title:SetText(L("%s · when to show it", spellName(line.br and line.a or line.s)))
    for n, row in ipairs(rule.rows) do
        local k = draft[n]
        row:SetShown(k ~= nil or n == 1)
        row.subject:Refresh()
        row.detail:SetShown(k ~= nil)
        row.value:SetShown(k ~= nil and k.on ~= "stealth")
        if k then row.detail:Refresh() row.value:Refresh() end
        -- A branch keeps one clause: nothing to remove then.
        row.del:SetShown(k ~= nil and not (line.br and #draft == 1))
        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", rule, "TOPLEFT", RULE_PAD, -y)
        if n == 1 or #draft > 0 then y = y + RULE_ROW end           -- the second: a clause, or the button to add it
        local lasts = rule.lasts[n]
        lasts:ClearAllPoints()
        lasts:SetPoint("TOPLEFT", rule, "TOPLEFT", RULE_PAD, -y)
        if refreshLasts(lasts, k) then y = y + RULE_ROW end
    end
    rule.add:SetShown(#draft == 1)
    y = y + 6
    local width = RULE_W - RULE_PAD * 2
    local function put(fs, x, w)
        fs:ClearAllPoints()
        fs:SetPoint("TOPLEFT", rule, "TOPLEFT", RULE_PAD + x, -y)
        fs:Show()
        y = y + textHeight(fs, w) + 6
    end
    rule.say:SetText(Rot().CondSentence(draft))
    put(rule.say, 0, width)
    local said
    for n, src in ipairs(rule.sources) do
        local kind, label, note
        if draft[n] then kind, label, note = Rot().ClauseSource(draft[n], ruleDuration(draft[n])) end
        -- Two clauses with the same source and note: said once.
        local show = note ~= nil and note ~= said
        src.tag:SetShown(show)
        src.note:SetShown(show)
        if show then
            said = note
            local col = kind == "timer" and COL.gold or COL.green
            src.tag:SetText(label)
            src.tag:SetTextColor(col[1], col[2], col[3], 1)
            src.tag:ClearAllPoints()
            src.tag:SetPoint("TOPLEFT", rule, "TOPLEFT", RULE_PAD, -y)
            src.note:SetText(note)
            put(src.note, 80, width - 80)
        end
    end
    -- What the old expanded part of a step also said.
    local extra = {}
    if #draft == 0 then
        extra[1] = rule.kind == "loop" and L["The line shows whenever its spell is ready."] or Rot().TIMER_NOTE.always
    end
    if rule.kind == "step" and not line.br then
        extra[#extra + 1] = L["Short of energy: the step always waits, energy comes back on its own."]
    end
    rule.extra:SetShown(#extra > 0)
    rule.extra:SetText(table.concat(extra, "\n"))
    if #extra > 0 then put(rule.extra, 0, width) end
    rule.ok:ClearAllPoints()
    rule.ok:SetPoint("TOPLEFT", rule, "TOPLEFT", RULE_PAD, -(y + 4))
    rule:SetHeight(y + 4 + 22 + RULE_PAD)
end

-- What was typed in box i of clause n goes into the draft; a text that is no
-- number of seconds gives way to the value before it.
local function commitLasts(n, i)
    local k = rule.draft and rule.draft[n]
    local value = ruleDuration(k)
    local five = type(value) == "table"
    if not value or (i > 1 and not five) then return end
    local box, now = rule.lasts[n].boxes[i], five and value[i] or value
    local text = (box:GetText() or ""):match("^%s*(.-)%s*$"):gsub(",", ".")
    if text == string.format("%g", now) then return end
    local v = text:find("^%d+%.?%d*$") and Rot().ValidSeconds(tonumber(text))
    if v and v ~= now then
        if five then
            local out = {}
            for j = 1, 5 do out[j] = j == i and v or value[j] end
            v = out
        end
        rule.durs[k.e] = v
    end
    refreshRule()
end
-- A click elsewhere in the window leaves the box it was typed in with the
-- keyboard: every action takes what the boxes say first.
local function commitAll()
    for n in ipairs(rule.draft or {}) do
        for i in ipairs(rule.lasts[n].boxes) do commitLasts(n, i) end
    end
end

local function lastsRow(n)
    local row = CreateFrame("Frame", nil, rule)
    row:SetSize(RULE_W - RULE_PAD * 2, RULE_ROW)
    row.label = W.Label(row, "", 12, COL.mute)
    row.label:SetPoint("LEFT", row, "LEFT", 34, 0)
    row.boxes = {}
    for i = 1, 5 do
        local box = W.EditBox(row, 32, function() commitLasts(n, i) end)
        Call(box.SetTextInsets, box, 2, 2, 0, 0)
        Call(box.SetJustifyH, box, "CENTER")
        Call(box.SetMaxLetters, box, 5)
        -- Escape in a box: what was typed is forgotten.
        box:SetScript("OnEscapePressed", function(self) refreshRule() Call(self.ClearFocus, self) end)
        box:SetPoint("LEFT", row, "LEFT", 180 + (i - 1) * 35, 0)
        row.boxes[i] = box
    end
    row.reset = W.Button(row, L["Reset"], 88, 22, function()
        local e = rule.draft[n].e
        commitAll()
        local base = Rot().BaseDuration(e)
        -- A copy: the draft never holds the spellbook's own table.
        rule.durs[e] = type(base) == "table" and { unpack(base) } or base
        refreshRule()
    end)
    return row
end

local function buildRule()
    rule = W.Panel(UIParent, "NightbladeRuleWindow")
    E.rule = rule
    rule.bg:SetVertexColor(0.047, 0.059, 0.078) rule.bg:SetAlpha(1)         -- fully opaque
    -- Over the settings window (DIALOG), under the menus (FULLSCREEN_DIALOG).
    rule:SetFrameStrata("FULLSCREEN")
    Call(rule.SetToplevel, rule, true)
    Call(rule.SetClampedToScreen, rule, true)
    Call(rule.EnableMouse, rule, true)
    rule:SetSize(RULE_W, 200)
    if type(UISpecialFrames) == "table" then table.insert(UISpecialFrames, "NightbladeRuleWindow") end     -- Escape
    -- Never left floating: its button gone (tab, window, page), it closes.
    rule:SetScript("OnUpdate", function(self)
        if not Call(self.owner.IsVisible, self.owner) then E.CloseRule() end
    end)
    rule.title = W.Label(rule, "", 13, COL.gold)
    rule.title:SetPoint("TOPLEFT", RULE_PAD, -11)
    Call(rule.title.SetWidth, rule.title, RULE_W - RULE_PAD * 2)
    rule.rows, rule.lasts, rule.sources = {}, {}, {}
    for n = 1, Rot().MAX_CLAUSES do
        local row = CreateFrame("Frame", nil, rule)
        row:SetSize(RULE_W - RULE_PAD * 2, RULE_ROW)        -- placed by refreshRule
        row.word = W.Label(row, n == 1 and L["if"] or L["and"], 12, COL.mute)
        row.word:SetPoint("LEFT", row, "LEFT", 0, 0)
        local function clause() return rule.draft[n] end
        row.subject = W.Menu(row, function() return rule.draft and subjectOptions(n) or {} end, 128,
            function() local k = rule.draft and clause() return k and k.on or "always" end,
            function(v) commitAll() setSubject(n, v) refreshRule() end)
        row.subject:SetPoint("LEFT", row, "LEFT", 34, 0)
        row.detail = W.Menu(row, function() local k = rule.draft and clause() return k and detailOptions(k) or {} end, 142,
            function()
                local k = rule.draft and clause()
                if not k then return nil end
                if k.on == "cp" then return k.op elseif k.on == "stealth" then return k.v elseif k.on == "spell" then return k.s end
                return k.e
            end,
            function(v) commitAll() setDetail(clause(), v) refreshRule() end)
        row.detail:SetPoint("LEFT", row, "LEFT", 166, 0)
        row.value = W.Menu(row, function() local k = rule.draft and clause() return k and valueOptions(k) or {} end, 110,
            function()
                local k = rule.draft and clause()
                if not k then return nil end
                if k.on == "cp" or k.t == "lt" then return k.v end
                return k.t
            end,
            function(v) commitAll() setValue(clause(), v) refreshRule() end)
        row.value:SetPoint("LEFT", row, "LEFT", 312, 0)
        row.del = W.Button(row, "×", 20, 20, function() commitAll() table.remove(rule.draft, n) refreshRule() end)
        row.del:SetPoint("LEFT", row, "LEFT", 426, 0)
        rule.rows[n] = row
        rule.lasts[n] = lastsRow(n)
        local src = { tag = W.Label(rule, "", 11), note = W.Label(rule, "", 11, COL.mute) }
        Call(src.note.SetWidth, src.note, RULE_W - RULE_PAD * 2 - 80)
        Call(src.note.SetWordWrap, src.note, true)
        rule.sources[n] = src
    end
    -- In the place of the second clause.
    rule.add = W.Button(rule, L["+ Add a condition"], 160, 22, function()
        commitAll()
        rule.draft[2] = freshClause(rule.draft[1].on == "cp" and "effect" or "cp")
        refreshRule()
    end)
    rule.add:SetPoint("LEFT", rule.rows[2], "LEFT", 34, 0)
    rule.say = W.Label(rule, "", 12)
    rule.extra = W.Label(rule, "", 11, COL.mute)
    for _, fs in ipairs({ rule.say, rule.extra }) do
        Call(fs.SetWidth, fs, RULE_W - RULE_PAD * 2)
        Call(fs.SetWordWrap, fs, true)
    end
    rule.ok = W.Button(rule, L["OK"], 80, 22, function()
        commitAll()
        local valid = ruleValid()
        local kind, n, c, draft, durs = rule.kind, rule.n, Rot().ValidCond(rule.draft), rule.draft, rule.durs
        E.CloseRule()
        if valid and c then
            -- 1.9.0: the durations belong to the effects, whatever the line.
            for _, k in ipairs(draft) do
                if k.on == "effect" and durs[k.e] then Rot().SetEffectDuration(k.e, durs[k.e]) end
            end
            if kind == "loop" then Rot().SetLoop(sel(), n, "c", c) else Rot().SetStep(sel(), n, "c", c) end
        end
        E.Refresh()
    end)
    rule.cancel = W.Button(rule, L["Cancel"], 80, 22, E.CloseRule)
    rule.cancel:SetPoint("LEFT", rule.ok, "RIGHT", 8, 0)
end

-- kind: "step" (branches included) or "loop"; n: the line; owner: its
-- condition button. The same button again closes the window.
function E.OpenRule(kind, n, owner)
    local _, r = sel()
    local line = (kind == "loop" and r.after.loop or r.steps)[n]
    if not line then return end
    if rule and rule:IsShown() and rule.owner == owner then E.CloseRule() return end
    W.ClosePopup()
    if not rule then buildRule() end
    -- Moved from another line: its boxes give the keyboard back first.
    for _, row in ipairs(rule.lasts) do for _, box in ipairs(row.boxes) do Call(box.ClearFocus, box) end end
    rule.durs = {}
    rule.kind, rule.n, rule.rot, rule.line, rule.owner = kind, n, r, line, owner
    rule.draft = Rot().Clauses(line.c)
    if line.br and #rule.draft == 0 then rule.draft[1] = freshClause("cp") end
    refreshRule()
    rule:ClearAllPoints()
    rule:SetPoint("TOPLEFT", owner, "BOTTOMLEFT", 0, -2)
    rule:Show()
end

-- The closed button of a line: its condition as a sentence.
local function condButton(row, kind, width)
    local b = W.DropButton(row, width)
    function b.Refresh()
        local _, r = sel()
        local line = (kind == "loop" and r.after.loop or r.steps)[row.n]
        b.label:SetText(line and Rot().CondShort(line.c) or "")
    end
    b:SetScript("OnClick", function() E.OpenRule(kind, row.n, b) end)
    return b
end

---------------------------------------------------------------------------
-- Rows
---------------------------------------------------------------------------
local function rotRow(i)
    local r = pool.rot[i]
    if r then return r end
    r = CreateFrame("Frame", nil, frame)
    r:SetSize(E.width, 22)
    r.dot = W.Button(r, "", 14, 14, function() Rot().SetActive(i) E.Refresh() end)
    r.dot:SetPoint("LEFT", r, "LEFT", 2, 0)
    r.name = W.Button(r, "", 260, 22, function() E.sel = i E.picker = false E.Refresh() end)
    r.name.label:ClearAllPoints()
    r.name.label:SetPoint("LEFT", 8, 0)
    r.name:SetPoint("LEFT", r.dot, "RIGHT", 8, 0)
    r.tag = W.Label(r, "", 11, COL.gold)
    r.tag:SetPoint("LEFT", r.name, "RIGHT", 8, 0)
    pool.rot[i] = r
    return r
end

local function stepRow(n)
    local row = pool.step[n]
    if row then return row end
    row = CreateFrame("Frame", nil, rowsBox)
    row:SetSize(E.width, 26)
    row.grip = CreateFrame("Button", nil, row)
    row.grip:SetSize(10, 20)
    row.grip:SetPoint("LEFT", row, "LEFT", 0, 0)
    row.grip.tex = row.grip:CreateTexture(nil, "ARTWORK")
    row.grip.tex:SetTexture(C.WHITE)
    row.grip.tex:SetAllPoints()
    row.grip.tex:SetVertexColor(COL.mute[1], COL.mute[2], COL.mute[3]) row.grip.tex:SetAlpha(0.35)
    row.grip:SetScript("OnMouseDown", function() E.dragFrom = row.n end)
    row.grip:SetScript("OnMouseUp", function()
        local from = E.dragFrom
        E.dragFrom = nil
        if not from then return end
        for m, other in pairs(pool.step) do
            if other:IsShown() and other ~= row and Call(other.IsMouseOver, other) then E.DragTo(from, other.n) return end
        end
    end)
    row.up = W.ArrowButton(row, "up", 16, 12, function() E.MoveStep(row.n, row.n - 1) end)
    row.down = W.ArrowButton(row, "down", 16, 12, function() E.MoveStep(row.n, row.n + 1) end)
    row.num = W.Label(row, "", 12, COL.mute)
    row.num:SetPoint("LEFT", row, "LEFT", 34, 0)
    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.icon:SetSize(20, 20)
    row.icon:SetPoint("LEFT", row, "LEFT", 50, 0)
    row.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    row.name = W.Button(row, "", 104, 24, function() E.OpenRule("step", row.n, row.cond) end)
    row.name:SetPoint("LEFT", row, "LEFT", 74, 0)
    row.name.label:ClearAllPoints()
    row.name.label:SetPoint("TOPLEFT", 4, -2)
    row.name.label:SetJustifyH("LEFT")
    Call(row.name.label.SetWidth, row.name.label, 102)           -- 1.8.0: any spell's name, cut at the button's edge
    Call(row.name.label.SetWordWrap, row.name.label, false)
    row.hint = W.Label(row.name, "", 9, COL.mute)
    row.hint:SetPoint("BOTTOMLEFT", 4, 2)
    row.cond = condButton(row, "step", 300)
    row.cond:SetPoint("LEFT", row, "LEFT", 182, 0)
    row.wait = W.Choice(row, { { "wait", L["Wait"] }, { "skip", L["Skip"] } }, 60,
        function() local _, r = sel() return r.steps[row.n] and r.steps[row.n].w end,
        function(v) Rot().SetStep(sel(), row.n, "w", v) E.Refresh() end)
    row.wait:SetPoint("LEFT", row, "LEFT", 488, 0)
    row.del = W.Button(row, "×", 20, 20, function() Rot().DeleteStep(sel(), row.n) E.Refresh() end)
    row.del:SetPoint("LEFT", row, "LEFT", 618, 0)
    pool.step[n] = row
    return row
end

local function branchRow(n)
    local row = pool.branch[n]
    if row then return row end
    row = CreateFrame("Frame", nil, rowsBox)
    row:SetSize(E.width, 26)
    row.up = W.ArrowButton(row, "up", 16, 12, function() E.MoveStep(row.n, row.n - 1) end)
    row.down = W.ArrowButton(row, "down", 16, 12, function() E.MoveStep(row.n, row.n + 1) end)
    row.num = W.Label(row, "", 12, COL.mute)
    row.num:SetPoint("LEFT", row, "LEFT", 34, 0)
    row.si = W.Label(row, L["If"], 12, COL.gold)
    row.si:SetPoint("LEFT", row, "LEFT", 52, 0)
    row.cond = condButton(row, "step", 250)
    row.cond:SetPoint("LEFT", row, "LEFT", 66, 0)
    row.iconA = row:CreateTexture(nil, "ARTWORK")
    row.iconA:SetSize(18, 18)
    row.iconA:SetPoint("LEFT", row, "LEFT", 322, 0)
    local function spell(field) local _, r = sel() return r.steps[row.n] and r.steps[row.n][field] end
    row.a = W.Menu(row, function() return spellOptions(spell("a")) end, 104, function() return spell("a") end,
        function(v) Rot().SetStep(sel(), row.n, "a", v) E.Refresh() end)
    row.a:SetPoint("LEFT", row, "LEFT", 344, 0)
    row.sinon = W.Label(row, L["else"], 12, COL.gold)
    row.sinon:SetPoint("LEFT", row, "LEFT", 452, 0)
    row.iconB = row:CreateTexture(nil, "ARTWORK")
    row.iconB:SetSize(18, 18)
    row.iconB:SetPoint("LEFT", row, "LEFT", 488, 0)
    row.b = W.Menu(row, function() return spellOptions(spell("b")) end, 104, function() return spell("b") end,
        function(v) Rot().SetStep(sel(), row.n, "b", v) E.Refresh() end)
    row.b:SetPoint("LEFT", row, "LEFT", 510, 0)
    row.del = W.Button(row, "×", 20, 20, function() Rot().DeleteStep(sel(), row.n) E.Refresh() end)
    row.del:SetPoint("LEFT", row, "LEFT", 620, 0)
    pool.branch[n] = row
    return row
end

---------------------------------------------------------------------------
-- The spell picker (1.8.0), under "+ Add a step" and "+ Add a line": the
-- rogue's rotation spells first, then one tab per tab of the spellbook, and a
-- search field over all of them. Its height never changes; a longer list
-- scrolls inside it.
---------------------------------------------------------------------------
local PICK_W, PICK_PAD, PICK_TOP, PICK_ROW, PICK_ROWS = 522, 12, 70, 26, 9
local PICK_LIST = PICK_ROW * PICK_ROWS
local PICK_H = PICK_TOP + PICK_LIST + 30
local PICK_COL = 246

-- What the picker lists: spell keys, plus "branch" (steps) or "finisher"
-- (loop lines).
local function pickName(key)
    if key == "branch" then return L["Branch \"if... else...\""] end
    return spellName(key)
end
-- The search ignores case and accents: "cec" finds « Cécité », "evi"
-- « Éviscération » (string.lower leaves UTF-8 bytes alone).
local FOLD = { ["à"] = "a", ["â"] = "a", ["ä"] = "a", ["ç"] = "c", ["è"] = "e", ["é"] = "e", ["ê"] = "e", ["ë"] = "e",
               ["î"] = "i", ["ï"] = "i", ["ô"] = "o", ["ö"] = "o", ["ù"] = "u", ["û"] = "u", ["ü"] = "u", ["œ"] = "oe",
               ["À"] = "a", ["Â"] = "a", ["Ä"] = "a", ["Ç"] = "c", ["È"] = "e", ["É"] = "e", ["Ê"] = "e", ["Ë"] = "e",
               ["Î"] = "i", ["Ï"] = "i", ["Ô"] = "o", ["Ö"] = "o", ["Ù"] = "u", ["Û"] = "u", ["Ü"] = "u", ["Œ"] = "oe" }
local function fold(s)
    s = tostring(s or ""):gsub("[\195\197][\128-\191]", FOLD):gsub("\226\128\153", "'")
    return string.lower(s)
end
E.Fold = fold
local function pickKeys(p)
    local out, seen, lines = {}, {}, Book().lines
    local query = fold(p.query)
    local function add(key)
        if seen[key] or (query ~= "" and not fold(pickName(key)):find(query, 1, true)) then return end
        seen[key] = true
        out[#out + 1] = key
    end
    if query ~= "" or not lines[p.tab] then
        for _, k in ipairs(Rot().SPELLS) do if known(k) then add(k) end end
        if p.kind == "step" then add("branch") elseif known("finisher") then add("finisher") end
    end
    for i, line in ipairs(lines) do
        if query ~= "" or i == p.tab then
            for _, sp in ipairs(line.spells) do add(sp.key) end
        end
    end
    return out
end

local function pickScroll(p, to)
    p.offset = math.max(0, math.min(p.range, to))
    Call(p.view.SetVerticalScroll, p.view, p.offset)
    p.thumb:SetShown(p.range > 0)
    if p.range > 0 then
        local h = PICK_LIST * PICK_LIST / (PICK_LIST + p.range)
        p.thumb:SetHeight(h)
        p.thumb:ClearAllPoints()
        p.thumb:SetPoint("TOPRIGHT", p, "TOPRIGHT", -4, -(PICK_TOP + (PICK_LIST - h) * p.offset / p.range))
    end
end

local function pickButton(p, i)
    local b = p.pool[i]
    if b then return b end
    b = W.Button(p.child, "", PICK_COL, 24)
    b.icon = b:CreateTexture(nil, "ARTWORK")
    b.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    b.label:SetJustifyH("LEFT")
    b.hint = W.Label(b, "", 9, COL.mute)
    for _, fs in ipairs({ b.label, b.hint }) do Call(fs.SetWordWrap, fs, false) end     -- one line, cut when too long
    b:SetPoint("TOPLEFT", p.child, "TOPLEFT", ((i - 1) % 2) * (PICK_COL + 6), -math.floor((i - 1) / 2) * PICK_ROW)
    b:SetScript("OnClick", function()
        if p.kind == "loop" then
            E.loopPicker = false
            Rot().AddLoop(sel(), b.key)
        else
            E.picker = false
            Rot().AddStep(sel(), b.key)
        end
        E.Refresh()
    end)
    p.pool[i] = b
    return b
end

-- The tabs follow the spellbook: made again when its lines change.
local function pickTabs(p)
    local items, names = { { "rotation", L["Rotation"] } }, {}
    for i, line in ipairs(Book().lines) do items[i + 1] = { i, line.name } names[i] = line.name end
    names = table.concat(names, "|")
    if names ~= p.tabNames then
        p.tabNames = names
        if p.tabs then p.tabs:Hide() end
        p.tabs = W.Tabs(p, items, 26, function(key)
            p.tab, p.query, p.offset = key, "", 0
            p.search:SetText("")
            E.RefreshPicker(p)
        end)
        p.tabs:SetPoint("TOPLEFT", p, "TOPLEFT", PICK_PAD, -38)
        p:SetWidth(math.max(PICK_W, p.tabs:GetWidth() + PICK_PAD * 2))
    end
    if not p.tabs.byKey[p.tab] then p.tab = "rotation" end
    p.tabs:Select(p.query == "" and p.tab or nil)       -- a search looks in all of them
end

function E.RefreshPicker(p)
    pickTabs(p)
    p.ghost:SetShown((p.search:GetText() or "") == "")
    local keys = pickKeys(p)
    for i = 1, math.max(#keys, #p.pool) do
        local key = keys[i]
        local b = key and pickButton(p, i) or p.pool[i]
        if key then
            b.key = key
            local x = layIcons(b, key == "branch" and "deathmark" or key, 4, 18) + 6
            local hint = hintText(key)
            b.label:SetText(pickName(key))
            b.hint:SetText(hint)
            b.label:ClearAllPoints()
            if hint ~= "" then b.label:SetPoint("TOPLEFT", x, -2) else b.label:SetPoint("LEFT", x, 0) end
            b.hint:ClearAllPoints()
            b.hint:SetPoint("BOTTOMLEFT", x, 2)
            b.label:SetWidth(PICK_COL - x - 4)
            b.hint:SetWidth(PICK_COL - x - 4)
        end
        b:SetShown(key ~= nil)
    end
    p.none:SetText(p.query ~= "" and L["No spell of yours matches."] or L["Nothing to cast here."])
    p.none:SetShown(#keys == 0)
    local h = math.ceil(#keys / 2) * PICK_ROW
    p.child:SetHeight(math.max(1, h))
    p.range = math.max(0, h - PICK_LIST)
    -- Nothing to scroll: the wheel stays the settings page's.
    Call(p.view.EnableMouseWheel, p.view, p.range > 0)
    pickScroll(p, p.offset)
end

function E.BuildPicker(kind)
    local p = W.Panel(frame)
    p.kind, p.pool = kind, kind == "loop" and pool.loopPick or pool.pick
    p.tab, p.query, p.offset, p.range = "rotation", "", 0, 0
    p:SetSize(PICK_W, PICK_H)
    p.search = W.EditBox(p, PICK_W - PICK_PAD * 2, function() end)
    p.search:SetPoint("TOPLEFT", p, "TOPLEFT", PICK_PAD, -10)
    p.ghost = W.Label(p.search, L["Search the spellbook"], 12, COL.mute)
    p.ghost:SetPoint("LEFT", 7, 0)
    p.search:SetScript("OnTextChanged", function(self)
        local text = (self:GetText() or ""):match("^ *(.-) *$")
        if text ~= p.query then p.query, p.offset = text, 0 end
        E.RefreshPicker(p)
    end)
    p.view = CreateFrame("ScrollFrame", nil, p)
    p.view:SetPoint("TOPLEFT", p, "TOPLEFT", PICK_PAD, -PICK_TOP)
    p.view:SetSize(PICK_W - PICK_PAD * 2, PICK_LIST)
    p.child = CreateFrame("Frame", nil, p.view)
    p.child:SetSize(PICK_W - PICK_PAD * 2, PICK_LIST)
    Call(p.view.SetScrollChild, p.view, p.child)
    p.view:SetScript("OnMouseWheel", function(_, delta) pickScroll(p, p.offset - delta * PICK_ROW * 2) end)
    p.thumb = p:CreateTexture(nil, "ARTWORK")
    p.thumb:SetTexture(C.WHITE)
    p.thumb:SetWidth(3)
    p.thumb:SetVertexColor(COL.gold[1], COL.gold[2], COL.gold[3], 0.6)
    p.none = W.Label(p, "", 12, COL.mute)
    p.none:SetPoint("TOPLEFT", p, "TOPLEFT", PICK_PAD + 4, -(PICK_TOP + 6))
    p.note = W.Label(p, L["Only the spells you know, at their highest rank; passive ones are left out."], 11, COL.mute)
    p.note:SetPoint("BOTTOMLEFT", p, "BOTTOMLEFT", PICK_PAD, 9)
    p:Hide()
    return p
end

-- Places an open picker at y and returns where the rest goes on; closing it
-- forgets the search, not the tab.
local function placePicker(p, open, y)
    if not open then
        if p:IsShown() then
            p.query, p.offset = "", 0
            p.search:SetText("")
            Call(p.search.ClearFocus, p.search)
            p:Hide()
        end
        return y
    end
    p:ClearAllPoints()
    p:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, -y)
    E.RefreshPicker(p)
    p:Show()
    return y + PICK_H + 8
end

-- ▲▼ of a row: both stacked, or a lone one centred on the row.
local function placeArrows(row, n, count)
    row.up:ClearAllPoints() row.down:ClearAllPoints()
    row.up:SetShown(n > 1)
    row.down:SetShown(n < count)
    if n > 1 and n < count then
        row.up:SetPoint("TOPLEFT", row, "TOPLEFT", 14, 0)
        row.down:SetPoint("TOPLEFT", row, "TOPLEFT", 14, -13)
    else
        row.up:SetPoint("LEFT", row, "LEFT", 14, 0)
        row.down:SetPoint("LEFT", row, "LEFT", 14, 0)
    end
end
E.PlaceArrows = placeArrows

local function loopRow(n)
    local row = pool.loop[n]
    if row then return row end
    row = CreateFrame("Frame", nil, frame.loopBox)
    row:SetSize(E.width, 26)
    row.up = W.ArrowButton(row, "up", 16, 12, function() if Rot().MoveLoop(sel(), row.n, row.n - 1) then E.Refresh() end end)
    row.down = W.ArrowButton(row, "down", 16, 12, function() if Rot().MoveLoop(sel(), row.n, row.n + 1) then E.Refresh() end end)
    row.num = W.Label(row, "", 12, COL.mute)
    row.num:SetPoint("LEFT", row, "LEFT", 34, 0)
    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.icon:SetSize(20, 20)
    row.icon:SetPoint("LEFT", row, "LEFT", 50, 0)
    row.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    row.name = W.Label(row, "", 12)
    row.name:SetPoint("LEFT", row, "LEFT", 76, 0)
    Call(row.name.SetWidth, row.name, 100)
    row.cond = condButton(row, "loop", 300)
    row.cond:SetPoint("LEFT", row, "LEFT", 182, 0)
    row.del = W.Button(row, "×", 20, 20, function() Rot().DeleteLoop(sel(), row.n) E.Refresh() end)
    row.del:SetPoint("LEFT", row, "LEFT", 488, 0)
    pool.loop[n] = row
    return row
end

function E.MoveStep(from, to)
    Rot().Move(sel(), from, to)
    E.Refresh()
end
E.DragTo = E.MoveStep

---------------------------------------------------------------------------
-- Layout of everything (called after every change)
---------------------------------------------------------------------------
function E.Refresh()
    if not frame then return end
    local R = Rot().db
    local i, r = sel()
    -- Another rotation selected, or the line moved, changed or gone.
    if rule and rule:IsShown() and not ruleValid() then E.CloseRule() end
    local y = E.listTop
    frame.enable:Refresh()
    frame.showLabel:Refresh()
    frame.takeover:Refresh()
    frame.caution:Refresh()
    for k = 1, math.max(#R.list, #pool.rot) do
        local row = pool.rot[k]
        if k <= #R.list then
            row = rotRow(k)
            row:ClearAllPoints()
            row:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, -y)
            row.name.label:SetText(R.list[k].name)
            row.name:SetSelected(k == i)
            row.dot:SetSelected(k == R.active)
            row.tag:SetText(k == R.active and L["active"] or "")
            row:Show()
            y = y + 24
        elseif row then
            row:Hide()
        end
    end
    y = y + 4
    frame.bar:ClearAllPoints()
    frame.bar:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, -y)
    y = y + 32
    frame.tplTitle:ClearAllPoints()
    frame.tplTitle:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, -y)
    y = y + 18
    -- 1.8.2: side by side on one row (each had its own row, with a sentence).
    for i, b in ipairs(frame.tpl) do
        b:ClearAllPoints()
        b:SetPoint("TOPLEFT", frame, "TOPLEFT", (i - 1) * 126, -y)
    end
    y = y + 26 + 10
    -- Selected rotation.
    frame.name:SetText(r.name)
    frame.name:ClearAllPoints()
    frame.name:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, -y)
    frame.play:ClearAllPoints()
    frame.play:SetPoint("LEFT", frame.name, "RIGHT", 10, 0)
    frame.badge:ClearAllPoints()
    frame.badge:SetPoint("LEFT", frame.name, "RIGHT", 10, 0)
    frame.play:SetShown(i ~= R.active)
    frame.badge:SetShown(i == R.active)
    y = y + 32
    -- Chips of the automatic choice (ready even when the master switch is off).
    frame.autoPick:Refresh()
    frame.autoTitle:ClearAllPoints()
    frame.autoTitle:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, -y)
    y = y + 20
    -- Creatures on the first line, the classes after, wrapping at the width.
    local cx, rowY = 0, y
    for k, chip in ipairs(frame.chips) do
        local w = Num(Call(chip.GetWidth, chip)) or 84
        if k == 3 or cx + w > E.width then cx = 0 rowY = rowY + 24 end
        chip:ClearAllPoints()
        chip:SetPoint("TOPLEFT", frame, "TOPLEFT", cx, -rowY)
        chip:SetSelected(r.auto and r.auto[chip.kind] or false)
        chip:SetAlpha(R.autoPick and 1 or 0.6)
        cx = cx + w + 4
    end
    y = rowY + 28
    frame.autoNote:ClearAllPoints()
    frame.autoNote:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, -y)
    y = y + 22
    -- Steps.
    rowsBox:ClearAllPoints()
    rowsBox:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, -y)
    local ry = 0
    -- The pools are indexed by position and sparse (a position may hold a
    -- step row, a branch row or both over time): pairs, not ipairs, so every
    -- row not used by this list is hidden (ipairs stopped at the first gap
    -- and left an old branch row drawn under a new step row).
    for _, row in pairs(pool.step) do row:Hide() end
    for _, row in pairs(pool.branch) do row:Hide() end
    for n, st in ipairs(r.steps) do
        local row
        if st.br then
            row = branchRow(n)
            row.n = n
            row.cond:Refresh() row.a:Refresh() row.b:Refresh()
            row.iconA:SetTexture(spellIcon(st.a))
            row.iconB:SetTexture(spellIcon(st.b))
        else
            row = stepRow(n)
            row.n = n
            row.icon:SetTexture(spellIcon(st.s))
            row.name.label:SetText(spellName(st.s))
            row.hint:SetText(known(st.s) and hintText(st.s) or L["unknown: skipped"])
            if known(st.s) then row.hint:SetTextColor(COL.mute[1], COL.mute[2], COL.mute[3], 1)
            else row.hint:SetTextColor(COL.red[1], COL.red[2], COL.red[3], 1) end
            row.cond:Refresh() row.wait:Refresh()
        end
        row.num:SetText(tostring(n))
        placeArrows(row, n, #r.steps)
        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", rowsBox, "TOPLEFT", 0, -ry)
        row:Show()
        ry = ry + 30
    end
    rowsBox:SetHeight(math.max(1, ry))
    y = y + ry + 6
    if #r.steps == 0 then
        frame.empty:SetText(r.after.mode == "loop" and L["No steps: the priorities below play from the start of the fight."]
            or L["No steps: nothing to play. Add a step, or choose the priority loop below."])
        frame.empty:ClearAllPoints()
        frame.empty:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, -y)
        frame.empty:Show()
        y = y + 22
    else
        frame.empty:Hide()
    end
    -- Add a step.
    frame.add:ClearAllPoints()
    frame.add:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, -y)
    y = y + 28
    y = placePicker(frame.stepPicker, E.picker, y)
    -- Then: three choices with their explanation; the loop's lines.
    frame.afterTitle:ClearAllPoints()
    frame.afterTitle:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, -y)
    y = y + 20
    for _, c in ipairs(frame.after) do
        c:Refresh()
        c:ClearAllPoints()
        c:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, -y)
        if c.mode == "repeat" then
            frame.afterFrom:Refresh()
            frame.afterFrom:ClearAllPoints()
            frame.afterFrom:SetPoint("LEFT", c, "LEFT", 182, 0)
            frame.afterFrom:SetShown(r.after.mode == "repeat")
        end
        c.note:ClearAllPoints()
        c.note:SetPoint("TOPLEFT", frame, "TOPLEFT", 22, -(y + 22))
        y = y + (c.mode == "loop" and 52 or 40)
    end
    local lines = r.after.loop or {}
    local showLoop = r.after.mode == "loop"
    frame.loopBox:SetShown(showLoop)
    frame.loopAdd:SetShown(showLoop)
    if not showLoop then frame.loopNote:Hide() end
    for _, row in pairs(pool.loop) do row:Hide() end
    if showLoop then
        frame.loopBox:ClearAllPoints()
        frame.loopBox:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, -y)
        for n, l in ipairs(lines) do
            local row = loopRow(n)
            row.n = n
            row.num:SetText(tostring(n))
            -- Several icons push the name right; it then has less room
            -- before the condition menu and may take two lines.
            local right = layIcons(row, l.s, 50, 20)
            local several = right > 70
            row.name:ClearAllPoints()
            row.name:SetPoint("LEFT", row, "LEFT", right + 6, 0)
            Call(row.name.SetWidth, row.name, several and 74 or 100)
            if row.name.SetWordWrap then row.name:SetWordWrap(several) end
            row.name:SetText(spellName(l.s))
            row.cond:Refresh()
            placeArrows(row, n, #lines)
            row:ClearAllPoints()
            row:SetPoint("TOPLEFT", frame.loopBox, "TOPLEFT", 0, -(n - 1) * 30)
            row:Show()
        end
        frame.loopBox:SetHeight(math.max(1, #lines * 30))
        y = y + #lines * 30 + 4
        frame.loopAdd:ClearAllPoints()
        frame.loopAdd:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, -y)
        y = y + 28
        local hasFinisher = false
        for _, l in ipairs(lines) do if l.s == "finisher" then hasFinisher = true end end
        frame.loopNote:SetShown(hasFinisher)
        if hasFinisher then
            frame.loopNote:ClearAllPoints()
            frame.loopNote:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, -y)
            y = y + 30
        end
    end
    y = placePicker(frame.linePicker, showLoop and E.loopPicker, y)
    y = y + 4
    frame.reset:ClearAllPoints()
    frame.reset:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, -y)
    frame.reset:SetShown(r.template ~= nil)
    y = y + 30
    frame.note:ClearAllPoints()
    frame.note:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, -y)
    y = y + 22
    frame:SetHeight(y)
    E.height = y
    if E.onResize then E.onResize(y) end
end
-- A spell learned while the settings are open.
ns.Listen("SPELLBOOK_READ", function(_, changed) if changed then E.Refresh() end end)
