-- Settings › Rotation tab: the list of rotations (active dot, select, new,
-- duplicate, rename, delete, from a template), the selected rotation's
-- steps (grip to drag, ▲▼, number, icon, name + hint, condition menu,
-- Wait / Skip, delete; a row opens to the radio list of conditions with
-- the timer note), branch rows, the add-step picker (known spells only),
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
E.open = nil                -- expanded step
E.picker = false
local pool = { rot = {}, step = {}, branch = {}, pick = {}, loop = {}, loopPick = {} }
E.pool = pool

local function Rot() return ns.modules.Rotation end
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
    local s = ns.SPELLS[key]
    return s and ns.SpellName(s.known or s.ids[1]) or key
end
local function spellIcon(key)
    if key == "finisher" then key = "evis" end
    local s = ns.SPELLS[key]
    return s and ns.SpellTexture(s.known or s.ids[1]) or 134400
end
local function known(key)
    if key == "finisher" then
        for _, k in ipairs({ "rupture", "deathmark", "evis" }) do if ns.SPELLS[k].known then return true end end
        return false
    end
    return ns.SPELLS[key] and ns.SPELLS[key].known ~= nil
end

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

local function condOptions(list)
    local out = {}
    -- Full sentence in the open menu, short label on the closed button.
    for _, k in ipairs(list or Rot().CONDS) do
        local short = Rot().COND_SHORT[k]
        out[#out + 1] = { k, L[Rot().COND_TEXT[k]], short and L[short] }
    end
    return out
end
local function stepConds() return condOptions() end
local function branchConds() return condOptions(Rot().BRANCH_CONDS) end
local function spellOptions()
    local out = {}
    for _, k in ipairs(Rot().SPELLS) do
        if known(k) then out[#out + 1] = { k, spellName(k) } end
    end
    return out
end

---------------------------------------------------------------------------
-- Construction (once, inside the settings content)
---------------------------------------------------------------------------
function E.Build(parent, x, y, width)
    frame = CreateFrame("Frame", nil, parent)
    frame:SetPoint("TOPLEFT", parent, "TOPLEFT", x, -y)
    frame:SetSize(width, 400)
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
    frame.bNew = W.Button(frame.bar, L["New"], 92, 22, function() E.sel = Rot().New() E.open = nil Rot().Edited(E.sel) E.Refresh() end)
    frame.bNew:SetPoint("LEFT", frame.bar, "LEFT", 0, 0)
    frame.bDup = W.Button(frame.bar, L["Duplicate"], 92, 22, function() E.sel = Rot().Duplicate(sel()) or E.sel E.Refresh() end)
    frame.bDup:SetPoint("LEFT", frame.bNew, "RIGHT", 6, 0)
    frame.bRen = W.Button(frame.bar, L["Rename"], 92, 22, function() Call(frame.name.SetFocus, frame.name) Call(frame.name.HighlightText, frame.name) end)
    frame.bRen:SetPoint("LEFT", frame.bDup, "RIGHT", 6, 0)
    frame.bDel = W.Button(frame.bar, L["Delete"], 92, 22, function()
        if Rot().Delete(sel()) then E.sel = 1 E.open = nil end
        E.Refresh()
    end)
    frame.bDel:SetPoint("LEFT", frame.bRen, "RIGHT", 6, 0)
    -- Templates.
    frame.tplTitle = W.Label(frame, L["Start from a template"], 12, COL.gold)
    frame.tpl = {}
    for i, key in ipairs(Rot().TEMPLATE_ORDER) do
        local b = W.Button(frame, L[Rot().TEMPLATE_NAMES[key]], 120, 22, function()
            E.sel = Rot().FromTemplate(key) E.open = nil E.Refresh()
        end)
        b.hint = W.Label(frame, L[Rot().TEMPLATE_HINTS[key]], 11, COL.mute)
        b.hint:SetPoint("LEFT", b, "RIGHT", 8, 0)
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
    frame.reset = W.Button(frame, L["Reset the template"], 170, 22, function() Rot().ResetTemplate(sel()) E.open = nil E.Refresh() end)
    frame.note = W.Label(frame, L["Changes apply at once; the active sequence starts over."], 11, COL.mute)
    return frame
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
    r.name = W.Button(r, "", 260, 22, function() E.sel = i E.open = nil E.picker = false E.Refresh() end)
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
    row.name = W.Button(row, "", 104, 24, function() E.open = (E.open == row.n) and nil or row.n E.Refresh() end)
    row.name:SetPoint("LEFT", row, "LEFT", 74, 0)
    row.name.label:ClearAllPoints()
    row.name.label:SetPoint("TOPLEFT", 4, -2)
    row.name.label:SetJustifyH("LEFT")
    row.hint = W.Label(row.name, "", 9, COL.mute)
    row.hint:SetPoint("BOTTOMLEFT", 4, 2)
    row.cond = W.Menu(row, stepConds, 172, function() local _, r = sel() return r.steps[row.n] and r.steps[row.n].c end,
        function(v) Rot().SetStep(sel(), row.n, "c", v) E.Refresh() end)
    row.cond:SetPoint("LEFT", row, "LEFT", 182, 0)
    row.wait = W.Choice(row, { { "wait", L["Wait"] }, { "skip", L["Skip"] } }, 60,
        function() local _, r = sel() return r.steps[row.n] and r.steps[row.n].w end,
        function(v) Rot().SetStep(sel(), row.n, "w", v) E.Refresh() end)
    row.wait:SetPoint("LEFT", row, "LEFT", 358, 0)
    row.del = W.Button(row, "×", 20, 20, function() Rot().DeleteStep(sel(), row.n) E.open = nil E.Refresh() end)
    row.del:SetPoint("LEFT", row, "LEFT", 488, 0)
    -- Expanded part: the conditions as a radio list, the timer note, wait / skip.
    row.edit = CreateFrame("Frame", nil, row)
    row.edit:SetPoint("TOPLEFT", row, "BOTTOMLEFT", 74, -2)
    row.edit:SetSize(E.width - 74, 10)
    row.edit.title = W.Label(row.edit, L["Show this step..."], 11, COL.gold)
    row.edit.title:SetPoint("TOPLEFT")
    row.edit.radios = {}
    for i, k in ipairs(Rot().CONDS) do
        local rb = W.Check(row.edit, L[Rot().COND_TEXT[k]], function() local _, r = sel() return r.steps[row.n] and r.steps[row.n].c == k end,
            function() Rot().SetStep(sel(), row.n, "c", k) E.Refresh() end)
        rb:SetPoint("TOPLEFT", row.edit, "TOPLEFT", 0, -16 - (i - 1) * 20)
        row.edit.radios[i] = rb
    end
    row.edit.note = W.Label(row.edit, "", 11, COL.mute)
    row.edit.note:SetPoint("TOPLEFT", row.edit, "TOPLEFT", 0, -16 - #Rot().CONDS * 20 - 4)
    Call(row.edit.note.SetWidth, row.edit.note, E.width - 90)
    Call(row.edit.note.SetWordWrap, row.edit.note, true)
    row.edit.energy = W.Label(row.edit, L["Short of energy: the step always waits, energy comes back on its own."], 11, COL.mute)
    row.edit.energy:SetPoint("TOPLEFT", row.edit.note, "BOTTOMLEFT", 0, -4)
    row.edit:Hide()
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
    row.cond = W.Menu(row, branchConds, 128, function() local _, r = sel() return r.steps[row.n] and r.steps[row.n].c end,
        function(v) Rot().SetStep(sel(), row.n, "c", v) E.Refresh() end)
    row.cond:SetPoint("LEFT", row, "LEFT", 66, 0)
    row.iconA = row:CreateTexture(nil, "ARTWORK")
    row.iconA:SetSize(18, 18)
    row.iconA:SetPoint("LEFT", row, "LEFT", 200, 0)
    row.a = W.Menu(row, spellOptions, 104, function() local _, r = sel() return r.steps[row.n] and r.steps[row.n].a end,
        function(v) Rot().SetStep(sel(), row.n, "a", v) E.Refresh() end)
    row.a:SetPoint("LEFT", row, "LEFT", 222, 0)
    row.sinon = W.Label(row, L["else"], 12, COL.gold)
    row.sinon:SetPoint("LEFT", row, "LEFT", 330, 0)
    row.iconB = row:CreateTexture(nil, "ARTWORK")
    row.iconB:SetSize(18, 18)
    row.iconB:SetPoint("LEFT", row, "LEFT", 366, 0)
    row.b = W.Menu(row, spellOptions, 104, function() local _, r = sel() return r.steps[row.n] and r.steps[row.n].b end,
        function(v) Rot().SetStep(sel(), row.n, "b", v) E.Refresh() end)
    row.b:SetPoint("LEFT", row, "LEFT", 388, 0)
    row.del = W.Button(row, "×", 20, 20, function() Rot().DeleteStep(sel(), row.n) E.Refresh() end)
    row.del:SetPoint("LEFT", row, "LEFT", 498, 0)
    pool.branch[n] = row
    return row
end

local function pickButton(i)
    local b = pool.pick[i]
    if b then return b end
    b = W.Button(frame, "", 168, 24)
    b.icon = b:CreateTexture(nil, "ARTWORK")
    b.icon:SetSize(18, 18)
    b.icon:SetPoint("LEFT", 4, 0)
    b.label:ClearAllPoints()
    b.label:SetPoint("LEFT", 26, 0)
    b.label:SetJustifyH("LEFT")
    pool.pick[i] = b
    return b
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
    row.cond = W.Menu(row, stepConds, 172, function() local _, r = sel() return r.after.loop[row.n] and r.after.loop[row.n].c end,
        function(v) Rot().SetLoop(sel(), row.n, "c", v) E.Refresh() end)
    row.cond:SetPoint("LEFT", row, "LEFT", 182, 0)
    row.del = W.Button(row, "×", 20, 20, function() Rot().DeleteLoop(sel(), row.n) E.Refresh() end)
    row.del:SetPoint("LEFT", row, "LEFT", 488, 0)
    pool.loop[n] = row
    return row
end

local function loopPickButton(k)
    local b = pool.loopPick[k]
    if b then return b end
    b = W.Button(frame, "", 168, 24)
    b.icon = b:CreateTexture(nil, "ARTWORK")
    b.icon:SetSize(18, 18)
    b.icon:SetPoint("LEFT", 4, 0)
    b.label:ClearAllPoints()
    b.label:SetPoint("LEFT", 26, 0)
    b.label:SetJustifyH("LEFT")
    pool.loopPick[k] = b
    return b
end

function E.MoveStep(from, to)
    if Rot().Move(sel(), from, to) then E.open = nil end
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
    for _, b in ipairs(frame.tpl) do
        b:ClearAllPoints()
        b:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, -y)
        y = y + 26
    end
    y = y + 10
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
    for _, row in pairs(pool.step) do row:Hide() row.edit:Hide() end
    for _, row in pairs(pool.branch) do row:Hide() end
    for n, st in ipairs(r.steps) do
        local row
        if st.br then
            row = branchRow(n)
            row.cond:Refresh() row.a:Refresh() row.b:Refresh()
            row.iconA:SetTexture(spellIcon(st.a))
            row.iconB:SetTexture(spellIcon(st.b))
        else
            row = stepRow(n)
            row.icon:SetTexture(spellIcon(st.s))
            row.name.label:SetText(spellName(st.s))
            row.hint:SetText(known(st.s) and L[Rot().HINT[st.s] or ""] or L["unknown: skipped"])
            if known(st.s) then row.hint:SetTextColor(COL.mute[1], COL.mute[2], COL.mute[3], 1)
            else row.hint:SetTextColor(COL.red[1], COL.red[2], COL.red[3], 1) end
            row.cond:Refresh() row.wait:Refresh()
            row.edit:SetShown(E.open == n)
            if E.open == n then
                for _, rb in ipairs(row.edit.radios) do rb:Refresh() end
                row.edit.note:SetText(L[Rot().TIMER_NOTE[st.c] or ""])
            end
        end
        row.n = n
        row.num:SetText(tostring(n))
        placeArrows(row, n, #r.steps)
        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", rowsBox, "TOPLEFT", 0, -ry)
        row:Show()
        ry = ry + 30
        if not st.br and E.open == n then ry = ry + 16 + #Rot().CONDS * 20 + 48 end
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
    local list = {}
    if E.picker then
        for _, k in ipairs(Rot().SPELLS) do if known(k) then list[#list + 1] = k end end
        list[#list + 1] = "branch"
    end
    for k = 1, math.max(#list, #pool.pick) do
        local b = pool.pick[k]
        if k <= #list then
            b = pickButton(k)
            local key = list[k]
            b.key = key
            if key == "branch" then
                b.icon:SetTexture(spellIcon("deathmark"))
                b.label:SetText(L["Branch \"if... else...\""])
            else
                b.icon:SetTexture(spellIcon(key))
                b.label:SetText(spellName(key))
            end
            b:SetScript("OnClick", function() Rot().AddStep(sel(), key) E.picker = false E.Refresh() end)
            b:ClearAllPoints()
            b:SetPoint("TOPLEFT", frame, "TOPLEFT", ((k - 1) % 3) * 174, -(y + math.floor((k - 1) / 3) * 28))
            b:Show()
        elseif b then
            b:Hide()
        end
    end
    if #list > 0 then y = y + math.ceil(#list / 3) * 28 + 6 end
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
    local lp = {}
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
        if E.loopPicker then
            for _, k in ipairs(Rot().SPELLS) do if known(k) then lp[#lp + 1] = k end end
            if known("finisher") then lp[#lp + 1] = "finisher" end
        end
    end
    for k = 1, math.max(#lp, #pool.loopPick) do
        local b = pool.loopPick[k]
        if k <= #lp then
            b = loopPickButton(k)
            local key = lp[k]
            b.key = key
            local right = layIcons(b, key, 4, 18)
            b.label:ClearAllPoints()
            b.label:SetPoint("LEFT", right + 4, 0)
            b.label:SetText(spellName(key))
            b:SetScript("OnClick", function() Rot().AddLoop(sel(), key) E.loopPicker = false E.Refresh() end)
            b:ClearAllPoints()
            b:SetPoint("TOPLEFT", frame, "TOPLEFT", ((k - 1) % 3) * 174, -(y + math.floor((k - 1) / 3) * 28))
            b:Show()
        elseif b then
            b:Hide()
        end
    end
    if #lp > 0 then y = y + math.ceil(#lp / 3) * 28 + 6 end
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
